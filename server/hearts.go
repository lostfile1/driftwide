package main

// Plot hearts and the showcase. Visitors give a plot a heart (once each,
// never their own); /showcase lists the most-loved builds and takes you to
// them. A named plot counts as one build across all its chunks (the owner's
// chunks with the same name); an unnamed one is just its chunk.
//
//   /heart      give the plot you're standing on a heart (again: take it back)
//   /showcase   the most-loved builds        /showcase go 2   travel there

import (
	"fmt"
	"sort"
	"strconv"
	"strings"
)

type showEntry struct {
	Name   string
	Owner  string
	Hearts map[string]bool
	C      [2]int64 // the chunk to travel to (the most-hearted one)
	best   int
}

// plotGroup: every chunk key belonging to the same build as this claim.
func (h *Hub) plotGroup(key string, cl *Claim) []string {
	if cl.Name == "" {
		return []string{key}
	}
	out := []string{}
	for k, o := range h.rec.Claims {
		if o.Owner == cl.Owner && equalFold(o.Name, cl.Name) {
			out = append(out, k)
		}
	}
	sort.Strings(out)
	return out
}

func hasHeart(cl *Claim, fp string) int {
	for i, f := range cl.Hearts {
		if f == fp {
			return i
		}
	}
	return -1
}

func parseClaimKey(k string) ([2]int64, bool) {
	a, b, ok := strings.Cut(k, ",")
	if !ok {
		return [2]int64{}, false
	}
	x, e1 := strconv.ParseInt(a, 10, 64)
	y, e2 := strconv.ParseInt(b, 10, 64)
	return [2]int64{x, y}, e1 == nil && e2 == nil
}

func (h *Hub) plotTitle(cl *Claim) string {
	if cl.Name != "" {
		return cl.Name
	}
	return h.rec.Display(cl.Owner) + "'s plot"
}

func (h *Hub) heartCmd(p *Player) {
	key := claimKey(p.chunk)
	cl := h.rec.Claims[key]
	if cl == nil {
		p.notice("Stand on someone's plot to give it a heart.")
		return
	}
	if cl.Owner == p.fp {
		p.notice("That's your own plot! Hearts are for other people's builds.")
		return
	}
	group := h.plotGroup(key, cl)
	// already hearted somewhere in this build: take it back
	for _, k := range group {
		if o := h.rec.Claims[k]; o != nil {
			if i := hasHeart(o, p.fp); i >= 0 {
				o.Hearts = append(o.Hearts[:i], o.Hearts[i+1:]...)
				h.rec.dirty = true
				p.notice("You took back your heart for " + h.plotTitle(cl) + ".")
				return
			}
		}
	}
	cl.Hearts = append(cl.Hearts, p.fp)
	h.rec.dirty = true
	n := 0
	for _, k := range group {
		n += len(h.rec.Claims[k].Hearts)
	}
	p.notice(fmt.Sprintf("You gave %s a heart. It has %d now. (/heart again takes it back.)", h.plotTitle(cl), n))
	for _, o := range h.players {
		if o.fp == cl.Owner {
			o.notice(fmt.Sprintf("%s gave %s a heart (%d now).", p.name, h.plotTitle(cl), n))
		}
	}
}

// showcase: builds with at least one heart, most-loved first.
func (h *Hub) showcase() []*showEntry {
	groups := map[string]*showEntry{}
	for k, cl := range h.rec.Claims {
		if len(cl.Hearts) == 0 {
			continue
		}
		c, ok := parseClaimKey(k)
		if !ok {
			continue
		}
		gk := k
		if cl.Name != "" {
			gk = cl.Owner + "|" + strings.ToLower(cl.Name)
		}
		e := groups[gk]
		if e == nil {
			e = &showEntry{Name: h.plotTitle(cl), Owner: h.rec.Display(cl.Owner), Hearts: map[string]bool{}, C: c, best: -1}
			groups[gk] = e
		}
		for _, f := range cl.Hearts {
			e.Hearts[f] = true
		}
		if len(cl.Hearts) > e.best || (len(cl.Hearts) == e.best && (c[0] < e.C[0] || (c[0] == e.C[0] && c[1] < e.C[1]))) {
			e.best, e.C = len(cl.Hearts), c
		}
	}
	out := make([]*showEntry, 0, len(groups))
	for _, e := range groups {
		out = append(out, e)
	}
	sort.Slice(out, func(i, j int) bool {
		if len(out[i].Hearts) != len(out[j].Hearts) {
			return len(out[i].Hearts) > len(out[j].Hearts)
		}
		return out[i].Name < out[j].Name
	})
	return out
}

func (h *Hub) showcaseCmd(p *Player, rest string) {
	f := strings.Fields(rest)
	list := h.showcase()
	if len(f) >= 2 && (strings.EqualFold(f[0], "go") || strings.EqualFold(f[0], "visit")) {
		if p.deny("travel", "travel") {
			return
		}
		n, err := strconv.Atoi(strings.TrimPrefix(f[1], "#"))
		if err != nil || n < 1 || n > len(list) {
			p.notice("Pick a number from /showcase.")
			return
		}
		if !p.travelBucket.Allow(1) {
			p.notice("Catch your breath before travelling again.")
			return
		}
		e := list[n-1]
		// the middle of the chunk; the game lands you on the ground
		h.teleport(p, e.C, [3]float64{16, -1000, 16})
		p.notice(fmt.Sprintf("Welcome to %s by %s.", e.Name, e.Owner))
		return
	}
	if len(list) == 0 {
		p.notice("No builds have hearts yet. Stand on a plot you like and type /heart.")
		return
	}
	lines := []string{}
	for i, e := range list {
		if i == 10 {
			break
		}
		lines = append(lines, fmt.Sprintf("#%d %s by %s (%d ♥)", i+1, e.Name, e.Owner, len(e.Hearts)))
	}
	p.notice("Showcase: " + strings.Join(lines, "; ") + ". /showcase go <number> to visit.")
}
