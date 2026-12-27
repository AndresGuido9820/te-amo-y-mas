package imagen

import (
	"bytes"
	"errors"
	"image"
	"image/color"
	"image/jpeg"
	"image/png"
)

// The Waveshare 7.5" B V1 epd7in5bc controller receives two pixels per byte,
// upper nibble first. See the display function in the manufacturer's driver.
const (
	InkBytes      = Width * Height / 2
	black    byte = 0
	white    byte = 3
	red      byte = 4
)

var bayer = [16]int{0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5}

func pigment(r, g, b, t int, mono bool) byte {
	y := (77*r + 150*g + 29*b + 128) >> 8
	if !mono {
		// Ignore low chroma in neutral colours and allow deep reds to reach
		// full coverage. Compensate for the luminance already carried by red.
		a := max(0, min(255, (r-max(g, b)-48)*255/160))
		if t < a {
			return red
		}
		y += (179*a + 128) >> 8
	}
	if t < y {
		return white
	}
	return black
}

// quantize is shared by the JPEG preview and the physical display encoder.
// If preview is true it replaces the RGB pixels with the selected pigments.
func quantize(im *image.RGBA, mono, preview bool, packed []byte) {
	for y := 0; y < Height; y++ {
		row := im.Pix[y*im.Stride : y*im.Stride+Width*4]
		for x := 0; x < Width; x++ {
			p := row[x*4 : x*4+4]
			t := 8 + 16*bayer[(y&3)*4+(x&3)]
			c := pigment(int(p[0]), int(p[1]), int(p[2]), t, mono)
			if packed != nil {
				j := (y*Width + x) >> 1
				if x&1 == 0 {
					packed[j] = c << 4
				} else {
					packed[j] |= c
				}
			}
			if preview {
				switch c {
				case black:
					p[0], p[1], p[2] = 0, 0, 0
				case white:
					p[0], p[1], p[2] = 255, 255, 255
				case red:
					p[0], p[1], p[2] = 255, 0, 0
				}
			}
		}
	}
}

// Ink converts an already oriented, display-sized JPEG to a packed frame.
// It never touches GPIO or SPI. Reject any size mismatch before allocating.
func Ink(src []byte, mono bool) ([]byte, error) {
	if len(src) == 0 || len(src) > MaxBytes {
		return nil, errors.New("tamaño de foto no válido")
	}
	cfg, err := jpeg.DecodeConfig(bytes.NewReader(src))
	if err != nil || cfg.Width != Width || cfg.Height != Height {
		return nil, errors.New("el panel requiere un JPEG de 640×384")
	}
	frame, err := jpeg.Decode(bytes.NewReader(src))
	if err != nil {
		return nil, errors.New("JPEG de panel incompleto")
	}
	packed := make([]byte, InkBytes)
	quantize(rgba(frame), mono, false, packed)
	return packed, nil
}

// Preview losslessly reconstructs the panel pixels in the exact order sent.
// Only controller codes 0, 3 and 4 are accepted.
func Preview(ink []byte) ([]byte, error) {
	if len(ink) != InkBytes {
		return nil, errors.New("trama de pantalla incompleta")
	}
	const invalid = 255
	lut := [16]byte{0, invalid, invalid, 1, 2, invalid, invalid, invalid, invalid, invalid, invalid, invalid, invalid, invalid, invalid, invalid}
	im := image.NewPaletted(image.Rect(0, 0, Width, Height), color.Palette{color.Black, color.White, color.RGBA{255, 0, 0, 255}})
	for i, p := range ink {
		hi, lo := lut[p>>4], lut[p&15]
		if hi == invalid || lo == invalid {
			return nil, errors.New("pigmento desconocido")
		}
		im.Pix[2*i], im.Pix[2*i+1] = hi, lo
	}
	var out bytes.Buffer
	enc := png.Encoder{CompressionLevel: png.BestSpeed}
	if err := enc.Encode(&out, im); err != nil {
		return nil, err
	}
	return out.Bytes(), nil
}

// boost expands luma and red coverage before the standard ordered screen.
// Neutral subjects remain neutral, including the white margins in contain mode.
func boost(im *image.RGBA) {
	for i := 0; i < len(im.Pix); i += 4 {
		p := im.Pix[i : i+3]
		r, g, b := int(p[0]), int(p[1]), int(p[2])
		y := (77*r + 150*g + 29*b + 128) >> 8
		base := max(0, min(255, (3*y-216)/2))
		sat := max(0, min(255, 2*(r-max(g, b))-55))
		p[0] = byte(min(255, base+sat))
		p[1] = byte(max(0, base-sat))
		p[2] = p[1]
	}
}
