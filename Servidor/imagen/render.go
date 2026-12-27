// Package imagen prepares photos and packed frames for the 640×384 epd7in5bc.
package imagen

import (
	"bytes"
	"errors"
	"image"
	"image/draw"
	"image/jpeg"
	_ "image/png"
	"math"
)

const (
	Width       = 640
	Height      = 384
	ThumbWidth  = 240
	ThumbHeight = 144
	MaxBytes    = 16 << 20
	MaxPixels   = 16_000_000
)

type Options struct {
	Fit    string  `json:"fit"`
	Rotate int     `json:"rotate"`
	X      float64 `json:"x"`
	Y      float64 `json:"y"`
	Tone   string  `json:"tone"`
}

// Render applies EXIF orientation, then clockwise rotation and CSS-like positioning.
// Set X and Y to 0.5 for centering. Results are new JPEGs with no source metadata.
func Render(src []byte, opt Options) (jpegData, thumbnail []byte, err error) {
	jpegData, thumbnail, _, err = RenderWithInk(src, opt)
	return jpegData, thumbnail, err
}

// RenderWithInk also returns the packed display frame before JPEG compression.
// Color keeps RGB in the gallery while sending the same pigments as paper.
func RenderWithInk(src []byte, opt Options) (jpegData, thumbnail, ink []byte, err error) {
	if len(src) == 0 || len(src) > MaxBytes {
		return nil, nil, nil, errors.New("la foto está vacía o supera 16 MiB")
	}
	if opt.Fit == "" {
		opt.Fit = "cover"
	}
	if opt.Tone == "" {
		opt.Tone = "color"
	}
	if opt.Rotate < 0 || opt.Rotate > 270 || opt.Rotate%90 != 0 ||
		!(opt.X >= 0 && opt.X <= 1 && opt.Y >= 0 && opt.Y <= 1) ||
		(opt.Fit != "cover" && opt.Fit != "contain") ||
		(opt.Tone != "color" && opt.Tone != "mono" && opt.Tone != "paper" && opt.Tone != "bold") {
		return nil, nil, nil, errors.New("opciones de imagen no válidas")
	}
	cfg, kind, err := image.DecodeConfig(bytes.NewReader(src))
	if err != nil || (kind != "jpeg" && kind != "png") {
		return nil, nil, nil, errors.New("selecciona una foto JPEG o PNG válida")
	}
	if cfg.Width < 1 || cfg.Height < 1 || cfg.Width > 16384 || cfg.Height > 16384 || cfg.Width > MaxPixels/cfg.Height {
		return nil, nil, nil, errors.New("reduce la foto a 16 megapíxeles o menos")
	}
	source, _, err := image.Decode(bytes.NewReader(src))
	if err != nil {
		return nil, nil, nil, errors.New("no se pudo decodificar la foto")
	}
	dst := scale(source, orientation(src, kind), opt)
	if opt.Tone == "bold" {
		boost(dst)
	}
	ink = make([]byte, InkBytes)
	quantize(dst, opt.Tone == "mono", opt.Tone != "color", ink)
	big, err := encode(dst, 90)
	if err != nil {
		return nil, nil, nil, err
	}
	small, err := encode(thumb(dst), 80)
	if err != nil {
		return nil, nil, nil, err
	}
	return big, small, ink, nil
}

func encode(src *image.RGBA, q int) ([]byte, error) {
	var b bytes.Buffer
	b.Grow(src.Rect.Dx() * src.Rect.Dy() / 5)
	if err := jpeg.Encode(&b, src, &jpeg.Options{Quality: q}); err != nil {
		return nil, err
	}
	return b.Bytes(), nil
}

type tap struct{ a, b, w int }

// Precompute both axes. A negative offset marks a margin in contain mode.
func axis(out, n, stride int, zoom, position float64, flip bool) []tap {
	m := make([]tap, out)
	offset := (float64(out) - float64(n)*zoom) * position
	for i := range m {
		p := (float64(i) + .5 - offset) / zoom
		if p < 0 || p >= float64(n) {
			m[i].a = -1
			continue
		}
		if flip {
			p = float64(n) - p
		}
		p = max(0, min(p-.5, float64(n-1)))
		x := int(p)
		m[i] = tap{x * stride, min(x+1, n-1) * stride, int((p-float64(x))*256 + .5)}
	}
	return m
}

// Existing RGBA decoders and the optimized stdlib YCbCr path avoid an
// allocation per pixel. Blend transparency onto white before interpolation.
func rgba(src image.Image) *image.RGBA {
	if p, ok := src.(*image.RGBA); ok && p.Opaque() {
		return p
	}
	b := src.Bounds()
	dst := image.NewRGBA(image.Rect(0, 0, b.Dx(), b.Dy()))
	if _, ok := src.(*image.YCbCr); ok {
		draw.Draw(dst, dst.Rect, src, b.Min, draw.Src)
	} else {
		draw.Draw(dst, dst.Rect, image.White, image.Point{}, draw.Src)
		draw.Draw(dst, dst.Rect, src, b.Min, draw.Over)
	}
	return dst
}

func scale(source image.Image, exif int, opt Options) *image.RGBA {
	s := rgba(source)
	if exif == 1 && opt.Rotate == 0 {
		switch s.Rect.Size() {
		case image.Pt(Width, Height):
			return s
		case image.Pt(2*Width, 2*Height):
			return half(s)
		}
	}
	return resample(s, exif, opt)
}

// At an exact 2:1 reduction, bilinear interpolation is a 2×2 average.
// Integer rounding is identical to resample, without extra coefficient tables.
func half(s *image.RGBA) *image.RGBA {
	out := image.NewRGBA(image.Rect(0, 0, Width, Height))
	for y := 0; y < Height; y++ {
		top := s.Pix[y*2*s.Stride : y*2*s.Stride+8*Width]
		bot := s.Pix[(y*2+1)*s.Stride : (y*2+1)*s.Stride+8*Width]
		row := out.Pix[y*out.Stride : (y+1)*out.Stride]
		for len(row) >= 4 {
			row[0] = byte((int(top[0]) + int(top[4]) + int(bot[0]) + int(bot[4]) + 2) >> 2)
			row[1] = byte((int(top[1]) + int(top[5]) + int(bot[1]) + int(bot[5]) + 2) >> 2)
			row[2] = byte((int(top[2]) + int(top[6]) + int(bot[2]) + int(bot[6]) + 2) >> 2)
			row[3] = 255
			top, bot, row = top[8:], bot[8:], row[4:]
		}
	}
	return out
}

func resample(s *image.RGBA, exif int, opt Options) *image.RGBA {
	sw, sh, sx, sy := s.Rect.Dx(), s.Rect.Dy(), 4, s.Stride
	transpose := exif >= 5
	flipX := exif == 2 || exif == 3 || exif == 6 || exif == 7
	flipY := exif == 3 || exif == 4 || exif == 7 || exif == 8
	for r := opt.Rotate; r > 0; r -= 90 {
		transpose, flipX, flipY = !transpose, !flipY, flipX
	}
	if transpose {
		sw, sh, sx, sy = sh, sw, sy, sx
	}
	zx, zy := float64(Width)/float64(sw), float64(Height)/float64(sh)
	zoom := math.Max(zx, zy)
	if opt.Fit == "contain" {
		zoom = math.Min(zx, zy)
	}
	xs, ys := axis(Width, sw, sx, zoom, opt.X, flipX), axis(Height, sh, sy, zoom, opt.Y, flipY)
	dst := image.NewRGBA(image.Rect(0, 0, Width, Height))
	if opt.Fit == "contain" {
		draw.Draw(dst, dst.Rect, image.White, image.Point{}, draw.Src)
	}
	in := s.Pix
	for j, y := range ys {
		if y.a < 0 {
			continue
		}
		line := dst.Pix[j*dst.Stride : (j+1)*dst.Stride]
		for i, x := range xs {
			if x.a < 0 {
				continue
			}
			a, b, c, d := y.a+x.a, y.a+x.b, y.b+x.a, y.b+x.b
			p := line[i*4 : i*4+4]
			for k := 0; k < 3; k++ {
				u := int(in[a+k])*(256-x.w) + int(in[b+k])*x.w
				v := int(in[c+k])*(256-x.w) + int(in[d+k])*x.w
				p[k] = byte((u*(256-y.w) + v*y.w + 32768) >> 16)
			}
			p[3] = 255
		}
	}
	return dst
}

// Box average avoids moiré on dithered thumbnails.
func thumb(src *image.RGBA) *image.RGBA {
	dst := image.NewRGBA(image.Rect(0, 0, ThumbWidth, ThumbHeight))
	for y := 0; y < ThumbHeight; y++ {
		top, bottom := y*Height/ThumbHeight, (y+1)*Height/ThumbHeight
		for x := 0; x < ThumbWidth; x++ {
			left, right := x*Width/ThumbWidth, (x+1)*Width/ThumbWidth
			n := (right - left) * (bottom - top)
			r, g, b := n/2, n/2, n/2
			for j := top; j < bottom; j++ {
				row := src.Pix[j*src.Stride+4*left : j*src.Stride+4*right]
				for len(row) >= 4 {
					r += int(row[0])
					g += int(row[1])
					b += int(row[2])
					row = row[4:]
				}
			}
			pos := y*dst.Stride + x*4
			p := dst.Pix[pos : pos+4]
			p[0], p[1], p[2], p[3] = byte(r/n), byte(g/n), byte(b/n), 255
		}
	}
	return dst
}
