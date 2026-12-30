package main

import (
	"bufio"
	"crypto/rand"
	"crypto/tls"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"log"
	"math"
	"net"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

type Player struct {
	id     int
	fp     string // full fingerprint hex
	short  string // first 16 hex chars: owner tag on pieces
	name   string // display name: nick#tag
	nick   string
	conn   *Conn
	admin  bool // has every permission
	role   string
	perms  map[string]bool
	color  int
	avatar string

	chunk [2]int64
	pos   [3]float64
	yaw   float64
	anim  int
	face  int // expression, relayed as-is (0-7)
	moved time.Time

	// last position inside the charted (saved) world; used when a player
	// logs out or blacks out in Uncharted Waters
	chartC [2]int64
	chartP [3]float64

	graceUntil time.Time
	graceC     [2]int64
	graceP     [3]float64

	tpFrom int
	tpAt   time.Time

	up *upload

	chunkBucket, buildBucket, pasteBucket, chatBucket, shoutBucket, terrainBucket, nameBucket, useBucket, photoBucket, fishBucket *Bucket
	travelBucket, mapBucket                                                                                                       *Bucket
	avatarBucket, avatarGetBucket, miscBucket                                                                                     *Bucket
	noteBucket, voiceBucket                                                                                                       *Bucket
	pet                                                                                                                           string // pets.go
	strikes                                                                                                                       int
}

func (p *Player) notice(text string) {
	p.conn.Send(M{"t": "chat", "k": "sys", "text": text})
}

type Hub struct {
	mu      sync.Mutex
	cfg     Config
	disk    *Disk
	hist    *History
	store   *Store
	rec     *Records
	seed    uint32
	players map[int]*Player
	nextID  int

	ipMu    sync.Mutex
	ipConns map[string]int

	certPEM    string
	cfgPath    string
	spots      *SpotBook
	landmarks  *LandmarkBook // player-made, hidden (userlandmarks.go)
	photos     *PhotoBook    // albums for postcards and frames (photos.go)
	guestbooks *Guestbooks   // signatures in guestbook pieces (guestbook.go)
	events     *EventBook    // upcoming player events (events.go)

	authMu     sync.Mutex
	authRecent float64
	authAt     time.Time
}

func NewHub(cfg Config) (*Hub, error) {
	disk, err := NewDisk(cfg.DataDir, cfg.MaxStorageMB, cfg.MinFreeMB)
	if err != nil {
		return nil, err
	}
	h := &Hub{cfg: cfg, disk: disk, players: map[int]*Player{}, nextID: 1, ipConns: map[string]int{}}
	h.hist = NewHistory(cfg.DataDir, h.disk, cfg.HistoryDays)
	h.rec = LoadRecords(disk, cfg.DataDir)
	h.spots = loadSpots(cfg.DataDir)
	h.landmarks = loadLandmarks(cfg.DataDir)
	h.photos = loadPhotos(cfg.DataDir)
	h.guestbooks = loadGuestbooks(cfg.DataDir)
	h.events = loadEvents(cfg.DataDir)
	h.store, err = NewStore(disk, &h.cfg)
	if err != nil {
		return nil, err
	}
	newWorld := h.rec.Meta.Seed == 0 && h.store.ExploredCount() == 0
	h.seed = cfg.Seed
	if h.seed == 0 {
		h.seed = h.rec.Meta.Seed
	}
	if h.seed == 0 {
		var b [4]byte
		_, _ = rand.Read(b[:])
		h.seed = binary.LittleEndian.Uint32(b[:]) | 1
	}
	h.rec.Meta.Seed = h.seed
	h.setupWorldGen(newWorld)
	h.applyRoleRenames()
	if h.rec.Meta.Start == 0 {
		h.rec.Meta.Start = time.Now().Unix()
	}
	h.rec.dirty = true
	// spawn is always part of the world
	sc, _ := h.spawnPoint()
	for dx := int64(-1); dx <= 1; dx++ {
		for dy := int64(-1); dy <= 1; dy++ {
			h.store.Open(dx, dy)
			h.store.Open(sc[0]+dx, sc[1]+dy)
		}
	}
	h.rec.Save()
	return h, nil
}

// worldTime is seconds since the world began. Clients derive time of day
// (and the deterministic weather) from it plus day_len.
func (h *Hub) worldTime() float64 {
	if h.rec.Meta.TimeFrozen {
		return h.rec.Meta.FrozenAt
	}
	return float64(time.Now().UnixMilli())/1000 - float64(h.rec.Meta.Start) + h.rec.Meta.TimeOffset
}

// clockMsg tells games the clock and weather (sent on join, in pongs, and
// to everyone when an admin changes them).
func (h *Hub) clockMsg(t string) M {
	return M{"t": t, "time": h.worldTime(), "frozen": h.rec.Meta.TimeFrozen, "weather": h.rec.Meta.Weather}
}

// Default spawn: the spawn island at the world's centre (y -9999 = "place on
// the ground"). Admins can move it with /setspawn.
var spawnC = [2]int64{0, 0}
var spawnP = [3]float64{16, -9999, 16}

func (h *Hub) spawnPoint() ([2]int64, [3]float64) {
	if h.rec.Meta.SpawnSet {
		return h.rec.Meta.SpawnC, h.rec.Meta.SpawnP
	}
	return spawnC, spawnP
}

// ---------------------------------------------------------------- connections

func (h *Hub) ipAcquire(ip string) bool {
	h.ipMu.Lock()
	defer h.ipMu.Unlock()
	if h.ipConns[ip] >= h.cfg.MaxConnsPerIP {
		return false
	}
	h.ipConns[ip]++
	return true
}

func (h *Hub) ipRelease(ip string) {
	h.ipMu.Lock()
	defer h.ipMu.Unlock()
	if h.ipConns[ip]--; h.ipConns[ip] <= 0 {
		delete(h.ipConns, ip)
	}
}

// Proof-of-work difficulty rises when many clients try to join at once,
// which makes connection floods expensive for the attacker.
func (h *Hub) powBits() int {
	h.authMu.Lock()
	defer h.authMu.Unlock()
	now := time.Now()
	h.authRecent *= math.Exp(-now.Sub(h.authAt).Seconds() / 60)
	h.authAt = now
	h.authRecent++
	extra := int(math.Log2(1 + h.authRecent/8))
	b := h.cfg.PowBaseBits + extra
	if b > h.cfg.PowMaxBits {
		b = h.cfg.PowMaxBits
	}
	return b
}

func (h *Hub) serveConn(nc net.Conn) {
	ip, _, _ := net.SplitHostPort(nc.RemoteAddr().String())
	if !h.ipAcquire(ip) {
		nc.Close()
		return
	}
	defer h.ipRelease(ip)
	if tc, ok := nc.(*tls.Conn); ok {
		_ = tc.SetDeadline(time.Now().Add(15 * time.Second))
		if err := tc.Handshake(); err != nil {
			nc.Close()
			return
		}
		_ = tc.SetDeadline(time.Time{})
	}
	c := newConn(nc)
	defer c.Close()

	nonce := make([]byte, 16)
	_, _ = rand.Read(nonce)
	bits := h.powBits()
	c.Send(M{"t": "hello", "v": 2, "server": h.cfg.ServerName, "nonce": encodeB64(nonce), "bits": bits, "cert": h.certPEM})

	deny := func(reason string) {
		c.Send(M{"t": "denied", "reason": reason})
		time.Sleep(200 * time.Millisecond)
	}

	_ = nc.SetReadDeadline(time.Now().Add(time.Duration(h.cfg.AuthTimeoutSec) * time.Second))
	br := bufio.NewReaderSize(nc, 64*1024)
	frame, err := readFrame(br, 16*1024)
	if err != nil {
		return
	}
	var in In
	if json.Unmarshal(frame, &in) != nil || in.T != "auth" {
		deny("expected auth")
		return
	}
	pub, der, err := parsePublicKey(in.Pub)
	if err != nil {
		deny("bad key: " + err.Error())
		return
	}
	fpRaw, fp := fingerprint(der)
	if !powOK(nonce, fpRaw[:], in.Counter, bits) {
		deny("proof of work is invalid")
		return
	}
	if in.AV < 2 {
		deny("this server needs a newer version of Driftwide (please update your game)")
		return
	}
	if err := verifyAuth(pub, nonce, fpRaw[:], in.Counter, serverIDOf(h.certPEM), in.Sig); err != nil {
		deny("signature is invalid")
		return
	}
	p, reason := h.join(c, fp, in.Name)
	if p == nil {
		deny(reason)
		return
	}
	log.Printf("join %s (%s) from %s", p.name, fp[:16], ip)
	defer h.leave(p)

	for {
		_ = nc.SetReadDeadline(time.Now().Add(120 * time.Second))
		frame, err := readFrame(br, MaxFrame)
		if err != nil {
			return
		}
		var in In
		if json.Unmarshal(frame, &in) != nil {
			p.strikes++
			if p.strikes > 20 {
				return
			}
			continue
		}
		h.mu.Lock()
		h.handle(p, &in)
		h.mu.Unlock()
	}
}

var nickRe = regexp.MustCompile(`^[A-Za-z0-9_-]{2,16}$`)

func validNick(s string) (string, bool) {
	s = strings.TrimSpace(s)
	return s, nickRe.MatchString(s)
}

func sanitizeName(s string) string {
	if n, ok := validNick(s); ok {
		return n
	}
	return "Wanderer"
}

func (h *Hub) join(c *Conn, fp, reqName string) (*Player, string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	admin := h.cfg.isAdmin(fp)
	firstAdmin := false
	if !admin && h.cfg.FirstPlayerAdmin && len(h.cfg.Admins) == 0 && !h.rec.Meta.AdminAssigned {
		// the server's very first player: make them its admin, once
		admin, firstAdmin = true, true
		h.cfg.Admins = []string{fp}
		h.rec.Meta.AdminAssigned = true
		h.rec.dirty = true
		h.rec.Save()
		if h.cfg.PermPath != "" {
			if err := SaveSetting(h.cfg.PermPath, "admins", h.cfg.Admins); err != nil {
				log.Printf("couldn't save the first admin to %s: %v", h.cfg.PermPath, err)
			}
		}
		log.Printf("first player %s (%s) is now this server's admin", sanitizeName(reqName), fp[:16])
	}
	acct := h.rec.Accounts[fp]
	role := h.roleOf(fp, acct)
	perms := h.cfg.rolePerms(role)
	admin = hasPerm(perms, "*")
	if acct != nil && acct.Banned && !admin {
		return nil, "you are banned from this server"
	}
	if h.cfg.Mode == "allowlist" && !admin && !h.cfg.isAllowed(fp) {
		return nil, "this server is allowlist-only. Your key fingerprint: " + fp[:16]
	}
	for _, o := range h.players {
		if o.fp == fp {
			o.notice("You logged in from somewhere else.")
			o.conn.Close()
		}
	}
	if len(h.players) >= h.cfg.MaxPlayers {
		return nil, "server is full"
	}
	now := time.Now().Unix()
	want := sanitizeName(reqName)
	if acct == nil {
		acct = &Account{Name: want, Created: now, Found: []string{}}
		h.rec.Accounts[fp] = acct
		h.rec.byShort[fp[:16]] = fp
	} else if want != "Wanderer" {
		acct.Name = want // the nickname typed on the title screen wins
	}
	acct.LastSeen = now
	h.rec.dirty = true

	p := &Player{
		id: h.nextID, fp: fp, short: fp[:16], name: Display(acct.Name, fp), nick: acct.Name, conn: c, admin: admin, role: role, perms: perms,
		color: int(fp[0]) % 8, avatar: acct.Avatar, moved: time.Now(),
		chunkBucket: NewBucket(60, 300), buildBucket: NewBucket(10, 30), useBucket: NewBucket(4, 8), photoBucket: NewBucket(4, 20), fishBucket: NewBucket(1.0/3, 2), travelBucket: NewBucket(0.2, 2), mapBucket: NewBucket(0.5, 3), nameBucket: NewBucket(1.0/20, 2), terrainBucket: NewBucket(3000, 6000), pasteBucket: NewBucket(40, 512), chatBucket: NewBucket(1, 6),
		shoutBucket: NewBucket(0.1, 2), avatarBucket: NewBucket(1.0/30, 2), avatarGetBucket: NewBucket(2, 20),
		miscBucket: NewBucket(4, 10), noteBucket: NewBucket(10, 24), voiceBucket: NewBucket(voiceBytesPerSec, voiceBytesPerSec*2),
		pet: acct.Pet,
	}
	h.nextID++
	if !p.can("avatar") {
		p.avatar = ""
	}
	if acct.HasLast {
		p.chunk, p.pos = acct.LastC, acct.LastP
	} else {
		p.chunk, p.pos = h.spawnPoint()
	}
	p.chartC, p.chartP = p.chunk, p.pos
	p.graceUntil = time.Now().Add(5 * time.Second)
	p.graceC, p.graceP = p.chunk, p.pos

	journal := []M{}
	for _, key := range acct.Found {
		if d := h.rec.Discoveries[key]; d != nil {
			journal = append(journal, M{"key": key, "name": d.Name, "type": d.Type, "c": d.C, "p": d.P, "first_by": d.By})
		}
	}
	journal = append(journal, h.foundLandmarks(acct)...)
	c.Send(M{
		"t": "welcome", "id": p.id, "fp": fp[:16], "name": p.name, "nick": p.nick, "tag": fp[:6], "seed": h.seed,
		"server": h.cfg.ServerName, "motd": h.cfg.MOTD, "admin": admin, "role": role, "perms": permList(perms), "color": p.color,
		"spawn": M{"c": p.chunk, "p": p.pos}, "limits": h.cfg.Limits, "journal": journal, "seen": seenList(acct), "critters": h.cfg.Critters,
		"postcards": h.postcardList(acct), "album": h.albumIDs(p.fp), "caught": caughtOf(acct),
		"events": h.eventList(), "now": time.Now().Unix(), "grow_secs": h.growSecs(), "portals": h.cfg.AllowPortals,
		"pet": p.pet, "voice": h.cfg.Voice, "voice_radius": voiceRadius,
		"avatar": p.avatar, "max_radius": h.cfg.MaxRadiusChunks,
		"time": h.worldTime(), "frozen": h.rec.Meta.TimeFrozen, "weather": h.rec.Meta.Weather, "day_len": h.cfg.DayLengthMin * 60, "spots": h.spotList(), "max_players": h.cfg.MaxPlayers,
		"pre": h.cfg.prefixFor(role).Tag, "pc": h.cfg.prefixFor(role).Color,
		"world_gen": h.gen(), "invite_host": h.cfg.PublicAddress, "roles": h.roleNames(), "cert_fp": certFingerprint(h.certPEM),
	})
	others := []M{}
	for _, o := range h.players {
		others = append(others, h.withPrefix(o, M{"id": o.id, "name": o.name, "avatar": o.avatar, "color": o.color, "pet": o.pet}))
	}
	c.Send(M{"t": "players", "list": others})
	h.players[p.id] = p
	if firstAdmin {
		p.notice("You're the first player on this server, so you're its admin. Type /help for admin commands (/setspawn, /maxplayers, /kick, /ban, /backup...).")
	}
	h.broadcast(h.withPrefix(p, M{"t": "join", "id": p.id, "name": p.name, "avatar": p.avatar, "color": p.color, "pet": p.pet}), p)
	h.broadcast(M{"t": "chat", "k": "sys", "text": p.name + " washed ashore."}, p)
	return p, ""
}

func (h *Hub) leave(p *Player) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.players[p.id] != p {
		return
	}
	delete(h.players, p.id)
	if a := h.rec.Accounts[p.fp]; a != nil {
		a.HasLast, a.LastC, a.LastP = true, p.chartC, p.chartP
		a.LastSeen = time.Now().Unix()
		h.rec.dirty = true
	}
	h.broadcast(M{"t": "leave", "id": p.id}, nil)
	h.broadcast(M{"t": "chat", "k": "sys", "text": p.name + " sailed away."}, nil)
	log.Printf("leave %s", p.name)
}

// ---------------------------------------------------------------- messaging

// broadcast sends to everyone except `skip`. Caller holds h.mu.
func (h *Hub) broadcast(msg M, skip *Player) {
	b, _ := json.Marshal(msg)
	for _, o := range h.players {
		if o != skip {
			o.conn.SendRaw(b)
		}
	}
}

func (h *Hub) broadcastNear(msg M, c [2]int64) {
	b, _ := json.Marshal(msg)
	for _, o := range h.players {
		if chebyshev(o.chunk, c) <= int64(h.cfg.InterestRadius) {
			o.conn.SendRaw(b)
		}
	}
}

func (h *Hub) teleport(p *Player, c [2]int64, pos [3]float64) {
	p.chunk, p.pos = c, pos
	p.graceUntil = time.Now().Add(4 * time.Second)
	p.graceC, p.graceP = c, pos
	p.conn.Send(M{"t": "teleport", "c": c, "p": pos})
}

// ---------------------------------------------------------------- handlers

func (h *Hub) handle(p *Player, in *In) {
	switch in.T {
	case "state":
		h.onState(p, in)
	case "chunks":
		h.onChunks(p, in)
	case "build":
		h.onBuild(p, in)
	case "unbuild":
		h.onUnbuild(p, in)
	case "build_many":
		h.onBuildMany(p, in)
	case "paint":
		h.onPaint(p, in)
	case "use":
		h.onUse(p, in)
	case "terrain":
		h.onTerrain(p, in)
	case "travel":
		h.onTravel(p, in)
	case "map_req":
		h.onMapReq(p, in)
	case "chat":
		if p.chatBucket.Allow(1) {
			h.onChat(p, in.Text)
		}
	case "discover":
		h.onDiscover(p, in)
	case "spot":
		h.onSpot(p, in)
	case "catch":
		h.onCatch(p, in)
	case "photo_up":
		h.onPhotoUp(p, in)
	case "photo_get":
		h.onPhotoGet(p, in)
	case "postcard":
		h.onPostcard(p, in)
	case "gb_get", "gb_sign", "gb_clear":
		h.onGuestbook(p, in)
	case "bp_send":
		h.onBlueprintSend(p, in)
	case "note":
		h.onNote(p, in)
	case "voice":
		h.onVoice(p, in)
	case "frame":
		h.onFrame(p, in)
	case "blackout":
		// stamina ran out in Uncharted Waters: wash ashore at the last charted spot
		if p.miscBucket.Allow(1) {
			p.notice("The current drags you under... you wake on a familiar shore.")
			h.teleport(p, p.chartC, p.chartP)
		}
	case "avatar_begin":
		if p.deny("avatar", "use a custom avatar") {
			return
		}
		h.avatarBegin(p, in)
	case "avatar_part":
		h.avatarPart(p, in)
	case "avatar_end":
		h.avatarEnd(p, in)
	case "avatar_get":
		h.avatarGet(p, in)
	case "ping":
		p.conn.Send(h.clockMsg("pong"))
	}
}

// GroundSpeed caps horizontal speed (m/s) for players who can't fly.
const GroundSpeed = 13.0

func (h *Hub) onState(p *Player, in *In) {
	if !validChunk(in.C) || len(in.P) != 3 {
		return
	}
	for _, v := range in.P {
		if math.IsNaN(v) || math.IsInf(v, 0) || math.Abs(v) > 100000 {
			return
		}
	}
	c, pos := normalizePos([2]int64{in.C[0], in.C[1]}, [3]float64{in.P[0], in.P[1], in.P[2]})
	now := time.Now()
	if now.Before(p.graceUntil) {
		// after a teleport, ignore stale updates from before the jump
		if flatDist(c, pos, p.graceC, p.graceP) > 64 {
			return
		}
	} else {
		dt := now.Sub(p.moved).Seconds()
		if dt > 2 {
			dt = 2
		}
		limit := h.cfg.Limits.MaxSpeed
		if !h.cfg.Limits.AllowFlight || !p.can("fly") {
			// without flight nobody outruns a sprint (9.5 m/s) by much
			limit = math.Min(limit, GroundSpeed)
		}
		if flatDist(c, pos, p.chunk, p.pos) > limit*dt+6 {
			h.teleport(p, p.chunk, p.pos)
			return
		}
	}
	p.chunk, p.pos, p.yaw, p.anim, p.moved = c, pos, in.Yaw, in.Anim, now
	p.face = in.Face & 7
	if h.store.IsExplored(c[0], c[1]) && pos[1] > -20 {
		p.chartC, p.chartP = c, pos
	}
	h.checkLandmarks(p)
}

func (h *Hub) onChunks(p *Player, in *In) {
	if len(in.Chunks) > 128 || !p.chunkBucket.Allow(float64(len(in.Chunks))) {
		p.conn.Send(M{"t": "slow"})
		return
	}
	for _, cc := range in.Chunks {
		if !validChunk(cc) {
			continue
		}
		cx, cy := cc[0], cc[1]
		// only chunks near the player can be explored, so nobody can
		// claim far-away territory by just asking for it
		near := chebyshev([2]int64{cx, cy}, p.chunk) <= int64(h.cfg.Limits.ViewRadius)+2
		var open bool
		if near {
			open = h.store.Open(cx, cy)
		} else {
			open = h.store.IsExplored(cx, cy)
		}
		if open {
			d := h.store.Get(cx, cy)
			msg := M{"t": "chunk", "c": cc, "s": "open", "p": d.Pieces, "claim": h.claimInfo(p, [2]int64{cx, cy})}
			if d.Terrain != nil && !d.Terrain.empty() {
				msg["te"] = d.Terrain
			}
			p.conn.Send(msg)
		} else if near {
			p.conn.Send(M{"t": "chunk", "c": cc, "s": "uncharted"})
		}
	}
}

func (h *Hub) onDiscover(p *Player, in *In) {
	if len(in.R) != 2 || !p.miscBucket.Allow(1) {
		return
	}
	lm := landmarkFor(in.R[0], in.R[1], h.seed)
	if !h.gen().Landmarks || !lm.OK || !h.store.IsExplored(lm.CX, lm.CY) {
		return
	}
	lc, lp := [2]int64{lm.CX, lm.CY}, [3]float64{lm.LX, 0, lm.LZ}
	if flatDist(p.chunk, p.pos, lc, lp) > 30 {
		return
	}
	key := itoa(lm.RX) + "," + itoa(lm.RY)
	acct := h.rec.Accounts[p.fp]
	if acct == nil {
		return
	}
	for _, k := range acct.Found {
		if k == key {
			return
		}
	}
	d := h.rec.Discoveries[key]
	if d == nil {
		d = &Discovery{Name: lm.Name, Type: lm.Type, By: p.name, At: time.Now().Unix(), C: lc, P: [2]float64{lm.LX, lm.LZ}}
		h.rec.Discoveries[key] = d
		h.broadcast(M{"t": "chat", "k": "event", "text": p.name + " was the first to discover " + lm.Name + "!"}, nil)
	}
	acct.Found = append(acct.Found, key)
	h.rec.dirty = true
	p.conn.Send(M{"t": "journal_add", "entry": M{"key": key, "name": d.Name, "type": d.Type, "c": d.C, "p": d.P, "first_by": d.By}})
}

// ---------------------------------------------------------------- loops

func (h *Hub) tickLoop() {
	t := time.NewTicker(100 * time.Millisecond)
	tick := 0
	for range t.C {
		h.mu.Lock()
		tick++
		if tick%50 == 0 {
			h.tickEvents(time.Now())
		}
		if tick%10 == 0 {
			// once a second: keep charted land loaded around everyone
			near := make([][2]int64, 0, len(h.players))
			for _, p := range h.players {
				near = append(near, p.chunk)
			}
			h.store.KeepNear(near)
		}
		r := int64(h.cfg.InterestRadius)
		for _, p := range h.players {
			var list [][]any
			for _, o := range h.players {
				if o == p || chebyshev(o.chunk, p.chunk) > r {
					continue
				}
				list = append(list, []any{o.id, o.chunk[0], o.chunk[1], r2(o.pos[0]), r2(o.pos[1]), r2(o.pos[2]), r2(o.yaw), o.anim, o.face})
			}
			if len(list) > 0 {
				p.conn.Send(M{"t": "states", "s": list})
			}
		}
		h.mu.Unlock()
	}
}

func (h *Hub) flushLoop() {
	t := time.NewTicker(10 * time.Second)
	for range t.C {
		h.Flush()
	}
}

func (h *Hub) Flush() {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.store.Flush()
	h.hist.Flush()
	h.rec.Save()
}

// ---------------------------------------------------------------- helpers

func r2(v float64) float64 { return math.Round(v*100) / 100 }

func encodeB64(b []byte) string          { return base64.StdEncoding.EncodeToString(b) }
func decodeB64(s string) ([]byte, error) { return base64.StdEncoding.DecodeString(s) }

func itoa(v int64) string { return strconv.FormatInt(v, 10) }
