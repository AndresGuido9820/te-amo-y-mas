package main

import (
	"bytes"
	"crypto/rand"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"testing"
	"time"
)

func TestRecordarSoloPorPeticion(t *testing.T) {
	dir := t.TempDir()
	nuevo := func() *access {
		a := &access{sessions: map[string]time.Time{}, code: rand.Text(), expires: time.Now().Add(time.Minute)}
		a.loadDevices(dir)
		return a
	}
	conectar := func(a *access, recordar bool) *http.Request {
		w := httptest.NewRecorder()
		if !a.pair(w, a.code, recordar) {
			t.Fatal("falló la vinculación")
		}
		req := httptest.NewRequest("GET", "/api/state", nil)
		req.AddCookie(w.Result().Cookies()[0])
		if !a.allowed(req) {
			t.Fatal("sesión recién creada no funciona")
		}
		return req
	}
	a := nuevo()
	normal := conectar(a, false)
	if _, err := os.Stat(a.devices); !os.IsNotExist(err) {
		t.Fatal("persistencia sin permiso")
	}
	a.code = rand.Text()
	autorizado := conectar(a, true)
	b := nuevo()
	if b.allowed(normal) || !b.allowed(autorizado) {
		t.Fatal("recuperación incorrecta")
	}
	c, _ := autorizado.Cookie("marco")
	contenido, err := os.ReadFile(a.devices)
	must(t, err)
	if bytes.Contains(contenido, []byte(c.Value)) {
		t.Fatal("se guardó una sesión en claro")
	}
	for k := range b.remembered {
		r := httptest.NewRequest("GET", "/api/state", nil)
		r.AddCookie(&http.Cookie{Name: "marco", Value: k})
		if b.allowed(r) {
			t.Fatal("se aceptó una huella como sesión")
		}
		b.remembered[k] = time.Now().Add(-time.Second)
	}
	vencidos, err := json.Marshal(b.remembered)
	must(t, err)
	must(t, atomic(a.devices, vencidos))
	if b.allowed(autorizado) || nuevo().allowed(autorizado) {
		t.Fatal("se renovó una sesión vencida")
	}
}

func TestReinicioPausadoSinEnvios(t *testing.T) {
	a := fixture(t)
	must(t, a.configure(true))
	a.data.State.Playing = false
	a.data.State.NextAt = time.Now().Add(-time.Hour).Unix()
	a.data.State.LastDisplayed = "c"
	must(t, a.save(a.data))
	b := &app{dir: a.dir}
	must(t, b.load())
	must(t, b.configure(true))
	for i := 0; i < 5; i++ {
		futuro := time.Now().Add(time.Duration(i) * time.Hour)
		must(t, b.tick(futuro))
		must(t, b.dispatch(futuro, func([]byte) error { t.Fatal("envío al reiniciar"); return nil }))
	}
	if b.data.State.Current != "a" || b.data.State.LastDisplayed != "c" || b.data.Pending != "" || b.data.Fault {
		t.Fatal("estado alterado al reiniciar")
	}
}
