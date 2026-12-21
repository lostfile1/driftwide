package main

import (
	"encoding/base64"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

// Spots are named places players share: a build, a viewpoint, a beach bar.
// They show on everyone's world map with one-click travel.

type Spot struct {
	ID    int64      `json:"id"`
	Name  string     `json:"name"`
	Owner string     `json:"owner"` // full fingerprint
	C     [2]int64   `json:"c"`
	P     [3]float64 `json:"p"`
	At    int64      `json:"at"`
}

type SpotBook struct {
	Spots []*Spot `json:"spots"`
	Next  int64   `json:"next"`
}

func loadSpots(dir string) *SpotBook {
	sb := &SpotBook{Next: 1}
	if b, err := os.ReadFile(filepath.Join(dir, "spots.json")); err == nil {
		_ = json.Unmarshal(b, sb)
	}
	if sb.Next < 1 {
		sb.Next = 1
	}
	return sb
}

func (h *Hub) saveSpots() {
	if b, err := json.Marshal(h.spots); err == nil {
		_ = h.disk.WriteFile(filepath.Join(h.cfg.DataDir, "spots.json"), b)
	}
}

func (h *Hub) spotList() []M {
	out := []M{}
	for _, s := range h.spots.Spots {
		out = append(out, M{"id": s.ID, "name": s.Name, "owner": h.rec.Display(s.Owner), "c": s.C, "p": s.P})
	}
	return out
}

func (h *Hub) broadcastSpots() {
	h.broadcast(M{"t": "spots", "list": h.spotList()}, nil)
}

func (h *Hub) spotCmd(p *Player, args string) {
	parts := strings.SplitN(strings.TrimSpace(args), " ", 2)
	sub := strings.ToLower(parts[0])
	name := ""
	if len(parts) > 1 {
		name = cleanText(parts[1])
		if len([]rune(name)) > 32 {
			name = string([]rune(name)[:32])
		}
	}
	switch sub {
	case "add", "set", "create":
		if name == "" {
			p.notice("Usage: /spot add <name>  (marks where you're standing for everyone)")
			return
		}
		if !h.store.IsExplored(p.chunk[0], p.chunk[1]) {
			p.notice("You can't mark a Spot in Uncharted Waters.")
			return
		}
		mine := 0
		for _, s := range h.spots.Spots {
			if s.Owner == p.fp {
				mine++
				if equalFold(s.Name, name) {
					p.notice("You already have a Spot called that.")
					return
				}
			}
		}
		if m := h.cfg.MaxSpotsPerPlayer; m > 0 && mine >= m && !p.can("no_limits") {
			p.notice(fmt.Sprintf("You already have %d Spots, this server's limit. Remove one with /spot remove <name>.", m))
			return
		}
		if !h.disk.CanGrow(512) {
			p.notice("The server's storage is full.")
			return
		}
		s := &Spot{ID: h.spots.Next, Name: name, Owner: p.fp, C: p.chunk, P: p.pos, At: time.Now().Unix()}
		h.spots.Next++
		h.spots.Spots = append(h.spots.Spots, s)
		h.saveSpots()
		h.broadcastSpots()
		h.broadcast(M{"t": "chat", "k": "event", "text": p.name + " shared a new Spot: " + name}, nil)
	case "go", "travel", "tp", "visit":
		if name == "" {
			p.notice("Usage: /spot go <name>   (/spot list shows them all)")
			return
		}
		if p.deny("travel", "travel") {
			return
		}
		s, why := h.findSpot(name)
		if s == nil {
			p.notice(why)
			return
		}
		if !p.travelBucket.Allow(1) {
			p.notice("Catch your breath before travelling again.")
			return
		}
		h.travelTo(p, s)
	case "remove", "delete", "del":
		for i, s := range h.spots.Spots {
			if equalFold(s.Name, name) && (s.Owner == p.fp || p.can("manage_spots")) {
				if s.Owner != p.fp {
					h.audit(p, "spot remove", fmt.Sprintf("%q by %s", s.Name, h.rec.Display(s.Owner)))
				}
				h.spots.Spots = append(h.spots.Spots[:i], h.spots.Spots[i+1:]...)
				h.saveSpots()
				h.broadcastSpots()
				p.notice("Removed Spot " + s.Name + ".")
				return
			}
		}
		p.notice("You have no Spot called that.")
	case "list", "":
		names := []string{}
		for _, s := range h.spots.Spots {
			names = append(names, s.Name+" ("+h.rec.Display(s.Owner)+")")
		}
		sort.Strings(names)
		if len(names) == 0 {
			p.notice("No Spots yet. Stand somewhere you love and type /spot add <name>.")
			return
		}
		p.notice("Spots: " + strings.Join(names, ", ") + ". Travel with /spot go <name>; gold stars show them on your mini map and in the world.")
	default:
		p.notice("Spots: /spot add <name>, /spot go <name>, /spot remove <name>, /spot list.")
	}
}

func (h *Hub) onTravel(p *Player, in *In) {
	if p.deny("travel", "travel") {
		return
	}
	if !p.travelBucket.Allow(1) {
		p.notice("Catch your breath before travelling again.")
		return
	}
	for _, s := range h.spots.Spots {
		if s.ID == in.ID {
			h.travelTo(p, s)
			return
		}
	}
	p.notice("That Spot no longer exists.")
}

func (h *Hub) travelTo(p *Player, s *Spot) {
	if !h.store.IsExplored(s.C[0], s.C[1]) {
		p.notice(s.Name + " is in Uncharted Waters now.")
		return
	}
	h.teleport(p, s.C, s.P)
	p.notice("Welcome to " + s.Name + ".")
}

// findSpot matches a Spot by exact name, else by a unique name prefix.
func (h *Hub) findSpot(name string) (*Spot, string) {
	var pre []*Spot
	for _, s := range h.spots.Spots {
		if equalFold(s.Name, name) {
			return s, ""
		}
		if len(name) <= len(s.Name) && equalFold(s.Name[:len(name)], name) {
			pre = append(pre, s)
		}
	}
	switch len(pre) {
	case 0:
		return nil, "No Spot called " + name + ". /spot list shows them all."
	case 1:
		return pre[0], ""
	}
	names := []string{}
	for _, s := range pre {
		names = append(names, s.Name)
	}
	sort.Strings(names)
	return nil, "Which one? " + strings.Join(names, ", ")
}

// onMapReq answers a world-map request: which chunks around a centre are
// charted (a bitmap), and the plots in that area. Terrain itself is drawn
// by the client from the seed, so this is all the map needs from us.
const MapRadius = 64     // default: chunks each way, a 4 km square
const MapRadiusMax = 128 // the 8 km zoom

func (h *Hub) onMapReq(p *Player, in *In) {
	if !validChunk(in.C) || !p.mapBucket.Allow(1) {
		return
	}
	cx, cy := in.C[0], in.C[1]
	r := int64(in.I)
	if r <= 0 || r > MapRadiusMax {
		r = MapRadius
	}
	if chebyshev([2]int64{cx, cy}, p.chunk) > MapRadiusMax*4 {
		return
	}
	n := int(2*r + 1)
	bits := make([]byte, (n*n+7)/8)
	for j := 0; j < n; j++ {
		for i := 0; i < n; i++ {
			if h.store.IsExplored(cx-r+int64(i), cy-r+int64(j)) {
				k := j*n + i
				bits[k/8] |= 1 << (k % 8)
			}
		}
	}
	plots := [][3]int64{}
	for k, cl := range h.rec.Claims {
		var x, y int64
		if _, err := fmt.Sscanf(k, "%d,%d", &x, &y); err != nil {
			continue
		}
		if chebyshev([2]int64{x, y}, [2]int64{cx, cy}) <= r {
			mine := int64(0)
			if cl.Owner == p.fp {
				mine = 1
			} else if h.isTrusted(cl.Owner, p.fp) {
				mine = 2
			}
			plots = append(plots, [3]int64{x, y, mine})
		}
	}
	p.conn.Send(M{"t": "map", "c": [2]int64{cx, cy}, "r": r, "charted": base64.StdEncoding.EncodeToString(bits), "plots": plots,
		"changes": h.mapChanges(cx, cy, r)})
}
