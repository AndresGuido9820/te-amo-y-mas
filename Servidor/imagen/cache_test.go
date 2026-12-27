package imagen

import (
	"bytes"
	"image/jpeg"
	"os"
	"testing"
)

// Same 122880 output bytes in all three paths. No gallery JPEG or thumbnail generation.
func BenchmarkSoloTinta(b *testing.B) {
	src, err := os.ReadFile("web/assets/demo.jpg")
	if os.IsNotExist(err) {
		src, err = os.ReadFile("../web/assets/demo.jpg")
	}
	if err != nil {
		b.Fatal(err)
	}
	options := Options{Fit: "cover", X: 0.5, Y: 0.5, Tone: "color"}
	_, _, want, err := RenderWithInk(src, options)
	if err != nil {
		b.Fatal(err)
	}
	frame := make([]byte, InkBytes)
	b.ResetTimer()
	for i := range b.N {
		im, e := jpeg.Decode(bytes.NewReader(src))
		if e != nil {
			b.Fatal(e)
		}
		dst := scale(im, orientation(src, "jpeg"), options)
		quantize(dst, false, false, frame)
		if i == 0 && !bytes.Equal(want, frame) {
			b.Fatal("La tinta difiere del render inicial")
		}
	}
	if !bytes.Equal(frame, want) {
		b.Fatal("La tinta final difiere")
	}
}
