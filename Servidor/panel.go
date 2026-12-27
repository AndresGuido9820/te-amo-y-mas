package main

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"marco/imagen"
	"os"
	"os/exec"
	"path/filepath"
	"time"
)

// The driver runs out of process. The simulator never opens GPIO or SPI.
const minRest = 180
const frameBytes = 640 * 384 / 2
const hotLimit = 16

type item struct {
	ID    string
	Bytes []byte
}
type frames struct{ hot []item }

func (f *frames) clear(id string) {
	for i, v := range f.hot {
		if v.ID == id {
			f.hot[i] = item{}
		}
	}
}
func (f *frames) put(id string, b []byte) {
	f.clear(id)
	if len(f.hot) == hotLimit {
		f.hot = f.hot[1:]
	}
	f.hot = append(f.hot, item{id, b})
}
func (a *app) asset(id, suffix string) string { return filepath.Join(a.dir, id+suffix) }

// Caller holds the album lock. The immutable payload may outlive an eviction.
func (a *app) ink(id string) ([]byte, error) {
	for _, p := range a.cache.hot {
		if p.ID == id && id != "" {
			return p.Bytes, nil
		}
	}
	b, err := os.ReadFile(a.asset(id, ".bin"))
	if err != nil {
		return nil, err
	}
	if len(b) != frameBytes {
		return nil, errors.New("trama no disponible")
	}
	a.cache.put(id, b)
	return b, nil
}
func (a *app) putFrame(id string, b []byte) error {
	if len(b) != frameBytes {
		return errors.New("dimensiones incorrectas")
	}
	png, err := imagen.Preview(b)
	if err != nil {
		return err
	}
	if err = atomic(a.asset(id, ".png"), png); err != nil {
		return err
	}
	if err = atomic(a.asset(id, ".bin"), b); err != nil {
		return err
	}
	a.cache.put(id, b)
	return nil
}
func (a *app) queue(d *album, force bool) {
	s := &d.State
	if s.Simulation {
		return
	}
	if s.Current == "" {
		d.Pending = ""
		s.DisplayStatus = "Sin fotos. El panel conserva la última imagen."
		return
	}
	if d.Fault && !force {
		return
	}
	d.Fault = false
	if s.LastDisplayed == s.Current && !a.busy && !force {
		d.Pending = ""
		s.DisplayStatus = "Orden anterior completada"
		return
	}
	d.Pending = s.Current
	s.DisplayStatus = "En cola · se respetará el descanso del panel"
}
func (a *app) configure(physical bool) error {
	d := a.data
	if d.State.Simulation == !physical {
		return nil
	}
	d.State.Simulation = !physical
	d.State.Playing = false
	d.State.NextAt = 0
	d.State.DisplayStatus = "Pulsa actualizar para enviar la primera imagen"
	d.Pending = ""
	d.Fault = false
	if !physical {
		d.State.DisplayStatus = "Simulación"
	} else if d.State.Interval < minRest {
		d.State.Interval = 300
	}
	return a.save(d)
}

// A crash during a write leaves no implicit retry and preserves the cooldown.
func (a *app) dispatch(t time.Time, driver func([]byte) error) error {
	a.Lock()
	d := a.data
	if a.busy || d.State.Simulation || d.Fault || d.Pending == "" || t.Unix() < d.NotBefore || d.State.quiet(t) {
		a.Unlock()
		return nil
	}
	id := d.Pending
	payload, err := a.ink(id)
	if err != nil {
		d.Pending = ""
		d.Fault = true
		d.State.Playing = false
		d.State.NextAt = 0
		d.State.DisplayStatus = "Falta la trama de la foto. Vuelve a añadirla."
		saveErr := a.save(d)
		if saveErr != nil {
			a.data.Fault = true
		}
		a.Unlock()
		return errors.Join(err, saveErr)
	}
	d.NotBefore = t.Unix() + minRest + 60
	d.Pending = ""
	d.Fault = true
	d.State.DisplayStatus = "Actualizando la pantalla…"
	if err == nil {
		err = a.save(d)
	}
	if err != nil {
		a.Unlock()
		return err
	}
	a.busy = true
	a.data.Fault = false
	a.Unlock()
	err = driver(payload)
	a.Lock()
	defer a.Unlock()
	a.busy = false
	d = a.data
	d.NotBefore = time.Now().Unix() + minRest
	if err != nil {
		d.Pending = ""
		d.Fault = true
		d.State.Playing = false
		d.State.NextAt = 0
		d.State.DisplayStatus = "No se confirmó BUSY. Revisa el montaje antes de reintentar."
	} else {
		d.State.LastDisplayed = id
		d.State.DisplayStatus = "Orden completada · confirma el resultado en el panel"
		if d.Pending == id {
			d.Pending = ""
		}
		if d.Pending != "" {
			d.State.DisplayStatus = "Siguiente foto en espera"
		}
	}
	if e := a.save(d); e != nil {
		a.data.Fault = true
		return e
	}
	return err
}
func physicalDriver(path string) func([]byte) error {
	return func(b []byte) error {
		ctx, cancel := context.WithTimeout(context.Background(), 58*time.Second)
		defer cancel()
		cmd := exec.CommandContext(ctx, "/usr/bin/python3", "-I", path)
		cmd.Stdin = bytes.NewReader(b)
		if err := cmd.Run(); err != nil {
			return fmt.Errorf("falló el controlador V1: %w", err)
		}
		return nil
	}
}

func (a *app) complete(id string) bool {
	for _, suffix := range []string{".bin", ".png", ".jpg", ".mini.jpg"} {
		f, e := os.Stat(a.asset(id, suffix))
		if e != nil || f.Size() == 0 || suffix == ".bin" && f.Size() != frameBytes {
			return false
		}
	}
	return true
}
