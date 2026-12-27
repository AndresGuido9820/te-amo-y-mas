package main

import (
	"bytes"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"image"
	"image/color"
	"image/png"
	"io"
	"net/http"
	"net/http/httptest"
	"testing"
)

// Dos clientes sintéticos, sin cookies, archivos personales ni hardware.
// Las credenciales aleatorias existen solo en memoria. Solo se almacena su huella.
func TestParejaExtremoTLS(t *testing.T) {
	dir := t.TempDir()
	token := func() string {
		var raw [32]byte
		if _, e := rand.Read(raw[:]); e != nil {
			t.Fatal("generador aleatorio")
		}
		return hex.EncodeToString(raw[:])
	}
	digest := func(b []byte) string { v := sha256.Sum256(b); return hex.EncodeToString(v[:]) }
	owner, guest, stranger := token(), token(), token()
	var a *app
	var server *httptest.Server
	restart := func() {
		t.Helper()
		if server != nil {
			server.Close()
		}
		a = &app{dir: dir}
		if e := a.red.iniciar(dir); e != nil {
			t.Fatal("lectura de miembros")
		}
		if server == nil {
			if e := a.red.guardar([]string{digest([]byte(owner))}); e != nil {
				t.Fatal("no se pudo asignar el titular")
			}
		}
		server = httptest.NewTLSServer(a.routes())
	}
	restart()
	defer func() { server.Close() }()

	call := func(who, method, path, prev string, body []byte, want int) []byte {
		t.Helper()
		req, e := http.NewRequest(method, server.URL+"/api/"+path, bytes.NewReader(body))
		if e != nil {
			t.Fatal("solicitud local inválida")
		}
		if who != "" {
			req.Header.Set("Authorization", "Bearer "+who)
		}
		if method == "PUT" {
			req.Header.Set("Content-Type", "application/octet-stream")
			req.Header.Set("X-Previous-Version", prev)
		} else if method == "POST" {
			req.Header.Set("Content-Type", "application/json")
		}
		res, e := server.Client().Do(req)
		if e != nil {
			t.Fatal("la petición TLS local falló")
		}
		defer res.Body.Close()
		data, e := io.ReadAll(res.Body)
		if e != nil || res.TLS == nil || res.StatusCode != want {
			t.Fatalf("%s %s: estado %d, se esperaba %d", method, path, res.StatusCode, want)
		}
		return data
	}
	checkMembers := func(who string, number int, primary bool) {
		t.Helper()
		var v struct {
			Total     int
			Principal bool
		}
		if json.Unmarshal(call(who, "GET", "vinculos", "", nil, 200), &v) != nil || v.Total != number || v.Principal != primary {
			t.Fatal("miembros o rol incorrectos")
		}
	}
	checkMembers(owner, 1, true)
	call("", "GET", "pareja", "", nil, 401)
	call(guest, "GET", "pareja", "", nil, 401)
	var invitation struct{ Code string }
	if json.Unmarshal(call(owner, "POST", "invitar", "", nil, 200), &invitation) != nil || len(invitation.Code) != 6 {
		t.Fatal("invitación inválida")
	}
	payload, _ := json.Marshal(map[string]string{"code": invitation.Code})
	call(guest, "POST", "unir", "", payload, 200)
	call(stranger, "POST", "unir", "", payload, 403)
	checkMembers(owner, 2, true)
	checkMembers(guest, 2, false)
	call(guest, "POST", "desvincular", "", nil, 403)

	pic := image.NewRGBA(image.Rect(0, 0, 3, 2))
	pic.SetRGBA(1, 1, color.RGBA{32, 130, 95, 255})
	var pngBytes bytes.Buffer
	if png.Encode(&pngBytes, pic) != nil {
		t.Fatal("PNG sintético")
	}
	foto := pngBytes.Bytes()
	uno, dos := []byte("prueba A"), []byte("prueba B")
	save := func(who, key, prev string, b []byte) {
		t.Helper()
		var r struct{ Version string }
		if json.Unmarshal(call(who, "PUT", "pareja/"+key, prev, b, 200), &r) != nil || r.Version != digest(b) {
			t.Fatal("versión de escritura incorrecta")
		}
	}
	read := func(who, key string, b []byte) {
		t.Helper()
		if !bytes.Equal(call(who, "GET", "pareja/"+key, "", nil, 200), b) {
			t.Fatal("lectura cruzada incorrecta")
		}
	}
	save(owner, "frase", "", uno)
	read(guest, "frase", uno)
	save(guest, "portada", "", foto)
	read(owner, "portada", foto)
	save(guest, "frase", digest(uno), dos)
	call(owner, "PUT", "pareja/frase", digest(uno), uno, 409)
	call(owner, "PUT", "pareja/portada", "", nil, 409)
	read(owner, "frase", dos)
	restart()
	checkMembers(owner, 2, true)
	checkMembers(guest, 2, false)
	for _, who := range []string{owner, guest} {
		var versions map[string]string
		if json.Unmarshal(call(who, "GET", "pareja", "", nil, 200), &versions) != nil || len(versions) != 2 || versions["frase"] != digest(dos) || versions["portada"] != digest(foto) {
			t.Fatal("índice tras reinicio")
		}
		read(who, "portada", foto)
		read(who, "frase", dos)
	}
	// El enrutador debe exigir TLS incluso si una solicitud HTTP llevara un
	// identificador de miembro válido. No enviamos la cabecera por una red real.
	for _, path := range []string{"pareja", "pareja/portada", "invitar", "vinculos"} {
		method := "GET"
		if path == "invitar" {
			method = "POST"
		}
		r := httptest.NewRequest(method, "http://127.0.0.1:8080/api/"+path, nil)
		r.Header.Set("Authorization", "Bearer "+owner)
		w := httptest.NewRecorder()
		a.routes().ServeHTTP(w, r)
		if w.Code != 401 && w.Code != 403 {
			t.Fatalf("no se rechazó HTTP en %s", path)
		}
	}
	call(owner, "POST", "desvincular", "", nil, 200)
	call(guest, "GET", "pareja/portada", "", nil, 401)
	call(guest, "PUT", "pareja/frase", digest(dos), uno, 401)
	restart()
	checkMembers(owner, 1, true)
	call(guest, "GET", "pareja", "", nil, 401)
	call(guest, "POST", "unir", "", payload, 403)
	read(owner, "frase", dos)
	read(owner, "portada", foto)
}
