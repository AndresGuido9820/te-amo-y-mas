package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
)

// Each private record contains a fixed-size lowercase digest followed by the
// original payload. A single rename commits both. Polls read only the headers.
// A digest without a payload is a persistent deletion, never a missing key.
const (
	parejaRuta     = "/api/pareja"
	parejaCabecera = sha256.Size * 2
	parejaTexto    = 64 << 10
	parejaFoto     = 8 << 20
)

var parejaClaves = map[string]int{
	"frase": parejaTexto, "color": parejaTexto, "sello": parejaTexto,
	"portada": parejaFoto, "memoria1": parejaFoto, "memoria2": parejaFoto,
	"postal-cabana": parejaFoto, "postal-cabana2": parejaFoto, "postal-cabana3": parejaFoto,
	"postal-isla": parejaFoto, "postal-navidad": parejaFoto, "postal-cumple": parejaFoto,
	"postal-mes": parejaFoto, "postal-monte": parejaFoto, "postal-fin": parejaFoto,
}

// Separate from the display and album lock. Never wait on a client connection
// while holding the compare-and-swap mutex. Bound concurrent body buffering.
var parejaEscritura sync.Mutex
var parejaCargas = make(chan struct{}, 2)

func parejaAbrir(dir, k string) (*os.File, string, error) {
	f, err := os.Open(filepath.Join(dir, k))
	if err != nil {
		return nil, "", err
	}
	var id [parejaCabecera]byte
	if _, err = io.ReadFull(f, id[:]); err == nil {
		var check [sha256.Size]byte
		_, err = hex.Decode(check[:], id[:])
	}
	if err != nil {
		f.Close()
		return nil, "", err
	}
	return f, string(id[:]), nil
}

func parejaVersion(dir, k string) (string, error) {
	f, v, err := parejaAbrir(dir, k)
	if errors.Is(err, os.ErrNotExist) {
		return "", nil
	}
	if err != nil {
		return "", err
	}
	return v, f.Close()
}

func parejaGuardar(dir, k, prev string, body []byte) (version string, conflicto bool, err error) {
	sum := sha256.Sum256(body)
	version = hex.EncodeToString(sum[:])
	parejaEscritura.Lock()
	defer parejaEscritura.Unlock()
	actual, e := parejaVersion(dir, k)
	if e != nil {
		return "", false, e
	}
	if actual != prev {
		return "", true, nil
	}
	if actual == version {
		return version, false, nil
	}
	if e = os.MkdirAll(dir, 0700); e != nil {
		return "", false, e
	}
	record := make([]byte, parejaCabecera+len(body))
	copy(record, version)
	copy(record[parejaCabecera:], body)
	if e = atomic(filepath.Join(dir, k), record); e != nil {
		return "", false, e
	}
	d, e := os.Open(dir)
	if e != nil {
		return "", false, e
	}
	defer d.Close()
	return version, false, d.Sync()
}

// Called only by the authenticated TLS route. No profile data is ever logged.
func (a *app) pareja(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "private, no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	dir := filepath.Join(a.dir, "pareja")
	if r.URL.Path == parejaRuta {
		if r.Method != http.MethodGet {
			w.Header().Set("Allow", "GET")
			fail(w, 405, "Método no permitido")
			return
		}
		versions := make(map[string]string, len(parejaClaves))
		for k := range parejaClaves {
			v, err := parejaVersion(dir, k)
			if err != nil {
				fail(w, 500, "No se pudo leer el perfil")
				return
			}
			if v != "" {
				versions[k] = v
			}
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(versions)
		return
	}
	k, ok := strings.CutPrefix(r.URL.Path, parejaRuta+"/")
	limit := parejaClaves[k]
	if !ok || limit == 0 {
		fail(w, 404, "Dato no disponible")
		return
	}
	switch r.Method {
	case http.MethodGet:
		f, v, err := parejaAbrir(dir, k)
		if errors.Is(err, os.ErrNotExist) {
			fail(w, 404, "Dato no disponible")
			return
		}
		if err != nil {
			fail(w, 500, "No se pudo leer el perfil")
			return
		}
		defer f.Close()
		stat, err := f.Stat()
		if err != nil || !stat.Mode().IsRegular() || stat.Size() < parejaCabecera || stat.Size() > int64(parejaCabecera+limit) {
			fail(w, 500, "No se pudo leer el perfil")
			return
		}
		size := stat.Size() - parejaCabecera
		w.Header().Set("Content-Type", "application/octet-stream")
		w.Header().Set("Content-Length", strconv.FormatInt(size, 10))
		w.Header().Set("X-Version", v)
		w.WriteHeader(200)
		io.CopyN(w, f, size)
	case http.MethodPut:
		media, _, err := mime.ParseMediaType(r.Header.Get("Content-Type"))
		if err != nil || media != "application/octet-stream" || r.Header.Get("Content-Encoding") != "" {
			fail(w, 415, "Se requieren bytes sin comprimir")
			return
		}
		if r.ContentLength > int64(limit) {
			fail(w, 413, "El dato supera el límite")
			return
		}
		if len(r.Header.Values("X-Previous-Version")) > 1 {
			fail(w, 400, "Se requiere una sola versión")
			return
		}
		select {
		case parejaCargas <- struct{}{}:
			defer func() { <-parejaCargas }()
		case <-r.Context().Done():
			return
		}
		body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, int64(limit)))
		if err != nil {
			var tooBig *http.MaxBytesError
			if errors.As(err, &tooBig) {
				fail(w, 413, "El dato supera el límite")
			} else {
				fail(w, 400, "Envío incompleto")
			}
			return
		}
		if r.ContentLength >= 0 && int64(len(body)) != r.ContentLength {
			fail(w, 400, "Envío incompleto")
			return
		}
		v, conflict, err := parejaGuardar(dir, k, r.Header.Get("X-Previous-Version"), body)
		if conflict {
			fail(w, 409, "Hay una versión más reciente. Actualiza antes de guardar.")
			return
		}
		if err != nil {
			fail(w, 500, "No se pudo guardar el cambio")
			return
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(map[string]string{"version": v})
	default:
		w.Header().Set("Allow", "GET, PUT")
		fail(w, 405, "Método no permitido")
	}
}
