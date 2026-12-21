package main

// Photos, postcards and photo frames.
//
// Photo mode can upload a picture (a small JPEG the game makes from the
// screen) into your album on the server. From there it can be sent as a
// postcard with a note to any player, online or not, or shown in a Photo
// Frame piece. Photos are kept as files under data/photos, counted against
// the server's disk space, with a per-player album limit; postcards live in
// the recipient's account (the newest 50).

import (
	"bytes"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

const (
	photoMaxBytes = 96 * 1024 // what the game sends is ~20-40 KB
	postcardKeep  = 50
	frameKind     = 50 // the Photo Frame piece
)

type Photo struct {
	ID    string `json:"id"`
	Owner string `json:"owner"`
	At    int64  `json:"at"`
	Size  int    `json:"size"`
}

type PhotoBook struct {
	Photos []*Photo `json:"photos"`
	byID   map[string]*Photo
}

type Postcard struct {
	From  string `json:"from"` // fingerprint
	Photo string `json:"photo"`
	Note  string `json:"note"`
	At    int64  `json:"at"`
}

func (h *Hub) photoDir() string { return filepath.Join(h.cfg.DataDir, "photos") }

func loadPhotos(dir string) *PhotoBook {
	pb := &PhotoBook{}
	if b, err := os.ReadFile(filepath.Join(dir, "photos", "index.json")); err == nil {
		_ = json.Unmarshal(b, pb)
	}
	pb.byID = map[string]*Photo{}
	for _, ph := range pb.Photos {
		pb.byID[ph.ID] = ph
	}
	return pb
}

func (h *Hub) savePhotoIndex() {
	_ = os.MkdirAll(h.photoDir(), 0o755)
	if b, err := json.Marshal(h.photos); err == nil {
		_ = h.disk.WriteFile(filepath.Join(h.photoDir(), "index.json"), b)
	}
}

func validPhotoID(id string) bool {
	if len(id) != 16 {
		return false
	}
	_, err := hex.DecodeString(id)
	return err == nil
}

func (h *Hub) albumOf(fp string) []*Photo {
	var out []*Photo
	for _, ph := range h.photos.Photos {
		if ph.Owner == fp {
			out = append(out, ph)
		}
	}
	return out
}

// photo_up: a new picture for your album. Answers photo_ok with its id
// (and echoes "n", so the game knows which upload it was).
func (h *Hub) onPhotoUp(p *Player, in *In) {
	if !p.photoBucket.Allow(4) {
		p.notice("Slow down a little with the photos.")
		return
	}
	raw, err := base64.StdEncoding.DecodeString(in.Img)
	if err != nil || len(raw) < 64 || len(raw) > photoMaxBytes ||
		!bytes.HasPrefix(raw, []byte{0xFF, 0xD8, 0xFF}) || !bytes.HasSuffix(raw, []byte{0xFF, 0xD9}) {
		p.notice("That photo couldn't be saved (it must be a small JPEG).")
		return
	}
	if m := h.cfg.MaxPhotosPerPlayer; m <= 0 || len(h.albumOf(p.fp)) >= m {
		if m <= 0 {
			p.notice("This server doesn't keep photos.")
		} else {
			p.notice(fmt.Sprintf("Your album is full (%d photos). /photos delete 5 removes your 5 oldest.", m))
		}
		return
	}
	if !h.disk.CanGrow(int64(len(raw)) + 256) {
		p.notice("The server's storage is full.")
		return
	}
	idb := make([]byte, 8)
	_, _ = rand.Read(idb)
	id := hex.EncodeToString(idb)
	_ = os.MkdirAll(h.photoDir(), 0o755)
	if err := h.disk.WriteFile(filepath.Join(h.photoDir(), id+".jpg"), raw); err != nil {
		p.notice("That photo couldn't be saved.")
		return
	}
	ph := &Photo{ID: id, Owner: p.fp, At: time.Now().Unix(), Size: len(raw)}
	h.photos.Photos = append(h.photos.Photos, ph)
	h.photos.byID[id] = ph
	h.savePhotoIndex()
	p.conn.Send(M{"t": "photo_ok", "photo": id, "n": in.N, "album": h.albumIDs(p.fp)})
}

func (h *Hub) albumIDs(fp string) []string {
	out := []string{}
	for _, ph := range h.albumOf(fp) {
		out = append(out, ph.ID)
	}
	return out
}

// photo_get: the picture for an id (for postcards and frames).
func (h *Hub) onPhotoGet(p *Player, in *In) {
	if !validPhotoID(in.Photo) || !p.photoBucket.Allow(1) {
		return
	}
	if h.photos.byID[in.Photo] == nil {
		p.conn.Send(M{"t": "photo", "photo": in.Photo, "gone": true})
		return
	}
	raw, err := os.ReadFile(filepath.Join(h.photoDir(), in.Photo+".jpg"))
	if err != nil {
		p.conn.Send(M{"t": "photo", "photo": in.Photo, "gone": true})
		return
	}
	p.conn.Send(M{"t": "photo", "photo": in.Photo, "img": base64.StdEncoding.EncodeToString(raw)})
}

func (h *Hub) postcardMsg(c Postcard) M {
	return M{"from": h.rec.Display(c.From), "photo": c.Photo, "note": c.Note, "at": c.At}
}

// postcard: send one of your photos with a note to a player.
func (h *Hub) onPostcard(p *Player, in *In) {
	if !p.photoBucket.Allow(4) {
		p.notice("Slow down a little with the postcards.")
		return
	}
	ph := h.photos.byID[in.Photo]
	if ph == nil || ph.Owner != p.fp {
		p.notice("That photo isn't in your album.")
		return
	}
	fp, acct, why := h.rec.FindByName(strings.TrimSpace(in.To))
	if acct == nil {
		p.notice(why)
		return
	}
	note := cleanText(in.Note)
	if len([]rune(note)) > 200 {
		note = string([]rune(note)[:200])
	}
	c := Postcard{From: p.fp, Photo: ph.ID, Note: note, At: time.Now().Unix()}
	acct.Postcards = append(acct.Postcards, c)
	if len(acct.Postcards) > postcardKeep {
		acct.Postcards = acct.Postcards[len(acct.Postcards)-postcardKeep:]
	}
	h.rec.dirty = true
	for _, o := range h.players {
		if o.fp == fp {
			o.conn.Send(M{"t": "postcard", "card": h.postcardMsg(c)})
		}
	}
	p.notice("Postcard sent to " + h.rec.Display(fp) + ".")
}

func (h *Hub) postcardList(a *Account) []M {
	out := []M{}
	if a == nil {
		return out
	}
	for _, c := range a.Postcards {
		out = append(out, h.postcardMsg(c))
	}
	return out
}

// frame: put one of your photos in a Photo Frame you're allowed to build at.
func (h *Hub) onFrame(p *Player, in *In) {
	if !validChunk(in.C) || !p.useBucket.Allow(1) {
		return
	}
	c := [2]int64{in.C[0], in.C[1]}
	piece := h.store.Find(c[0], c[1], in.ID)
	if piece == nil || piece.K != frameKind {
		return
	}
	if !h.canBuild(p, c) {
		p.notice("You can't change things on this plot.")
		return
	}
	pos := [3]float64{float64(piece.P[0]), float64(piece.P[1]), float64(piece.P[2])}
	if flatDist(p.chunk, p.pos, c, pos) > useReach {
		return
	}
	photo := ""
	if in.Photo != "" {
		ph := h.photos.byID[in.Photo]
		if ph == nil || ph.Owner != p.fp {
			p.notice("That photo isn't in your album.")
			return
		}
		photo = ph.ID
	}
	piece.T = photo
	h.store.Touch(c[0], c[1])
	h.broadcastNear(M{"t": "frame", "c": c, "id": in.ID, "photo": photo}, c)
}

// /photos [delete N]: your album.
func (h *Hub) photosCmd(p *Player, args []string) {
	mine := h.albumOf(p.fp)
	if len(args) >= 2 && strings.EqualFold(args[0], "delete") {
		n := 0
		fmt.Sscanf(args[1], "%d", &n)
		if n <= 0 {
			p.notice("Usage: /photos delete <how many>   (your oldest go first)")
			return
		}
		sort.Slice(mine, func(i, j int) bool { return mine[i].At < mine[j].At })
		if n > len(mine) {
			n = len(mine)
		}
		gone := map[string]bool{}
		for _, ph := range mine[:n] {
			gone[ph.ID] = true
			h.disk.Remove(filepath.Join(h.photoDir(), ph.ID+".jpg"))
			delete(h.photos.byID, ph.ID)
		}
		keep := h.photos.Photos[:0]
		for _, ph := range h.photos.Photos {
			if !gone[ph.ID] {
				keep = append(keep, ph)
			}
		}
		h.photos.Photos = keep
		h.savePhotoIndex()
		p.conn.Send(M{"t": "album", "album": h.albumIDs(p.fp)})
		p.notice(fmt.Sprintf("Deleted %d photos. Frames and postcards that showed them will be blank.", n))
		return
	}
	p.notice(fmt.Sprintf("Your album: %d of %d photos. Take them in photo mode (F2); /photos delete <n> removes your oldest.",
		len(mine), h.cfg.MaxPhotosPerPlayer))
}
