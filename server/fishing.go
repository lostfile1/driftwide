package main

// Fishing: the game does the casting, waiting and reeling in; when a fish is
// landed it tells the server which species, and where the bobber was. The
// server checks it like a sighting (a real fish, a bobber near you, the far
// species only far out, and no faster than one catch every few seconds),
// counts it, and adds it to the collection journal if it's new.

import (
	"math"
	"time"
)

const castReach = 22.0 // how far from you the bobber can be (m)

func (h *Hub) onCatch(p *Player, in *In) {
	sp := speciesByID[in.Text]
	if sp == nil || sp.Cat != "fish" || !validChunk(in.C) || len(in.P) != 3 || !p.fishBucket.Allow(1) {
		return
	}
	acct := h.rec.Accounts[p.fp]
	if acct == nil {
		return
	}
	c := [2]int64{in.C[0], in.C[1]}
	at := [3]float64{in.P[0], in.P[1], in.P[2]}
	if flatDist(p.chunk, p.pos, c, at) > castReach {
		return
	}
	if sp.MinDist > 0 {
		x := float64(c[0])*ChunkSize + at[0]
		z := float64(c[1])*ChunkSize + at[2]
		if math.Hypot(x, z) < sp.MinDist-ChunkSize {
			return
		}
	}
	if acct.Caught == nil {
		acct.Caught = map[string]int{}
	}
	acct.Caught[sp.ID]++
	_, had := acct.Seen[sp.ID]
	if !had {
		if acct.Seen == nil {
			acct.Seen = map[string]int64{}
		}
		acct.Seen[sp.ID] = time.Now().Unix()
	}
	h.rec.dirty = true
	p.conn.Send(M{"t": "caught", "sp": sp.ID, "new": !had, "count": acct.Caught[sp.ID], "n": len(acct.Seen), "of": len(speciesList)})
	if !had && sp.MinDist >= 30000 {
		h.broadcast(M{"t": "chat", "k": "event", "text": p.name + " caught a " + sp.Name + ", one of the rarest fish in the world!"}, nil)
	}
}

// caughtOf: how many of each fish a player has caught, for the journal.
func caughtOf(a *Account) map[string]int {
	if a == nil || a.Caught == nil {
		return map[string]int{}
	}
	return a.Caught
}
