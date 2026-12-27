package imagen

import (
	"bytes"
	"image"
	"image/color"
	"image/draw"
	"image/png"
	"testing"
)

func TestWaveOrder(t *testing.T) {
	// Independently known sequence, alternating byte nibbles and scanlines.
	colors := [3]color.RGBA{{0, 0, 0, 255}, {255, 255, 255, 255}, {255, 0, 0, 255}}
	in := image.NewRGBA(image.Rect(0, 0, 640, 384))
	for y := 0; y < 384; y++ {
		for x := 0; x < 640; x++ {
			in.SetRGBA(x, y, colors[(x+y)%3])
		}
	}
	var b bytes.Buffer
	if err := png.Encode(&b, in); err != nil {
		t.Fatal(err)
	}
	_, _, buf, err := RenderWithInk(b.Bytes(), Options{Tone: "paper"})
	if err != nil || len(buf) != 122880 {
		t.Fatal(len(buf), err)
	}
	if !bytes.Equal(buf[:3], []byte{0x03, 0x40, 0x34}) || !bytes.Equal(buf[320:323], []byte{0x34, 0x03, 0x40}) {
		t.Fatal("nibble or row order")
	}
	pngBytes, err := Preview(buf)
	if err != nil {
		t.Fatal(err)
	}
	out, err := png.Decode(bytes.NewReader(pngBytes))
	if err != nil || out.Bounds() != in.Bounds() {
		t.Fatal(err)
	}
	for y := 0; y < 384; y++ {
		for x := 0; x < 640; x++ {
			if in.RGBAAt(x, y) != color.RGBAModel.Convert(out.At(x, y)).(color.RGBA) {
				t.Fatalf("pixel %d,%d", x, y)
			}
		}
	}
}
func TestInkProfiles(t *testing.T) {
	in := image.NewRGBA(image.Rect(0, 0, 640, 384))
	for i, c := range []color.Color{color.Black, color.White, color.RGBA{255, 0, 0, 255}, color.Gray{128}} {
		draw.Draw(in, image.Rect(i*160, 0, (i+1)*160, 384), image.NewUniform(c), image.Point{}, draw.Src)
	}
	src := pack(t, in)
	var colorInk []byte
	for _, tone := range []string{"color", "mono", "paper"} {
		_, _, a, err := RenderWithInk(src, Options{Tone: tone})
		if err != nil {
			t.Fatal(err)
		}
		b, err := Ink(src, tone == "mono")
		if err != nil || !bytes.Equal(a, b) {
			t.Fatal("Ink mismatch", tone, err)
		}
		if tone == "color" {
			colorInk = a
		}
		if tone == "paper" && !bytes.Equal(colorInk, a) {
			t.Fatal("different color and paper pigments")
		}
		for y := 0; y < 384; y++ {
			row := a[320*y : 320*(y+1)]
			if row[30] != 0x00 || row[120] != 0x33 {
				t.Fatal("wrong dark/light pigments")
			}
			if tone != "mono" && row[200] != 0x44 {
				t.Fatal("missing red")
			}
			if tone == "mono" {
				for _, n := range row {
					if n&15 == 4 || n>>4 == 4 {
						t.Fatal("red in mono")
					}
				}
			}
		}
	}
}
func TestInvalidInk(t *testing.T) {
	for _, s := range [][]byte{nil, pack(t, quadrants()), pack(t, scene(2, 800, 480)), pack(t, scene(1, 640, 384))[:720]} {
		if _, err := Ink(s, false); err == nil {
			t.Fatal("expected rejection")
		}
	}
	for _, n := range []int{0, 122879, 122881} {
		if _, err := Preview(make([]byte, n)); err == nil {
			t.Fatal("invalid length")
		}
	}
	buf := make([]byte, 122880)
	for _, code := range []byte{1, 2, 5, 8, 15, 0x10, 0x40 | 0x0e} {
		buf[len(buf)-1] = code
		if _, err := Preview(buf); err == nil {
			t.Fatal("invalid pigment")
		}
	}
}
func BenchmarkInk(b *testing.B) {
	src := pack(b, scene(0, 640, 384))
	ink, err := Ink(src, false)
	if err != nil {
		b.Fatal(err)
	}
	b.Run("JPEG_a_tinta", func(b *testing.B) {
		for i := 0; i < b.N; i++ {
			if _, err := Ink(src, false); err != nil {
				b.Fatal(err)
			}
		}
	})
	b.Run("tinta_a_PNG", func(b *testing.B) {
		for i := 0; i < b.N; i++ {
			if _, err := Preview(ink); err != nil {
				b.Fatal(err)
			}
		}
	})
}
func TestBoldPreservesNeutrals(t *testing.T) {
	im := image.NewRGBA(image.Rect(0, 0, 640, 384))
	for i, c := range []color.RGBA{{72, 72, 72, 255}, {245, 245, 245, 255}, {212, 125, 55, 255}, {128, 128, 128, 255}} {
		draw.Draw(im, image.Rect(160*i, 0, 160*(i+1), 384), image.NewUniform(c), image.Point{}, draw.Src)
	}
	var src bytes.Buffer
	if err := png.Encode(&src, im); err != nil {
		t.Fatal(err)
	}
	_, _, ink, e := RenderWithInk(src.Bytes(), Options{Tone: "bold"})
	if e != nil {
		t.Fatal(e)
	}
	for i, n := range ink {
		switch (i % 320) / 80 {
		case 0:
			if n != 0 {
				t.Fatal("black should be solid")
			}
		case 1:
			if n != 0x33 {
				t.Fatal("white must stay white")
			}
		case 2:
			if n != 0x44 {
				t.Fatal("warm red should have full coverage")
			}
		case 3:
			if n&15 == 4 || n>>4 == 4 {
				t.Fatal("neutral turned red")
			}
		}
	}
}
