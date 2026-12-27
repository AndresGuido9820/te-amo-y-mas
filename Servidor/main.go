package main

import (
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"embed"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"io/fs"
	"log"
	"marco/imagen"
	"math/big"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
)

//go:embed web
var web embed.FS

type access struct {
	sync.Mutex
	demo       bool
	code       string
	expires    time.Time
	tries      int
	sessions   map[string]time.Time
	remembered map[string]time.Time
	devices    string
}

func (a *access) allowed(r *http.Request) bool {
	if a.demo {
		return true
	}
	c, e := r.Cookie("marco")
	if e != nil {
		return false
	}
	a.Lock()
	defer a.Unlock()
	key := fmt.Sprintf("%x", sha256.Sum256([]byte(c.Value)))
	now := time.Now()
	return now.Before(a.sessions[key]) || now.Before(a.remembered[key])
}

// Solo las huellas de los vínculos solicitados expresamente sobreviven al proceso.
func (a *access) loadDevices(dir string) {
	a.devices = filepath.Join(dir, "dispositivos.json")
	a.remembered = map[string]time.Time{}
	b, err := os.ReadFile(a.devices)
	if err != nil {
		return
	}
	var d map[string]time.Time
	if json.Unmarshal(b, &d) != nil {
		return
	}
	now := time.Now()
	for k, v := range d {
		if len(k) == 64 && v.After(now) && !v.After(now.Add(30*24*time.Hour)) {
			a.remembered[k] = v
		}
	}
}
func (a *access) pair(w http.ResponseWriter, code string, remember bool) bool {
	a.Lock()
	defer a.Unlock()
	if a.code == "" || time.Now().After(a.expires) || a.tries >= 6 {
		return false
	}
	a.tries++
	if code != a.code {
		return false
	}
	a.code = ""
	session := rand.Text()
	for k, t := range a.sessions {
		if t.Before(time.Now()) {
			delete(a.sessions, k)
		}
	}
	key := fmt.Sprintf("%x", sha256.Sum256([]byte(session)))
	expires := time.Now().Add(30 * 24 * time.Hour)
	if remember && a.devices != "" {
		for k, t := range a.remembered {
			if !time.Now().Before(t) {
				delete(a.remembered, k)
			}
		}
		a.remembered[key] = expires
		b, err := json.Marshal(a.remembered)
		if err != nil || atomic(a.devices, b) != nil {
			delete(a.remembered, key)
			return false
		}
	} else {
		a.sessions[key] = expires
	}
	http.SetCookie(w, &http.Cookie{Name: "marco", Value: session, Path: "/", MaxAge: 2592000, HttpOnly: true, SameSite: http.SameSiteStrictMode})
	return true
}
func (a *access) serveCodes(l net.Listener) {
	for {
		c, e := l.Accept()
		if e != nil {
			return
		}
		n, e := rand.Int(rand.Reader, big.NewInt(1000000))
		if e != nil {
			c.Close()
			continue
		}
		code := fmt.Sprintf("%06d", n)
		a.Lock()
		a.code = code
		a.tries = 0
		a.expires = time.Now().Add(5 * time.Minute)
		a.Unlock()
		c.SetWriteDeadline(time.Now().Add(time.Second))
		fmt.Fprintln(c, code)
		c.Close()
	}
}
func fail(w http.ResponseWriter, status int, msg string) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(map[string]string{"error": msg})
}
func (a *app) reply(w http.ResponseWriter) {
	a.Lock()
	s := a.data.State
	a.Unlock()
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(struct {
		state
		BajoVoltaje *bool `json:"bajoVoltaje,omitempty"`
	}{s, lecturaVoltaje(s.Simulation)})
}

// El controlador de la Raspberry publica la alarma de tensión mediante hwmon.
// Cuando no hay sensor disponible se omite el campo.
func lecturaVoltaje(simulacion bool) *bool {
	if simulacion {
		return nil
	}
	sensores, _ := filepath.Glob("/sys/class/hwmon/hwmon*/name")
	for _, f := range sensores {
		nombre, e := os.ReadFile(f)
		if e != nil || strings.TrimSpace(string(nombre)) != "rpi_volt" {
			continue
		}
		valor, e := os.ReadFile(filepath.Join(filepath.Dir(f), "in0_lcrit_alarm"))
		if e == nil {
			v := strings.TrimSpace(string(valor))
			if v == "1" || v == "0" {
				alerta := v == "1"
				return &alerta
			}
		}
	}
	return nil
}
func (a *app) upload(w http.ResponseWriter, r *http.Request) {
	select {
	case a.render <- struct{}{}:
		defer func() { <-a.render }()
	case <-r.Context().Done():
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, imagen.MaxBytes+65536)
	if e := r.ParseMultipartForm(imagen.MaxBytes + 65536); e != nil {
		fail(w, 413, "Se requiere una foto de hasta 16 MiB")
		return
	}
	f, h, e := r.FormFile("file")
	if e != nil {
		fail(w, 400, "Elige una foto")
		return
	}
	defer f.Close()
	if h.Size > imagen.MaxBytes || h.Size <= 0 {
		fail(w, 413, "Tamaño de foto no válido")
		return
	}
	b := make([]byte, h.Size)
	if _, e = io.ReadFull(f, b); e != nil {
		fail(w, 400, "Foto incompleta")
		return
	}
	get := func(k, def string) string {
		if v := r.PostFormValue(k); v != "" {
			return v
		}
		return def
	}
	x, ex := strconv.ParseFloat(get("x", "0.5"), 64)
	y, ey := strconv.ParseFloat(get("y", "0.5"), 64)
	rot, er := strconv.Atoi(get("rotate", "0"))
	if ex != nil || ey != nil || er != nil || !(x >= 0 && x <= 1 && y >= 0 && y <= 1) {
		fail(w, 400, "Encuadre inválido")
		return
	}
	opt := imagen.Options{Fit: get("fit", "cover"), Tone: get("tone", "color"), Rotate: rot, X: x, Y: y}
	meta, _ := json.Marshal(opt)
	hash := sha256.New()
	hash.Write(meta)
	hash.Write(b)
	id := hex.EncodeToString(hash.Sum(nil)[:16])
	a.Lock()
	exists := a.data.State.index(id) >= 0
	complete := exists && a.complete(id)
	count := len(a.data.State.Photos)
	a.Unlock()
	if !complete {
		if (!exists && count >= 2000) || a.space() < 128 {
			fail(w, 409, "Libera espacio en el álbum")
			return
		}
		big, mini, ink, e := imagen.RenderWithInk(b, opt)
		if e != nil {
			fail(w, 422, e.Error())
			return
		}
		name := []rune(strings.TrimSpace(get("name", "Foto")))
		if len(name) > 100 {
			name = name[:100]
		}
		a.Lock()
		e = a.add(photo{id, string(name), opt.Tone, opt.Fit, false}, big, mini, ink)
		a.Unlock()
		if e != nil {
			fail(w, 500, "No se pudo guardar la foto")
			return
		}
	}
	w.Header().Set("X-Photo-ID", id)
	a.reply(w)
}
func (a *app) change(c command, key string) (int, string) {
	a.Lock()
	defer a.Unlock()
	d := a.data
	d.State.Photos = slices.Clone(d.State.Photos)
	if key != "" {
		if len(key) > 128 {
			return 400, "Identificador largo"
		}
		raw, _ := json.Marshal(c)
		digest := fmt.Sprintf("%x", sha256.Sum256(raw))
		for _, v := range d.Recent {
			if key == v.Key {
				if digest != v.Body {
					return 409, "La orden ya se usó"
				}
				return 200, ""
			}
		}
		d.Recent = append(d.Recent, receipt{key, digest})
		if len(d.Recent) > 64 {
			d.Recent = d.Recent[len(d.Recent)-64:]
		}
	}
	if err := d.State.apply(c, time.Now()); err != nil {
		return 400, err.Error()
	}
	if c.Action == "refresh" || c.Action == "show" || d.State.Current != a.data.State.Current {
		a.queue(&d, c.Action == "refresh")
	}
	if err := a.save(d); err != nil {
		return 500, "No se pudo guardar"
	}
	if c.Action == "delete" {
		os.Remove(a.path(c.ID, false))
		os.Remove(a.path(c.ID, true))
		os.Remove(a.asset(c.ID, ".bin"))
		os.Remove(a.asset(c.ID, ".png"))
		a.cache.clear(c.ID)
	}
	return 200, ""
}
func (a *app) routes() http.Handler {
	root, _ := fs.Sub(web, "web")
	static := http.FileServerFS(root)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Content-Security-Policy", "default-src 'self'; img-src 'self' blob: data:; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'; object-src 'none'")
		w.Header().Set("Referrer-Policy", "no-referrer")
		host, _, _ := net.SplitHostPort(r.Host)
		ip := net.ParseIP(host)
		if host != "localhost" && host != "marco.local" && !ip.IsPrivate() && !ip.IsLoopback() {
			fail(w, 403, "Dirección no válida")
			return
		}
		if origin := r.Header.Get("Origin"); origin != "" && (r.TLS != nil || origin != "http://"+r.Host) {
			fail(w, 403, "Origen no válido")
			return
		}
		path := r.URL.Path
		switch path {
		case "/api/unir":
			a.red.enlazar(w, r)
			return
		case "/api/invitar":
			a.red.invitar(w, r)
			return
		case "/api/desvincular":
			a.red.revocar(w, r)
			return
		case "/api/vinculos":
			a.red.estado(w, r)
			return
		}
		privado := a.red.autorizado(r)
		if r.TLS != nil && !privado {
			fail(w, 401, "Vincula el celular")
			return
		}
		if path == rutaLugares || strings.HasPrefix(path, rutaLugares+"/") {
			a.lugares(w, r)
			return
		}
		if path == "/api/pareja" || strings.HasPrefix(path, "/api/pareja/") || path == "/api/red" {
			if !privado {
				fail(w, 401, "Vincula el celular")
				return
			}
			if path == "/api/red" {
				if r.Method != "GET" {
					fail(w, 405, "Método no permitido")
					return
				}
				dir := os.Getenv("CREDENTIALS_DIRECTORY")
				if dir == "" {
					fail(w, 503, "Red privada no configurada")
					return
				}
				clave, err := os.ReadFile(filepath.Join(dir, "marco-ap"))
				if err != nil || len(clave) < 8 || len(clave) > 63 {
					fail(w, 503, "No se pudo consultar la red")
					return
				}
				w.Header().Set("Content-Type", "application/json")
				json.NewEncoder(w).Encode(map[string]string{"ssid": "Marco-Local", "clave": string(clave)})
				return
			}
			a.pareja(w, r)
			return
		}
		if r.Method == "GET" || r.Method == "HEAD" {
			switch path {
			case "/", "/style.css", "/app.js", "/icon.svg", "/manifest.webmanifest", "/assets/demo.jpg", "/assets/jardin.jpg", "/assets/mar.jpg", "/apple-touch-icon.png", "/favicon.ico":
				w.Header().Set("Cache-Control", "no-cache")
				static.ServeHTTP(w, r)
				return
			}
		}
		if r.Method == "POST" && path == "/api/pair" {
			var p struct {
				Code     string
				Remember bool
			}
			if json.NewDecoder(http.MaxBytesReader(w, r.Body, 1024)).Decode(&p) != nil || !a.auth.pair(w, p.Code, p.Remember) {
				fail(w, 401, "Código incorrecto o vencido. Genera otro desde el Mac.")
				return
			}
			a.reply(w)
			return
		}
		if !privado && !a.auth.allowed(r) {
			fail(w, 401, "Vincula el celular")
			return
		}
		switch {
		case path == "/api/state" && r.Method == "GET":
			a.reply(w)
		case path == "/api/action" && r.Method == "POST":
			var c command
			raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 128<<10))
			if err != nil || json.Unmarshal(raw, &c) != nil {
				fail(w, 400, "Orden inválida")
				return
			}
			if status, msg := a.change(c, r.Header.Get("Idempotency-Key")); status != 200 {
				fail(w, status, msg)
				return
			}
			a.reply(w)
		case path == "/api/upload" && r.Method == "POST":
			a.upload(w, r)
		case (r.Method == "GET" || r.Method == "HEAD") && strings.HasPrefix(path, "/ink/"):
			id := strings.TrimSuffix(path[5:], ".png")
			a.Lock()
			ok := id != "" && a.data.State.index(id) >= 0
			a.Unlock()
			if !ok {
				fail(w, 404, "Foto no disponible")
				return
			}
			w.Header().Set("Cache-Control", "private, max-age=3600, immutable")
			http.ServeFile(w, r, a.asset(id, ".png"))
		case (r.Method == "GET" || r.Method == "HEAD") && (strings.HasPrefix(path, "/photo/") || strings.HasPrefix(path, "/thumb/")):
			id := strings.TrimSuffix(path[7:], ".jpg")
			a.Lock()
			ok := id != "" && a.data.State.index(id) >= 0
			a.Unlock()
			if !ok {
				fail(w, 404, "Foto no disponible")
				return
			}
			w.Header().Set("Cache-Control", "private, max-age=3600, immutable")
			http.ServeFile(w, r, a.path(id, strings.HasPrefix(path, "/thumb/")))
		default:
			fail(w, 404, "No se encontró la ruta")
		}
	})
}
func main() {
	dir := flag.String("data", "./datos", "carpeta privada")
	addr := flag.String("addr", "127.0.0.1:8080", "dirección LAN")
	demo := flag.Bool("demo", false, "prueba local sin vinculación")
	code := flag.Bool("code", false, "obtener código efímero desde la Pi")
	panel := flag.String("panel", "", "ruta local al controlador V1. Vacía para simulación")
	flag.Parse()
	sock := filepath.Join(*dir, "pair.sock")
	if *code {
		c, e := net.DialTimeout("unix", sock, 3*time.Second)
		if e != nil {
			log.Fatal("Marco no está disponible")
		}
		defer c.Close()
		c.SetReadDeadline(time.Now().Add(4 * time.Second))
		io.Copy(os.Stdout, c)
		return
	}
	host, _, err := net.SplitHostPort(*addr)
	if err != nil || (*demo && !net.ParseIP(host).IsLoopback()) {
		log.Fatal("Dirección inválida para este modo")
	}
	a := &app{dir: *dir, render: make(chan struct{}, 1)}
	a.auth.demo = *demo
	a.auth.sessions = map[string]time.Time{}
	if net.ParseIP(host).IsLoopback() {
		a.auth.code = os.Getenv("MARCO_PAIR_CODE")
		a.auth.expires = time.Now().Add(5 * time.Minute)
	}
	l, e := net.Listen("tcp4", *addr)
	if e != nil {
		log.Fatal(e)
	}
	if e = a.load(); e != nil {
		log.Fatal(e)
	}
	if !*demo {
		a.auth.loadDevices(*dir)
		if e = a.red.iniciar(*dir); e != nil {
			log.Fatal("Error al cargar los dispositivos")
		}
	}
	if *demo && *panel != "" {
		log.Fatal("No se permite panel en demo")
	}
	if e = a.configure(*panel != ""); e != nil {
		log.Fatal(e)
	}
	if *panel != "" {
		if a.data.Fault {
			d := a.data
			d.State.DisplayStatus = "Actualización interrumpida. Verifica el montaje."
			d.State.Playing = false
			d.State.NextAt = 0
			d.Pending = ""
			if err := a.save(d); err != nil {
				log.Fatal(err)
			}
		}
		go func() {
			driver := physicalDriver(*panel)
			for t := range time.Tick(time.Second) {
				if err := a.dispatch(t, driver); err != nil {
					log.Print(err)
				}
			}
		}()
	}
	if !*demo {
		os.Remove(sock)
		s, e := net.Listen("unix", sock)
		if e != nil {
			log.Fatal(e)
		}
		if e = os.Chmod(sock, 0600); e != nil {
			log.Fatal(e)
		}
		go a.auth.serveCodes(s)
	}
	go func() {
		for t := range time.Tick(time.Second) {
			if a.tick(t) != nil {
				log.Print("No se pudo avanzar el carrusel")
			}
		}
	}()
	server := &http.Server{Handler: a.routes(), ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 45 * time.Second, WriteTimeout: 60 * time.Second, IdleTimeout: 60 * time.Second, MaxHeaderBytes: 16384}
	if os.Getenv("MARCO_TLS") == "1" && !*demo {
		seguro := &http.Server{Addr: net.JoinHostPort(host, "8443"), Handler: a.routes(), ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 45 * time.Second, WriteTimeout: 60 * time.Second, IdleTimeout: 60 * time.Second, MaxHeaderBytes: 16384, TLSConfig: &tls.Config{MinVersion: tls.VersionTLS13}}
		go func() {
			log.Fatal(seguro.ListenAndServeTLS(filepath.Join(*dir, "wifi", "pi.crt"), filepath.Join(*dir, "wifi", "pi.key")))
		}()
	}
	log.Fatal(server.Serve(l))
}
