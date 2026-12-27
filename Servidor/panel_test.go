package main

import (
	"bytes"
	"errors"
	"marco/imagen"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func fixture(t *testing.T) *app {
	t.Helper()
	a := &app{dir: t.TempDir()}
	a.data.State = state{Simulation: true, Interval: 300, Current: "a", Photos: []photo{{ID: "a"}, {ID: "b"}, {ID: "c"}}}
	for _, p := range a.data.State.Photos {
		a.cache.put(p.ID, make([]byte, frameBytes))
	}
	return a
}
func must(t *testing.T, e error) {
	t.Helper()
	if e != nil {
		t.Fatal(e)
	}
}
func act(t *testing.T, a *app, c command, k string) {
	t.Helper()
	if n, m := a.change(c, k); n != 200 {
		t.Fatal(n, m)
	}
}
func TestNoPhysicalCallsInSimulation(t *testing.T) {
	a := fixture(t)
	if status, _ := a.change(command{Action: "refresh"}, ""); status == 200 {
		t.Fatal("refresh accepted")
	}
	act(t, a, command{Action: "next"}, "")
	must(t, a.dispatch(time.Now(), func([]byte) error { t.Fatal("driver unguarded"); return nil }))
}
func TestRestBusyAndLatest(t *testing.T) {
	a := fixture(t)
	must(t, a.configure(true))
	if status, _ := a.change(command{Action: "settings", Interval: 179}, ""); status == 200 {
		t.Fatal("unsafe interval")
	}
	act(t, a, command{Action: "refresh"}, "1")
	calls := 0
	must(t, a.dispatch(time.Now(), func(b []byte) error {
		calls++
		if len(b) != frameBytes {
			t.Fatal("truncated")
		}
		act(t, a, command{Action: "next"}, "2")
		act(t, a, command{Action: "next"}, "3")
		must(t, a.dispatch(time.Now().Add(time.Hour), func([]byte) error { t.Fatal("overlap"); return nil }))
		return nil
	}))
	if a.data.State.LastDisplayed != "a" || a.data.Pending != "c" || calls != 1 {
		t.Fatal("lost latest")
	}
	must(t, a.dispatch(time.Now().Add(170*time.Second), func([]byte) error { t.Fatal("rest not enforced"); return nil }))
	must(t, a.dispatch(time.Now().Add(182*time.Second), func([]byte) error { calls++; return nil }))
	if calls != 2 || a.data.State.LastDisplayed != "c" || a.data.Pending != "" {
		t.Fatal("queue")
	}
}
func TestFaultStopsAutomaticRetry(t *testing.T) {
	a := fixture(t)
	must(t, a.configure(true))
	act(t, a, command{Action: "refresh"}, "")
	if a.dispatch(time.Now(), func([]byte) error { return errors.New("simulated BUSY") }) == nil {
		t.Fatal("fault ignored")
	}
	if a.data.State.LastDisplayed != "" || !a.data.Fault || a.data.State.Playing {
		t.Fatal("false success")
	}
	act(t, a, command{Action: "next"}, "")
	must(t, a.dispatch(time.Now().Add(time.Hour), func([]byte) error { t.Fatal("unattended retry"); return nil }))
}
func TestOfflineAndQuietHours(t *testing.T) {
	a := fixture(t)
	s := &a.data.State
	start := time.Date(2026, 12, 26, 21, 59, 50, 0, time.UTC)
	s.QuietStart = "22:00"
	s.QuietEnd = "06:30"
	s.Interval = 10
	s.Playing = true
	s.schedule(start)
	if s.NextAt != start.Add(8*time.Hour+30*time.Minute+10*time.Second).Unix() {
		t.Fatal("night crossing")
	}
	must(t, a.tick(start.Add(2*time.Hour)))
	if a.data.State.Current != "a" {
		t.Fatal("changed overnight")
	}
	must(t, a.tick(start.Add(9*time.Hour)))
	if a.data.State.Current != "b" {
		t.Fatal("skipped morning")
	}
	must(t, a.tick(start.Add(9*time.Hour)))
	if a.data.State.Current != "b" {
		t.Fatal("double advance")
	}
}
func TestReplayAfterRestart(t *testing.T) {
	a := fixture(t)
	act(t, a, command{Action: "next"}, "once")
	b := &app{dir: a.dir}
	must(t, b.load())
	act(t, b, command{Action: "next"}, "once")
	if b.data.State.Current != "b" {
		t.Fatal("double advance")
	}
	if status, _ := b.change(command{Action: "prev"}, "once"); status != 409 {
		t.Fatal("changed action under same key")
	}
}
func TestWriteFailurePreservesAlbum(t *testing.T) {
	a := fixture(t)
	a.dir = filepath.Join(a.dir, "missing")
	if n, _ := a.change(command{Action: "delete", ID: "a"}, ""); n == 200 || len(a.data.State.Photos) != 3 || a.data.State.Current != "a" {
		t.Fatal("non atomic operation")
	}
}
func TestEvictionAndDeletion(t *testing.T) {
	a := fixture(t)
	original := bytes.Repeat([]byte{0x34}, frameBytes)
	must(t, a.putFrame("a", original))
	for i := 0; i < hotLimit; i++ {
		a.cache.put(string(rune(100+i)), []byte{1})
	}
	b, e := a.ink("a")
	must(t, e)
	if !bytes.Equal(b, original) {
		t.Fatal("bad cache")
	}
	act(t, a, command{Action: "delete", ID: "a"}, "")
	if _, e := a.ink("a"); !os.IsNotExist(e) {
		t.Fatal("deleted frame still available")
	}
}
func BenchmarkFrame(b *testing.B) {
	src, err := web.ReadFile("web/assets/demo.jpg")
	if err != nil {
		b.Fatal(err)
	}
	opt := imagen.Options{X: .5, Y: .5, Tone: "color", Fit: "cover"}
	_, _, expected, e := imagen.RenderWithInk(src, opt)
	if e != nil {
		b.Fatal(e)
	}
	a := &app{dir: b.TempDir()}
	if e = a.putFrame("demo", expected); e != nil {
		b.Fatal(e)
	}
	out := make([]byte, len(expected))
	for _, mode := range []string{"reprocesar", "archivo", "memoria"} {
		b.Run(mode, func(b *testing.B) {
			b.ReportAllocs()
			for n := 0; n < b.N; n++ {
				var frame []byte
				var err error
				switch mode {
				case "reprocesar":
					_, _, frame, err = imagen.RenderWithInk(src, opt)
				case "archivo":
					frame, err = os.ReadFile(a.asset("demo", ".bin"))
				case "memoria":
					a.Lock()
					frame, err = a.ink("demo")
					a.Unlock()
				}
				if err != nil || copy(out, frame) != len(expected) {
					b.Fatal("invalid frame")
				}
			}
			b.StopTimer()
			if !bytes.Equal(out, expected) {
				b.Fatal("trama distinta")
			}
		})
	}
}
func TestCrashDuringConcurrentRequest(t *testing.T) {
	a := fixture(t)
	must(t, a.configure(true))
	act(t, a, command{Action: "refresh"}, "")
	must(t, a.dispatch(time.Now(), func(b []byte) error {
		act(t, a, command{Action: "next"}, "")
		after := &app{dir: a.dir}
		must(t, after.load())
		if !after.data.Fault {
			t.Fatal("concurrent action lost interrupt marker")
		}
		must(t, after.dispatch(time.Now().Add(time.Hour), func([]byte) error { t.Fatal("implicit retry"); return nil }))
		return nil
	}))
}
func TestMissingFrameStopsPlayback(t *testing.T) {
	a := fixture(t)
	must(t, a.configure(true))
	a.cache.clear("a")
	act(t, a, command{Action: "play"}, "")
	act(t, a, command{Action: "refresh"}, "")
	if a.dispatch(time.Now(), nil) == nil {
		t.Fatal("missing frame ignored")
	}
	if !a.data.Fault || a.data.Pending != "" || a.data.State.Playing {
		t.Fatal("would retry missing frame")
	}
}
func TestResendRepairsMissingFrame(t *testing.T) {
	a := fixture(t)
	p := a.data.State.Photos[0]
	a.data.State.Photos[0].Favorite = true
	for i := 0; i < 2; i++ {
		must(t, a.add(p, []byte{1}, []byte{1}, make([]byte, frameBytes)))
		if !a.complete(p.ID) || len(a.data.State.Photos) != 3 || !a.data.State.Photos[0].Favorite {
			t.Fatal("repaired photo duplicated, missing or favorite lost")
		}
		must(t, os.Remove(a.asset(p.ID, ".bin")))
	}
}
