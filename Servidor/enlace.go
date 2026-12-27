package main

import (
	"bytes"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// El primer resumen corresponde al titular. Las invitaciones no se escriben a disco.
type redPrivada struct {
	mu        sync.Mutex
	archivo   string
	usuarios  []string
	pendiente *invitacionPareja
}

type invitacionPareja struct {
	clave     [32]byte
	marca     [32]byte
	vence     time.Time
	restantes int
	alarma    *time.Timer
}

func hexPareja(s string) bool {
	if len(s) != 64 {
		return false
	}
	for _, b := range []byte(s) {
		if !(b >= '0' && b <= '9' || b >= 'a' && b <= 'f') {
			return false
		}
	}
	return true
}

func (red *redPrivada) iniciar(dir string) error {
	red.mu.Lock()
	defer red.mu.Unlock()
	red.cancelar()
	red.archivo, red.usuarios = "", nil
	ruta := filepath.Join(dir, "pareja-usuarios.json")
	info, err := os.Lstat(ruta)
	if errors.Is(err, os.ErrNotExist) {
		red.archivo = ruta
		return nil
	}
	if err != nil {
		return err
	}
	invalido := errors.New("registro de dispositivos no válido")
	if !info.Mode().IsRegular() || info.Size() > 4096 {
		return invalido
	}
	b, err := os.ReadFile(ruta)
	if err != nil {
		return err
	}
	var lista []string
	if json.Unmarshal(b, &lista) != nil || lista == nil || len(lista) > 2 {
		return invalido
	}
	for i, huella := range lista {
		if !hexPareja(huella) || (i > 0 && huella == lista[0]) {
			return invalido
		}
	}
	red.archivo, red.usuarios = ruta, lista
	return nil
}

func credencialPareja(r *http.Request) string {
	if r.TLS == nil {
		return ""
	}
	headers := r.Header.Values("Authorization")
	if len(headers) != 1 {
		return ""
	}
	tipo, token, ok := strings.Cut(headers[0], " ")
	if !ok || !strings.EqualFold(tipo, "Bearer") || !hexPareja(token) {
		return ""
	}
	suma := sha256.Sum256([]byte(token))
	return hex.EncodeToString(suma[:])
}

func (red *redPrivada) indice(huella string) int {
	for i, v := range red.usuarios {
		if subtle.ConstantTimeCompare([]byte(v), []byte(huella)) == 1 {
			return i
		}
	}
	return -1
}

func (red *redPrivada) autorizado(r *http.Request) bool {
	huella := credencialPareja(r)
	if huella == "" {
		return false
	}
	red.mu.Lock()
	defer red.mu.Unlock()
	return red.indice(huella) >= 0
}

// Llamar bajo el cerrojo. No se conserva el código de seis dígitos en el registro.
func (red *redPrivada) cancelar() {
	if p := red.pendiente; p != nil {
		p.alarma.Stop()
		*p = invitacionPareja{}
		red.pendiente = nil
	}
}

func (p *invitacionPareja) firma(codigo string) []byte {
	mac := hmac.New(sha256.New, p.clave[:])
	mac.Write([]byte(codigo))
	return mac.Sum(nil)
}

func (red *redPrivada) nueva() (string, error) {
	n, err := rand.Int(rand.Reader, big.NewInt(1000000))
	if err != nil {
		return "", err
	}
	codigo := fmt.Sprintf("%06d", n)
	const vigencia = 5 * time.Minute
	p := &invitacionPareja{vence: time.Now().Add(vigencia), restantes: 6}
	if _, err = rand.Read(p.clave[:]); err != nil {
		return "", err
	}
	copy(p.marca[:], p.firma(codigo))
	red.cancelar()
	red.pendiente = p
	p.alarma = time.AfterFunc(vigencia, func() {
		red.mu.Lock()
		defer red.mu.Unlock()
		if red.pendiente == p {
			red.cancelar()
		}
	})
	return codigo, nil
}

func codigoPareja(r *http.Request) string {
	if r.Body == nil {
		return ""
	}
	b, err := io.ReadAll(io.LimitReader(r.Body, 1025))
	if err != nil || len(b) > 1024 {
		return ""
	}
	defer clear(b)
	d := json.NewDecoder(bytes.NewReader(b))
	inicio, err := d.Token()
	if err != nil || inicio != json.Delim('{') {
		return ""
	}
	clave, err := d.Token()
	if err != nil || clave != "code" {
		return ""
	}
	var codigo string
	if d.Decode(&codigo) != nil || len(codigo) != 6 || d.More() {
		return ""
	}
	cierre, err := d.Token()
	if err != nil || cierre != json.Delim('}') {
		return ""
	}
	if _, err = d.Token(); err != io.EOF {
		return ""
	}
	for _, v := range codigo {
		if v < '0' || v > '9' {
			return ""
		}
	}
	return codigo
}

func (red *redPrivada) guardar(lista []string) error {
	datos, err := json.Marshal(lista)
	if err != nil {
		return err
	}
	if err = atomic(red.archivo, datos); err != nil {
		return err
	}
	red.usuarios = lista
	return nil
}

func (red *redPrivada) invitar(w http.ResponseWriter, r *http.Request) { red.atender(w, r, "invitar") }
func (red *redPrivada) enlazar(w http.ResponseWriter, r *http.Request) { red.atender(w, r, "unir") }
func (red *redPrivada) revocar(w http.ResponseWriter, r *http.Request) {
	red.atender(w, r, "desvincular")
}
func (red *redPrivada) estado(w http.ResponseWriter, r *http.Request) { red.atender(w, r, "vinculos") }

func (red *redPrivada) atender(w http.ResponseWriter, r *http.Request, accion string) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Content-Type", "application/json")
	metodo := http.MethodPost
	if accion == "vinculos" {
		metodo = http.MethodGet
	}
	if r.Method != metodo {
		w.Header().Set("Allow", metodo)
		fail(w, 405, "Método no permitido.")
		return
	}
	if r.TLS == nil {
		fail(w, 403, "Se requiere una conexión HTTPS.")
		return
	}
	huella := credencialPareja(r)
	if huella == "" {
		fail(w, 401, "Falta una credencial válida del dispositivo.")
		return
	}
	codigo := ""
	if accion == "unir" {
		codigo = codigoPareja(r)
	}
	// La lectura del cuerpo y la escritura HTTP no bloquean a otros clientes.
	red.mu.Lock()
	respuesta, estado, motivo := red.aplicar(accion, huella, codigo)
	red.mu.Unlock()
	if estado != 200 {
		fail(w, estado, motivo)
		return
	}
	json.NewEncoder(w).Encode(respuesta)
}

func (red *redPrivada) aplicar(accion, huella, codigo string) (any, int, string) {
	i := red.indice(huella)
	if accion != "unir" && i < 0 {
		return nil, 401, "Este dispositivo no está vinculado."
	}
	switch accion {
	case "vinculos":
		return map[string]any{"total": len(red.usuarios), "principal": i == 0}, 200, ""
	case "invitar":
		if len(red.usuarios) != 1 {
			return nil, 409, "Ya hay dos dispositivos vinculados."
		}
		nuevo, err := red.nueva()
		if err != nil {
			return nil, 500, "No se pudo crear la invitación."
		}
		return map[string]string{"code": nuevo}, 200, ""
	case "unir":
		if i >= 0 {
			return nil, 409, "Este dispositivo ya está vinculado."
		}
		p := red.pendiente
		if len(red.usuarios) != 1 || p == nil || p.restantes <= 0 || !time.Now().Before(p.vence) {
			red.cancelar()
			return nil, 403, "La invitación no está activa. Solicita una nueva."
		}
		if codigo == "" || !hmac.Equal(p.firma(codigo), p.marca[:]) {
			p.restantes--
			if p.restantes <= 0 {
				red.cancelar()
				return nil, 429, "Se agotaron los intentos. Solicita una nueva invitación."
			}
			return nil, 403, "El código de invitación no es válido."
		}
		red.cancelar()
		if err := red.guardar([]string{red.usuarios[0], huella}); err != nil {
			return nil, 500, "No se pudo guardar el vínculo. Solicita otra invitación."
		}
	case "desvincular":
		if i != 0 {
			return nil, 403, "Solo el dispositivo principal puede desvincular al segundo."
		}
		red.cancelar()
		if len(red.usuarios) == 2 {
			if err := red.guardar([]string{red.usuarios[0]}); err != nil {
				return nil, 500, "No se pudo guardar la desvinculación."
			}
		}
	default:
		return nil, 400, "Operación desconocida."
	}
	return map[string]bool{"ok": true}, 200, ""
}
