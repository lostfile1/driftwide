package main

// Instruments (Steel Drum, Ukulele, Bongos) and proximity voice chat. The
// server keeps neither: it checks and passes them on to the players near
// enough to hear.

import (
	"encoding/base64"
)

const (
	kindSteelDrum = 57
	kindUkulele   = 58
	kindBongos    = 59
	noteKeys      = 8 // notes 0..7 (the game's number keys 1-8)
	hearRadius    = 48.0

	// Voice: the game sends 4-bit ADPCM at 12 kHz (6 KB a second while
	// talking) in frames of about a tenth of a second.
	voiceRadius      = 40.0
	voiceBytesPerSec = 9000
	voiceFrameMax    = 2048
)

func isInstrument(k int) bool { return k == kindSteelDrum || k == kindUkulele || k == kindBongos }

// sendNear sends to everyone (but `except`) within `radius` metres of a point.
func (h *Hub) sendNear(msg M, c [2]int64, pos [3]float64, radius float64, except *Player) {
	for _, o := range h.players {
		if o != except && flatDist(o.chunk, o.pos, c, pos) <= radius {
			o.conn.Send(msg)
		}
	}
}

// onNote: a note played on an instrument piece. {c, id, n}
func (h *Hub) onNote(p *Player, in *In) {
	if !p.noteBucket.Allow(1) || !validChunk(in.C) || in.N < 0 || in.N >= noteKeys {
		return
	}
	c := [2]int64{in.C[0], in.C[1]}
	piece := h.store.Find(c[0], c[1], in.ID)
	if piece == nil || !isInstrument(piece.K) {
		return
	}
	pos := [3]float64{float64(piece.P[0]), float64(piece.P[1]), float64(piece.P[2])}
	if flatDist(p.chunk, p.pos, c, pos) > useReach {
		return
	}
	if !h.canUse(p, c) {
		return
	}
	// the player hears their own note straight away; everyone else from here
	h.sendNear(M{"t": "note", "by": p.id, "c": c, "id": piece.ID, "n": in.N}, c, pos, hearRadius, p)
}

// onVoice: a moment of someone talking. {d: base64 ADPCM}
func (h *Hub) onVoice(p *Player, in *In) {
	if !h.cfg.Voice || len(in.D) == 0 || len(in.D) > voiceFrameMax*4/3+4 {
		return
	}
	if !p.can("chat") {
		return
	}
	if a := h.rec.Accounts[p.fp]; a != nil && a.Muted {
		return
	}
	raw, err := base64.StdEncoding.DecodeString(in.D)
	if err != nil || len(raw) < 4 || len(raw) > voiceFrameMax {
		return
	}
	if !p.voiceBucket.Allow(float64(len(raw))) {
		return // talking faster than any voice can
	}
	h.sendNear(M{"t": "voice", "id": p.id, "d": in.D}, p.chunk, p.pos, voiceRadius, p)
}
