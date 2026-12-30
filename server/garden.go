package main

// Gardens: Palm Saplings, Flower Seeds and Veggie Patches grow over real
// time (world.garden_hours for full size). Nothing wilts or needs looking
// after; watering (press F) just hurries a plant along, once an hour.
//
// The server only stores when a plant counts as planted (Piece.A). The game
// works out how grown it is from that and the server's clock.

import (
	"fmt"
	"net"
	"strconv"
	"strings"
	"time"
)

// Piece kinds (see the game's pieces.gd)
const (
	kindZipline   = 51
	kindSapling   = 52
	kindSeeds     = 53
	kindVeggies   = 54
	kindGuestbook = 55
	kindPortal    = 56
)

func isGarden(k int) bool { return k == kindSapling || k == kindSeeds || k == kindVeggies }

// waterEvery: how often one plant can be watered.
const waterEvery = time.Hour

func (h *Hub) growSecs() int64 {
	g := h.cfg.GardenHours
	if g <= 0 {
		g = 24
	}
	return int64(g * 3600)
}

// water: someone pressed F on a garden piece.
func (h *Hub) water(p *Player, c [2]int64, piece *Piece) {
	now := time.Now().Unix()
	grow := h.growSecs()
	if now-piece.A >= grow {
		p.conn.Send(M{"t": "grown", "c": c, "id": piece.ID, "a": piece.A, "now": now, "full": true})
		return
	}
	if wait := piece.W + int64(waterEvery.Seconds()) - now; wait > 0 {
		p.conn.Send(M{"t": "grown", "c": c, "id": piece.ID, "a": piece.A, "now": now, "wait": wait})
		return
	}
	piece.A -= grow / 12 // two hours with the default day
	piece.W = now
	h.store.Touch(c[0], c[1])
	h.broadcastNear(M{"t": "grow", "c": c, "id": piece.ID, "a": piece.A, "now": now, "by": p.id}, c)
}

// portalAddress checks what a portal points at: host or host:port, no
// spaces or schemes. Returns the cleaned address or a reason it's no good.
func portalAddress(s string) (string, string) {
	s = strings.TrimSpace(s)
	if s == "" {
		return "", "a portal needs a server address, like example.com:7777"
	}
	if strings.ContainsAny(s, " /\\@") || strings.Contains(s, "://") {
		return "", "a portal's address is just host:port, like example.com:7777"
	}
	host, port := s, "7777"
	if h, pt, err := net.SplitHostPort(s); err == nil {
		host, port = h, pt
	} else if strings.Count(s, ":") > 1 {
		return "", "write IPv6 addresses in brackets, like [2001:db8::1]:7777"
	}
	if n, err := strconv.Atoi(port); err != nil || n < 1 || n > 65535 {
		return "", "that port isn't a number from 1 to 65535"
	}
	if host == "" || len(host) > 253 {
		return "", "that address has no host name"
	}
	return net.JoinHostPort(host, port), ""
}

func (h *Hub) checkPortal(text string) (string, string) {
	if !h.cfg.AllowPortals {
		return "", "portals to other servers are switched off here"
	}
	addr, why := portalAddress(text)
	if why != "" {
		return "", why
	}
	if h.cfg.PublicAddress != "" && strings.EqualFold(addr, h.cfg.PublicAddress) {
		return "", fmt.Sprintf("that's this server (%s)", addr)
	}
	return addr, ""
}
