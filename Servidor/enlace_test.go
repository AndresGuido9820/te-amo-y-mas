package main

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"
)

func muestraPareja() string {
	b := make([]byte, 32)
	rand.Read(b)
	return hex.EncodeToString(b)
}
func resumenPareja(s string) string {
	sum := sha256.Sum256([]byte(s))
	return hex.EncodeToString(sum[:])
}
func ensayoPareja(t *testing.T) (*redPrivada, string, string) {
	t.Helper()
	principal := muestraPareja()
	dir := t.TempDir()
	b, _ := json.Marshal([]string{resumenPareja(principal)})
	if err := os.WriteFile(filepath.Join(dir, "pareja-usuarios.json"), b, 0600); err != nil {
		t.Fatal(err)
	}
	red := &redPrivada{}
	if err := red.iniciar(dir); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { red.mu.Lock(); defer red.mu.Unlock(); red.cancelar() })
	return red, principal, dir
}
func solicitudPareja(token, body string) *http.Request {
	r := httptest.NewRequest("POST", "https://localhost/api/unir", strings.NewReader(body))
	if token != "" {
		r.Header.Set("Authorization", "Bearer "+token)
	}
	return r
}

type salidaPareja struct {
	Code          string
	Total         int
	Principal, Ok bool
	Error         string
}

func probarPareja(t *testing.T, handler http.HandlerFunc, r *http.Request, want int) salidaPareja {
	t.Helper()
	w := httptest.NewRecorder()
	handler(w, r)
	var got salidaPareja
	if w.Code != want || w.Header().Get("Cache-Control") != "no-store" || w.Header().Get("Content-Type") != "application/json" || json.Unmarshal(w.Body.Bytes(), &got) != nil || (got.Error != "") != (want >= 400) {
		t.Fatalf("Respuesta inválida. HTTP %d, esperado %d", w.Code, want)
	}
	return got
}
func pedirPareja(t *testing.T, red *redPrivada, token string) string {
	t.Helper()
	s := probarPareja(t, red.invitar, solicitudPareja(token, ""), 200).Code
	if len(s) != 6 || strings.Trim(s, "9876543210") != "" {
		t.Fatal("formato de invitación")
	}
	return s
}
func vincularPareja(token, code string) *http.Request {
	b, _ := json.Marshal(map[string]string{"code": code})
	return solicitudPareja(token, string(b))
}
func TestEnlaceCiclo(t *testing.T) {
	red, principal, dir := ensayoPareja(t)
	segundo, otro := muestraPareja(), muestraPareja()
	estado := func(key string, n int, esPrincipal bool) {
		r := solicitudPareja(key, "")
		r.Method = "GET"
		s := probarPareja(t, red.estado, r, 200)
		if s.Total != n || s.Principal != esPrincipal {
			t.Fatal("titular o recuento incorrectos")
		}
	}
	estado(principal, 1, true)
	codigo := pedirPareja(t, red, principal)
	if !probarPareja(t, red.enlazar, vincularPareja(segundo, codigo), 200).Ok {
		t.Fatal("no se confirmó el alta")
	}
	estado(principal, 2, true)
	estado(segundo, 2, false)
	probarPareja(t, red.enlazar, vincularPareja(otro, codigo), 403)
	probarPareja(t, red.invitar, solicitudPareja(principal, ""), 409)
	probarPareja(t, red.revocar, solicitudPareja(segundo, ""), 403)
	b, e := os.ReadFile(filepath.Join(dir, "pareja-usuarios.json"))
	var digests []string
	if e != nil || json.Unmarshal(b, &digests) != nil || !slices.Equal(digests, []string{resumenPareja(principal), resumenPareja(segundo)}) {
		t.Fatal("el archivo debe contener únicamente dos huellas ordenadas")
	}
	if e := red.iniciar(dir); e != nil {
		t.Fatal(e)
	}
	estado(segundo, 2, false)
	if !probarPareja(t, red.revocar, solicitudPareja(principal, ""), 200).Ok {
		t.Fatal("no se confirmó la baja")
	}
	if e := red.iniciar(dir); e != nil {
		t.Fatal(e)
	}
	estado(principal, 1, true)
	if red.autorizado(solicitudPareja(segundo, "")) {
		t.Fatal("la baja no persistió")
	}
	probarPareja(t, red.enlazar, vincularPareja(otro, codigo), 403)
	codigo = pedirPareja(t, red, principal)
	probarPareja(t, red.revocar, solicitudPareja(principal, ""), 200)
	probarPareja(t, red.enlazar, vincularPareja(otro, codigo), 403)
}

func TestEnlacePermisos(t *testing.T) {
	red, principal, _ := ensayoPareja(t)
	if !red.autorizado(solicitudPareja(principal, "")) {
		t.Fatal("titular válido rechazado")
	}
	for _, endpoint := range []struct {
		h http.HandlerFunc
		m string
	}{{red.invitar, "POST"}, {red.enlazar, "POST"}, {red.estado, "GET"}, {red.revocar, "POST"}} {
		r := solicitudPareja(principal, "")
		r.Method = endpoint.m
		r.TLS = nil
		if red.autorizado(r) {
			t.Fatal("se aceptó HTTP")
		}
		probarPareja(t, endpoint.h, r, 403)
		for _, bad := range []string{"", strings.Repeat("A", 64), strings.Repeat("g", 64), principal[:63], principal + " ", principal + "a"} {
			r = solicitudPareja(bad, "")
			r.Method = endpoint.m
			if red.autorizado(r) {
				t.Fatal("credencial mal formada")
			}
			probarPareja(t, endpoint.h, r, 401)
		}
		r = solicitudPareja(principal, "")
		r.Method = endpoint.m
		r.Header.Add("Authorization", "Bearer "+principal)
		probarPareja(t, endpoint.h, r, 401)
		r = solicitudPareja(principal, "")
		r.Method = "PUT"
		probarPareja(t, endpoint.h, r, 405)
	}
}
func TestEnlaceLimites(t *testing.T) {
	red, principal, dir := ensayoPareja(t)
	segundo := muestraPareja()
	codigo := pedirPareja(t, red, principal)
	red.mu.Lock()
	if diferencia := time.Until(red.pendiente.vence); diferencia < 4*time.Minute || diferencia > 5*time.Minute {
		t.Error("vigencia distinta a cinco minutos")
	}
	red.pendiente.vence = time.Now()
	red.mu.Unlock()
	probarPareja(t, red.enlazar, vincularPareja(segundo, codigo), 403)
	codigo = pedirPareja(t, red, principal)
	if err := red.iniciar(dir); err != nil {
		t.Fatal(err)
	}
	probarPareja(t, red.enlazar, vincularPareja(segundo, codigo), 403)
	codigo = pedirPareja(t, red, principal)
	for _, body := range []string{"{}", "[]", strings.Repeat("x", 1025), "{", "{\"code\":\"" + codigo + "\"} {}"} {
		probarPareja(t, red.enlazar, solicitudPareja(segundo, body), 403)
	}
	distinto := string('0'+(codigo[0]-'0'+1)%10) + codigo[1:]
	probarPareja(t, red.enlazar, vincularPareja(segundo, distinto), 429)
	probarPareja(t, red.enlazar, vincularPareja(segundo, codigo), 403)
	codigo = pedirPareja(t, red, principal)
	probarPareja(t, red.enlazar, vincularPareja(segundo, codigo), 200)
}
func TestEnlaceArchivo(t *testing.T) {
	red, principal, dir := ensayoPareja(t)
	vacio := t.TempDir()
	if err := red.iniciar(vacio); err != nil || red.autorizado(solicitudPareja(principal, "")) {
		t.Fatal("alta inicial no solicitada")
	}
	probarPareja(t, red.invitar, solicitudPareja(principal, ""), 401)
	for _, mal := range []any{nil, 123, []string{"incorrecto"}, []string{resumenPareja(principal), resumenPareja(principal)}, []string{muestraPareja(), muestraPareja(), muestraPareja()}} {
		if err := red.iniciar(dir); err != nil {
			t.Fatal(err)
		}
		b, _ := json.Marshal(mal)
		if e := os.WriteFile(filepath.Join(vacio, "pareja-usuarios.json"), b, 0600); e != nil {
			t.Fatal(e)
		}
		if red.iniciar(vacio) == nil || red.autorizado(solicitudPareja(principal, "")) {
			t.Fatal("registro inválido conservó permisos")
		}
	}
}
func TestEnlaceAtomicidad(t *testing.T) {
	red, principal, dir := ensayoPareja(t)
	segundo := muestraPareja()
	codigo := pedirPareja(t, red, principal)
	red.archivo = filepath.Join(dir, "ausente", "pareja-usuarios.json")
	probarPareja(t, red.enlazar, vincularPareja(segundo, codigo), 500)
	if red.autorizado(solicitudPareja(segundo, "")) {
		t.Fatal("alta sin persistencia")
	}
	if err := red.iniciar(dir); err != nil {
		t.Fatal(err)
	}
	if red.autorizado(solicitudPareja(segundo, "")) {
		t.Fatal("alta parcial tras reinicio")
	}
}
func TestEnlaceConcurrente(t *testing.T) {
	red, principal, _ := ensayoPareja(t)
	codigo := pedirPareja(t, red, principal)
	var espera sync.WaitGroup
	codigos := make(chan int, 8)
	for range 8 {
		espera.Add(1)
		go func() {
			defer espera.Done()
			w := httptest.NewRecorder()
			red.enlazar(w, vincularPareja(muestraPareja(), codigo))
			codigos <- w.Code
		}()
	}
	espera.Wait()
	close(codigos)
	n := 0
	for status := range codigos {
		if status == 200 {
			n++
		}
	}
	if n != 1 || len(red.usuarios) != 2 {
		t.Fatal("el uso único no se respetó")
	}
}
