package main

// The staff action log: data/admin.log, one JSON line per action taken with
// a staff power (kick, ban, mute, roles, announce, spawn, player limit,
// backups, time, weather, /goto, rollbacks, and changes to other people's
// plots or Spots). /log shows the latest entries in game.

import (
	"bytes"
	"encoding/json"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

type auditEntry struct {
	Time   string `json:"time"`
	By     string `json:"by"`
	Key    string `json:"key"`
	Action string `json:"action"`
	Detail string `json:"detail,omitempty"`
}

func (h *Hub) auditPath() string { return filepath.Join(h.cfg.DataDir, "admin.log") }

// audit records one staff action. Safe to call with the hub lock held.
func (h *Hub) audit(p *Player, action, detail string) {
	e := auditEntry{Time: time.Now().UTC().Format(time.RFC3339), By: p.name, Key: p.fp[:16], Action: action, Detail: detail}
	b, _ := json.Marshal(e)
	b = append(b, '\n')
	f, err := os.OpenFile(h.auditPath(), os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o644)
	if err != nil {
		log.Printf("admin log: %v", err)
		return
	}
	defer f.Close()
	if _, err := f.Write(b); err == nil {
		h.store.disk.Add(int64(len(b)))
	}
}

// /log [n]: the last n staff actions (default 10, up to 30).
func (h *Hub) logCmd(p *Player, arg string) {
	if p.deny("audit", "read the staff log") {
		return
	}
	n := 10
	if v, err := strconv.Atoi(arg); err == nil && v > 0 {
		n = min(v, 30)
	}
	f, err := os.Open(h.auditPath())
	if err != nil {
		p.notice("The staff log is empty.")
		return
	}
	defer f.Close()
	st, _ := f.Stat()
	off := max(st.Size()-64*1024, 0)
	buf := make([]byte, st.Size()-off)
	f.ReadAt(buf, off)
	lines := bytes.Split(bytes.TrimSpace(buf), []byte("\n"))
	if off > 0 && len(lines) > 0 {
		lines = lines[1:] // the first line may be cut in half
	}
	if len(lines) > n {
		lines = lines[len(lines)-n:]
	}
	var out []string
	for _, l := range lines {
		var e auditEntry
		if json.Unmarshal(l, &e) != nil {
			continue
		}
		when := e.Time
		if t, err := time.Parse(time.RFC3339, e.Time); err == nil {
			when = t.Local().Format("Jan 2 15:04")
		}
		s := fmt.Sprintf("%s  %s: %s", when, e.By, e.Action)
		if e.Detail != "" {
			s += " " + e.Detail
		}
		out = append(out, s)
	}
	if len(out) == 0 {
		p.notice("The staff log is empty.")
		return
	}
	p.notice(fmt.Sprintf("Last %d staff actions (all of them are in data/admin.log):\n", len(out)) + strings.Join(out, "\n"))
}
