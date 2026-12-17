package main

// Edit history and grief tools.
//
// Every build, removal, repaint and terrain edit goes into a daily file,
// data/history/YYYY-MM-DD.jsonl (UTC), with who did it and enough to undo
// it. Files older than history_days are deleted. Staff use it with:
//
//	/inspect [radius]                 who changed things near you, and how much
//	/rollback <name> <time> [radius]  undo a player's changes (newest first)
//
// A rollback never undoes over someone else's later work: a piece that was
// changed again since, or terrain reshaped since, is left as it is.

import (
	"bufio"
	"encoding/json"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"
)

type histEntry struct {
	T    int64      `json:"t"`              // unix milliseconds
	By   string     `json:"by"`             // the player's key tag (first 16 hex digits)
	Op   string     `json:"op"`             // b build, r remove, p paint, v terrain
	C    [2]int64   `json:"c"`              // chunk
	ID   int64      `json:"id,omitempty"`   // piece id
	Pc   *Piece     `json:"pc,omitempty"`   // the piece (build: as placed; remove: as it was)
	From int        `json:"from,omitempty"` // paint: old colour
	To   int        `json:"to,omitempty"`   // paint: new colour
	V    [][6]int64 `json:"v,omitempty"`    // terrain: gx, gz, old height, old paint, new height, new paint
}

type History struct {
	dir  string
	disk *Disk
	keep int // days
	day  string
	f    *os.File
	w    *bufio.Writer
	now  func() time.Time
}

func NewHistory(dataDir string, disk *Disk, keepDays int) *History {
	if keepDays < 1 {
		keepDays = 1
	}
	return &History{dir: filepath.Join(dataDir, "history"), disk: disk, keep: keepDays, now: time.Now}
}

func (hs *History) record(e histEntry) {
	if e.T == 0 {
		e.T = hs.now().UnixMilli()
	}
	day := time.UnixMilli(e.T).UTC().Format("2006-01-02")
	if day != hs.day || hs.f == nil {
		hs.close()
		if err := os.MkdirAll(hs.dir, 0o755); err != nil {
			log.Printf("history: %v", err)
			return
		}
		f, err := os.OpenFile(filepath.Join(hs.dir, day+".jsonl"), os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o644)
		if err != nil {
			log.Printf("history: %v", err)
			return
		}
		hs.f, hs.w, hs.day = f, bufio.NewWriterSize(f, 64<<10), day
		hs.prune()
	}
	b, _ := json.Marshal(e)
	b = append(b, '\n')
	hs.w.Write(b)
	hs.disk.Add(int64(len(b)))
}

func (hs *History) Flush() {
	if hs.w != nil {
		hs.w.Flush()
	}
}

func (hs *History) close() {
	if hs.f != nil {
		hs.w.Flush()
		hs.f.Close()
		hs.f, hs.w = nil, nil
	}
}

// prune deletes days older than the retention period.
func (hs *History) prune() {
	cut := hs.now().UTC().AddDate(0, 0, -hs.keep).Format("2006-01-02")
	files, _ := filepath.Glob(filepath.Join(hs.dir, "*.jsonl"))
	for _, f := range files {
		if strings.TrimSuffix(filepath.Base(f), ".jsonl") < cut {
			hs.disk.Remove(f)
		}
	}
}

// scan calls fn for every entry since `since`, oldest first.
func (hs *History) scan(since time.Time, fn func(e *histEntry)) {
	hs.Flush()
	files, _ := filepath.Glob(filepath.Join(hs.dir, "*.jsonl"))
	sort.Strings(files)
	first := since.UTC().Format("2006-01-02")
	for _, path := range files {
		if strings.TrimSuffix(filepath.Base(path), ".jsonl") < first {
			continue
		}
		f, err := os.Open(path)
		if err != nil {
			continue
		}
		sc := bufio.NewScanner(f)
		sc.Buffer(make([]byte, 64<<10), 4<<20)
		for sc.Scan() {
			var e histEntry
			if json.Unmarshal(sc.Bytes(), &e) != nil || e.T < since.UnixMilli() {
				continue
			}
			fn(&e)
		}
		f.Close()
	}
}

// ---------------------------------------------------------------- recording

func (h *Hub) histBuild(p *Player, c [2]int64, pc Piece) {
	h.hist.record(histEntry{By: p.short, Op: "b", C: c, ID: pc.ID, Pc: &pc})
}

func (h *Hub) histRemove(p *Player, c [2]int64, pc Piece) {
	h.hist.record(histEntry{By: p.short, Op: "r", C: c, ID: pc.ID, Pc: &pc})
}

func (h *Hub) histPaint(p *Player, c [2]int64, id int64, from, to int) {
	h.hist.record(histEntry{By: p.short, Op: "p", C: c, ID: id, From: from, To: to})
}

func (h *Hub) histTerrain(p *Player, v [][6]int64) {
	if len(v) == 0 {
		return
	}
	c := [2]int64{floorDiv(v[0][0], TerrainRes), floorDiv(v[0][1], TerrainRes)}
	h.hist.record(histEntry{By: p.short, Op: "v", C: c, V: v})
}

// ---------------------------------------------------------------- commands

// parseSpan reads "30m", "2h", "3d" or a plain number of minutes.
func parseSpan(s string) (time.Duration, bool) {
	s = strings.ToLower(strings.TrimSpace(s))
	if s == "" {
		return 0, false
	}
	unit := time.Minute
	switch s[len(s)-1] {
	case 'm':
		s = s[:len(s)-1]
	case 'h':
		unit, s = time.Hour, s[:len(s)-1]
	case 'd':
		unit, s = 24*time.Hour, s[:len(s)-1]
	}
	n, err := strconv.ParseFloat(s, 64)
	if err != nil || n <= 0 {
		return 0, false
	}
	return time.Duration(n * float64(unit)), true
}

func (h *Hub) whoIs(short string) string {
	if fp, ok := h.rec.byShort[short]; ok {
		return h.rec.Display(fp)
	}
	return "#" + short[:min(6, len(short))]
}

// /inspect [radius in chunks, default 2]: who changed things nearby (last 7 days).
func (h *Hub) inspectCmd(p *Player, arg string) {
	if p.deny("inspect", "inspect history") {
		return
	}
	r := int64(2)
	if v, err := strconv.Atoi(arg); err == nil && v >= 0 {
		r = int64(min(v, 16))
	}
	type tally struct {
		built, removed, painted, terrain int
		last                             int64
	}
	who := map[string]*tally{}
	var recent []histEntry
	since := h.hist.now().Add(-7 * 24 * time.Hour)
	h.hist.scan(since, func(e *histEntry) {
		if chebyshev(e.C, p.chunk) > r {
			return
		}
		t := who[e.By]
		if t == nil {
			t = &tally{}
			who[e.By] = t
		}
		switch e.Op {
		case "b":
			t.built++
		case "r":
			t.removed++
		case "p":
			t.painted++
		case "v":
			t.terrain += len(e.V)
		}
		t.last = max(t.last, e.T)
		recent = append(recent, *e)
		if len(recent) > 8 {
			recent = recent[1:]
		}
	})
	// who built what's standing here now
	owners := map[string]int{}
	for dx := -r; dx <= r; dx++ {
		for dy := -r; dy <= r; dy++ {
			cx, cy := p.chunk[0]+dx, p.chunk[1]+dy
			if !h.store.IsExplored(cx, cy) {
				continue
			}
			for _, pc := range h.store.Get(cx, cy).Pieces {
				owners[pc.O]++
			}
		}
	}
	var b strings.Builder
	fmt.Fprintf(&b, "Within %d chunk(s) of you:", r)
	if len(owners) == 0 {
		b.WriteString("\n  No pieces standing here.")
	} else {
		var parts []string
		for o, n := range owners {
			parts = append(parts, fmt.Sprintf("%s (%d)", h.whoIs(o), n))
		}
		sort.Strings(parts)
		b.WriteString("\n  Pieces here were built by: " + strings.Join(parts, ", "))
	}
	if len(who) == 0 {
		b.WriteString("\n  No changes in the last 7 days.")
	} else {
		b.WriteString("\n  Changes in the last 7 days:")
		keys := make([]string, 0, len(who))
		for k := range who {
			keys = append(keys, k)
		}
		sort.Slice(keys, func(i, j int) bool { return who[keys[i]].last > who[keys[j]].last })
		for _, k := range keys {
			t := who[k]
			fmt.Fprintf(&b, "\n  %s: built %d, removed %d, repainted %d, reshaped %d terrain points (last %s)",
				h.whoIs(k), t.built, t.removed, t.painted, t.terrain, ago(h.hist.now(), t.last))
		}
		b.WriteString("\n  Latest:")
		for i := len(recent) - 1; i >= 0; i-- {
			e := recent[i]
			what := map[string]string{"b": "built a piece", "r": "removed a piece", "p": "repainted a piece", "v": fmt.Sprintf("reshaped %d terrain points", len(e.V))}[e.Op]
			fmt.Fprintf(&b, "\n    %s %s %s at chunk %d,%d", ago(h.hist.now(), e.T), h.whoIs(e.By), what, e.C[0], e.C[1])
		}
		b.WriteString("\n  Undo someone's changes with /rollback <name> <time>, e.g. /rollback Kai 2h")
	}
	p.notice(b.String())
}

func ago(now time.Time, ms int64) string {
	d := now.Sub(time.UnixMilli(ms))
	switch {
	case d < time.Minute:
		return "just now"
	case d < time.Hour:
		return fmt.Sprintf("%dm ago", int(d.Minutes()))
	case d < 48*time.Hour:
		return fmt.Sprintf("%dh ago", int(d.Hours()))
	}
	return fmt.Sprintf("%dd ago", int(d.Hours()/24))
}

// /rollback <name> <time> [radius]: undo a player's changes, newest first.
func (h *Hub) rollbackCmd(p *Player, args []string) {
	if p.deny("rollback", "roll back changes") {
		return
	}
	if len(args) < 2 {
		p.notice("Usage: /rollback <name> <time> [radius in chunks]   e.g. /rollback Kai 2h   (time: 30m, 2h, 3d)")
		return
	}
	fp, acct, why := h.rec.FindByName(args[0])
	if acct == nil {
		p.notice(capFirst(why) + ".")
		return
	}
	if fp != p.fp && !h.outranks(p, fp, "rollback") {
		p.notice("You can't roll back " + h.rec.Display(fp) + "'s changes.")
		return
	}
	span, ok := parseSpan(args[1])
	if !ok {
		p.notice("I don't understand that time. Use something like 30m, 2h or 3d.")
		return
	}
	if limit := time.Duration(h.hist.keep) * 24 * time.Hour; span > limit {
		span = limit
	}
	radius := int64(-1)
	if len(args) > 2 {
		if v, err := strconv.Atoi(args[2]); err == nil && v >= 0 {
			radius = int64(v)
		}
	}
	short := fp[:16]
	var mine []histEntry
	h.hist.scan(h.hist.now().Add(-span), func(e *histEntry) {
		if e.By == short && (radius < 0 || chebyshev(e.C, p.chunk) <= radius) {
			mine = append(mine, *e)
		}
	})
	removed, restored, repainted, points, skipped := 0, 0, 0, 0, 0
	for i := len(mine) - 1; i >= 0; i-- {
		e := mine[i]
		switch e.Op {
		case "b":
			// take down what they built, if it's still theirs and unchanged
			pc := h.store.Find(e.C[0], e.C[1], e.ID)
			if pc == nil || pc.O != short || (e.Pc != nil && pc.C != e.Pc.C) {
				if pc != nil {
					skipped++
				}
				continue
			}
			h.store.Remove(e.C[0], e.C[1], e.ID)
			if acct.Pieces > 0 {
				acct.Pieces--
			}
			h.broadcastNear(M{"t": "unpiece", "c": e.C, "id": e.ID, "by": p.id}, e.C)
			removed++
		case "r":
			// put back what they removed
			if e.Pc == nil {
				continue
			}
			np, err := h.store.AddPiece(e.C[0], e.C[1], *e.Pc)
			if err != nil {
				skipped++
				continue
			}
			if ofp, ok := h.rec.byShort[np.O]; ok {
				if a := h.rec.Accounts[ofp]; a != nil {
					a.Pieces++
				}
			}
			h.broadcastNear(M{"t": "piece", "c": e.C, "piece": np, "by": 0}, e.C)
			restored++
		case "p":
			pc := h.store.Find(e.C[0], e.C[1], e.ID)
			if pc == nil || pc.C != e.To {
				skipped++
				continue
			}
			pc.C = e.From
			h.store.Touch(e.C[0], e.C[1])
			h.broadcastNear(M{"t": "repaint", "c": e.C, "id": e.ID, "col": e.From}, e.C)
			repainted++
		case "v":
			var back [][4]int64
			for _, v := range e.V {
				ch, cp := h.vertexValue(v[0], v[1])
				if int64(ch) != v[4] || int64(cp) != v[5] {
					skipped++ // reshaped again since: leave it
					continue
				}
				h.setVertex(v[0], v[1], int16(v[2]), int16(v[3]))
				back = append(back, [4]int64{v[0], v[1], v[2], v[3]})
			}
			if len(back) > 0 {
				msg := M{"t": "terrain", "v": back}
				for _, o := range h.players {
					if chebyshev(o.chunk, e.C) <= int64(h.cfg.InterestRadius)+1 {
						o.conn.Send(msg)
					}
				}
				points += len(back)
			}
		}
	}
	h.rec.dirty = true
	where := "everywhere"
	if radius >= 0 {
		where = fmt.Sprintf("within %d chunk(s) of you", radius)
	}
	summary := fmt.Sprintf("Rolled back %s's last %s %s: removed %d pieces, restored %d, repainted %d, restored %d terrain points.",
		h.rec.Display(fp), args[1], where, removed, restored, repainted, points)
	if skipped > 0 {
		summary += fmt.Sprintf(" Left %d things alone that someone changed again since.", skipped)
	}
	if len(mine) == 0 {
		summary = fmt.Sprintf("%s made no changes %s in the last %s.", h.rec.Display(fp), where, args[1])
	}
	p.notice(summary)
	h.audit(p, "rollback", fmt.Sprintf("%s, last %s, %s: -%d +%d pieces, %d repaints, %d terrain points", h.rec.Display(fp), args[1], where, removed, restored, repainted, points))
}
