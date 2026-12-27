package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"strconv"
	"strings"
	"testing"
)

// Handler-level tests exercise only synthetic data in private temporary dirs.
// TLS and session authorization belong to the enclosing router.
func parejaRequest(a *app, method, path, prev string, data []byte) *httptest.ResponseRecorder {
	r := httptest.NewRequest(method, "https://127.0.0.1:8443/api/pareja"+path, bytes.NewReader(data))
	if method == http.MethodPut {
		r.Header.Set("Content-Type", "application/octet-stream")
		r.Header.Set("X-Previous-Version", prev)
	}
	w := httptest.NewRecorder()
	a.pareja(w, r)
	return w
}
func parejaDigest(data []byte) string {
	id := sha256.Sum256(data)
	return hex.EncodeToString(id[:])
}
func parejaJSON(t *testing.T, w *httptest.ResponseRecorder) map[string]string {
	t.Helper()
	var result map[string]string
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &result) != nil || result == nil {
		t.Fatalf("respuesta JSON inválida (%d)", w.Code)
	}
	return result
}
func TestParejaPersistencia(t *testing.T) {
	a := &app{dir: t.TempDir()}
	if len(parejaJSON(t, parejaRequest(a, "GET", "", "", nil))) != 0 {
		t.Fatal("índice inicial")
	}
	if parejaRequest(a, "GET", "/portada", "", nil).Code != 404 {
		t.Fatal("ausente")
	}
	keys := strings.Fields("frase color sello portada memoria1 memoria2 postal-cabana postal-cabana2 postal-cabana3 postal-isla postal-navidad postal-cumple postal-mes postal-monte postal-fin")
	expected := map[string]string{}
	for i, k := range keys {
		data := []byte{0, byte(i), 255, 33, 9}
		v := parejaDigest(data)
		expected[k] = v
		result := parejaJSON(t, parejaRequest(a, "PUT", "/"+k, "", data))
		if len(result) != 1 || result["version"] != v {
			t.Fatal("versión incorrecta")
		}
		b := &app{dir: a.dir}
		response := parejaRequest(b, "GET", "/"+k, "", nil)
		if response.Code != 200 || response.Header().Get("X-Version") != v || response.Header().Get("Content-Type") != "application/octet-stream" || !bytes.Equal(response.Body.Bytes(), data) {
			t.Fatal("lectura tras reiniciar")
		}
		if !strings.Contains(response.Header().Get("Cache-Control"), "no-store") {
			t.Fatal("caché de perfil habilitada")
		}
	}
	if !reflect.DeepEqual(parejaJSON(t, parejaRequest(a, "GET", "", "", nil)), expected) {
		t.Fatal("índice de versiones")
	}
	files, e := os.ReadDir(a.dir)
	if e != nil || len(files) != 1 || files[0].Name() != "pareja" {
		t.Fatal("se modificó el resto de la carpeta")
	}
	if !reflect.DeepEqual(a.data, album{}) || a.busy || len(a.cache.hot) != 0 {
		t.Fatal("se alteró el panel")
	}
	e = filepath.WalkDir(filepath.Join(a.dir, "pareja"), func(path string, d os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		info, e := d.Info()
		if e != nil {
			return e
		}
		if info.Mode().Perm()&0077 != 0 {
			t.Error("permisos de perfil demasiado amplios")
		}
		return nil
	})
	if e != nil {
		t.Fatal("inspección del directorio sintético")
	}
}
func TestParejaBorradoYConflictos(t *testing.T) {
	a := &app{dir: t.TempDir()}
	b := &app{dir: a.dir}
	k := "/frase"
	initial := []byte("abc")
	v := parejaDigest(initial)
	if parejaRequest(a, "PUT", k, "inexistente", initial).Code != 409 {
		t.Fatal("escritura sin predecesor")
	}
	if parejaJSON(t, parejaRequest(a, "PUT", k, "", initial))["version"] != v {
		t.Fatal("primera versión")
	}
	if parejaRequest(b, "PUT", k, "", []byte("otra")).Code != 409 {
		t.Fatal("versión vacía obsoleta")
	}
	deleted := parejaJSON(t, parejaRequest(b, "PUT", k, v, nil))["version"]
	if deleted != parejaDigest(nil) {
		t.Fatal("huella de borrado")
	}
	c := &app{dir: b.dir}
	gone := parejaRequest(c, "GET", k, "", nil)
	if gone.Code != 200 || gone.Body.Len() != 0 || gone.Header().Get("X-Version") != deleted || gone.Header().Get("Content-Length") != "0" {
		t.Fatal("borrado no persistente")
	}
	if parejaJSON(t, parejaRequest(c, "GET", "", "", nil))["frase"] != deleted {
		t.Fatal("el borrado desapareció del índice")
	}
	if parejaRequest(a, "PUT", k, v, initial).Code != 409 || parejaRequest(a, "PUT", k, "", initial).Code != 409 {
		t.Fatal("restauración con estado obsoleto")
	}
	if parejaJSON(t, parejaRequest(a, "PUT", k, deleted, initial))["version"] != v {
		t.Fatal("restauración válida rechazada")
	}
}
func TestParejaConcurrencia(t *testing.T) {
	a := &app{dir: t.TempDir()}
	const n = 16
	start := make(chan struct{})
	out := make(chan *httptest.ResponseRecorder, n)
	for i := 0; i < n; i++ {
		go func(i int) {
			<-start
			out <- parejaRequest(a, "PUT", "/memoria1", "", bytes.Repeat([]byte{byte(i)}, 8192))
		}(i)
	}
	close(start)
	count := 0
	var version string
	for i := 0; i < n; i++ {
		w := <-out
		if w.Code == 200 {
			count++
			version = parejaJSON(t, w)["version"]
		} else if w.Code != 409 {
			t.Errorf("respuesta inesperada %d", w.Code)
		}
	}
	winner := parejaRequest(a, "GET", "/memoria1", "", nil)
	if count != 1 || winner.Code != 200 || winner.Body.Len() != 8192 || parejaDigest(winner.Body.Bytes()) != version {
		t.Fatal("actualización no atómica")
	}
}
func TestParejaLimites(t *testing.T) {
	a := &app{dir: t.TempDir()}
	for _, path := range []string{"/", "/otra", "/frase/", "/postal-cabana4", "/postal-Cabana", "/postal-", "/..", "/frase/extra", "/memoria3", "/portada.jpg"} {
		if parejaRequest(a, "PUT", path, "", []byte("x")).Code != 404 {
			t.Fatal("clave no permitida")
		}
	}
	if parejaRequest(a, "PUT", "", "", nil).Code != 405 || parejaRequest(a, "DELETE", "/frase", "", nil).Code != 405 {
		t.Fatal("método no permitido")
	}
	for i, expected := range []int{415, 413, 413, 400, 400} {
		r := httptest.NewRequest("PUT", "/api/pareja/frase", bytes.NewReader(make([]byte, parejaTexto+1)))
		r.Header.Set("Content-Type", "application/octet-stream")
		switch i {
		case 0:
			r.Header.Set("Content-Type", "text/plain")
		case 1:
			r.ContentLength = -1
		case 2:
			r.URL.Path = "/api/pareja/portada"
			r.ContentLength = parejaFoto + 1
		case 3:
			r.ContentLength = 0
			r.Body = http.NoBody
			r.Header.Add("X-Previous-Version", "a")
			r.Header.Add("X-Previous-Version", "b")
		case 4:
			r.ContentLength = 200
			r.Body = http.NoBody
		}
		w := httptest.NewRecorder()
		a.pareja(w, r)
		if w.Code != expected {
			t.Fatalf("caso %d devolvió %d", i, w.Code)
		}
	}
	if len(parejaJSON(t, parejaRequest(a, "GET", "", "", nil))) != 0 {
		t.Fatal("se guardó un cambio inválido")
	}
}
func TestParejaLecturaInvalida(t *testing.T) {
	a := &app{dir: t.TempDir()}
	if parejaRequest(a, "PUT", "/frase", "", []byte("x")).Code != 200 {
		t.Fatal("preparación")
	}
	if os.Truncate(filepath.Join(a.dir, "pareja", "frase"), 2) != nil {
		t.Fatal("truncado sintético")
	}
	for _, p := range []string{"", "/frase"} {
		if parejaRequest(a, "GET", p, "", nil).Code != 500 {
			t.Fatal("cabecera corrupta tratada como válida")
		}
	}
	if parejaRequest(a, "PUT", "/frase", "", nil).Code != 500 {
		t.Fatal("se sobrescribió un registro ilegible")
	}
}
func BenchmarkParejaIndice(b *testing.B) {
	for _, size := range []int{16, 1 << 20} {
		b.Run(strconv.Itoa(size), func(b *testing.B) {
			a := &app{dir: b.TempDir()}
			for k, limit := range parejaClaves {
				if parejaRequest(a, "PUT", "/"+k, "", make([]byte, min(size, limit))).Code != 200 {
					b.Fatal("preparación")
				}
			}
			b.ReportAllocs()
			b.ResetTimer()
			for i := 0; i < b.N; i++ {
				if parejaRequest(a, "GET", "", "", nil).Code != 200 {
					b.Fatal("lectura")
				}
			}
		})
	}
}
