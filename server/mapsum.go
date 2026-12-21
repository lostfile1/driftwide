package main

// Map summaries: what the minimap needs to know about a chunk that differs
// from the world seed, so the map shows what people have built and how
// they've reshaped the land, even beyond the area your game has loaded.
//
// Per chunk, at 4 m resolution (8 × 8 cells, 9 × 9 ground points):
//   - built: the colour of the highest piece in each cell (0 = nothing)
//   - height: ground offset at each point, in 25 cm steps (signed byte)
//   - paint: ground material at each point (0 = natural)
//
// Summaries are cached, dropped whenever the chunk changes, and only made
// for charted chunks (nothing else can have been changed).

import (
	"compress/gzip"
	"encoding/base64"
	"encoding/json"
	"io"
	"os"
)

type mapSum struct {
	built  []byte // 64, or nil when nothing is built
	height []byte // 81 (int8 as bytes), or nil when the ground is as generated
	paint  []byte // 81, or nil
}

const mapSumCache = 100000

func summarise(d *ChunkData) *mapSum {
	if d == nil {
		return nil
	}
	s := &mapSum{}
	if len(d.Pieces) > 0 {
		s.built = make([]byte, 64)
		top := make([]float32, 64)
		for _, p := range d.Pieces {
			i, j := int(p.P[0]/4), int(p.P[2]/4)
			if i < 0 || j < 0 || i > 7 || j > 7 {
				continue
			}
			k := j*8 + i
			if s.built[k] == 0 || p.P[1] >= top[k] {
				s.built[k] = byte(p.C%250) + 1
				top[k] = p.P[1]
			}
		}
	}
	if t := d.Terrain; t != nil && !t.empty() {
		hs, ps := make([]byte, 81), make([]byte, 81)
		anyH, anyP := false, false
		for j := 0; j < 9; j++ {
			for i := 0; i < 9; i++ {
				v := (j*2)*17 + i*2
				h := int(t.H[v]) / 25
				if h > 127 {
					h = 127
				} else if h < -127 {
					h = -127
				}
				hs[j*9+i] = byte(int8(h))
				ps[j*9+i] = byte(t.P[v])
				anyH = anyH || h != 0
				anyP = anyP || t.P[v] != 0
			}
		}
		if anyH {
			s.height = hs
		}
		if anyP {
			s.paint = ps
		}
	}
	if s.built == nil && s.height == nil && s.paint == nil {
		return nil
	}
	return s
}

// mapSummary: the chunk's summary, or nil if it's exactly as generated.
func (s *Store) mapSummary(cx, cy int64) *mapSum {
	k := ckey(cx, cy)
	if sum, ok := s.sums[k]; ok {
		return sum
	}
	var sum *mapSum
	if d, ok := s.cache[k]; ok {
		sum = summarise(d)
	} else if s.charted.Has(cx, cy) {
		// peek at the file without pulling the chunk into the cache
		if f, err := os.Open(s.chunkPath(cx, cy)); err == nil {
			if zr, zerr := gzip.NewReader(f); zerr == nil {
				d := &ChunkData{}
				if raw, rerr := io.ReadAll(io.LimitReader(zr, 8<<20)); rerr == nil && json.Unmarshal(raw, d) == nil {
					sum = summarise(d)
				}
				zr.Close()
			}
			f.Close()
		}
	}
	if len(s.sums) >= mapSumCache {
		n := 0
		for kk := range s.sums { // drop a slice of them; they're cheap to remake
			delete(s.sums, kk)
			if n++; n > mapSumCache/8 {
				break
			}
		}
	}
	s.sums[k] = sum
	return sum
}

// mapChanges: the "changes" list for a map reply: [dx, dy, built, height,
// paint] for each changed chunk around (cx, cy), as offsets from it, the
// byte arrays in base64 ("" when that part is unchanged).
func (h *Hub) mapChanges(cx, cy, r int64) [][5]any {
	out := [][5]any{}
	if r > 24 {
		r = 24 // the minimap asks for 16; keep the reply small
	}
	enc := func(b []byte) string {
		if b == nil {
			return ""
		}
		return base64.StdEncoding.EncodeToString(b)
	}
	for j := int64(0); j <= 2*r; j++ {
		for i := int64(0); i <= 2*r; i++ {
			if sum := h.store.mapSummary(cx-r+i, cy-r+j); sum != nil {
				out = append(out, [5]any{i - r, j - r, enc(sum.built), enc(sum.height), enc(sum.paint)})
			}
		}
	}
	return out
}
