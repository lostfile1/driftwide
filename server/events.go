package main

// Events: "beach party at sunset". Anyone who can share Spots can post an
// event at the place they're standing, starting up to a week from now:
//
//   /event 30 Beach party        in 30 minutes (also 90m, 2h, 1d, now)
//   /event list                  what's coming up (also just /events)
//   /event go 3                  travel there (number or name)
//   /event cancel 3              your own (staff: anyone's)
//
// Everyone online sees a countdown to the next one. The server announces
// each event ten minutes before and when it starts; it disappears two hours
// after starting.

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"
)

type Event struct {
	ID    int64      `json:"id"`
	Title string     `json:"title"`
	By    string     `json:"by"` // full fingerprint
	C     [2]int64   `json:"c"`
	P     [3]float64 `json:"p"`
	At    int64      `json:"at"` // unix start time
	Soon  bool       `json:"soon,omitempty"`
	Began bool       `json:"began,omitempty"`
}

type EventBook struct {
	List []*Event `json:"events"`
	Next int64    `json:"next"`
}

const (
	eventMaxAhead  = 7 * 24 * time.Hour
	eventLasts     = 2 * time.Hour
	eventWarn      = 10 * time.Minute
	eventServerMax = 50
)

func loadEvents(dir string) *EventBook {
	e := &EventBook{Next: 1}
	if b, err := os.ReadFile(filepath.Join(dir, "events.json")); err == nil {
		_ = json.Unmarshal(b, e)
	}
	if e.Next < 1 {
		e.Next = 1
	}
	return e
}

func (h *Hub) saveEvents() {
	if b, err := json.Marshal(h.events); err == nil {
		_ = h.disk.WriteFile(filepath.Join(h.cfg.DataDir, "events.json"), b)
	}
}

// parseWhen: "30", "30m", "2h", "1d", "1h30m", "now" -> how long from now.
func parseWhen(s string) (time.Duration, bool) {
	s = strings.ToLower(strings.TrimSpace(s))
	if s == "now" {
		return 0, true
	}
	if n, err := strconv.Atoi(s); err == nil {
		return time.Duration(n) * time.Minute, n >= 0
	}
	if strings.HasSuffix(s, "d") {
		if n, err := strconv.Atoi(strings.TrimSuffix(s, "d")); err == nil && n >= 0 {
			return time.Duration(n) * 24 * time.Hour, true
		}
		return 0, false
	}
	d, err := time.ParseDuration(s)
	return d, err == nil && d >= 0
}

func (h *Hub) eventList() []M {
	out := []M{}
	for _, e := range h.events.List {
		out = append(out, M{"id": e.ID, "title": e.Title, "by": h.rec.Display(e.By), "c": e.C, "p": e.P, "at": e.At})
	}
	return out
}

func (h *Hub) broadcastEvents() {
	msg := M{"t": "events", "list": h.eventList(), "now": time.Now().Unix()}
	for _, o := range h.players {
		o.conn.Send(msg)
	}
}

func (h *Hub) sortEvents() {
	sort.Slice(h.events.List, func(i, j int) bool { return h.events.List[i].At < h.events.List[j].At })
}

// findEvent: by number, or by (the start of) its title.
func (h *Hub) findEvent(s string) *Event {
	if n, err := strconv.ParseInt(strings.TrimPrefix(s, "#"), 10, 64); err == nil {
		for _, e := range h.events.List {
			if e.ID == n {
				return e
			}
		}
		return nil
	}
	var hit *Event
	for _, e := range h.events.List {
		if equalFold(e.Title, s) {
			return e
		}
		if strings.HasPrefix(strings.ToLower(e.Title), strings.ToLower(s)) {
			if hit != nil {
				return nil // more than one: be exact
			}
			hit = e
		}
	}
	return hit
}

func untilText(d time.Duration) string {
	switch {
	case d <= 0:
		return "now"
	case d < time.Hour:
		return fmt.Sprintf("in %d min", int(d.Minutes()+0.5))
	case d < 48*time.Hour:
		return fmt.Sprintf("in %dh %02dm", int(d.Hours()), int(d.Minutes())%60)
	}
	return fmt.Sprintf("in %d days", int(d.Hours()/24))
}

func (h *Hub) eventCmd(p *Player, rest string) {
	f := strings.Fields(rest)
	sub := ""
	if len(f) > 0 {
		sub = strings.ToLower(f[0])
	}
	now := time.Now()
	switch sub {
	case "", "list", "ls":
		if len(h.events.List) == 0 {
			p.notice("No events coming up. Post one where you stand: /event <when> <title>, like /event 30 Beach party (minutes, or 2h, 1d, now).")
			return
		}
		lines := []string{}
		for _, e := range h.events.List {
			when := untilText(time.Unix(e.At, 0).Sub(now))
			if e.Began {
				when = "happening now"
			}
			lines = append(lines, fmt.Sprintf("#%d %s (%s, by %s)", e.ID, e.Title, when, h.rec.Display(e.By)))
		}
		p.notice("Events: " + strings.Join(lines, "; ") + ". /event go <number> to get there.")
	case "go", "visit", "tp":
		if len(f) < 2 {
			p.notice("Usage: /event go <number or name>")
			return
		}
		if p.deny("travel", "travel") {
			return
		}
		e := h.findEvent(strings.Join(f[1:], " "))
		if e == nil {
			p.notice("No event like that. Try /event list.")
			return
		}
		if !p.travelBucket.Allow(1) {
			p.notice("Catch your breath before travelling again.")
			return
		}
		h.teleport(p, e.C, e.P)
		p.notice("You're at " + e.Title + ".")
	case "cancel", "remove", "delete":
		if len(f) < 2 {
			p.notice("Usage: /event cancel <number>")
			return
		}
		e := h.findEvent(strings.Join(f[1:], " "))
		if e == nil || (e.By != p.fp && !p.can("manage_spots")) {
			p.notice("You have no event like that.")
			return
		}
		if e.By != p.fp {
			h.audit(p, "event cancel", fmt.Sprintf("%q by %s", e.Title, h.rec.Display(e.By)))
		}
		h.removeEvent(e)
		h.broadcast(M{"t": "chat", "k": "sys", "text": "The event \"" + e.Title + "\" was cancelled."}, nil)
	default:
		// /event <when> <title>
		if p.deny("spot", "post events") {
			return
		}
		d, ok := parseWhen(f[0])
		if !ok || len(f) < 2 {
			p.notice("Usage: /event <when> <title>, like /event 30 Beach party. When is minutes, or 90m, 2h, 1d, now.")
			return
		}
		if d > eventMaxAhead {
			p.notice("Events can start at most a week from now.")
			return
		}
		title := cleanText(strings.Join(f[1:], " "))
		if r := []rune(title); len(r) > 60 {
			title = string(r[:60])
		}
		if !h.store.IsExplored(p.chunk[0], p.chunk[1]) {
			p.notice("Events need charted land to happen on.")
			return
		}
		mine := 0
		for _, e := range h.events.List {
			if e.By == p.fp {
				mine++
			}
		}
		if m := h.cfg.MaxEventsPerPlayer; (m <= 0 || mine >= m) && !p.can("no_limits") {
			if m <= 0 {
				p.notice("Players can't post events on this server.")
			} else {
				p.notice(fmt.Sprintf("You already have %d events coming up, this server's limit. /event cancel one first.", m))
			}
			return
		}
		if len(h.events.List) >= eventServerMax {
			p.notice("The events board is full. Try again after some have happened.")
			return
		}
		e := &Event{ID: h.events.Next, Title: title, By: p.fp, C: p.chunk, P: p.pos, At: now.Add(d).Unix()}
		e.Soon = d <= eventWarn // posted at short notice: no separate "coming up" call
		h.events.Next++
		h.events.List = append(h.events.List, e)
		h.sortEvents()
		h.saveEvents()
		h.broadcastEvents()
		h.broadcast(M{"t": "chat", "k": "sys", "text": fmt.Sprintf("%s posted an event: %s, %s. /event go %d", p.name, title, untilText(d), e.ID)}, nil)
	}
}

func (h *Hub) removeEvent(e *Event) {
	for i, x := range h.events.List {
		if x == e {
			h.events.List = append(h.events.List[:i], h.events.List[i+1:]...)
			break
		}
	}
	h.saveEvents()
	h.broadcastEvents()
}

// tickEvents announces events as they come up and clears out old ones.
// Called every few seconds with the hub locked.
func (h *Hub) tickEvents(now time.Time) {
	changed := false
	keep := h.events.List[:0]
	for _, e := range h.events.List {
		start := time.Unix(e.At, 0)
		if now.After(start.Add(eventLasts)) {
			changed = true
			continue
		}
		if !e.Soon && !e.Began && start.Sub(now) <= eventWarn && start.Sub(now) > time.Minute {
			e.Soon = true
			changed = true
			h.broadcast(M{"t": "chat", "k": "sys", "text": fmt.Sprintf("Coming up %s: %s. /event go %d", untilText(start.Sub(now)), e.Title, e.ID)}, nil)
		}
		if !e.Began && !now.Before(start) {
			e.Began = true
			changed = true
			h.broadcast(M{"t": "chat", "k": "sys", "text": fmt.Sprintf("Starting now: %s! /event go %d", e.Title, e.ID)}, nil)
		}
		keep = append(keep, e)
	}
	h.events.List = keep
	if changed {
		h.saveEvents()
		h.broadcastEvents()
	}
}
