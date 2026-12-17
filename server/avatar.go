package main

import (
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"regexp"
)

var hashRe = regexp.MustCompile(`^[0-9a-f]{64}$`)

type upload struct {
	hash string
	size int
	buf  []byte
}

func (h *Hub) avatarPath(hash string) string {
	return filepath.Join(h.cfg.DataDir, "avatars", hash+".glb")
}

// validateGLB checks a binary glTF 2.0 file without rendering it: correct
// header, everything embedded (no external URIs, so nothing gets fetched),
// and a triangle budget. Every client also clamps the avatar's size on
// display, so an oversized model can never tower over the world.
func validateGLB(b []byte, maxTris int) error {
	if len(b) < 20 || string(b[:4]) != "glTF" {
		return errors.New("not a .glb file")
	}
	if binary.LittleEndian.Uint32(b[4:]) != 2 {
		return errors.New("only glTF 2.0 is supported")
	}
	if int(binary.LittleEndian.Uint32(b[8:])) != len(b) {
		return errors.New("glb length mismatch")
	}
	jlen := int(binary.LittleEndian.Uint32(b[12:]))
	if binary.LittleEndian.Uint32(b[16:]) != 0x4E4F534A || 20+jlen > len(b) {
		return errors.New("glb has no JSON chunk")
	}
	var doc struct {
		Buffers []struct {
			URI string `json:"uri"`
		} `json:"buffers"`
		Images []struct {
			URI string `json:"uri"`
		} `json:"images"`
		Accessors []struct {
			Count int `json:"count"`
		} `json:"accessors"`
		Meshes []struct {
			Primitives []struct {
				Mode       *int           `json:"mode"`
				Indices    *int           `json:"indices"`
				Attributes map[string]int `json:"attributes"`
			} `json:"primitives"`
		} `json:"meshes"`
	}
	if err := json.Unmarshal(b[20:20+jlen], &doc); err != nil {
		return errors.New("glb JSON is invalid")
	}
	for _, bf := range doc.Buffers {
		if bf.URI != "" {
			return errors.New("external buffers are not allowed; export as a single .glb")
		}
	}
	for _, im := range doc.Images {
		if im.URI != "" {
			return errors.New("external images are not allowed; export as a single .glb")
		}
	}
	if len(doc.Images) > 8 {
		return errors.New("too many textures (max 8)")
	}
	tris := 0
	for _, m := range doc.Meshes {
		for _, p := range m.Primitives {
			if p.Mode != nil && *p.Mode != 4 {
				continue
			}
			idx := -1
			if p.Indices != nil {
				idx = *p.Indices
			} else if pos, ok := p.Attributes["POSITION"]; ok {
				idx = pos
			}
			if idx >= 0 && idx < len(doc.Accessors) {
				tris += doc.Accessors[idx].Count / 3
			}
		}
	}
	if tris > maxTris {
		return errors.New("avatar has too many triangles")
	}
	return nil
}

// Called with h.mu held.
func (h *Hub) avatarBegin(p *Player, in *In) {
	if !hashRe.MatchString(in.Hash) || in.Size <= 0 || in.Size > h.cfg.Limits.AvatarMaxKB*1024 {
		p.notice("Avatar rejected: too large or bad hash.")
		return
	}
	if _, err := os.Stat(h.avatarPath(in.Hash)); err == nil {
		h.setAvatar(p, in.Hash)
		p.conn.Send(M{"t": "avatar_ok", "hash": in.Hash})
		return
	}
	if !p.avatarBucket.Allow(1) {
		p.notice("Avatar uploads are rate limited; try again in a minute.")
		return
	}
	p.up = &upload{hash: in.Hash, size: in.Size, buf: make([]byte, 0, in.Size)}
	p.conn.Send(M{"t": "avatar_send", "hash": in.Hash})
}

func (h *Hub) avatarPart(p *Player, in *In) {
	u := p.up
	if u == nil || u.hash != in.Hash {
		return
	}
	data, err := decodeB64(in.D)
	if err != nil || len(u.buf)+len(data) > u.size {
		p.up = nil
		p.notice("Avatar upload failed.")
		return
	}
	u.buf = append(u.buf, data...)
}

func (h *Hub) avatarEnd(p *Player, in *In) {
	u := p.up
	p.up = nil
	if u == nil || u.hash != in.Hash || len(u.buf) != u.size {
		p.notice("Avatar upload incomplete.")
		return
	}
	sum := sha256.Sum256(u.buf)
	if hex.EncodeToString(sum[:]) != u.hash {
		p.notice("Avatar upload corrupted (hash mismatch).")
		return
	}
	if err := validateGLB(u.buf, h.cfg.Limits.AvatarMaxTris); err != nil {
		p.notice("Avatar rejected: " + err.Error())
		return
	}
	if !h.disk.CanGrow(int64(len(u.buf))) {
		p.notice("Avatar rejected: the server's storage is full.")
		return
	}
	if err := h.disk.WriteFile(h.avatarPath(u.hash), u.buf); err != nil {
		p.notice("Avatar could not be saved.")
		return
	}
	h.setAvatar(p, u.hash)
	p.conn.Send(M{"t": "avatar_ok", "hash": u.hash})
}

func (h *Hub) setAvatar(p *Player, hash string) {
	p.avatar = hash
	if a := h.rec.Accounts[p.fp]; a != nil {
		a.Avatar = hash
		h.rec.dirty = true
	}
	h.broadcast(M{"t": "avatar", "id": p.id, "hash": hash}, nil)
}

func (h *Hub) avatarGet(p *Player, in *In) {
	if !hashRe.MatchString(in.Hash) || !p.avatarGetBucket.Allow(1) {
		return
	}
	b, err := os.ReadFile(h.avatarPath(in.Hash))
	if err != nil {
		return
	}
	const part = 48 * 1024
	n := (len(b) + part - 1) / part
	for i := 0; i < n; i++ {
		end := (i + 1) * part
		if end > len(b) {
			end = len(b)
		}
		p.conn.Send(M{"t": "avatar_data", "hash": in.Hash, "i": i, "n": n, "d": encodeB64(b[i*part : end])})
	}
}
