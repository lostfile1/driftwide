package main

// Sending blueprints: /bp send NAME PLAYER in the game passes a saved
// blueprint straight to another player who's online. The server doesn't
// keep it; it only checks the size and that it's valid JSON, and forwards it.
// The receiving game checks every piece again before saving it.

import (
	"encoding/json"
	"strings"
)

const bpMaxBytes = 256 * 1024

func (h *Hub) onBlueprintSend(p *Player, in *In) {
	if p.deny("build", "send blueprints") {
		return
	}
	if !p.photoBucket.Allow(4) {
		p.notice("Sending too fast; wait a moment.")
		return
	}
	name := cleanText(in.Name)
	if r := []rune(name); len(r) > 40 {
		name = string(r[:40])
	}
	if strings.TrimSpace(name) == "" || len(in.Data) == 0 || len(in.Data) > bpMaxBytes || !json.Valid([]byte(in.Data)) {
		p.notice("That blueprint can't be sent (it's empty, damaged or over 256 KB).")
		return
	}
	fp, a, why := h.rec.FindByName(in.To)
	if a == nil {
		p.notice(capFirst(why) + ".")
		return
	}
	if fp == p.fp {
		p.notice("That's you! Your blueprints are already in your folder.")
		return
	}
	for _, o := range h.players {
		if o.fp == fp {
			o.conn.Send(M{"t": "blueprint", "from": p.name, "name": name, "data": in.Data})
			p.notice("Sent the blueprint '" + name + "' to " + o.name + ".")
			return
		}
	}
	p.notice(h.rec.Display(fp) + " isn't online right now. Blueprints go to players who are here.")
}
