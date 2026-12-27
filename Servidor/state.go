package main

import (
	"encoding/json"
	"errors"
	"marco/imagen"
	"math/rand/v2"
	"os"
	"path/filepath"
	"slices"
	"sync"
	"syscall"
	"time"
)

type photo struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Tone     string `json:"tone"`
	Fit      string `json:"fit"`
	Favorite bool   `json:"favorite"`
}
type state struct {
	DisplayStatus string  `json:"displayStatus"`
	LastDisplayed string  `json:"lastDisplayed"`
	Name          string  `json:"name"`
	Simulation    bool    `json:"simulation"`
	Photos        []photo `json:"photos"`
	Current       string  `json:"current"`
	Playing       bool    `json:"playing"`
	Shuffle       bool    `json:"shuffle"`
	Interval      int     `json:"interval"`
	QuietStart    string  `json:"quietStart"`
	QuietEnd      string  `json:"quietEnd"`
	NextAt        int64   `json:"nextAt"`
	FreeMB        uint64  `json:"freeMB"`
	Revision      int64   `json:"revision"`
}
type receipt struct{ Key, Body string }
type album struct {
	Pending   string
	NotBefore int64
	Fault     bool
	State     state
	Recent    []receipt
}
type app struct {
	red   redPrivada
	cache frames
	busy  bool
	sync.Mutex
	dir    string
	data   album
	render chan struct{}
	auth   access
}
type command struct {
	Action, ID, QuietStart, QuietEnd string
	IDs                              []string
	Interval                         int
	Shuffle, Favorite                bool
}

func (s *state) index(id string) int {
	return slices.IndexFunc(s.Photos, func(p photo) bool { return p.ID == id })
}
func (s *state) quiet(t time.Time) bool {
	a, b := s.QuietStart, s.QuietEnd
	h := t.Format("15:04")
	if a > b {
		return h >= a || h < b
	}
	return h >= a && h < b
}
func (s *state) schedule(t time.Time) {
	s.NextAt = 0
	if !s.Playing {
		return
	}
	next := t.Add(time.Duration(s.Interval) * time.Second)
	if s.quiet(next) {
		end, _ := time.ParseInLocation("2006-01-02 15:04", next.Format("2006-01-02 ")+s.QuietEnd, t.Location())
		if !end.After(next) {
			end = end.AddDate(0, 0, 1)
		}
		next = end
	}
	s.NextAt = next.Unix()
}
func hours(h string) bool { _, err := time.Parse("15:04", h); return len(h) == 5 && err == nil }
func (s *state) apply(c command, t time.Time) error {
	n := len(s.Photos)
	idx := s.index(c.ID)
	invalid := errors.New("La orden no coincide con el álbum. Actualiza y vuelve a intentar.")
	switch c.Action {
	case "next", "prev":
		if n == 0 {
			return invalid
		}
		i := s.index(s.Current)
		step := 1
		if c.Action == "prev" {
			step = -1
		} else if s.Shuffle && n > 1 {
			step += rand.IntN(n - 1)
		}
		s.Current = s.Photos[(n+i+step)%n].ID
	case "play":
		if n == 0 {
			return invalid
		}
		s.Playing = true
	case "pause":
		s.Playing = false
	case "refresh":
		if s.Simulation || s.Current == "" {
			return errors.New("El panel físico no está habilitado o falta una foto")
		}
		return nil
	case "show":
		if idx < 0 {
			return invalid
		}
		s.Current = c.ID
		s.Playing = false
	case "delete":
		if idx < 0 {
			return invalid
		}
		s.Photos = slices.Delete(s.Photos, idx, idx+1)
		if n == 1 {
			s.Current = ""
			s.Playing = false
		} else if s.Current == c.ID {
			s.Current = s.Photos[idx%(n-1)].ID
		} else {
			return nil
		}
	case "favorite":
		if idx < 0 {
			return invalid
		}
		s.Photos[idx].Favorite = c.Favorite
		return nil
	case "order":
		if len(c.IDs) != n {
			return invalid
		}
		m := make(map[string]photo, n)
		for _, p := range s.Photos {
			m[p.ID] = p
		}
		ordered := make([]photo, n)
		for i, id := range c.IDs {
			p, ok := m[id]
			if !ok {
				return invalid
			}
			ordered[i] = p
			delete(m, id)
		}
		s.Photos = ordered
		return nil
	case "settings":
		if !s.Simulation && c.Interval < minRest {
			return errors.New("El descanso mínimo es de 3 minutos")
		}
		if c.Interval < 10 || c.Interval > 604800 {
			return errors.New("Usa un intervalo entre 10 segundos y 7 días")
		}
		if (c.QuietStart != "" || c.QuietEnd != "") && (!hours(c.QuietStart) || !hours(c.QuietEnd) || c.QuietStart == c.QuietEnd) {
			return errors.New("Revisa el horario de descanso")
		}
		s.Shuffle = c.Shuffle
		s.Interval = c.Interval
		s.QuietStart = c.QuietStart
		s.QuietEnd = c.QuietEnd
	default:
		return invalid
	}
	s.schedule(t)
	return nil
}
func atomic(path string, b []byte) error {
	f, e := os.CreateTemp(filepath.Dir(path), ".nuevo-*")
	if e != nil {
		return e
	}
	defer os.Remove(f.Name())
	if _, e = f.Write(b); e == nil {
		e = f.Sync()
	}
	if err := f.Close(); e == nil {
		e = err
	}
	if e != nil {
		return e
	}
	return os.Rename(f.Name(), path)
}
func (a *app) space() uint64 {
	var stat syscall.Statfs_t
	if syscall.Statfs(a.dir, &stat) != nil {
		return 0
	}
	return uint64(stat.Bavail) * uint64(stat.Bsize) >> 20
}
func (a *app) save(d album) error {
	d.State.Revision++
	d.State.FreeMB = a.space()
	disk := d
	if a.busy {
		disk.Fault = true
	}
	b, e := json.Marshal(disk)
	if e != nil {
		return e
	}
	if e = atomic(filepath.Join(a.dir, "album.json"), b); e != nil {
		return e
	}
	a.data = d
	if dir, err := os.Open(a.dir); err == nil {
		dir.Sync()
		dir.Close()
	}
	return nil
}
func (a *app) path(id string, small bool) string {
	if small {
		id += ".mini"
	}
	return filepath.Join(a.dir, id+".jpg")
}
func (a *app) add(p photo, b, thumb, ink []byte) error {
	existing := a.data.State.index(p.ID) >= 0
	if existing && a.complete(p.ID) {
		return nil
	}
	if err := a.putFrame(p.ID, ink); err != nil {
		return err
	}
	if e := atomic(a.path(p.ID, false), b); e != nil {
		return e
	}
	if e := atomic(a.path(p.ID, true), thumb); e != nil {
		return e
	}
	d := a.data
	if !existing {
		d.State.Photos = append(slices.Clone(d.State.Photos), p)
	} else if d.Fault {
		d.State.DisplayStatus = "Foto reparada. Revisa el montaje y pulsa actualizar."
	}
	if d.State.Current == "" {
		d.State.Current = p.ID
	}
	return a.save(d)
}
func (a *app) load() error {
	if e := os.MkdirAll(a.dir, 0700); e != nil {
		return e
	}
	b, e := os.ReadFile(filepath.Join(a.dir, "album.json"))
	if e == nil {
		if err := json.Unmarshal(b, &a.data); err != nil {
			return err
		}
		s := &a.data.State
		if s.Interval < 10 || len(s.Photos) > 0 && s.index(s.Current) < 0 {
			return errors.New("estado inválido, no se sobrescribió")
		}
		return nil
	}
	if !os.IsNotExist(e) {
		return e
	}
	a.data.State = state{Name: "Marco", Simulation: true, DisplayStatus: "Simulación", Interval: 300, Photos: []photo{}}
	for _, p := range []photo{{"demo", "Cordillera", "color", "cover", false}, {"mar", "Mar Caribe", "color", "cover", false}, {"jardin", "Jardín", "color", "cover", false}} {
		src, e := web.ReadFile("web/assets/" + p.ID + ".jpg")
		if e != nil {
			return e
		}
		big, thumb, ink, e := imagen.RenderWithInk(src, imagen.Options{X: .5, Y: .5})
		if e != nil {
			return e
		}
		if e := a.add(p, big, thumb, ink); e != nil {
			return e
		}
	}
	return nil
}
func (a *app) tick(t time.Time) error {
	a.Lock()
	defer a.Unlock()
	d := a.data
	s := &d.State
	if !s.Playing || s.NextAt > t.Unix() {
		return nil
	}
	if s.quiet(t) {
		end, _ := time.ParseInLocation("2006-01-02 15:04", t.Format("2006-01-02 ")+s.QuietEnd, t.Location())
		if !end.After(t) {
			end = end.AddDate(0, 0, 1)
		}
		s.NextAt = end.Unix()
	} else if e := s.apply(command{Action: "next"}, t); e != nil {
		return e
	} else {
		a.queue(&d, false)
	}
	return a.save(d)
}
