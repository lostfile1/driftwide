package main

// Terrain editing
//
// Base terrain is generated on every client, so the server only stores what
// players changed: per chunk, a 17x17 grid of height offsets (centimetres)
// and ground paint, one value per terrain vertex (2 m apart). Vertices on a
// chunk edge are shared with the neighbour, so every edit is written into
// every chunk that contains that vertex; seams can never open up.
//
// Clients compute brush results (they know the base terrain) and send the
// new value for each vertex. The server checks: charted land, plot
// permission for EVERY chunk the vertex touches, reach, value ranges, rate
// limits and storage, then stores and relays the accepted values. Rejected
// vertices are sent back to the editor with the authoritative values.

const TerrainRes = 16                        // cells per chunk side
const TerrainVerts = TerrainRes + 1          // 17
const TerrainN = TerrainVerts * TerrainVerts // 289
const VertexSpacing = ChunkSize / TerrainRes // 2 m

type TerrainEdit struct {
	H []int16 `json:"h"` // height offset in cm, row-major [j*17+i]
	P []int16 `json:"p"` // paint material (0 = natural)
}

func (t *TerrainEdit) empty() bool {
	for i := range t.H {
		if t.H[i] != 0 || t.P[i] != 0 {
			return false
		}
	}
	return true
}

// chunksForVertex lists (chunk, index) pairs that contain global vertex v.
func chunksForVertex(gx, gz int64) [][3]int64 {
	out := make([][3]int64, 0, 4)
	cx0, cz0 := floorDiv(gx, TerrainRes), floorDiv(gz, TerrainRes)
	i0, j0 := gx-cx0*TerrainRes, gz-cz0*TerrainRes
	xs := [][2]int64{{cx0, i0}}
	if i0 == 0 {
		xs = append(xs, [2]int64{cx0 - 1, TerrainRes})
	}
	zs := [][2]int64{{cz0, j0}}
	if j0 == 0 {
		zs = append(zs, [2]int64{cz0 - 1, TerrainRes})
	}
	for _, x := range xs {
		for _, z := range zs {
			out = append(out, [3]int64{x[0], z[0], z[1]*TerrainVerts + x[1]})
		}
	}
	return out
}

// setVertex writes one terrain vertex into every chunk that shares it.
func (h *Hub) setVertex(gx, gz int64, hv, pv int16) {
	for _, c := range chunksForVertex(gx, gz) {
		d := h.store.Get(c[0], c[1])
		if d.Terrain == nil {
			d.Terrain = &TerrainEdit{H: make([]int16, TerrainN), P: make([]int16, TerrainN)}
		}
		d.Terrain.H[c[2]] = hv
		d.Terrain.P[c[2]] = pv
		h.store.Touch(c[0], c[1])
	}
}

func (h *Hub) vertexValue(gx, gz int64) (int16, int16) {
	cs := chunksForVertex(gx, gz)
	d := h.store.Get(cs[0][0], cs[0][1])
	if d.Terrain == nil {
		return 0, 0
	}
	return d.Terrain.H[cs[0][2]], d.Terrain.P[cs[0][2]]
}

func (h *Hub) onTerrain(p *Player, in *In) {
	l := h.cfg.Limits
	if len(in.V) == 0 || len(in.V) > 600 {
		return
	}
	if !p.terrainBucket.Allow(float64(len(in.V))) {
		p.notice("Sculpting too fast; slow down a little.")
		return
	}
	if !p.can("terrain") {
		back := make([][4]int64, 0, len(in.V))
		for _, v := range in.V {
			ch, cp := h.vertexValue(v[0], v[1])
			back = append(back, [4]int64{v[0], v[1], int64(ch), int64(cp)})
		}
		p.conn.Send(M{"t": "terrain", "v": back})
		p.deny("terrain", "reshape the land")
		return
	}
	accepted := make([][4]int64, 0, len(in.V))
	rejected := make([][4]int64, 0)
	var changes [][6]int64 // for the edit history: old and new values
	denied := ""
	for _, v := range in.V {
		gx, gz, hv, pv := v[0], v[1], v[2], v[3]
		if gx < -MaxChunkCoord*TerrainRes || gx > MaxChunkCoord*TerrainRes || gz < -MaxChunkCoord*TerrainRes || gz > MaxChunkCoord*TerrainRes {
			continue
		}
		ok := hv >= int64(l.TerrainMinCM) && hv <= int64(l.TerrainMaxCM) && pv >= 0 && pv < int64(l.Materials)
		// reach: vertex position vs player
		vc := [2]int64{floorDiv(gx, TerrainRes), floorDiv(gz, TerrainRes)}
		vp := [3]float64{float64(gx-vc[0]*TerrainRes) * VertexSpacing, 0, float64(gz-vc[1]*TerrainRes) * VertexSpacing}
		if ok && flatDist(p.chunk, p.pos, vc, vp) > l.TerrainReach+float64(l.BrushMax)+4 {
			ok = false
			denied = "too far away"
		}
		cs := chunksForVertex(gx, gz)
		if ok {
			for _, c := range cs {
				cc := [2]int64{c[0], c[1]}
				if !h.store.IsExplored(c[0], c[1]) {
					ok, denied = false, "you can't reshape Uncharted Waters"
					break
				}
				if !h.canTerrain(p, cc) {
					ok, denied = false, "that's someone else's plot"
					break
				}
			}
		}
		if ok {
			for _, c := range cs {
				d := h.store.Get(c[0], c[1])
				if d.Terrain == nil {
					if !h.disk.CanGrow(1500) {
						ok, denied = false, "the server's storage is full"
						break
					}
					d.Terrain = &TerrainEdit{H: make([]int16, TerrainN), P: make([]int16, TerrainN)}
				}
			}
		}
		if !ok {
			ch, cp := h.vertexValue(gx, gz)
			rejected = append(rejected, [4]int64{gx, gz, int64(ch), int64(cp)})
			continue
		}
		oh, op := h.vertexValue(gx, gz)
		if int64(oh) != hv || int64(op) != pv {
			changes = append(changes, [6]int64{gx, gz, int64(oh), int64(op), hv, pv})
		}
		for _, c := range cs {
			d := h.store.Get(c[0], c[1])
			d.Terrain.H[c[2]] = int16(hv)
			d.Terrain.P[c[2]] = int16(pv)
			h.store.Touch(c[0], c[1])
		}
		accepted = append(accepted, [4]int64{gx, gz, hv, pv})
	}
	h.histTerrain(p, changes)
	if len(accepted) > 0 {
		c := [2]int64{floorDiv(accepted[0][0], TerrainRes), floorDiv(accepted[0][1], TerrainRes)}
		b := M{"t": "terrain", "v": accepted}
		for _, o := range h.players {
			if o != p && chebyshev(o.chunk, c) <= int64(h.cfg.InterestRadius)+1 {
				o.conn.Send(b)
			}
		}
	}
	if len(rejected) > 0 {
		p.conn.Send(M{"t": "terrain", "v": rejected})
		if denied != "" {
			p.notice("Can't reshape here: " + denied)
		}
	}
}
