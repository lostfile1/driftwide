package main

// Pets: a critter you've found (it's in your collection journal) follows you
// around. Birds flutter at your shoulder, a hermit crab or sea turtle
// trundles behind you. It's only for show: the game animates it, the server
// just remembers which one and tells everyone.
//
//   /pet parrot    /pet off    /pet   (lists the ones you can have)

import (
	"sort"
	"strings"
)

// petOK: critters that can follow you on land
func petOK(sp *species) bool {
	return sp.Cat == "bird" || sp.ID == "hermit_crab" || sp.ID == "sea_turtle"
}

func (h *Hub) petChoices(acct *Account) []string {
	out := []string{}
	for _, sp := range speciesList {
		if _, seen := acct.Seen[sp.ID]; seen && petOK(&sp) {
			out = append(out, strings.ToLower(sp.Name))
		}
	}
	sort.Strings(out)
	return out
}

func (h *Hub) petCmd(p *Player, rest string) {
	acct := h.rec.Accounts[p.fp]
	if acct == nil {
		return
	}
	want := strings.ToLower(strings.TrimSpace(rest))
	if want == "" || want == "list" {
		ch := h.petChoices(acct)
		if len(ch) == 0 {
			p.notice("Find a bird, a hermit crab or a sea turtle first (walk up and press F to note it in your journal), then /pet <name>.")
			return
		}
		p.notice("Pets you can have: " + strings.Join(ch, ", ") + ". /pet <name> to bring one along, /pet off to leave it at home.")
		return
	}
	if !p.miscBucket.Allow(1) {
		return
	}
	id := ""
	if want != "off" && want != "none" {
		var hit *species
		for i := range speciesList {
			sp := &speciesList[i]
			if strings.EqualFold(sp.Name, want) || sp.ID == strings.ReplaceAll(want, " ", "_") {
				hit = sp
			}
		}
		if hit == nil || !petOK(hit) {
			p.notice("Pets can be birds, a hermit crab or a sea turtle. /pet lists yours.")
			return
		}
		if _, seen := acct.Seen[hit.ID]; !seen {
			p.notice("You haven't found a " + hit.Name + " yet. Spot one out in the world first.")
			return
		}
		id = hit.ID
	}
	acct.Pet, p.pet = id, id
	h.rec.dirty = true
	h.broadcast(M{"t": "pet", "id": p.id, "sp": id}, nil)
	if id == "" {
		p.notice("Your pet is staying at home.")
	} else {
		p.notice("Your " + speciesByID[id].Name + " is coming along.")
	}
}
