package imagen

import (
	"bytes"
	"encoding/binary"
	"image"
	"image/color"
	"image/draw"
	"image/jpeg"
	"image/png"
	"math"
	"os"
	"path/filepath"
	"testing"
)

func quadrants() *image.RGBA {
	s := image.NewRGBA(image.Rect(0, 0, 100, 100))
	for j, v := range []uint8{10, 60, 120, 210} {
		x, y := 50*(j%2), 50*(j/2)
		draw.Draw(s, image.Rect(x, y, x+50, y+50), image.NewUniform(color.Gray{Y: v}), image.Point{}, draw.Src)
	}
	return s
}
func pack(t testing.TB, s image.Image) []byte {
	t.Helper()
	var b bytes.Buffer
	if err := jpeg.Encode(&b, s, &jpeg.Options{Quality: 90}); err != nil {
		t.Fatal(err)
	}
	return b.Bytes()
}

func TestExifAndClockwise(t *testing.T) {
	src := quadrants()
	expected := [][4]byte{{10, 60, 120, 210}, {60, 10, 210, 120}, {210, 120, 60, 10}, {120, 210, 10, 60}, {10, 120, 60, 210}, {120, 10, 210, 60}, {210, 60, 120, 10}, {60, 210, 10, 120}}
	for i, v := range expected {
		for rot := 0; rot < 360; rot += 90 {
			p := scale(src, i+1, Options{Fit: "cover", X: .5, Y: .5, Rotate: rot})
			got := [4]byte{p.RGBAAt(50, 50).R, p.RGBAAt(590, 50).R, p.RGBAAt(50, 334).R, p.RGBAAt(590, 334).R}
			if got != v {
				t.Fatalf("orientation %d, rot %d: %v, want %v", i+1, rot, got, v)
			}
			v = [4]byte{v[2], v[0], v[3], v[1]}
		}
	}
}
func TestExifTagAndMetadata(t *testing.T) {
	in := pack(t, quadrants())
	for _, order := range []binary.ByteOrder{binary.LittleEndian, binary.BigEndian} {
		data := make([]byte, 26)
		copy(data, "II")
		if order == binary.BigEndian {
			copy(data, "MM")
		}
		order.PutUint16(data[2:], 42)
		order.PutUint32(data[4:], 8)
		order.PutUint16(data[8:], 1)
		order.PutUint16(data[10:], 274)
		order.PutUint16(data[12:], 3)
		order.PutUint32(data[14:], 1)
		order.PutUint16(data[18:], 6)
		tag := append([]byte("Exif\x00\x00"), data...)
		raw := append([]byte{255, 216, 255, 225, 0, byte(len(tag) + 2)}, tag...)
		raw = append(raw, in[2:]...)
		for i := 0; i < 100; i++ {
			orientation(raw[:i], "jpeg")
			orientation(raw[:i], "png")
		}
		if orientation(raw, "jpeg") != 6 {
			t.Fatal("EXIF JPEG")
		}
		pngTag := make([]byte, 8+12+len(data))
		binary.BigEndian.PutUint32(pngTag[8:], uint32(len(data)))
		copy(pngTag[12:], "eXIf")
		copy(pngTag[16:], data)
		if orientation(pngTag, "png") != 6 {
			t.Fatal("EXIF PNG")
		}
		full, small, err := Render(raw, Options{Fit: "cover", X: .5, Y: .5})
		if err != nil {
			t.Fatal(err)
		}
		for _, b := range [][]byte{full, small} {
			if bytes.Contains(b, []byte("Exif")) {
				t.Fatal("EXIF leaked")
			}
			im, err := jpeg.Decode(bytes.NewReader(b))
			if err != nil {
				t.Fatal(err)
			}
			r, _, _, _ := im.At(20, 20).RGBA()
			if lo := r >> 8; lo < 114 || lo > 126 {
				t.Fatalf("rotated JPEG: %d", lo)
			}
		}
	}
}
func TestFitAndTransparency(t *testing.T) {
	for _, pos := range []float64{0, .5, 1} {
		src := quadrants()
		x := int(pos * 256)
		out := scale(src, 1, Options{Fit: "contain", X: pos})
		if out.RGBAAt(x, 0).R != 10 || out.RGBAAt(x+383, 383).R != 210 {
			t.Fatalf("margins %.1f", pos)
		}
		if x > 0 && out.RGBAAt(x-1, 0).R != 255 {
			t.Fatal("left")
		}
		if x < 256 && out.RGBAAt(x+384, 0).R != 255 {
			t.Fatal("right")
		}
	}
	for _, pos := range []float64{0, 1} {
		out := scale(quadrants(), 1, Options{Fit: "cover", Y: pos})
		want := byte(10)
		if pos == 1 {
			want = 120
		}
		if out.RGBAAt(10, 176).R != want {
			t.Fatalf("offset %.1f", pos)
		}
	}
	alpha := image.NewNRGBA(image.Rect(0, 0, 2, 3))
	var b bytes.Buffer
	if err := png.Encode(&b, alpha); err != nil {
		t.Fatal(err)
	}
	full, _, err := Render(b.Bytes(), Options{Fit: "cover"})
	if err != nil {
		t.Fatal(err)
	}
	out, err := jpeg.Decode(bytes.NewReader(full))
	if err != nil {
		t.Fatal(err)
	}
	r, _, _, _ := out.At(0, 0).RGBA()
	if r < 65000 {
		t.Fatal("transparency")
	}
}
func TestReject(t *testing.T) {
	src := pack(t, quadrants())
	for _, opt := range []Options{{X: math.NaN()}, {Y: 1.1}, {Rotate: 30}, {Rotate: 360}, {Tone: "oops"}, {Fit: "foo"}} {
		if _, _, err := Render(src, opt); err == nil {
			t.Fatal(opt)
		}
	}
	var wide bytes.Buffer
	if err := png.Encode(&wide, image.NewGray(image.Rect(0, 0, 20000, 1))); err != nil {
		t.Fatal(err)
	}
	for i, data := range [][]byte{nil, []byte("bad"), src[:len(src)/2], make([]byte, MaxBytes+1), wide.Bytes()} {
		if _, _, err := Render(data, Options{}); err == nil {
			t.Fatalf("accepted %d", i)
		}
	}
}
func scene(n, w, h int) *image.RGBA {
	src := image.NewRGBA(image.Rect(0, 0, w, h))
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			u, v := x*256/w, y*256/h
			r, g, b := 0, 0, 0
			switch n {
			case 0:
				r, g, b = 46+v/3, 90+v/2, 118+v/3
				if (u-128)*(u-128)*2+(v-102)*(v-102) < 5200 {
					r, g, b = 229-u/4, 172-u/4, 128-u/4
				}
				if v < 65 && (u-130)*(u-130)+(v-80)*(v-80) < 3300 || v >= 168 && (u-128)*(u-128)+(v-246)*(v-246) < 7800 {
					r, g, b = 44, 39, 60
				}
			case 1:
				r, g, b = 109+v/2, 115+v/2, 220-v/3
				if (u-172)*(u-172)+(v-66)*(v-66) < 720 {
					r, g, b = 239, 197, 44
				}
				if v > 87+(u%90-45)*(u%90-45)/32 {
					r, g, b = 162-v/2, 101+u/4, 80
				}
				if v > 192 {
					r, g, b = 52, 131+(v%8)*4, 167
				}
			case 2:
				r, g, b = 10+v/10, 18+v/7, 32+v/6
				if v < 120 && ((u*37+v*31)^u)%1433 == 0 {
					r, g, b = 226, 222, 190
				}
				if v > 160-u%47 && (u%19) < 8 && v%14 < 5 {
					r, g, b = 210, 153, 74
				}
			}
			src.SetRGBA(x, y, color.RGBA{byte(r), byte(g), byte(b), 255})
		}
	}
	return src
}
func TestStudio(t *testing.T) {
	for j, name := range []string{"retrato", "paisaje", "noche"} {
		w, h := 1600, 960
		if j == 0 {
			w, h = h, w
		}
		src := pack(t, scene(j, w, h))
		var prev []byte
		for _, tone := range []string{"color", "mono", "paper"} {
			full, small, err := Render(src, Options{Fit: "cover", X: .5, Y: .5, Tone: tone})
			if err != nil || (tone == "mono" && bytes.Equal(prev, full)) {
				t.Fatalf("%s %s: %v", name, tone, err)
			}
			prev = full
			for i, buf := range [][]byte{full, small} {
				cfg, err := jpeg.DecodeConfig(bytes.NewReader(buf))
				if err != nil || cfg.Width != []int{640, 240}[i] || cfg.Height != []int{384, 144}[i] {
					t.Fatal(cfg, err)
				}
			}
			t.Logf("%s %s: %d + %d bytes", name, tone, len(full), len(small))
			if path := os.Getenv("MARCO_TEST_OUT"); path != "" {
				if err := os.WriteFile(filepath.Join(path, name+"-"+tone+".jpg"), full, 0600); err != nil {
					t.Fatal(err)
				}
			}
		}
	}
}
func TestTone(t *testing.T) {
	for _, tone := range []string{"mono", "paper"} {
		im := scene(1, Width, Height)
		quantize(im, tone == "mono", true, nil)
		for p := im.Pix; len(p) >= 4; p = p[4:] {
			if tone == "mono" {
				if p[0] != p[1] || p[1] != p[2] {
					t.Fatal("not mono")
				}
			} else {
				found := false
				for _, c := range [3][3]byte{{0, 0, 0}, {255, 255, 255}, {255, 0, 0}} {
					if [3]byte(p[:3]) == c {
						found = true
					}
				}
				if !found {
					t.Fatal("palette")
				}
			}
		}
	}
}
func BenchmarkRender(b *testing.B) {
	in := pack(b, scene(1, 1600, 960))
	for _, tone := range []string{"color", "mono", "paper"} {
		b.Run(tone, func(b *testing.B) {
			b.ReportAllocs()
			for i := 0; i < b.N; i++ {
				if _, _, err := Render(in, Options{Fit: "cover", X: .5, Y: .5, Tone: tone}); err != nil {
					b.Fatal(err)
				}
			}
		})
	}
}
func BenchmarkThumb(b *testing.B) {
	// Both branches return exactly the same bytes, including JPEG rounding.
	// Compare regenerating from a scaled in-memory RGBA with reading from warm storage.
	frame := scene(1, Width, Height)
	cached, err := encode(thumb(frame), 80)
	if err != nil {
		b.Fatal(err)
	}
	file := filepath.Join(b.TempDir(), "thumb.jpg")
	if err = os.WriteFile(file, cached, 0600); err != nil {
		b.Fatal(err)
	}
	for _, name := range []string{"regenerar_RGBA", "leer_JPEG"} {
		b.Run(name, func(b *testing.B) {
			b.ReportAllocs()
			var data []byte
			for i := 0; i < b.N; i++ {
				if name == "leer_JPEG" {
					data, err = os.ReadFile(file)
				} else {
					data, err = encode(thumb(frame), 80)
				}
				if err != nil {
					b.Fatal(err)
				}
			}
			b.StopTimer()
			if !bytes.Equal(cached, data) {
				b.Fatal("different bytes")
			}
		})
	}
}
func TestFastPath(t *testing.T) {
	for _, scaleFactor := range []int{1, 2} {
		in := scene(1, Width*scaleFactor, Height*scaleFactor)
		for _, fit := range []string{"cover", "contain"} {
			opt := Options{X: .12, Y: .84, Fit: fit}
			if !bytes.Equal(scale(in, 1, opt).Pix, resample(in, 1, opt).Pix) {
				t.Fatalf("fast path differs for %dx %s", scaleFactor, fit)
			}
		}
	}
}

func BenchmarkResize(b *testing.B) {
	in := scene(1, Width*2, Height*2)
	for _, name := range []string{"bilineal", "mitad"} {
		b.Run(name, func(b *testing.B) {
			b.ReportAllocs()
			for i := 0; i < b.N; i++ {
				if name == "bilineal" {
					resample(in, 1, Options{Fit: "cover", X: .5, Y: .5})
				} else {
					half(in)
				}
			}
		})
	}
}
