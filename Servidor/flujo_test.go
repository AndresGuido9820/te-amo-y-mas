//go:build interfaz

package main

import (
	"fmt"
	"net/http"
	"os"
	"testing"
	"time"
)

// Solo en el ejecutable de pruebas. El álbum se crea vacío en una carpeta temporal.
// Las cifras son datos públicos de la prueba. No corresponden a ninguna sesión real.
func TestInterfaz(t *testing.T) {
	addr := os.Getenv("MARCO_LAB")
	if addr != "192.168.50.20:18089" && addr != "127.0.0.1:18089" {
		t.Skip()
	}
	a := &app{dir: t.TempDir(), render: make(chan struct{}, 1)}
	if err := a.load(); err != nil {
		t.Fatal(err)
	}
	if !a.data.State.Simulation {
		t.Fatal("Se requiere simulación")
	}
	a.auth.sessions = map[string]time.Time{}
	a.auth.expires = time.Now().Add(4 * time.Minute)
	a.auth.code = "000000"
	r := a.routes()
	visto := false
	fin := make(chan struct{}, 1)
	handler := http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		r.ServeHTTP(w, req)
		a.Lock()
		defer a.Unlock()
		s := a.data.State
		if !s.Simulation || a.data.Pending != "" {
			panic("Se solicitó hardware")
		}
		if req.URL.Path == "/ink/mar.png" && a.auth.allowed(req) {
			visto = true
		}
		if req.URL.Path == "/api/action" || req.URL.Path == "/api/upload" {
			i := s.index("mar")
			fmt.Printf("LAB rev=%d id=%s fav=%t play=%t ink=%t count=%d shuffle=%t\n", s.Revision, s.Current, i >= 0 && s.Photos[i].Favorite, s.Playing, visto, len(s.Photos), s.Shuffle)
		}
	})
	server := &http.Server{Addr: addr, Handler: handler, ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 30 * time.Second}
	go func() { var b [1]byte; os.Stdin.Read(b[:]); fin <- struct{}{} }()
	go func() {
		select {
		case <-time.After(6 * time.Minute):
		case <-fin:
		}
		server.Close()
	}()
	fmt.Println("LAB iniciado")
	if err := server.ListenAndServe(); err != http.ErrServerClosed {
		t.Fatal(err)
	}
}
