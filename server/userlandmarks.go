package main

// Player-made landmarks: hidden places for others to stumble onto.
//
// Anyone who can make Spots can turn a place on their own plot into a
// landmark (/landmark make <name>, a few each). There's no glow and no
// marker: the server notices when someone walks within a few metres of one,
// and it goes into their journal with its name and maker. After that,
// /landmark go <name> takes them back. Until it's found, nothing about a
// landmark (not even its name) is ever sent to a player.

import (
	"encoding/json"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

type UserLandmark struct {
	ID    int64      `json:"id"`
	Name  string     `json:"name"`
	Owner string     `json:"owner"` // full fingerprint
	C     [2]int64   `json:"c"`
	P     [3]float64 `json:"p"`
	At    int64      `json:"at"`
}

type LandmarkBook struct {
	List []*UserLandmark `json:"landmarks"`
	Next int64           `json:"next"`

	byChunk map[[2]int64][]*UserLandmark
}

// findRadius: how close (m) you have to come to find one; also how far
// apart two have to be.
const findRadius = 6.0

func loadLandmarks(dir string) *LandmarkBook {
	lb := &LandmarkBook{Next: 1}
	if b, err := os.ReadFile(filepath.Join(dir, "landmarks.json")); err == nil {
		_ = json.Unmarshal(b, lb)
	}
	if lb.Next < 1 {
		lb.Next = 1
	}
	lb.reindex()
	return lb
}

func (lb *LandmarkBook) reindex() {
	lb.byChunk = map[[2]int64][]*UserLandmark{}
	for _, l := range lb.List {
		lb.byChunk[l.C] = append(lb.byChunk[l.C], l)
	}
}

func (h *Hub) saveLandmarks() {
	h.landmarks.reindex()
	if b, err := json.Marshal(h.landmarks); err == nil {
		_ = h.disk.WriteFile(filepath.Join(h.cfg.DataDir, "landmarks.json"), b)
	}
}

func landmarkKey(l *UserLandmark) string { return fmt.Sprintf("u%d", l.ID) }

func (h *Hub) landmarkEntry(l *UserLandmark) M {
	return M{"key": landmarkKey(l), "name": l.Name, "type": "made", "c": l.C, "p": l.P, "made_by": h.rec.Display(l.Owner)}
}

// near: landmarks within findRadius of a position (checks the neighbouring
// chunks too, so one near a chunk edge still counts).
func (h *Hub) landmarksNear(c [2]int64, pos [3]float64, r float64) []*UserLandmark {
	var out []*UserLandmark
	for dx := int64(-1); dx <= 1; dx++ {
		for dy := int64(-1); dy <= 1; dy++ {
			for _, l := range h.landmarks.byChunk[[2]int64{c[0] + dx, c[1] + dy}] {
				if flatDist(c, pos, l.C, l.P) <= r && math.Abs(pos[1]-l.P[1]) <= r {
					out = append(out, l)
				}
			}
		}
	}
	return out
}

// checkLandmarks runs on every position update: has the player just walked
// up to a landmark they hadn't found?
func (h *Hub) checkLandmarks(p *Player) {
	if len(h.landmarks.List) == 0 {
		return
	}
	near := h.landmarksNear(p.chunk, p.pos, findRadius)
	if len(near) == 0 {
		return
	}
	acct := h.rec.Accounts[p.fp]
	if acct == nil {
		return
	}
	for _, l := range near {
		k := landmarkKey(l)
		if _, ok := acct.FoundMade[k]; ok {
			continue
		}
		if acct.FoundMade == nil {
			acct.FoundMade = map[string]int64{}
		}
		acct.FoundMade[k] = time.Now().Unix()
		h.rec.dirty = true
		p.conn.Send(M{"t": "journal_add", "entry": h.landmarkEntry(l)})
	}
}

// foundLandmarks: the player-made landmarks for a player's journal.
func (h *Hub) foundLandmarks(a *Account) []M {
	out := []M{}
	if a == nil {
		return out
	}
	for _, l := range h.landmarks.List {
		if _, ok := a.FoundMade[landmarkKey(l)]; ok {
			out = append(out, h.landmarkEntry(l))
		}
	}
	return out
}

func (h *Hub) landmarkCmd(p *Player, args string) {
	parts := strings.SplitN(strings.TrimSpace(args), " ", 2)
	sub := strings.ToLower(parts[0])
	name := ""
	if len(parts) > 1 {
		name = cleanText(parts[1])
		if len([]rune(name)) > 32 {
			name = string([]rune(name)[:32])
		}
	}
	acct := h.rec.Accounts[p.fp]
	switch sub {
	case "make", "add", "create", "set":
		if name == "" {
			p.notice("Usage: /landmark make <name>  (hides a landmark where you're standing, on your own plot)")
			return
		}
		if p.deny("spot", "make landmarks") {
			return
		}
		cl := h.rec.Claims[claimKey(p.chunk)]
		if (cl == nil || cl.Owner != p.fp) && !p.can("build_anywhere") {
			p.notice("Landmarks go on your own plot. Claim this spot first with /claim.")
			return
		}
		if !h.store.IsExplored(p.chunk[0], p.chunk[1]) {
			p.notice("You can't make a landmark in Uncharted Waters.")
			return
		}
		mine := 0
		for _, l := range h.landmarks.List {
			if equalFold(l.Name, name) {
				p.notice("There's already a landmark with that name on this server. Try another.")
				return
			}
			if l.Owner == p.fp {
				mine++
			}
		}
		if m := h.cfg.MaxLandmarksPerPlayer; !p.can("no_limits") && (m <= 0 || mine >= m) {
			if m <= 0 {
				p.notice("This server doesn't allow player-made landmarks.")
			} else {
				p.notice(fmt.Sprintf("You already have %d landmarks, this server's limit. Remove one with /landmark remove <name>.", m))
			}
			return
		}
		if len(h.landmarksNear(p.chunk, p.pos, findRadius*2)) > 0 {
			p.notice("There's already a landmark right around here.")
			return
		}
		if !h.disk.CanGrow(512) {
			p.notice("The server's storage is full.")
			return
		}
		l := &UserLandmark{ID: h.landmarks.Next, Name: name, Owner: p.fp, C: p.chunk, P: p.pos, At: time.Now().Unix()}
		h.landmarks.Next++
		h.landmarks.List = append(h.landmarks.List, l)
		h.saveLandmarks()
		if acct != nil { // you've found your own, of course
			if acct.FoundMade == nil {
				acct.FoundMade = map[string]int64{}
			}
			acct.FoundMade[landmarkKey(l)] = time.Now().Unix()
			h.rec.dirty = true
		}
		p.conn.Send(M{"t": "journal_add", "entry": h.landmarkEntry(l), "quiet": true})
		p.notice("You made a hidden landmark: " + name + ". There's no marker; anyone who walks up to this spot finds it and gets it in their journal.")
	case "go", "travel", "tp", "visit":
		if name == "" {
			p.notice("Usage: /landmark go <name>  (any landmark in your journal)")
			return
		}
		if p.deny("travel", "travel") {
			return
		}
		l, why := h.findFoundLandmark(acct, p.fp, name)
		if l == nil {
			p.notice(why)
			return
		}
		if !p.travelBucket.Allow(1) {
			p.notice("Catch your breath before travelling again.")
			return
		}
		if !h.store.IsExplored(l.C[0], l.C[1]) {
			p.notice(l.Name + " is in Uncharted Waters now.")
			return
		}
		h.teleport(p, l.C, l.P)
		p.notice("Welcome to " + l.Name + ", made by " + h.rec.Display(l.Owner) + ".")
	case "remove", "delete", "del":
		for i, l := range h.landmarks.List {
			if equalFold(l.Name, name) && (l.Owner == p.fp || p.can("manage_spots")) {
				if l.Owner != p.fp {
					h.audit(p, "landmark remove", fmt.Sprintf("%q by %s", l.Name, h.rec.Display(l.Owner)))
				}
				h.landmarks.List = append(h.landmarks.List[:i], h.landmarks.List[i+1:]...)
				h.saveLandmarks()
				p.conn.Send(M{"t": "journal_remove", "key": landmarkKey(l)})
				p.notice("Removed the landmark " + l.Name + ".")
				return
			}
		}
		p.notice("You have no landmark called that.")
	case "all":
		// staff: every landmark, to check names and places
		if p.deny("manage_spots", "see every landmark") {
			return
		}
		if len(h.landmarks.List) == 0 {
			p.notice("Nobody has made a landmark yet.")
			return
		}
		lines := []string{}
		for _, l := range h.landmarks.List {
			lines = append(lines, fmt.Sprintf("%s by %s at %.0f, %.0f", l.Name, h.rec.Display(l.Owner),
				float64(l.C[0])*ChunkSize+l.P[0], float64(l.C[1])*ChunkSize+l.P[2]))
		}
		sort.Strings(lines)
		p.notice("All landmarks: " + strings.Join(lines, "; "))
	case "list", "mine", "":
		var mine, found []string
		for _, l := range h.landmarks.List {
			if l.Owner == p.fp {
				mine = append(mine, l.Name)
			} else if acct != nil {
				if _, ok := acct.FoundMade[landmarkKey(l)]; ok {
					found = append(found, l.Name)
				}
			}
		}
		sort.Strings(mine)
		sort.Strings(found)
		msg := "Your landmarks: none yet (/landmark make <name> on your plot)."
		if len(mine) > 0 {
			msg = "Your landmarks: " + strings.Join(mine, ", ") + "."
		}
		if len(found) > 0 {
			msg += " Found: " + strings.Join(found, ", ") + ". /landmark go <name> takes you back."
		} else {
			msg += " You haven't found anyone else's yet. They're hidden: keep exploring."
		}
		p.notice(msg)
	default:
		p.notice("Landmarks: /landmark make <name>, /landmark go <name>, /landmark remove <name>, /landmark list.")
	}
}

// findFoundLandmark matches by exact name, else a unique prefix, among the
// landmarks this player made or has found (so unfound names stay secret).
func (h *Hub) findFoundLandmark(acct *Account, fp, name string) (*UserLandmark, string) {
	var pre []*UserLandmark
	for _, l := range h.landmarks.List {
		known := l.Owner == fp
		if !known && acct != nil {
			_, known = acct.FoundMade[landmarkKey(l)]
		}
		if !known {
			continue
		}
		if equalFold(l.Name, name) {
			return l, ""
		}
		if len(name) <= len(l.Name) && equalFold(l.Name[:len(name)], name) {
			pre = append(pre, l)
		}
	}
	switch len(pre) {
	case 0:
		return nil, "There's no landmark called " + name + " in your journal. /landmark list shows the ones you know."
	case 1:
		return pre[0], ""
	}
	names := []string{}
	for _, l := range pre {
		names = append(names, l.Name)
	}
	sort.Strings(names)
	return nil, "Which one? " + strings.Join(names, ", ")
}
