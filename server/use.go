package main

// Interactive pieces: doors open and close, lamps and fires can be put out,
// the jukebox cycles through its tunes. A piece's state is one small number
// ("s" on the wire, 0 = how it was built) that everyone nearby sees.
//
// Sitting on seats needs nothing from the server: it is just the "sit"
// animation at the seat's position, sent with the normal movement updates.

// useStates: piece kind -> how many states it cycles through.
var useStates = map[int]int{
	27: 2, // Fire Pit: lit / out
	28: 2, // Tiki Torch
	29: 2, // Lantern Post: on at night / off
	30: 2, // Hanging Lantern
	47: 2, // Door: closed / open
	48: 6, // Jukebox: off / tunes 1-5
	49: 2, // Campfire
}

// useReach: how close (metres) you have to be to use something.
const useReach = 6.0

// canUse: who may use things on a plot (the plot's "use" setting; unclaimed
// land and the default are "everyone").
func (h *Hub) canUse(p *Player, c [2]int64) bool {
	cl := h.rec.Claims[claimKey(c)]
	if cl == nil || cl.Use == "" {
		return true
	}
	return h.plotAllows(p, cl, cl.Use)
}

func (h *Hub) onUse(p *Player, in *In) {
	if !validChunk(in.C) || !p.useBucket.Allow(1) {
		return
	}
	c := [2]int64{in.C[0], in.C[1]}
	piece := h.store.Find(c[0], c[1], in.ID)
	if piece == nil {
		return
	}
	n := useStates[piece.K]
	if n == 0 && !isGarden(piece.K) {
		return
	}
	pos := [3]float64{float64(piece.P[0]), float64(piece.P[1]), float64(piece.P[2])}
	if flatDist(p.chunk, p.pos, c, pos) > useReach {
		return
	}
	if !h.canUse(p, c) {
		p.notice("The owner of this plot keeps their things to themselves.")
		return
	}
	if isGarden(piece.K) {
		h.water(p, c, piece)
		return
	}
	s := (piece.S + 1) % n
	if in.N > 0 && in.N <= n { // the game may ask for a specific state (1-based)
		s = in.N - 1
	}
	if s == piece.S {
		return
	}
	piece.S = s
	h.store.Touch(c[0], c[1])
	h.broadcastNear(M{"t": "pstate", "c": c, "id": in.ID, "s": s, "by": p.id}, c)
}
