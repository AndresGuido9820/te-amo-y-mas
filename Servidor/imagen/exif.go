package imagen

import (
	"bytes"
	"encoding/binary"
)

// Read just the orientation from JPEG APP1 or PNG eXIf. Malformed metadata
// is ignored. No thumbnails, GPS, or other private fields are retained.
func orientation(src []byte, kind string) int {
	if kind == "jpeg" && len(src) >= 2 {
		p := src[2:]
		for len(p) > 0 && p[0] == 0xff {
			for len(p) > 0 && p[0] == 0xff {
				p = p[1:]
			}
			if len(p) < 3 || p[0] == 0xda || p[0] == 0xd9 {
				break
			}
			n := int(binary.BigEndian.Uint16(p[1:]))
			if n < 2 || n >= len(p) {
				break
			}
			segment := p[3 : n+1]
			if p[0] == 0xe1 && bytes.HasPrefix(segment, []byte("Exif\x00\x00")) {
				return tiffOrientation(segment[6:])
			}
			p = p[n+1:]
		}
	}
	if kind == "png" && len(src) >= 8 {
		for p := src[8:]; len(p) >= 12; {
			n := int64(binary.BigEndian.Uint32(p))
			if n > int64(len(p)-12) {
				break
			}
			if string(p[4:8]) == "eXIf" {
				return tiffOrientation(p[8 : 8+n])
			}
			p = p[12+n:]
		}
	}
	return 1
}

func tiffOrientation(p []byte) int {
	if len(p) < 8 {
		return 1
	}
	var order binary.ByteOrder
	switch string(p[:2]) {
	case "II":
		order = binary.LittleEndian
	case "MM":
		order = binary.BigEndian
	default:
		return 1
	}
	if order.Uint16(p[2:]) != 42 {
		return 1
	}
	i := int64(order.Uint32(p[4:]))
	if i < 8 || i > int64(len(p)-2) {
		return 1
	}
	count := int(order.Uint16(p[i:]))
	tags := p[i+2:]
	for ; count > 0 && len(tags) >= 12; count-- {
		if order.Uint16(tags) == 274 && order.Uint16(tags[2:]) == 3 && order.Uint32(tags[4:]) == 1 {
			v := int(order.Uint16(tags[8:]))
			if v >= 1 && v <= 8 {
				return v
			}
		}
		tags = tags[12:]
	}
	return 1
}
