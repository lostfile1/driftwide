package main

// The collection journal: birds, fish, shells and flowers to spot while
// exploring. The game places the critters (the same ones for everybody,
// from the world seed); the server keeps each player's journal and checks
// that a sighting is plausible: you were close by, it's a real species, and
// the far-away ones really were seen far away.

import (
	"math"
	"strings"
	"time"
)

type species struct {
	ID      string
	Name    string
	Cat     string  // bird | fish | shell | flower
	MinDist float64 // only lives at least this far (m) from the middle of the world
}

// The order matters to nobody, but the IDs must match the game's list.
var speciesList = []species{
	{"cowrie", "Cowrie", "shell", 0},
	{"conch", "Conch", "shell", 0},
	{"starfish", "Starfish", "shell", 0},
	{"sand_dollar", "Sand Dollar", "shell", 0},
	{"hermit_crab", "Hermit Crab", "shell", 0},
	{"golden_cowrie", "Golden Cowrie", "shell", 3000},
	{"glass_nautilus", "Glass Nautilus", "shell", 300000},
	{"clownfish", "Clownfish", "fish", 0},
	{"blue_tang", "Blue Tang", "fish", 0},
	{"parrotfish", "Parrotfish", "fish", 0},
	{"sea_turtle", "Sea Turtle", "fish", 0},
	{"manta_ray", "Manta Ray", "fish", 3000},
	{"coelacanth", "Coelacanth", "fish", 30000},
	{"hibiscus", "Hibiscus", "flower", 0},
	{"plumeria", "Plumeria", "flower", 0},
	{"orchid", "Orchid", "flower", 0},
	{"bird_of_paradise", "Bird of Paradise", "flower", 0},
	{"moonflower", "Moonflower", "flower", 0},
	{"rafflesia", "Rafflesia", "flower", 3000},
	{"seagull", "Seagull", "bird", 0},
	{"parrot", "Parrot", "bird", 0},
	{"toucan", "Toucan", "bird", 0},
	{"hummingbird", "Hummingbird", "bird", 0},
	{"night_heron", "Night Heron", "bird", 0},
	{"albatross", "Albatross", "bird", 30000},
}

var speciesByID = func() map[string]*species {
	m := map[string]*species{}
	for i := range speciesList {
		m[speciesList[i].ID] = &speciesList[i]
	}
	return m
}()

// spotReach: how far from a critter you can be when you note it down
// (birds fly overhead, so this is generous).
const spotReach = 16.0

func (h *Hub) onSpot(p *Player, in *In) {
	sp := speciesByID[in.Text]
	if !h.cfg.Critters || sp == nil || !validChunk(in.C) || len(in.P) != 3 || !p.useBucket.Allow(1) {
		return
	}
	acct := h.rec.Accounts[p.fp]
	if acct == nil {
		return
	}
	if _, ok := acct.Seen[sp.ID]; ok {
		return
	}
	c := [2]int64{in.C[0], in.C[1]}
	at := [3]float64{in.P[0], in.P[1], in.P[2]}
	if flatDist(p.chunk, p.pos, c, at) > spotReach {
		return
	}
	if sp.MinDist > 0 {
		// distance from the middle of the world; a chunk of slack for rounding
		x := (float64(c[0])*ChunkSize + at[0])
		z := (float64(c[1])*ChunkSize + at[2])
		if math.Hypot(x, z) < sp.MinDist-ChunkSize {
			return
		}
	}
	if acct.Seen == nil {
		acct.Seen = map[string]int64{}
	}
	acct.Seen[sp.ID] = time.Now().Unix()
	h.rec.dirty = true
	p.conn.Send(M{"t": "spotted", "sp": sp.ID, "n": len(acct.Seen), "of": len(speciesList)})
	if sp.MinDist >= 30000 || len(acct.Seen) == len(speciesList) {
		what := "spotted a " + sp.Name + ", one of the rarest things in the world"
		if len(acct.Seen) == len(speciesList) {
			what = "has filled their whole collection journal"
		}
		h.broadcast(M{"t": "chat", "k": "event", "text": p.name + " " + what + "!"}, nil)
	}
}

// seenList: a player's journal for the welcome message.
func seenList(a *Account) []string {
	out := []string{}
	if a == nil {
		return out
	}
	for _, sp := range speciesList {
		if _, ok := a.Seen[sp.ID]; ok {
			out = append(out, sp.ID)
		}
	}
	return out
}

// /critters on|off: turn the collection journal's critters on or off for
// everyone (saved to server.json, as world.critters). Journals are kept
// either way, so turning them back on loses nothing.
func (h *Hub) crittersCmd(p *Player, args []string) {
	if len(args) == 0 {
		p.notice(map[bool]string{true: "Critters are on. (/critters off to turn them off)", false: "Critters are off. (/critters on to turn them on)"}[h.cfg.Critters])
		return
	}
	if p.deny("critters", "turn critters on or off") {
		return
	}
	var on bool
	switch strings.ToLower(args[0]) {
	case "on", "yes", "true", "1":
		on = true
	case "off", "no", "false", "0":
	default:
		p.notice("Usage: /critters on | off")
		return
	}
	if on == h.cfg.Critters {
		p.notice(map[bool]string{true: "Critters are already on.", false: "Critters are already off."}[on])
		return
	}
	h.cfg.Critters = on
	saved := ""
	if h.cfgPath != "" {
		if err := SaveSetting(h.cfgPath, "world.critters", on); err != nil {
			saved = " (couldn't save it to the config file: " + err.Error() + ")"
		}
	}
	h.broadcast(M{"t": "critters", "on": on}, nil)
	h.audit(p, "critters", map[bool]string{true: "on", false: "off"}[on])
	h.announceSys(p.name + map[bool]string{true: " let the critters back out.", false: " sent the critters away."}[on] + saved)
}
