package main

// Guestbooks: a book on a stand that visitors can sign (press F). The
// newest 100 signatures are kept; the book's builder (or the plot's owner)
// can clear it, and gets a note when someone signs while they're online.

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"
)

type GuestEntry struct {
	By   string `json:"by"` // full fingerprint
	At   int64  `json:"at"`
	Text string `json:"text"`
}

type Guestbooks struct {
	Books map[string][]GuestEntry `json:"books"` // "cx,cy,id" -> oldest first
}

const (
	guestKeep     = 100
	guestTextMax  = 140
	guestCooldown = 10 * time.Minute // one signature per book per player in this time
)

func loadGuestbooks(dir string) *Guestbooks {
	g := &Guestbooks{Books: map[string][]GuestEntry{}}
	if b, err := os.ReadFile(filepath.Join(dir, "guestbooks.json")); err == nil {
		_ = json.Unmarshal(b, g)
	}
	if g.Books == nil {
		g.Books = map[string][]GuestEntry{}
	}
	return g
}

func (h *Hub) saveGuestbooks() {
	if b, err := json.Marshal(h.guestbooks); err == nil {
		_ = h.disk.WriteFile(filepath.Join(h.cfg.DataDir, "guestbooks.json"), b)
	}
}

func guestKey(c [2]int64, id int64) string { return fmt.Sprintf("%d,%d,%d", c[0], c[1], id) }

// guestbookAt finds the guestbook piece a message is about, if the player is
// close enough to read it.
func (h *Hub) guestbookAt(p *Player, in *In) ([2]int64, *Piece) {
	if !validChunk(in.C) {
		return [2]int64{}, nil
	}
	c := [2]int64{in.C[0], in.C[1]}
	piece := h.store.Find(c[0], c[1], in.ID)
	if piece == nil || piece.K != kindGuestbook {
		return c, nil
	}
	pos := [3]float64{float64(piece.P[0]), float64(piece.P[1]), float64(piece.P[2])}
	if flatDist(p.chunk, p.pos, c, pos) > useReach*2 {
		return c, nil
	}
	return c, piece
}

// guestOwner: may this player clear the book?
func (h *Hub) guestOwner(p *Player, c [2]int64, piece *Piece) bool {
	return h.canModify(p, c, piece)
}

func (h *Hub) sendGuestbook(p *Player, c [2]int64, piece *Piece) {
	list := h.guestbooks.Books[guestKey(c, piece.ID)]
	out := make([]M, 0, len(list))
	for i := len(list) - 1; i >= 0; i-- {
		e := list[i]
		out = append(out, M{"by": h.rec.Display(e.By), "at": e.At, "text": e.Text})
	}
	owner := ""
	if fp, ok := h.rec.byShort[piece.O]; ok {
		owner = h.rec.Display(fp)
	}
	p.conn.Send(M{"t": "guestbook", "c": c, "id": piece.ID, "entries": out, "owner": owner,
		"can_clear": h.guestOwner(p, c, piece), "now": time.Now().Unix()})
}

func (h *Hub) onGuestbook(p *Player, in *In) {
	if !p.useBucket.Allow(1) {
		return
	}
	c, piece := h.guestbookAt(p, in)
	if piece == nil {
		return
	}
	key := guestKey(c, piece.ID)
	switch in.T {
	case "gb_get":
	case "gb_sign":
		if p.deny("chat", "sign guestbooks") {
			return
		}
		text := cleanText(in.Text)
		if r := []rune(text); len(r) > guestTextMax {
			text = string(r[:guestTextMax])
		}
		if strings.TrimSpace(text) == "" {
			return
		}
		now := time.Now().Unix()
		list := h.guestbooks.Books[key]
		for i := len(list) - 1; i >= 0; i-- {
			if list[i].By == p.fp && now-list[i].At < int64(guestCooldown.Seconds()) {
				p.notice("You signed this book a moment ago. Give it a few minutes.")
				h.sendGuestbook(p, c, piece)
				return
			}
		}
		list = append(list, GuestEntry{By: p.fp, At: now, Text: text})
		if len(list) > guestKeep {
			list = list[len(list)-guestKeep:]
		}
		h.guestbooks.Books[key] = list
		h.saveGuestbooks()
		if fp, ok := h.rec.byShort[piece.O]; ok && fp != p.fp {
			for _, o := range h.players {
				if o.fp == fp {
					o.notice(fmt.Sprintf("%s signed your guestbook: \"%s\"", p.name, text))
				}
			}
		}
	case "gb_clear":
		if !h.guestOwner(p, c, piece) {
			p.notice("Only the book's owner can clear it.")
			return
		}
		if fp, ok := h.rec.byShort[piece.O]; ok && fp != p.fp {
			h.audit(p, "guestbook clear", fmt.Sprintf("%s's guestbook at chunk %d,%d", h.rec.Display(fp), c[0], c[1]))
		}
		delete(h.guestbooks.Books, key)
		h.saveGuestbooks()
		p.notice("Guestbook cleared.")
	}
	h.sendGuestbook(p, c, piece)
}

// dropGuestbook forgets a guestbook's pages when the book is removed.
func (h *Hub) dropGuestbook(c [2]int64, id int64) {
	if _, ok := h.guestbooks.Books[guestKey(c, id)]; ok {
		delete(h.guestbooks.Books, guestKey(c, id))
		h.saveGuestbooks()
	}
}
