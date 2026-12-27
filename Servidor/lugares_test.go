package main

import (
	"bytes"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"image"
	"image/color"
	"image/jpeg"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

const lugarA = "abcdefabcdefabcdefabcdefabcdefab"
const lugarB = "fedcba9876543210fedcba9876543210"

type pruebaLugar struct {
	a     *app
	root  string
	token string
}

func nuevoLugar(t *testing.T) pruebaLugar {
	t.Helper()
	var id [32]byte
	if _, err := rand.Read(id[:]); err != nil {
		t.Fatal("no se pudo generar la identidad temporal")
	}
	token := hex.EncodeToString(id[:])
	digest := sha256.Sum256([]byte(token))
	a := &app{dir: t.TempDir()}
	a.red.usuarios = []string{hex.EncodeToString(digest[:])}
	return pruebaLugar{a, filepath.Join(a.dir, "lugares"), token}
}

func (p pruebaLugar) escribir(t *testing.T, name string, data []byte) {
	t.Helper()
	file := filepath.Join(p.root, name)
	if os.MkdirAll(filepath.Dir(file), 0700) != nil || os.WriteFile(file, data, 0600) != nil {
		t.Fatal("falló la preparación temporal")
	}
}
func (p pruebaLugar) pedir(method, path, etag string) *httptest.ResponseRecorder {
	r := httptest.NewRequest(method, "https://127.0.0.1:8443"+rutaLugares+path, nil)
	r.Header.Set("Authorization", "Bearer "+p.token)
	if etag != "" {
		r.Header.Set("If-None-Match", etag)
	}
	w := httptest.NewRecorder()
	p.a.lugares(w, r)
	return w
}
func muestraIndiceLugar(id string) []byte {
	return []byte(`{"sitios":[{"id":"prueba","nombre":"Prueba","lat":0,"lon":0,"fotos":[{"id":"` + id + `","fecha":"2001-01-01"}]},{"id":"otro","nombre":"Otro","fotos":[]}]}`)
}
func muestraFotoLugar(t *testing.T, size int) []byte {
	t.Helper()
	m := image.NewRGBA(image.Rect(0, 0, size, size))
	m.SetRGBA(0, 0, color.RGBA{R: 63, G: 124, B: 218, A: 255})
	var buf bytes.Buffer
	if jpeg.Encode(&buf, m, nil) != nil {
		t.Fatal("no se pudo preparar el JPEG sintético")
	}
	return buf.Bytes()
}

func TestLugaresPermisos(t *testing.T) {
	p := nuevoLugar(t)
	p.escribir(t, "indice.json", muestraIndiceLugar(lugarA))
	p.escribir(t, "foto/"+lugarA+".jpg", muestraFotoLugar(t, 4))
	tag := p.pedir("GET", "", "").Header().Get("ETag")
	for _, path := range []string{"", "/mini/" + lugarA, "/foto/" + lugarA} {
		for _, tc := range []struct{ scheme, user string }{
			{"https", ""}, {"https", strings.Repeat("a", 64)}, {"http", p.token},
		} {
			r := httptest.NewRequest("GET", tc.scheme+"://127.0.0.1:8443"+rutaLugares+path, nil)
			if tc.user != "" {
				r.Header.Set("Authorization", "Bearer "+tc.user)
			}
			r.Header.Set("If-None-Match", tag)
			w := httptest.NewRecorder()
			p.a.lugares(w, r)
			if w.Code != 401 || w.Header().Get("ETag") != "" {
				t.Fatal("autorización omitida")
			}
		}
	}
	for _, method := range []string{"HEAD", "POST", "PUT", "DELETE"} {
		w := p.pedir(method, "", "")
		if w.Code != 405 || w.Header().Get("Allow") != "GET" {
			t.Fatal("método no permitido")
		}
	}
	p.a.red.usuarios = nil
	if p.pedir("GET", "", tag).Code != 401 {
		t.Fatal("un vínculo revocado pudo consultar el índice")
	}
}

func TestLugaresIndice(t *testing.T) {
	p := nuevoLugar(t)
	empty := p.pedir("GET", "", "")
	etag := empty.Header().Get("ETag")
	if empty.Code != 200 || empty.Body.String() != `{"sitios":[]}` || etag == "" {
		t.Fatal("catálogo inicial")
	}
	if _, err := os.Stat(p.root); !os.IsNotExist(err) {
		t.Fatal("se modificó el almacenamiento durante la consulta")
	}
	p.escribir(t, "mini/"+lugarA+".jpg", muestraFotoLugar(t, 2))
	if p.pedir("GET", "/mini/"+lugarA, "").Code != 404 {
		t.Fatal("imagen servida sin catálogo")
	}
	if p.pedir("GET", "", etag).Code != 304 {
		t.Fatal("el catálogo vacío debe poder revalidarse")
	}
	idx := muestraIndiceLugar(lugarA)
	p.escribir(t, "indice.json", idx)
	w := p.pedir("GET", "", etag)
	loaded := w.Header().Get("ETag")
	if w.Code != 200 || !bytes.Equal(idx, w.Body.Bytes()) || loaded == "" || loaded == etag || w.Header().Get("Content-Type") != "application/json" {
		t.Fatal("índice o versión incorrecta")
	}
	if !strings.Contains(w.Header().Get("Cache-Control"), "no-store") {
		t.Fatal("el índice permite almacenamiento accidental")
	}
	for _, match := range []string{loaded, "W/" + loaded, `"distinto", ` + loaded, "*"} {
		next := p.pedir("GET", "", match)
		if next.Code != 304 || next.Body.Len() != 0 || next.Header().Get("ETag") != loaded {
			t.Fatal("falló la revalidación condicional")
		}
	}
	path := filepath.Join(p.root, "indice.json")
	info, e := os.Stat(path)
	if e != nil {
		t.Fatal("índice temporal")
	}
	p.escribir(t, "indice.json", muestraIndiceLugar(lugarB))
	if os.Chtimes(path, info.ModTime(), info.ModTime()) != nil {
		t.Fatal("no se pudo restaurar la fecha sintética")
	}
	if p.pedir("GET", "/mini/"+lugarA, "").Code != 404 {
		t.Fatal("la eliminación no invalidó el catálogo")
	}
	changed := p.pedir("GET", "", loaded)
	if changed.Code != 200 || changed.Header().Get("ETag") == loaded {
		t.Fatal("no se detectó el cambio de contenido")
	}
}

func TestLugaresRutas(t *testing.T) {
	p := nuevoLugar(t)
	p.escribir(t, "indice.json", muestraIndiceLugar(lugarA))
	for i, kind := range []string{"mini", "foto"} {
		dir := kind + "/"
		expected := muestraFotoLugar(t, 3+i*11)
		if p.pedir("GET", "/"+dir+lugarA, "").Code != 404 {
			t.Fatal("archivo ausente")
		}
		p.escribir(t, dir+lugarA+".jpg", expected)
		p.escribir(t, dir+lugarB+".jpg", expected)
		w := p.pedir("GET", "/"+dir+lugarA, "")
		if w.Code != 200 || w.Header().Get("Content-Type") != "image/jpeg" || !bytes.Equal(w.Body.Bytes(), expected) {
			t.Fatal("variante JPEG incorrecta")
		}
		st, e := os.Stat(filepath.Join(p.root, kind, lugarA+".jpg"))
		if e != nil || st.Mode().Perm()&0077 != 0 {
			t.Fatal("se alteraron los permisos privados")
		}
		if p.pedir("GET", "/"+dir+lugarB, "").Code != 404 {
			t.Fatal("foto ajena al catálogo")
		}
	}
	for _, path := range []string{"/", "/indice.json", "/mini", "/mini/", "/foto/../indice.json", "/foto/%2E%2E%2Findice.json", "/mini%2F" + lugarA, "/otro/" + lugarA, "/foto/" + lugarA + ".jpg", "/foto/" + lugarA + "/", "/foto/" + lugarA[:31], "/mini/" + lugarA + "0", "/mini/" + strings.ToUpper(lugarA), "/foto/" + strings.Repeat("g", 32)} {
		if p.pedir("GET", path, "").Code != 404 {
			t.Fatal("se admitió una ruta fuera del contrato")
		}
	}
}
func TestLugaresSinEnlaces(t *testing.T) {
	for _, node := range []string{".", "indice.json", "mini", "foto", "mini/" + lugarA + ".jpg", "foto/" + lugarA + ".jpg"} {
		t.Run(node, func(t *testing.T) {
			p := nuevoLugar(t)
			p.escribir(t, "indice.json", muestraIndiceLugar(lugarA))
			for _, kind := range []string{"mini", "foto"} {
				p.escribir(t, kind+"/"+lugarA+".jpg", muestraFotoLugar(t, 3))
			}
			original := filepath.Join(p.root, node)
			if os.Rename(original, original+".real") != nil || os.Symlink(filepath.Base(original)+".real", original) != nil {
				t.Fatal("no se pudo preparar el enlace sintético")
			}
			route := "/foto/" + lugarA
			if strings.HasPrefix(node, "mini") {
				route = "/mini/" + lugarA
			}
			if p.pedir("GET", route, "").Code != 404 {
				t.Fatal("se siguió un enlace")
			}
			if node == "." || node == "indice.json" {
				if p.pedir("GET", "", "").Code != 404 {
					t.Fatal("índice enlazado")
				}
			}
		})
	}
}
func TestLugaresCatalogoInvalido(t *testing.T) {
	p := nuevoLugar(t)
	for _, data := range [][]byte{[]byte("{"), []byte(`{"sitios":null}`), muestraIndiceLugar("abc"), muestraIndiceLugar(strings.ToUpper(lugarA))} {
		p.escribir(t, "indice.json", data)
		if p.pedir("GET", "", "").Code != 500 || p.pedir("GET", "/foto/"+lugarA, "").Code != 500 {
			t.Fatal("se aceptó un catálogo inválido")
		}
	}
}
func TestLugaresLectores(t *testing.T) {
	p := nuevoLugar(t)
	q := nuevoLugar(t)
	for _, tc := range []struct {
		env pruebaLugar
		id  string
	}{{p, lugarA}, {q, lugarB}} {
		tc.env.escribir(t, "indice.json", muestraIndiceLugar(tc.id))
		tc.env.escribir(t, "mini/"+lugarA+".jpg", muestraFotoLugar(t, 2))
	}
	var wg sync.WaitGroup
	for i := 0; i < 24; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if p.pedir("GET", "/mini/"+lugarA, "").Code != http.StatusOK || q.pedir("GET", "/mini/"+lugarA, "").Code != http.StatusNotFound {
				t.Error("se mezclaron índices concurrentes")
			}
		}()
	}
	wg.Wait()
}

func TestLugaresDirectorioEnlazado(t *testing.T) {
	p := nuevoLugar(t)
	p.escribir(t, "indice.json", muestraIndiceLugar(lugarA))
	link := filepath.Join(t.TempDir(), "enlace")
	if os.Symlink(p.a.dir, link) != nil {
		t.Fatal("no se pudo preparar la ruta temporal")
	}
	p.a.dir = link
	if p.pedir("GET", "", "").Code != 404 {
		t.Fatal("directorio base enlazado")
	}
}
