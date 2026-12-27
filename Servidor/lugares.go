package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"os"
	"strings"
	"sync"
	"syscall"
	"time"
)

const rutaLugares = "/api/lugares"
const limiteIndiceLugares = 8 << 20

func idFotoLugar(id string) bool {
	if len(id) != 32 {
		return false
	}
	for i := 0; i < len(id); i++ {
		c := id[i]
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f') {
			return false
		}
	}
	return true
}

// Each step opens a single known child. Pin the directory and verify that
// its identity matches the non-link entry, including during replacements.
func carpetaLugar(parent *os.Root, name string) (*os.Root, error) {
	before, err := parent.Lstat(name)
	if err != nil {
		return nil, err
	}
	if !before.IsDir() {
		return nil, os.ErrPermission
	}
	child, err := parent.OpenRoot(name)
	if err != nil {
		return nil, err
	}
	after, err := child.Stat(".")
	if err != nil || !os.SameFile(before, after) {
		child.Close()
		return nil, os.ErrPermission
	}
	return child, nil
}

func archivoLugar(dir *os.Root, name string) (*os.File, error) {
	before, err := dir.Lstat(name)
	if err != nil {
		return nil, err
	}
	if !before.Mode().IsRegular() {
		return nil, os.ErrPermission
	}
	f, err := dir.OpenFile(name, os.O_RDONLY|syscall.O_NONBLOCK, 0)
	if err != nil {
		return nil, err
	}
	after, err := f.Stat()
	if err != nil || !os.SameFile(before, after) || !after.Mode().IsRegular() {
		f.Close()
		return nil, os.ErrPermission
	}
	return f, nil
}

// Cache just a single immutable set of IDs, never the photos or locations.
// Re-read the small index and key by content, so even a same-size update
// preserving timestamps immediately removes access to unlisted photos.
var cacheIDsLugares struct {
	sync.Mutex
	suma [sha256.Size]byte
	ids  map[string]bool
}

func idsLugares(data []byte, digest [sha256.Size]byte) (map[string]bool, error) {
	c := &cacheIDsLugares
	c.Lock()
	defer c.Unlock()
	if c.ids != nil && c.suma == digest {
		return c.ids, nil
	}
	var catalog struct {
		Sitios []struct {
			Fotos []struct {
				ID string `json:"id"`
			} `json:"fotos"`
		} `json:"sitios"`
	}
	if json.Unmarshal(data, &catalog) != nil || catalog.Sitios == nil {
		return nil, os.ErrInvalid
	}
	ids := make(map[string]bool)
	for _, site := range catalog.Sitios {
		for _, photo := range site.Fotos {
			if !idFotoLugar(photo.ID) {
				return nil, os.ErrInvalid
			}
			ids[photo.ID] = true
		}
	}
	c.suma, c.ids = digest, ids
	return ids, nil
}

func indiceLugares(root *os.Root) ([]byte, error) {
	f, err := archivoLugar(root, "indice.json")
	if err != nil {
		return nil, err
	}
	defer f.Close()
	raw, err := io.ReadAll(io.LimitReader(f, limiteIndiceLugares+1))
	if err != nil {
		return nil, err
	}
	if len(raw) > limiteIndiceLugares {
		return nil, os.ErrInvalid
	}
	return raw, nil
}

// Read-only, independent of album and panel state. Require TLS and membership
// even for conditional requests and when the catalogue is empty.
func (a *app) lugares(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "private, no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Vary", "Authorization")
	if !a.red.autorizado(r) {
		fail(w, http.StatusUnauthorized, "Vincula el celular")
		return
	}
	if r.Method != http.MethodGet {
		w.Header().Set("Allow", "GET")
		fail(w, 405, "Método no permitido")
		return
	}
	missing := func() { fail(w, 404, "Contenido no disponible") }
	unavailable := func() { fail(w, 500, "No se pudo leer el catálogo") }
	path := r.URL.Path
	if path != r.URL.EscapedPath() {
		missing()
		return
	}
	index := path == rutaLugares
	var kind, id string
	if !index {
		tail, ok := strings.CutPrefix(path, rutaLugares+"/")
		var split bool
		kind, id, split = strings.Cut(tail, "/")
		if !ok || !split || (kind != "mini" && kind != "foto") || !idFotoLugar(id) {
			missing()
			return
		}
	}
	base, err := os.Lstat(a.dir)
	if err != nil || !base.IsDir() {
		missing()
		return
	}
	parent, err := os.OpenRoot(a.dir)
	if err != nil {
		unavailable()
		return
	}
	defer parent.Close()
	opened, err := parent.Stat(".")
	if err != nil || !os.SameFile(base, opened) {
		missing()
		return
	}
	root, err := carpetaLugar(parent, "lugares")
	var raw []byte
	if err == nil {
		defer root.Close()
		raw, err = indiceLugares(root)
	}
	if errors.Is(err, os.ErrNotExist) {
		if !index {
			missing()
			return
		}
		raw = []byte(`{"sitios":[]}`)
	} else if err != nil {
		if errors.Is(err, os.ErrPermission) {
			missing()
		} else {
			unavailable()
		}
		return
	}
	digest := sha256.Sum256(raw)
	ids, err := idsLugares(raw, digest)
	if err != nil {
		unavailable()
		return
	}
	if index {
		w.Header().Set("ETag", `"`+hex.EncodeToString(digest[:])+`"`)
		w.Header().Set("Content-Type", "application/json")
		http.ServeContent(w, r, "indice.json", time.Time{}, bytes.NewReader(raw))
		return
	}
	if !ids[id] {
		missing()
		return
	}
	folder, err := carpetaLugar(root, kind)
	if err != nil {
		missing()
		return
	}
	defer folder.Close()
	f, err := archivoLugar(folder, id+".jpg")
	if err != nil {
		missing()
		return
	}
	defer f.Close()
	w.Header().Set("Content-Type", "image/jpeg")
	http.ServeContent(w, r, "foto.jpg", time.Time{}, f)
}
