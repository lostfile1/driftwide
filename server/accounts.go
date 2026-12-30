package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

type Account struct {
	Name      string           `json:"name"`
	Created   int64            `json:"created"`
	LastSeen  int64            `json:"last_seen"`
	HasLast   bool             `json:"has_last"`
	LastC     [2]int64         `json:"last_c"`
	LastP     [3]float64       `json:"last_p"`
	HasHome   bool             `json:"has_home"`
	HomeC     [2]int64         `json:"home_c"`
	HomeP     [3]float64       `json:"home_p"`
	Avatar    string           `json:"avatar"`
	Found     []string         `json:"found"`
	Banned    bool             `json:"banned"`
	Trusted   []string         `json:"trusted"`        // fingerprints allowed to build on this player's plots
	Pieces    int              `json:"pieces"`         // pieces this player has placed (for the per-player cap)
	Role      string           `json:"role,omitempty"` // empty = the server's default role
	Muted     bool             `json:"muted,omitempty"`
	Seen      map[string]int64 `json:"seen,omitempty"`       // collection journal: species -> when first spotted
	FoundMade map[string]int64 `json:"found_made,omitempty"` // player-made landmarks found: "u<id>" -> when
	Postcards []Postcard       `json:"postcards,omitempty"`  // received, newest last
	Caught    map[string]int   `json:"caught,omitempty"`     // fishing: species -> how many
	Pet       string           `json:"pet,omitempty"`        // the critter that follows them around (pets.go)
}

type Claim struct {
	Owner   string   `json:"owner"`             // full fingerprint
	Welcome string   `json:"welcome,omitempty"` // greeting shown to visitors
	Name    string   `json:"name,omitempty"`    // plot name shown on entering
	Build   string   `json:"build,omitempty"`   // who builds: owner | friends (default) | everyone
	Terrain string   `json:"terrain,omitempty"` // who reshapes: owner | friends (default) | everyone
	Radio   string   `json:"radio,omitempty"`   // internet radio (MP3 stream URL) played inside
	Time    string   `json:"time,omitempty"`    // fixed time of day inside: morning | noon | sunset | night
	Use     string   `json:"use,omitempty"`     // who can use doors, lamps, jukeboxes: owner | friends | everyone (default)
	Hearts  []string `json:"hearts,omitempty"`  // fingerprints of visitors who gave this plot a heart
}

type Discovery struct {
	Name string     `json:"name"`
	Type int        `json:"type"`
	By   string     `json:"by"`
	At   int64      `json:"at"`
	C    [2]int64   `json:"c"`
	P    [2]float64 `json:"p"`
}

type Records struct {
	disk        *Disk
	dir         string
	Accounts    map[string]*Account   // key: full fingerprint hex
	Discoveries map[string]*Discovery // key: "rx,ry"
	Claims      map[string]*Claim     // key: "cx,cy"
	byShort     map[string]string     // 16-char owner tag -> full fingerprint
	Meta        struct {
		Seed  uint32 `json:"seed"`
		Start int64  `json:"start"` // unix time the world began; drives the shared clock
		// spawn point chosen by an admin with /setspawn (otherwise the spawn island)
		SpawnSet bool `json:"spawn_set"`
		// the first player was made admin automatically (happens only once)
		AdminAssigned bool `json:"admin_assigned"`
		// admin clock and weather controls (/time, /weather)
		TimeOffset float64  `json:"time_offset,omitempty"` // seconds added to the clock by /time set
		TimeFrozen bool     `json:"time_frozen,omitempty"`
		FrozenAt   float64  `json:"frozen_at,omitempty"`
		Weather    string   `json:"weather,omitempty"` // "" (automatic) | clear | rain
		SpawnC     [2]int64 `json:"spawn_c"`
		// how this world was generated (fixed when it was created)
		Gen    *WorldGen  `json:"world_gen,omitempty"`
		SpawnP [3]float64 `json:"spawn_p"`
	}
	dirty bool
}

func LoadRecords(disk *Disk, dir string) *Records {
	r := &Records{disk: disk, dir: dir, Accounts: map[string]*Account{}, Discoveries: map[string]*Discovery{}, Claims: map[string]*Claim{}, byShort: map[string]string{}}
	if b, err := os.ReadFile(filepath.Join(dir, "accounts.json")); err == nil {
		_ = json.Unmarshal(b, &r.Accounts)
	}
	if b, err := os.ReadFile(filepath.Join(dir, "discoveries.json")); err == nil {
		_ = json.Unmarshal(b, &r.Discoveries)
	}
	if b, err := os.ReadFile(filepath.Join(dir, "meta.json")); err == nil {
		_ = json.Unmarshal(b, &r.Meta)
	}
	if b, err := os.ReadFile(filepath.Join(dir, "claims.json")); err == nil {
		_ = json.Unmarshal(b, &r.Claims)
	}
	for fp := range r.Accounts {
		r.byShort[fp[:16]] = fp
	}
	return r
}

// Display is how a player appears everywhere: nickname#tag, where the tag
// is the first 6 hex characters of their key fingerprint. Nicknames don't
// have to be unique; the tag tells people apart and can't be faked ('#'
// isn't allowed in nicknames).
func Display(nick, fp string) string { return nick + "#" + fp[:6] }

func (r *Records) Display(fp string) string {
	if a := r.Accounts[fp]; a != nil {
		return Display(a.Name, fp)
	}
	return "someone#" + fp[:6]
}

// matchName reports whether query ("nick", "nick#tag" or "#tag") refers to
// the player with this nickname and fingerprint.
func matchName(query, nick, fp string) bool {
	q := strings.TrimSpace(query)
	if k := strings.IndexByte(q, '#'); k >= 0 {
		qn, qt := q[:k], strings.ToLower(q[k+1:])
		if len(qt) < 4 || !strings.HasPrefix(fp, qt) {
			return false
		}
		return qn == "" || equalFold(qn, nick)
	}
	return equalFold(q, nick)
}

// FindByName resolves a name to one account. If several players share the
// nickname, it asks for the tag.
func (r *Records) FindByName(query string) (string, *Account, string) {
	var fps []string
	for fp, a := range r.Accounts {
		if matchName(query, a.Name, fp) {
			fps = append(fps, fp)
		}
	}
	switch len(fps) {
	case 0:
		return "", nil, "no player called " + query + " has joined this server"
	case 1:
		return fps[0], r.Accounts[fps[0]], ""
	}
	sort.Strings(fps)
	opts := []string{}
	for _, fp := range fps {
		opts = append(opts, r.Display(fp))
	}
	return "", nil, "several players are called " + query + ": use one of " + strings.Join(opts, ", ")
}

func (r *Records) Save() {
	if !r.dirty {
		return
	}
	if b, err := json.Marshal(r.Accounts); err == nil {
		_ = r.disk.WriteFile(filepath.Join(r.dir, "accounts.json"), b)
	}
	if b, err := json.Marshal(r.Discoveries); err == nil {
		_ = r.disk.WriteFile(filepath.Join(r.dir, "discoveries.json"), b)
	}
	if b, err := json.Marshal(r.Claims); err == nil {
		_ = r.disk.WriteFile(filepath.Join(r.dir, "claims.json"), b)
	}
	if b, err := json.Marshal(r.Meta); err == nil {
		_ = r.disk.WriteFile(filepath.Join(r.dir, "meta.json"), b)
	}
	r.dirty = false
}

func equalFold(a, b string) bool {
	if len(a) != len(b) {
		return false
	}
	for i := 0; i < len(a); i++ {
		x, y := a[i], b[i]
		if 'A' <= x && x <= 'Z' {
			x += 32
		}
		if 'A' <= y && y <= 'Z' {
			y += 32
		}
		if x != y {
			return false
		}
	}
	return true
}
