package main

import (
	"archive/tar"
	"bufio"
	"bytes"
	"compress/gzip"
	"crypto"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"math"
	"math/big"
	"net"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

type tc struct {
	t    *testing.T
	conn net.Conn
	r    *bufio.Reader
	msgs chan M
	id   int
}

func dial(t *testing.T, h *Hub, name string) *tc {
	a, b := net.Pipe()
	go h.serveConn(&fakeAddrConn{Conn: b})
	c := &tc{t: t, conn: a, r: bufio.NewReader(a), msgs: make(chan M, 4096)}
	hello := c.read()
	key, _ := rsa.GenerateKey(rand.Reader, 2048)
	der, _ := x509.MarshalPKIXPublicKey(&key.PublicKey)
	fp := sha256.Sum256(der)
	nonce, _ := base64.StdEncoding.DecodeString(hello["nonce"].(string))
	bits := int(hello["bits"].(float64))
	var ctr uint64
	for ; !powOK(nonce, fp[:], ctr, bits); ctr++ {
	}
	sig, _ := rsa.SignPKCS1v15(rand.Reader, key, crypto.SHA256, authDigest(nonce, fp[:], ctr, serverIDOf(h.certPEM)))
	c.send(M{"t": "auth", "av": 2, "pub": string(pem.EncodeToMemory(&pem.Block{Type: "PUBLIC KEY", Bytes: der})), "name": name, "counter": ctr, "sig": base64.StdEncoding.EncodeToString(sig)})
	w := c.read()
	if w["t"] != "welcome" {
		t.Fatalf("%s not welcomed: %v", name, w)
	}
	c.id = int(w["id"].(float64))
	go func() {
		for {
			var hdr [4]byte
			if _, err := c.r.Read(hdr[:1]); err != nil {
				return
			}
			if _, err := readFull(c.r, hdr[1:]); err != nil {
				return
			}
			b := make([]byte, binary.BigEndian.Uint32(hdr[:]))
			if _, err := readFull(c.r, b); err != nil {
				return
			}
			var m M
			json.Unmarshal(b, &m)
			c.msgs <- m
		}
	}()
	return c
}

func readFull(r *bufio.Reader, b []byte) (int, error) {
	n := 0
	for n < len(b) {
		k, err := r.Read(b[n:])
		n += k
		if err != nil {
			return n, err
		}
	}
	return n, nil
}

func (c *tc) read() M {
	b, err := readFrame(c.r, MaxFrame)
	if err != nil {
		c.t.Fatal(err)
	}
	var m M
	json.Unmarshal(b, &m)
	return m
}

func (c *tc) send(v any) {
	b, _ := json.Marshal(v)
	writeFrame(c.conn, b)
}

// wait for a message matching f
func (c *tc) want(desc string, f func(M) bool) M {
	deadline := time.After(3 * time.Second)
	for {
		select {
		case m := <-c.msgs:
			if f(m) {
				return m
			}
		case <-deadline:
			c.t.Fatalf("timed out waiting for %s", desc)
		}
	}
}

func (c *tc) wantChat(sub string) {
	c.want("chat containing "+sub, func(m M) bool {
		s, _ := m["text"].(string)
		if m["t"] == "chat" && os.Getenv("DW_DEBUG_CHAT") != "" {
			println("CHAT:", s)
		}
		return m["t"] == "chat" && strings.Contains(s, sub)
	})
}

type fakeAddrConn struct{ net.Conn }

func (f *fakeAddrConn) RemoteAddr() net.Addr {
	return &net.TCPAddr{IP: net.IPv4(10, 0, 0, byte(time.Now().UnixNano()%250+1)), Port: 1}
}

func TestBuildingAndPlots(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false // tests that need an admin set one explicitly
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	owner := dial(t, h, "Owner")
	guest := dial(t, h, "Guest")
	at := M{"t": "state", "c": []int{0, 0}, "p": []float64{16, 5, 16}, "yaw": 0, "anim": 0}
	owner.send(at)
	guest.send(at)
	time.Sleep(100 * time.Millisecond)

	// owner claims the chunk
	owner.send(M{"t": "chat", "text": "/claim"})
	owner.wantChat("Claimed chunk 0, 0")
	guest.want("claim update", func(m M) bool {
		cl, _ := m["claim"].(map[string]any)
		return m["t"] == "claim" && cl != nil && cl["can"] == false && strings.HasPrefix(fmt.Sprint(cl["owner"]), "Owner#")
	})

	// guest can't build on the plot
	guest.send(M{"t": "build", "c": []int{0, 0}, "p": []float64{17, 5, 17}, "k": 0, "r": 5, "col": 3, "n": 1})
	guest.wantChat("someone else's plot")

	// owner builds a sign with text and gets an undo nonce back
	owner.send(M{"t": "build", "c": []int{0, 0}, "p": []float64{17, 5, 17}, "k": 45, "r": 23, "col": 15, "tx": "Kai's Tiki Bar\x07", "n": 42})
	pm := owner.want("own piece echo", func(m M) bool { return m["t"] == "piece" && m["n"] == float64(42) })
	piece := pm["piece"].(map[string]any)
	if piece["tx"] != "Kai's Tiki Bar" || piece["r"] != float64(23) {
		t.Fatalf("sign stored wrong: %v", piece)
	}
	id := piece["id"]

	// bad rotation / colour rejected silently-or-noticed, nothing placed
	owner.send(M{"t": "build", "c": []int{0, 0}, "p": []float64{18, 5, 18}, "k": 0, "r": 24, "col": 0})
	owner.wantChat("unknown piece")

	// guest can't paint or remove it
	guest.send(M{"t": "paint", "c": []int{0, 0}, "id": id, "col": 1})
	guest.send(M{"t": "unbuild", "c": []int{0, 0}, "id": id})
	guest.wantChat("belongs to someone else")

	// trust the guest: now they can build, paint and remove here
	owner.send(M{"t": "chat", "text": "/trust Guest"})
	owner.wantChat("can now build")
	guest.send(M{"t": "paint", "c": []int{0, 0}, "id": id, "col": 4})
	guest.want("repaint", func(m M) bool { return m["t"] == "repaint" && m["col"] == float64(4) })

	// paste 20 pieces in one batch
	var batch []M
	for i := 0; i < 20; i++ {
		batch = append(batch, M{"c": []int{0, 0}, "p": []float64{float64(i), 5, 2}, "k": i % 47, "r": i % 24, "col": i % 16, "n": 100 + i})
	}
	guest.send(M{"t": "build_many", "pieces": batch})
	got := 0
	for got < 20 {
		guest.want("pasted piece", func(m M) bool { return m["t"] == "piece" && m["by"] == float64(guest.id) })
		got++
	}

	// untrust: blocked again
	owner.send(M{"t": "chat", "text": "/untrust Guest"})
	owner.wantChat("no longer build")
	guest.send(M{"t": "build", "c": []int{0, 0}, "p": []float64{20, 5, 20}, "k": 0, "r": 0, "col": 0})
	guest.wantChat("someone else's plot")

	// owner removes the sign; the guest sees it go
	owner.send(M{"t": "unbuild", "c": []int{0, 0}, "id": id})
	guest.want("unpiece", func(m M) bool { return m["t"] == "unpiece" && m["id"] == id })

	h.mu.Lock()
	n := len(h.store.Get(0, 0).Pieces)
	ga := h.rec.Accounts[h.rec.byShort[findShort(h, "Guest")]]
	h.mu.Unlock()
	if n != 20 {
		t.Fatalf("expected 20 pieces left, got %d", n)
	}
	if ga == nil || ga.Pieces != 20 {
		t.Fatalf("guest piece count wrong: %+v", ga)
	}
	h.Flush()
}

func findShort(h *Hub, name string) string {
	for fp, a := range h.rec.Accounts {
		if a.Name == name {
			return fp[:16]
		}
	}
	return ""
}

func TestTerrainEditing(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false // tests that need an admin set one explicitly
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	owner := dial(t, h, "Shaper")
	guest := dial(t, h, "Visitor")
	at := M{"t": "state", "c": []int{0, 0}, "p": []float64{16, 5, 16}, "yaw": 0, "anim": 0}
	owner.send(at)
	guest.send(at)
	time.Sleep(100 * time.Millisecond)
	owner.send(M{"t": "chat", "text": "/claim"})
	owner.wantChat("Claimed")

	// owner raises a vertex inside the plot and one on the shared edge with chunk (1,0)
	owner.send(M{"t": "terrain", "v": [][]int{{5, 5, 250, 0}, {16, 4, -120, 4}}})
	guest.want("relayed terrain", func(m M) bool {
		v, _ := m["v"].([]any)
		return m["t"] == "terrain" && len(v) == 2
	})
	h.mu.Lock()
	a := h.store.Get(0, 0).Terrain
	b := h.store.Get(1, 0).Terrain
	h.mu.Unlock()
	if a == nil || a.H[5*17+5] != 250 || a.H[4*17+16] != -120 || a.P[4*17+16] != 4 {
		t.Fatalf("chunk (0,0) edit wrong: %+v", a)
	}
	if b == nil || b.H[4*17+0] != -120 || b.P[4*17+0] != 4 {
		t.Fatal("shared edge vertex not written to neighbour chunk (1,0)")
	}

	// a fresh chunk request carries the edits
	guest.send(M{"t": "chunks", "chunks": [][]int{{0, 0}}})
	guest.want("chunk with terrain", func(m M) bool {
		te, _ := m["te"].(map[string]any)
		if m["t"] != "chunk" || te == nil {
			return false
		}
		hs := te["h"].([]any)
		return hs[5*17+5] == float64(250)
	})

	// the guest can't reshape the owner's plot: gets the true values back
	guest.send(M{"t": "terrain", "v": [][]int{{5, 5, 900, 0}}})
	guest.want("rejection with authoritative value", func(m M) bool {
		v, _ := m["v"].([]any)
		if m["t"] != "terrain" || len(v) != 1 {
			return false
		}
		row := v[0].([]any)
		return row[2] == float64(250)
	})
	guest.wantChat("someone else's plot")

	// the guest CAN shape unclaimed land next door, but not out-of-range values or far away
	guest.send(M{"t": "terrain", "v": [][]int{{20, 4, 300, 1}}})
	owner.want("guest edit relayed", func(m M) bool { return m["t"] == "terrain" })
	guest.send(M{"t": "terrain", "v": [][]int{{20, 6, 99999, 0}}})
	guest.want("range rejection", func(m M) bool {
		v, _ := m["v"].([]any)
		return m["t"] == "terrain" && len(v) == 1 && v[0].([]any)[2] == float64(0)
	})
	guest.send(M{"t": "terrain", "v": [][]int{{16 * 40, 0, 100, 0}}})
	guest.wantChat("Can't reshape")

	// restoring everything to natural removes the edit layer on save
	owner.send(M{"t": "terrain", "v": [][]int{{5, 5, 0, 0}, {16, 4, 0, 0}}})
	guest.send(M{"t": "terrain", "v": [][]int{{20, 4, 0, 0}}})
	time.Sleep(150 * time.Millisecond)
	h.Flush()
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.store.Get(0, 0).Terrain != nil || h.store.Get(1, 0).Terrain != nil {
		t.Fatal("empty terrain edits should be dropped on save")
	}
}

func TestNicknamesWithTags(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false // tests that need an admin set one explicitly
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	a := dial(t, h, "Kai")
	b := dial(t, h, "Kai")
	c := dial(t, h, "Mele")
	h.mu.Lock()
	pa, pb := h.players[a.id], h.players[b.id]
	h.mu.Unlock()
	if pa.name != "Kai#"+pa.fp[:6] || pb.name != "Kai#"+pb.fp[:6] || pa.name == pb.name {
		t.Fatalf("display names wrong: %q %q", pa.name, pb.name)
	}
	at := M{"t": "state", "c": []int{0, 0}, "p": []float64{16, 5, 16}, "yaw": 0, "anim": 0}
	for _, x := range []*tc{a, b, c} {
		x.send(at)
	}
	time.Sleep(80 * time.Millisecond)

	// chat shows nickname#tag
	a.send(M{"t": "chat", "text": "aloha"})
	c.want("chat from Kai#tag", func(m M) bool { return m["t"] == "chat" && m["from"] == pa.name })

	// a bare shared nickname is ambiguous; the tag resolves it
	c.send(M{"t": "chat", "text": "/w Kai hi"})
	c.wantChat("people are called Kai")
	c.send(M{"t": "chat", "text": "/w Kai#" + pb.fp[:6] + " hi there"})
	b.want("whisper", func(m M) bool { return m["t"] == "chat" && m["k"] == "whisper" && m["text"] == "hi there" })
	c.send(M{"t": "chat", "text": "/w #" + pa.fp[:6] + " tag only"})
	a.want("whisper by tag", func(m M) bool { return m["k"] == "whisper" && m["text"] == "tag only" })

	// renaming keeps the tag; '#' can't be used to fake someone else's tag
	b.send(M{"t": "chat", "text": "/name Kai#" + pa.fp[:6]})
	b.wantChat("Nicknames are 2-16")
	b.send(M{"t": "chat", "text": "/name Keoni"})
	c.want("rename", func(m M) bool { return m["t"] == "rename" && m["name"] == "Keoni#"+pb.fp[:6] })
	c.send(M{"t": "chat", "text": "/w Kai only one now"})
	a.want("unambiguous whisper", func(m M) bool { return m["k"] == "whisper" && m["text"] == "only one now" })
}

func TestSpotsMapAndBackups(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false // tests that need an admin set one explicitly
	cfg.DataDir = t.TempDir()
	cfg.BackupDir = t.TempDir()
	cfg.BackupKeep = 2
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	cfg.MaxSpotsPerPlayer = 2
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	a := dial(t, h, "Guide")
	b := dial(t, h, "Tourist")
	a.send(M{"t": "state", "c": []int{1, 1}, "p": []float64{10, 4, 10}, "yaw": 0, "anim": 0})
	b.send(M{"t": "state", "c": []int{-1, -1}, "p": []float64{5, 3, 5}, "yaw": 0, "anim": 0})
	time.Sleep(80 * time.Millisecond)

	// share a Spot: everyone gets the updated list
	a.send(M{"t": "chat", "text": "/spot add Sunset Bar"})
	sl := b.want("spots list", func(m M) bool {
		l, _ := m["list"].([]any)
		return m["t"] == "spots" && len(l) == 1
	})
	spot := sl["list"].([]any)[0].(map[string]any)
	if spot["name"] != "Sunset Bar" || !strings.HasPrefix(fmt.Sprint(spot["owner"]), "Guide#") {
		t.Fatalf("spot wrong: %v", spot)
	}
	// per-player limit
	a.send(M{"t": "chat", "text": "/spot add Two"})
	a.send(M{"t": "chat", "text": "/spot add Three"})
	a.wantChat("this server's limit")

	// travel takes the tourist there
	b.send(M{"t": "travel", "id": spot["id"]})
	tp := b.want("teleport", func(m M) bool { return m["t"] == "teleport" })
	c := tp["c"].([]any)
	if c[0] != float64(1) || c[1] != float64(1) {
		t.Fatalf("travelled to the wrong place: %v", tp)
	}
	b.wantChat("Welcome to Sunset Bar")

	// map: charted bitmap + plots
	a.send(M{"t": "chat", "text": "/claim"})
	a.wantChat("Claimed")
	a.send(M{"t": "map_req", "c": []int{1, 1}})
	mp := a.want("map", func(m M) bool { return m["t"] == "map" })
	bits, _ := base64.StdEncoding.DecodeString(mp["charted"].(string))
	n := 2*MapRadius + 1
	isCharted := func(cx, cy int) bool {
		k := (cy-1+MapRadius)*n + (cx - 1 + MapRadius)
		return bits[k/8]&(1<<(k%8)) != 0
	}
	if !isCharted(0, 0) || !isCharted(1, 1) || isCharted(40, 40) {
		t.Fatal("charted bitmap wrong")
	}
	plots := mp["plots"].([]any)
	if len(plots) != 1 || plots[0].([]any)[2] != float64(1) {
		t.Fatalf("plots wrong: %v", plots)
	}

	// backups: archive contains the world, old ones are pruned
	var last string
	for i := 0; i < 3; i++ {
		p, err := h.Backup()
		if err != nil {
			t.Fatal(err)
		}
		last = p
		time.Sleep(1100 * time.Millisecond) // distinct timestamps
	}
	entries, _ := os.ReadDir(cfg.BackupDir)
	kept := 0
	for _, e := range entries {
		if strings.HasSuffix(e.Name(), ".tar.gz") {
			kept++
		}
	}
	if kept != 2 {
		t.Fatalf("expected 2 backups kept, got %d", kept)
	}
	f, _ := os.Open(last)
	zr, _ := gzip.NewReader(f)
	tr := tar.NewReader(zr)
	seen := map[string]bool{}
	for {
		hdr, err := tr.Next()
		if err != nil {
			break
		}
		seen[hdr.Name] = true
	}
	for _, want := range []string{"spots.json", "claims.json", "accounts.json", "world/charted/index.json"} {
		if !seen[want] {
			t.Fatalf("backup missing %s (has %v)", want, seen)
		}
	}
}

func TestMaxPlayersCommand(t *testing.T) {
	dir := t.TempDir()
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false // tests that need an admin set one explicitly
	cfg.DataDir = filepath.Join(dir, "data")
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	h.cfgPath = filepath.Join(dir, "server.json")
	os.WriteFile(h.cfgPath, []byte(`{"server": {"name": "Test Isle", "max_players": 64}, "future_key": 1}`), 0o644)
	admin := dial(t, h, "Boss")
	other := dial(t, h, "Pal")
	h.mu.Lock()
	h.cfg.Admins = append(h.cfg.Admins, h.players[admin.id].fp)
	h.applyRole(h.players[admin.id])
	h.mu.Unlock()

	other.send(M{"t": "chat", "text": "/maxplayers 2"})
	other.wantChat("can't")
	admin.send(M{"t": "chat", "text": "/maxplayers 2"})
	other.want("limit broadcast", func(m M) bool { return m["t"] == "maxplayers" && m["n"] == float64(2) })
	admin.send(M{"t": "chat", "text": "/who"})
	admin.wantChat("2/2 online")

	// a third player really tries to join and is turned away
	ca, cb := net.Pipe()
	go h.serveConn(&fakeAddrConn{Conn: cb})
	third := &tc{t: t, conn: ca, r: bufio.NewReader(ca)}
	hello := third.read()
	key, _ := rsa.GenerateKey(rand.Reader, 2048)
	der, _ := x509.MarshalPKIXPublicKey(&key.PublicKey)
	fp := sha256.Sum256(der)
	nonce, _ := base64.StdEncoding.DecodeString(hello["nonce"].(string))
	var ctr uint64
	for ; !powOK(nonce, fp[:], ctr, int(hello["bits"].(float64))); ctr++ {
	}
	sig, _ := rsa.SignPKCS1v15(rand.Reader, key, crypto.SHA256, authDigest(nonce, fp[:], ctr, serverIDOf(h.certPEM)))
	third.send(M{"t": "auth", "av": 2, "pub": string(pem.EncodeToMemory(&pem.Block{Type: "PUBLIC KEY", Bytes: der})), "name": "Late", "counter": ctr, "sig": base64.StdEncoding.EncodeToString(sig)})
	resp := third.read()
	if resp["t"] != "denied" || resp["reason"] != "server is full" {
		t.Fatalf("third player should be refused, got %v", resp)
	}
	ca.Close()

	// saved to the config file, other keys untouched
	raw, _ := os.ReadFile(h.cfgPath)
	var m map[string]any
	json.Unmarshal(raw, &m)
	sec, _ := m["server"].(map[string]any)
	if sec == nil || sec["max_players"] != float64(2) || sec["name"] != "Test Isle" || m["future_key"] != float64(1) {
		t.Fatalf("config not saved correctly: %s", raw)
	}
}

func TestSetSpawn(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false // tests that need an admin set one explicitly
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	admin := dial(t, h, "Mayor")
	h.mu.Lock()
	ap := h.players[admin.id]
	h.cfg.Admins = append(h.cfg.Admins, ap.fp)
	h.applyRole(ap)
	h.store.Open(3, 2) // somewhere charted away from the centre
	ap.chunk, ap.pos = [2]int64{3, 2}, [3]float64{12, 7.5, 20}
	h.mu.Unlock()

	visitor := dial(t, h, "Visitor")
	visitor.send(M{"t": "chat", "text": "/setspawn"})
	visitor.wantChat("can't")

	admin.send(M{"t": "chat", "text": "/setspawn"})
	admin.wantChat("Spawn set here (chunk 3, 2)")

	// /spawn now goes to the new point
	visitor.send(M{"t": "chat", "text": "/spawn"})
	tp := visitor.want("teleport to spawn", func(m M) bool { return m["t"] == "teleport" })
	if c := tp["c"].([]any); c[0] != float64(3) || c[1] != float64(2) {
		t.Fatalf("spawn teleport went to %v", tp["c"])
	}

	// a brand-new player starts there, and it survives a restart
	h.Flush()
	h2, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	newbie := dial(t, h2, "Newbie")
	_ = newbie
	h2.mu.Lock()
	p := h2.players[newbie.id]
	got := p.chunk
	h2.mu.Unlock()
	if got != [2]int64{3, 2} {
		t.Fatalf("new player spawned in chunk %v, want [3 2]", got)
	}

	// reset goes back to the spawn island
	admin.send(M{"t": "chat", "text": "/setspawn reset"})
	admin.wantChat("Spawn reset")
	h.mu.Lock()
	c, _ := h.spawnPoint()
	h.mu.Unlock()
	if c != spawnC {
		t.Fatal("reset didn't restore the default spawn")
	}
}

func TestPlotWelcome(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false // tests that need an admin set one explicitly
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	owner := dial(t, h, "Host")
	guest := dial(t, h, "Guest")
	for _, x := range []*tc{owner, guest} {
		x.send(M{"t": "state", "c": []int{0, 0}, "p": []float64{16, 5, 16}, "yaw": 0, "anim": 0})
	}
	time.Sleep(80 * time.Millisecond)
	guest.send(M{"t": "chat", "text": "/plot welcome hi"})
	guest.wantChat("Stand on one of your plots")
	owner.send(M{"t": "chat", "text": "/claim"})
	owner.wantChat("Claimed")
	owner.send(M{"t": "chat", "text": "/plot welcome Mind the coconuts!"})
	owner.wantChat("Visitors to this plot will now see")
	guest.want("claim update with welcome", func(m M) bool {
		cl, _ := m["claim"].(map[string]any)
		return m["t"] == "claim" && cl != nil && cl["welcome"] == "Mind the coconuts!"
	})
	// fresh chunk loads carry it too
	guest.send(M{"t": "chunks", "chunks": [][]int{{0, 0}}})
	guest.want("chunk with welcome", func(m M) bool {
		cl, _ := m["claim"].(map[string]any)
		return m["t"] == "chunk" && cl != nil && cl["welcome"] == "Mind the coconuts!"
	})
	// "all" and clearing
	owner.send(M{"t": "chat", "text": "/plot welcome all Aloha"})
	owner.wantChat("all 1 of your plots")
	owner.send(M{"t": "chat", "text": "/plot welcome"})
	owner.wantChat("Removed the welcome message")
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.rec.Claims["0,0"].Welcome != "" {
		t.Fatal("welcome should be cleared")
	}
}

func TestFirstPlayerBecomesAdmin(t *testing.T) {
	dir := t.TempDir()
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = true
	cfg.DataDir = filepath.Join(dir, "data")
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	permPath := filepath.Join(dir, "permissions.json")
	os.WriteFile(permPath, []byte(`{"admins": [], "default_role": "member"}`), 0o644)
	cfg.PermPath = permPath
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	first := dial(t, h, "Founder")
	first.wantChat("you're its admin")
	second := dial(t, h, "Friend")
	second.send(M{"t": "chat", "text": "/maxplayers 5"})
	second.wantChat("can't")
	first.send(M{"t": "chat", "text": "/maxplayers 5"})
	first.wantChat("Player limit set to 5")

	h.mu.Lock()
	fp := h.players[first.id].fp
	h.mu.Unlock()
	raw, _ := os.ReadFile(permPath)
	var m map[string]any
	json.Unmarshal(raw, &m)
	admins, _ := m["admins"].([]any)
	if len(admins) != 1 || admins[0] != fp || m["default_role"] != "member" {
		t.Fatalf("admin not saved to permissions.json correctly: %s", raw)
	}

	// it happens once only: even with the admins list emptied, a restart doesn't hand out admin again
	h.Flush()
	cfg2 := cfg
	cfg2.Admins = []string{}
	h2, err := NewHub(cfg2)
	if err != nil {
		t.Fatal(err)
	}
	late := dial(t, h2, "Latecomer")
	h2.mu.Lock()
	isAdmin := h2.players[late.id].admin
	h2.mu.Unlock()
	if isAdmin {
		t.Fatal("admin must only be auto-assigned once per world")
	}
}

func TestPermissions(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	cfg.Roles["helper"] = []string{"@member", "mute"}
	cfg.DefaultRole = "visitor"
	cfg.fixRoles()
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	boss := dial(t, h, "Boss")
	h.mu.Lock()
	h.cfg.Admins = []string{h.players[boss.id].fp}
	h.applyRole(h.players[boss.id])
	h.mu.Unlock()
	boss.want("perms update", func(m M) bool { return m["t"] == "perms" && m["role"] == "admin" })

	mod := dial(t, h, "Mod")
	guest := dial(t, h, "Guest")
	for _, c := range []*tc{boss, mod, guest} {
		c.send(M{"t": "state", "c": []int{0, 0}, "p": []float64{10, 5, 10}, "yaw": 0, "anim": 0})
	}
	time.Sleep(80 * time.Millisecond)

	// visitors (this server's default) can talk but not build or reshape
	guest.send(M{"t": "build", "c": []int{0, 0}, "p": []float64{10, 5, 12}, "kind": 0, "rot": 0, "color": 0})
	guest.wantChat("Your role (visitor) can't build")
	guest.send(M{"t": "terrain", "v": [][]int64{{8, 8, 100, 0}}})
	back := guest.want("terrain rollback", func(m M) bool { return m["t"] == "terrain" })
	if v := back["v"].([]any)[0].([]any); v[2] != float64(0) {
		t.Fatalf("terrain edit by a visitor wasn't rolled back: %v", v)
	}
	guest.send(M{"t": "chat", "text": "/claim"})
	guest.wantChat("can't claim plots")
	guest.send(M{"t": "chat", "text": "/perms"})
	guest.wantChat("You're a visitor")

	// only role holders can hand out roles, and only an admin can make moderators
	guest.send(M{"t": "chat", "text": "/role Mod moderator"})
	guest.wantChat("can't change roles")
	boss.send(M{"t": "chat", "text": "/role Mod moderator"})
	mod.want("mod perms", func(m M) bool { return m["t"] == "perms" && m["role"] == "moderator" })
	boss.wantChat("is now a moderator")
	boss.send(M{"t": "chat", "text": "/role Guest member"})
	guest.want("member perms", func(m M) bool { return m["t"] == "perms" && m["role"] == "member" })
	guest.send(M{"t": "build", "c": []int{0, 0}, "p": []float64{10, 5, 12}, "kind": 0, "rot": 0, "color": 0})
	guest.want("piece placed", func(m M) bool { return m["t"] == "piece" })

	// moderators mute and kick members, but not admins, and can't ban by default
	mod.send(M{"t": "chat", "text": "/mute Guest"})
	mod.wantChat("Guest#")
	guest.send(M{"t": "chat", "text": "hello?"})
	guest.wantChat("You're muted")
	mod.send(M{"t": "chat", "text": "/unmute Guest"})
	guest.wantChat("You can talk again")
	mod.send(M{"t": "chat", "text": "/kick Boss"})
	mod.wantChat("You can't kick")
	mod.send(M{"t": "chat", "text": "/ban Guest"})
	mod.wantChat("Your role (moderator) can't ban")
	mod.send(M{"t": "chat", "text": "/role Guest visitor"})
	mod.wantChat("can't change roles")
	boss.send(M{"t": "chat", "text": "/kick Boss"})
	boss.wantChat("You can't kick")

	// roles survive a restart (stored with the account)
	h.Flush()
	h2, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	h2.mu.Lock()
	var modFP string
	for fp, a := range h2.rec.Accounts {
		if a.Name == "Mod" {
			modFP = fp
		}
	}
	role := h2.roleOf(modFP, h2.rec.Accounts[modFP])
	h2.mu.Unlock()
	if role != "moderator" {
		t.Fatalf("role after restart = %q, want moderator", role)
	}
	if got := h2.cfg.rolePerms("helper"); !got["build"] || !got["mute"] || got["kick"] {
		t.Fatalf("role includes not expanded: %v", got)
	}
}

func TestChatPrefixes(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	cfg.Roles["vip"] = []string{"@member"}
	cfg.RolePrefixes["vip"] = RoleTag{Tag: "[V.I.P]", Color: "#ffd700"}
	cfg.RolePrefixes["member"] = RoleTag{Tag: ""} // no prefix for plain members
	cfg.fixRoles()
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	a := dial(t, h, "Ana")
	b := dial(t, h, "Ben")
	for _, c := range []*tc{a, b} {
		c.send(M{"t": "state", "c": []int{0, 0}, "p": []float64{10, 5, 10}, "yaw": 0, "anim": 0})
	}
	time.Sleep(80 * time.Millisecond)
	a.send(M{"t": "chat", "text": "hi"})
	m := b.want("say", func(m M) bool { return m["k"] == "say" })
	if _, has := m["pre"]; has {
		t.Fatalf("member with empty tag got a prefix: %v", m)
	}
	h.mu.Lock()
	h.cfg.Admins = []string{h.players[b.id].fp}
	h.applyRole(h.players[b.id])
	h.mu.Unlock()
	a.want("role broadcast", func(m M) bool { return m["t"] == "role" && m["pre"] == "Admin" })
	b.send(M{"t": "chat", "text": "/role Ana vip"})
	b.wantChat("is now a vip")
	a.send(M{"t": "chat", "text": "/shout look"})
	m = b.want("shout", func(m M) bool { return m["k"] == "shout" })
	if m["pre"] != "V.I.P" || m["pc"] != "#ffd700" {
		t.Fatalf("vip prefix = %v %v, want V.I.P #ffd700 (brackets stripped)", m["pre"], m["pc"])
	}
	a.send(M{"t": "chat", "text": "/who"})
	a.wantChat("[Admin] Ben#")
}

func TestSpotGo(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	a := dial(t, h, "Guide")
	b := dial(t, h, "Tourist")
	h.mu.Lock()
	ap := h.players[a.id]
	h.store.Open(2, 3)
	ap.chunk, ap.pos = [2]int64{2, 3}, [3]float64{8, 6, 9}
	h.mu.Unlock()
	a.send(M{"t": "chat", "text": "/spot add Sunset Bar"})
	b.want("spots list", func(m M) bool { return m["t"] == "spots" })
	a.send(M{"t": "chat", "text": "/spot add Sunrise Point"})
	b.want("spots list", func(m M) bool { return m["t"] == "spots" })

	b.send(M{"t": "chat", "text": "/spot go sun"})
	b.wantChat("Which one? Sunrise Point, Sunset Bar")
	b.send(M{"t": "chat", "text": "/spot go sunset"})
	tp := b.want("teleport", func(m M) bool { return m["t"] == "teleport" })
	if c := tp["c"].([]any); c[0] != float64(2) || c[1] != float64(3) {
		t.Fatalf("went to %v, want chunk 2,3", tp["c"])
	}
	b.wantChat("Welcome to Sunset Bar")
	b.send(M{"t": "chat", "text": "/spot go Atlantis"})
	b.wantChat("No Spot called Atlantis")
}

func TestGroundSpeedWithoutFlight(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	cfg.Roles["walker"] = []string{"@visitor"}
	cfg.DefaultRole = "walker"
	cfg.fixRoles()
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	w := dial(t, h, "Walker")
	f := dial(t, h, "Flyer")
	h.mu.Lock()
	for _, p := range h.players {
		p.graceUntil = time.Time{}
		p.chunk, p.pos, p.moved = [2]int64{0, 0}, [3]float64{4, 5, 4}, time.Now().Add(-time.Second)
	}
	h.rec.Accounts[h.players[f.id].fp].Role = "member"
	h.applyRole(h.players[f.id])
	h.mu.Unlock()
	// 20 m in about a second: fine when flying, too fast on foot
	w.send(M{"t": "state", "c": []int{0, 0}, "p": []float64{24, 5, 4}, "yaw": 0, "anim": 0})
	w.want("pulled back", func(m M) bool { return m["t"] == "teleport" })
	f.send(M{"t": "state", "c": []int{0, 0}, "p": []float64{24, 5, 4}, "yaw": 0, "anim": 0})
	time.Sleep(100 * time.Millisecond)
	h.mu.Lock()
	got := h.players[f.id].pos[0]
	h.mu.Unlock()
	if got != 24 {
		t.Fatalf("flyer was pulled back (x=%v)", got)
	}
}

func TestInviteAndLAN(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	cfg.Listen = ":7777"
	cfg.ServerName = "Coral Bay & Co"
	cfg.PublicAddress = "isle.example.org"
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	// a real certificate, as the server makes one
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	tmpl := &x509.Certificate{SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: "driftwide"}, NotAfter: time.Now().Add(time.Hour)}
	der, _ := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &key.PublicKey, key)
	h.certPEM = string(pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der}))
	sum := sha256.Sum256(der)
	want := hex.EncodeToString(sum[:])[:32]
	if got := certFingerprint(h.certPEM); got != want {
		t.Fatalf("fingerprint %s, want %s", got, want)
	}
	codes := h.inviteCodes()
	if len(codes) == 0 || codes[0] != "driftwide://isle.example.org:7777/"+want+"?n=Coral+Bay+%26+Co" {
		t.Fatalf("invite codes: %v", codes)
	}
	if withPort("::1", "7777") != "[::1]:7777" || withPort("a.b:9000", "7777") != "a.b:9000" {
		t.Fatal("withPort")
	}

	// the welcome carries what the game needs to build an invite
	c := dial(t, h, "Host")
	_ = c
	pc, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	go h.lanServe(pc)
	cl, err := net.Dial("udp", pc.LocalAddr().String())
	if err != nil {
		t.Fatal(err)
	}
	defer cl.Close()
	// too small a request gets no answer (no amplification)
	cl.Write([]byte(lanMagic))
	cl.SetReadDeadline(time.Now().Add(300 * time.Millisecond))
	buf := make([]byte, 600)
	if _, err := cl.Read(buf); err == nil {
		t.Fatal("answered an undersized request")
	}
	req := make([]byte, lanMinRequest)
	copy(req, lanMagic)
	cl.Write(req)
	cl.SetReadDeadline(time.Now().Add(2 * time.Second))
	n, err := cl.Read(buf)
	if err != nil {
		t.Fatalf("no LAN answer: %v", err)
	}
	var m M
	json.Unmarshal(buf[:n], &m)
	if m["t"] != "dw_lan" || m["name"] != "Coral Bay & Co" || m["players"] != float64(1) || m["fp"] != want || m["port"] != float64(7777) {
		t.Fatalf("LAN answer: %s", buf[:n])
	}
	if n > lanMinRequest*7 {
		t.Fatalf("answer is %d bytes", n)
	}
	if isLocalNet(net.ParseIP("8.8.8.8")) || !isLocalNet(net.ParseIP("192.168.1.20")) || !isLocalNet(net.ParseIP("100.101.1.2")) || isLocalNet(net.ParseIP("100.128.0.1")) {
		t.Fatal("isLocalNet")
	}
}

func TestPlotSettings(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	owner := dial(t, h, "Owner")
	friend := dial(t, h, "Friend")
	visitor := dial(t, h, "Visitor")
	at := M{"t": "state", "c": []int{0, 0}, "p": []float64{16, 5, 16}, "yaw": 0, "anim": 0}
	for _, c := range []*tc{owner, friend, visitor} {
		c.send(at)
	}
	time.Sleep(100 * time.Millisecond)
	h.mu.Lock()
	h.players[owner.id].chatBucket = NewBucket(100, 100) // this test sends many commands quickly
	h.mu.Unlock()
	owner.send(M{"t": "chat", "text": "/claim"})
	owner.wantChat("Claimed chunk 0, 0")
	owner.send(M{"t": "chat", "text": "/trust Friend"})
	owner.wantChat("can now build")
	build := func(c *tc, x float64, n int) {
		c.send(M{"t": "build", "c": []int{0, 0}, "p": []float64{x + 10, 5, 18}, "k": 0, "r": 0, "col": 0, "n": n})
	}

	// everyone may build: the visitor's piece goes in, but they can't remove the owner's
	owner.send(M{"t": "chat", "text": "/plot set build everyone"})
	owner.wantChat("This plot: build: everyone")
	build(visitor, 3, 1)
	visitor.want("visitor piece", func(m M) bool { return m["t"] == "piece" && m["n"] == float64(1) })
	build(owner, 5, 2)
	op := owner.want("owner piece", func(m M) bool { return m["t"] == "piece" && m["n"] == float64(2) })
	visitor.send(M{"t": "unbuild", "c": []int{0, 0}, "id": op["piece"].(map[string]any)["id"]})
	visitor.wantChat("belongs to someone else")

	// owner only: even trusted friends are out
	owner.send(M{"t": "chat", "text": "/plot set build owner"})
	owner.wantChat("build: owner only")
	build(friend, 7, 3)
	friend.wantChat("someone else's plot")

	// terrain is separate: friends may build again, but nobody else reshapes
	owner.send(M{"t": "chat", "text": "/plot set build friends"})
	owner.wantChat("owner and friends")
	owner.send(M{"t": "chat", "text": "/plot set terrain owner"})
	owner.wantChat("terrain: owner only")
	friend.send(M{"t": "terrain", "v": [][]int64{{8, 8, 100, 0}}})
	friend.wantChat("someone else's plot")
	build(friend, 9, 4)
	friend.want("friend piece", func(m M) bool { return m["t"] == "piece" && m["n"] == float64(4) })

	// name, time, radio reach visitors in the claim info
	owner.send(M{"t": "chat", "text": "/plot set name Kai's Tiki Bar"})
	owner.wantChat("name set")
	owner.send(M{"t": "chat", "text": "/plot set time sunset"})
	owner.wantChat("time of day: sunset")
	owner.send(M{"t": "chat", "text": "/plot set radio http://192.168.1.1/admin"})
	owner.wantChat("not a local address")
	owner.send(M{"t": "chat", "text": "/plot set radio ftp://radio.example.org/live"})
	owner.wantChat("full http://")
	owner.send(M{"t": "chat", "text": "/plot set radio https://radio.example.org/live.mp3"})
	visitor.want("claim with radio", func(m M) bool {
		cl, _ := m["claim"].(map[string]any)
		return m["t"] == "claim" && cl != nil && cl["radio"] == "https://radio.example.org/live.mp3" &&
			cl["name"] == "Kai's Tiki Bar" && cl["time"] == "sunset" && cl["can"] == false && cl["can_t"] == false
	})
	visitor.send(M{"t": "chat", "text": "/plot set radio off"})
	visitor.wantChat("Stand on one of your plots")

	// "all" changes every plot you own
	owner.send(M{"t": "state", "c": []int{1, 0}, "p": []float64{16, 5, 16}, "yaw": 0, "anim": 0})
	time.Sleep(50 * time.Millisecond)
	owner.send(M{"t": "chat", "text": "/claim"})
	owner.wantChat("Claimed chunk 1, 0")
	owner.send(M{"t": "chat", "text": "/plot set all radio off"})
	owner.wantChat("All 2 of your plots: radio off")
	h.mu.Lock()
	r := h.rec.Claims["0,0"].Radio
	h.mu.Unlock()
	if r != "" {
		t.Fatalf("radio still %q", r)
	}
	owner.send(M{"t": "chat", "text": "/plot set"})
	owner.wantChat("Plot settings")
}

func TestWorldGenSettings(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	cfg.WorldGen = WorldGen{Terrain: "Flat", Hills: 99, FlatHeight: 5, Rivers: false, Plants: 0, Landmarks: false}
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	// a new world takes the config (cleaned up) and tells the game
	if g := h.gen(); g.Terrain != "flat" || g.Hills != 3 || g.FlatHeight != 5 || g.Plants != 0 || g.Rivers || g.Landmarks {
		t.Fatalf("new world gen = %+v", g)
	}
	a := dial(t, h, "Builder")
	_ = a
	h.Flush()

	// restarting with different settings keeps the world's own
	cfg2 := cfg
	cfg2.WorldGen = DefaultWorldGen()
	h2, err := NewHub(cfg2)
	if err != nil {
		t.Fatal(err)
	}
	if g := h2.gen(); g.Terrain != "flat" || g.Plants != 0 {
		t.Fatalf("existing world changed its generation: %+v", g)
	}

	// a world made before these settings existed counts as normal
	h2.rec.Meta.Gen = nil
	h2.rec.dirty = true
	h2.Flush()
	h3, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	if g := h3.gen(); g != DefaultWorldGen() {
		t.Fatalf("old world should be normal, got %+v", g)
	}
}

func TestConfigFiles(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "server.json")

	// a fresh start writes both files with defaults
	cfg, err := LoadConfig(path)
	if err != nil {
		t.Fatal(err)
	}
	if cfg.PermPath != filepath.Join(dir, "permissions.json") || cfg.DefaultRole != "member" {
		t.Fatalf("defaults: %q %q", cfg.PermPath, cfg.DefaultRole)
	}
	raw, _ := os.ReadFile(path)
	var m map[string]any
	json.Unmarshal(raw, &m)
	for _, k := range []string{"server", "world", "players", "building", "avatars", "backups", "advanced"} {
		if _, ok := m[k]; !ok {
			t.Fatalf("server.json has no %q section: %s", k, raw)
		}
	}
	for _, k := range []string{"admins", "roles", "server_name", "limits"} {
		if _, ok := m[k]; ok {
			t.Fatalf("server.json still has %q", k)
		}
	}
	if _, err := os.Stat(cfg.PermPath); err != nil {
		t.Fatal("permissions.json not created")
	}

	// edits in both files are read back; a roles table replaces the defaults
	os.WriteFile(path, []byte(`{"server": {"name": "Coral Bay", "max_players": 9}, "players": {"allow_flight": false},
		"world": {"generation": {"terrain": "flat", "plants": 0}}, "advanced": {"pow_base_bits": 10}}`), 0o644)
	os.WriteFile(cfg.PermPath, []byte(`{"admins": ["abcdef0123456789"], "default_role": "guest",
		"roles": {"guest": ["chat", "travel"], "admin": ["*"]}}`), 0o644)
	cfg, err = LoadConfig(path)
	if err != nil {
		t.Fatal(err)
	}
	if cfg.ServerName != "Coral Bay" || cfg.MaxPlayers != 9 || cfg.Limits.AllowFlight || cfg.WorldGen.Terrain != "flat" ||
		cfg.PowBaseBits != 10 || cfg.MOTD != DefaultConfig().MOTD || cfg.Limits.ViewRadius != 5 {
		t.Fatalf("server.json not read right: %+v", cfg)
	}
	if !cfg.isAdmin("abcdef0123456789ffff") || cfg.DefaultRole != "guest" || cfg.Roles["member"] != nil || len(cfg.Roles) != 2 {
		t.Fatalf("permissions.json not read right: %+v", cfg.Permissions)
	}
	if cfg.prefixFor("admin").Tag != "Admin" || cfg.prefixFor("guest").Tag != "Guest" {
		t.Fatal("a role without a tag shows its own name")
	}
	// that older-style file (plain permission lists) was rewritten with tags in each role
	if b, _ := os.ReadFile(cfg.PermPath + ".old"); len(b) == 0 {
		t.Fatal("older permissions.json wasn't kept as .old")
	}
	raw, _ = os.ReadFile(cfg.PermPath)
	if !strings.Contains(string(raw), `"permissions": [`) {
		t.Fatalf("permissions.json not rewritten in the new layout: %s", raw)
	}

	// an old single-level server.json is converted, keeping its settings
	old := `{"server_name": "Old Isle", "max_players": 12, "admins": ["1111222233334444"], "default_role": "visitor",
		"roles": {"visitor": ["chat"], "member": ["@visitor", "build"], "admin": ["*"]}, "limits": {"build_reach": 7, "piece_types": 3},
		"backup_keep": 2, "world_gen": {"terrain": "islands"}}`
	dir2 := t.TempDir()
	path2 := filepath.Join(dir2, "server.json")
	os.WriteFile(path2, []byte(old), 0o644)
	cfg, err = LoadConfig(path2)
	if err != nil {
		t.Fatal(err)
	}
	if cfg.ServerName != "Old Isle" || cfg.MaxPlayers != 12 || cfg.Limits.BuildReach != 7 || cfg.BackupKeep != 2 ||
		cfg.WorldGen.Terrain != "islands" || cfg.Limits.PieceTypes != DefaultConfig().Limits.PieceTypes {
		t.Fatalf("old settings lost: %+v", cfg)
	}
	if !cfg.isAdmin("1111222233334444aaaa") || cfg.DefaultRole != "visitor" || len(cfg.Roles) != 3 {
		t.Fatalf("old permissions lost: %+v", cfg.Permissions)
	}
	if b, _ := os.ReadFile(path2 + ".old"); string(b) != old {
		t.Fatal("original not kept as server.json.old")
	}
	raw, _ = os.ReadFile(path2)
	m = map[string]any{}
	json.Unmarshal(raw, &m)
	if _, ok := m["server_name"]; ok || m["server"] == nil {
		t.Fatalf("not converted: %s", raw)
	}
	// and loading the converted files again gives the same result
	again, err := LoadConfig(path2)
	if err != nil || again.ServerName != "Old Isle" || again.DefaultRole != "visitor" || again.Limits.BuildReach != 7 {
		t.Fatalf("converted files don't load the same: %v %+v", err, again)
	}
}

func TestRenamedRoleKeepsPlayersAndTag(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "server.json")
	if _, err := LoadConfig(path); err != nil {
		t.Fatal(err)
	}
	// the owner renames "moderator" to "staff" and gives it a new tag
	os.WriteFile(filepath.Join(dir, "permissions.json"), []byte(`{"default_role": "member", "roles": {
		"visitor": {"permissions": ["chat", "travel"]},
		"member": {"tag": "", "permissions": ["@visitor", "build"]},
		"staff": {"tag": "Staff", "color": "#ff00aa", "permissions": ["@member", "kick"], "old_names": ["Moderator"]},
		"admin": {"tag": "Boss", "permissions": ["*"]}}}`), 0o644)
	cfg, err := LoadConfig(path)
	if err != nil {
		t.Fatal(err)
	}
	cfg.DataDir = filepath.Join(dir, "data")
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.FirstPlayerAdmin = false
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	// a player who was a moderator before the rename
	h.rec.Accounts["ab"] = &Account{Name: "Kai", Role: "moderator"}
	h.rec.Accounts["cd"] = &Account{Name: "Lee", Role: "gone"}
	if r := h.roleOf("ab", h.rec.Accounts["ab"]); r != "staff" {
		t.Fatalf("renamed role: got %q", r)
	}
	if r := h.roleOf("cd", h.rec.Accounts["cd"]); r != "member" {
		t.Fatalf("missing role should fall back to the default, got %q", r)
	}
	h.applyRoleRenames()
	if h.rec.Accounts["ab"].Role != "staff" || h.rec.Accounts["cd"].Role != "gone" {
		t.Fatalf("accounts after renames: %q %q", h.rec.Accounts["ab"].Role, h.rec.Accounts["cd"].Role)
	}
	if tg := cfg.prefixFor("staff"); tg.Tag != "Staff" || tg.Color != "#ff00aa" {
		t.Fatalf("staff tag = %+v", tg)
	}
	if cfg.prefixFor("member").Tag != "" || cfg.prefixFor("admin").Tag != "Boss" || cfg.prefixFor("visitor").Tag != "Visitor" {
		t.Fatal("tags: empty hides, set shows, missing shows the name")
	}
	// written back the same way it was read
	out := toPermFile(cfg.Permissions)
	if r := out.Roles["staff"]; r.Tag == nil || *r.Tag != "Staff" || len(r.OldNames) != 1 || r.OldNames[0] != "moderator" {
		t.Fatalf("staff role written as %+v", r)
	}
}

func TestTimeAndWeatherCommands(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	boss := dial(t, h, "Boss")
	pal := dial(t, h, "Pal")
	h.mu.Lock()
	h.cfg.Admins = []string{h.players[boss.id].fp}
	h.applyRole(h.players[boss.id])
	h.players[boss.id].chatBucket = NewBucket(100, 100)
	h.mu.Unlock()

	for in, want := range map[string]float64{"14:30": 14.5, "2pm": 14, "12am": 0, "7:15am": 7.25, "noon": 12, "midnight": 0} {
		if got, ok := parseHour(in); !ok || math.Abs(got-want) > 1e-9 {
			t.Fatalf("parseHour(%q) = %v %v", in, got, ok)
		}
	}
	if _, ok := parseHour("25:00"); ok {
		t.Fatal("25:00 accepted")
	}

	// members can look but not change
	pal.send(M{"t": "chat", "text": "/time set noon"})
	pal.wantChat("can't change the time")
	pal.send(M{"t": "chat", "text": "/weather rain"})
	pal.wantChat("can't change the weather")

	before := h.worldTime()
	boss.send(M{"t": "chat", "text": "/time set sunset"})
	c := pal.want("clock update", func(m M) bool { return m["t"] == "clock" })
	if c["time"].(float64) < before {
		t.Fatal("setting the time must never move the clock backwards")
	}
	pal.wantChat("set the time to 18:18")
	h.mu.Lock()
	hr := h.hourNow()
	h.mu.Unlock()
	if math.Abs(hr-18.3) > 0.05 {
		t.Fatalf("hour after /time set sunset = %v", hr)
	}

	// freezing holds the clock; unfreezing carries on from the same moment
	boss.send(M{"t": "chat", "text": "/time freeze"})
	f := pal.want("frozen clock", func(m M) bool { return m["t"] == "clock" && m["frozen"] == true })
	time.Sleep(300 * time.Millisecond)
	h.mu.Lock()
	still := h.worldTime()
	h.mu.Unlock()
	if still != f["time"].(float64) {
		t.Fatal("time moved while frozen")
	}
	boss.send(M{"t": "chat", "text": "/time 2pm"})
	pal.want("set while frozen", func(m M) bool { return m["t"] == "clock" && m["frozen"] == true })
	boss.send(M{"t": "chat", "text": "/time unfreeze"})
	u := pal.want("running clock", func(m M) bool { return m["t"] == "clock" && m["frozen"] == false })
	h.mu.Lock()
	hr = h.hourNow()
	h.mu.Unlock()
	if math.Abs(hr-14) > 0.05 || u["time"].(float64) < f["time"].(float64) {
		t.Fatalf("after unfreeze: hour %v", hr)
	}

	// weather override reaches everyone, and survives a restart
	boss.send(M{"t": "chat", "text": "/weather rain"})
	pal.want("rain", func(m M) bool { return m["t"] == "clock" && m["weather"] == "rain" })
	pal.wantChat("made it rain")
	pal.send(M{"t": "chat", "text": "/weather"})
	pal.wantChat("always rain")
	h.Flush()
	h2, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	if h2.rec.Meta.Weather != "rain" || math.Abs(h2.hourNow()-14) > 0.05 {
		t.Fatalf("not kept over a restart: weather %q hour %v", h2.rec.Meta.Weather, h2.hourNow())
	}
	boss.send(M{"t": "chat", "text": "/weather auto"})
	pal.want("auto", func(m M) bool { return m["t"] == "clock" && m["weather"] == "" })
}

func testCertPEM(t *testing.T) string {
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	tmpl := &x509.Certificate{SerialNumber: big.NewInt(time.Now().UnixNano()), Subject: pkix.Name{CommonName: "driftwide"}, NotAfter: time.Now().Add(time.Hour)}
	der, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}
	return string(pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der}))
}

// A dishonest server can't pass a login it receives on to another server:
// the signature names the server it was made for.
func TestLoginCantBeRelayed(t *testing.T) {
	mk := func() *Hub {
		cfg := DefaultConfig()
		cfg.FirstPlayerAdmin = false
		cfg.DataDir = t.TempDir()
		cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
		cfg.MinFreeMB = 0
		cfg.MaxConnsPerIP = 100
		h, err := NewHub(cfg)
		if err != nil {
			t.Fatal(err)
		}
		h.certPEM = testCertPEM(t)
		return h
	}
	evil, target := mk(), mk()
	key, _ := rsa.GenerateKey(rand.Reader, 2048)
	der, _ := x509.MarshalPKIXPublicKey(&key.PublicKey)
	fp := sha256.Sum256(der)
	pub := string(pem.EncodeToMemory(&pem.Block{Type: "PUBLIC KEY", Bytes: der}))

	try := func(signFor *Hub, av int) M {
		ca, cb := net.Pipe()
		go target.serveConn(&fakeAddrConn{Conn: cb})
		c := &tc{t: t, conn: ca, r: bufio.NewReader(ca)}
		hello := c.read()
		if hello["v"] != float64(2) {
			t.Fatalf("hello version %v", hello["v"])
		}
		// the attacker hands the target's challenge to the victim, who
		// solves and signs it believing they're joining signFor
		nonce, _ := base64.StdEncoding.DecodeString(hello["nonce"].(string))
		var ctr uint64
		for ; !powOK(nonce, fp[:], ctr, int(hello["bits"].(float64))); ctr++ {
		}
		sig, _ := rsa.SignPKCS1v15(rand.Reader, key, crypto.SHA256, authDigest(nonce, fp[:], ctr, serverIDOf(signFor.certPEM)))
		c.send(M{"t": "auth", "av": av, "pub": pub, "name": "Victim", "counter": ctr, "sig": base64.StdEncoding.EncodeToString(sig)})
		resp := c.read()
		ca.Close()
		return resp
	}
	if r := try(evil, 2); r["t"] != "denied" || r["reason"] != "signature is invalid" {
		t.Fatalf("a login signed for another server was accepted: %v", r)
	}
	if r := try(target, 1); r["t"] != "denied" || !strings.Contains(fmt.Sprint(r["reason"]), "newer version") {
		t.Fatalf("an old-style login should get an update message: %v", r)
	}
	if r := try(target, 2); r["t"] != "welcome" {
		t.Fatalf("a proper login was refused: %v", r)
	}
}

func TestGotoAndStaffLog(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	boss := dial(t, h, "Boss")
	pal := dial(t, h, "Pal")
	h.mu.Lock()
	h.cfg.Admins = []string{h.players[boss.id].fp}
	h.applyRole(h.players[boss.id])
	h.players[boss.id].chatBucket = NewBucket(100, 100)
	h.mu.Unlock()

	pal.send(M{"t": "chat", "text": "/goto 1000 1000"})
	pal.wantChat("can't teleport anywhere")
	pal.send(M{"t": "chat", "text": "/log"})
	pal.wantChat("can't read the staff log")

	// far out: 16 billion metres east, still inside the world
	boss.send(M{"t": "chat", "text": "/goto 16000000000 -40"})
	tp := boss.want("teleport", func(m M) bool { return m["t"] == "teleport" })
	c := tp["c"].([]any)
	if c[0] != float64(500000000) || c[1] != float64(-2) {
		t.Fatalf("landed in chunk %v", c)
	}
	if p := tp["p"].([]any); p[1] != float64(-9999) || p[2] != float64(24) {
		t.Fatalf("landed at %v", p)
	}
	boss.wantChat("Whoosh")
	boss.send(M{"t": "chat", "text": "/goto chunk -1073741820 5"})
	boss.want("teleport to the far west", func(m M) bool { return m["t"] == "teleport" })
	boss.send(M{"t": "chat", "text": "/goto 99999999999999 0"})
	boss.wantChat("past the edge of the world")
	boss.send(M{"t": "chat", "text": "/goto banana"})
	boss.wantChat("Usage: /goto")

	// staff actions land in the log, with who did them
	boss.send(M{"t": "chat", "text": "/weather rain"})
	boss.wantChat("made it rain")
	boss.send(M{"t": "chat", "text": "/mute Pal"})
	boss.wantChat("Pal#")
	boss.send(M{"t": "chat", "text": "/kick Pal"})
	time.Sleep(100 * time.Millisecond)
	boss.send(M{"t": "chat", "text": "/log"})
	m := boss.want("log", func(m M) bool { s, _ := m["text"].(string); return strings.Contains(s, "staff actions") })
	text := m["text"].(string)
	for _, want := range []string{"goto chunk 500000000,-2", "weather rain", "mute Pal#", "kick Pal#"} {
		if !strings.Contains(text, want) {
			t.Fatalf("staff log is missing %q:\n%s", want, text)
		}
	}
	raw, _ := os.ReadFile(filepath.Join(cfg.DataDir, "admin.log"))
	if !strings.Contains(string(raw), `"action":"kick"`) || !strings.Contains(string(raw), `"by":"Boss#`) {
		t.Fatalf("admin.log: %s", raw)
	}
}

func TestInspectAndRollback(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	owner := dial(t, h, "Owner")
	griefer := dial(t, h, "Griefer")
	mod := dial(t, h, "Mod")
	h.mu.Lock()
	for _, id := range []int{owner.id, griefer.id, mod.id} {
		h.players[id].chatBucket = NewBucket(100, 100)
		h.players[id].buildBucket = NewBucket(1000, 1000)
	}
	h.rec.Accounts[h.players[mod.id].fp].Role = "moderator"
	h.applyRole(h.players[mod.id])
	h.mu.Unlock()
	at := M{"t": "state", "c": []int{0, 0}, "p": []float64{16, 5, 16}, "yaw": 0, "anim": 0}
	for _, c := range []*tc{owner, griefer, mod} {
		c.send(at)
	}
	time.Sleep(100 * time.Millisecond)
	place := func(c *tc, x float64, n int) float64 {
		c.send(M{"t": "build", "c": []int{0, 0}, "p": []float64{x, 5, 16}, "k": 0, "r": 0, "col": 0, "n": n})
		m := c.want("placed", func(m M) bool { return m["t"] == "piece" && m["n"] == float64(n) })
		return m["piece"].(map[string]any)["id"].(float64)
	}
	// the owner claims the plot and trusts a "friend", who turns out to be a griefer
	owner.send(M{"t": "chat", "text": "/claim"})
	owner.wantChat("Claimed")
	owner.send(M{"t": "chat", "text": "/trust Griefer"})
	owner.wantChat("can now build")
	a := place(owner, 12, 1)
	b := place(owner, 14, 2)
	c := place(owner, 16, 3)
	// the griefer removes two, repaints the third, builds junk, digs a hole
	griefer.send(M{"t": "unbuild", "c": []int{0, 0}, "id": a})
	griefer.send(M{"t": "unbuild", "c": []int{0, 0}, "id": b})
	griefer.send(M{"t": "paint", "c": []int{0, 0}, "id": c, "col": 5})
	junk1 := place(griefer, 18, 10)
	junk2 := place(griefer, 20, 11)
	griefer.send(M{"t": "terrain", "v": [][]int64{{20, 20, -900, 3}, {21, 20, -900, 3}}})
	time.Sleep(150 * time.Millisecond)
	// a friend repaints the junk piece afterwards: the rollback must leave that one alone
	owner.send(M{"t": "paint", "c": []int{0, 0}, "id": junk2, "col": 2})
	time.Sleep(100 * time.Millisecond)

	mod.send(M{"t": "chat", "text": "/inspect"})
	ins := mod.want("inspect", func(m M) bool { s, _ := m["text"].(string); return strings.Contains(s, "Changes in the last 7 days") })
	txt := ins["text"].(string)
	if !strings.Contains(txt, "Griefer#") || !strings.Contains(txt, "built 2, removed 2, repainted 1, reshaped 2 terrain points") {
		t.Fatalf("inspect:\n%s", txt)
	}

	// members can't; a moderator can't roll back an admin; but can roll back the griefer
	griefer.send(M{"t": "chat", "text": "/rollback Owner 1h"})
	griefer.wantChat("can't roll back changes")
	mod.send(M{"t": "chat", "text": "/rollback Griefer 1h"})
	res := mod.want("rollback", func(m M) bool { s, _ := m["text"].(string); return strings.Contains(s, "Rolled back") })
	rt := res["text"].(string)
	if !strings.Contains(rt, "removed 1 pieces, restored 2, repainted 1, restored 2 terrain points") || !strings.Contains(rt, "Left 1 things alone") {
		t.Fatalf("rollback summary: %s", rt)
	}

	h.mu.Lock()
	d := h.store.Get(0, 0)
	kinds := map[float32]int{}
	for _, pc := range d.Pieces {
		kinds[pc.P[0]] = pc.C
	}
	hv, pv := h.vertexValue(20, 20)
	h.mu.Unlock()
	if _, ok := kinds[12]; !ok {
		t.Fatal("removed piece at x=12 not restored")
	}
	if _, ok := kinds[14]; !ok {
		t.Fatal("removed piece at x=14 not restored")
	}
	if kinds[16] != 0 {
		t.Fatalf("repaint not undone: colour %d", kinds[16])
	}
	if _, ok := kinds[18]; ok {
		t.Fatal("junk at x=18 still there")
	}
	if kinds[20] != 2 {
		t.Fatal("the piece a friend changed afterwards should have been left alone")
	}
	if hv != 0 || pv != 0 {
		t.Fatalf("terrain not restored: %d %d", hv, pv)
	}
	_ = junk1
	if raw, _ := os.ReadFile(filepath.Join(cfg.DataDir, "admin.log")); !strings.Contains(string(raw), `"action":"rollback"`) {
		t.Fatal("rollback not in the staff log")
	}
	for in, want := range map[string]time.Duration{"30m": 30 * time.Minute, "2h": 2 * time.Hour, "3d": 72 * time.Hour, "45": 45 * time.Minute} {
		if got, ok := parseSpan(in); !ok || got != want {
			t.Fatalf("parseSpan(%q) = %v", in, got)
		}
	}
}

func TestInteractivePieces(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	owner := dial(t, h, "Owner")
	guest := dial(t, h, "Guest")
	h.mu.Lock()
	for _, id := range []int{owner.id, guest.id} {
		h.players[id].chatBucket = NewBucket(100, 100)
		h.players[id].useBucket = NewBucket(100, 100)
	}
	h.mu.Unlock()
	at := M{"t": "state", "c": []int{0, 0}, "p": []float64{16, 5, 16}, "yaw": 0, "anim": 0}
	owner.send(at)
	guest.send(at)
	time.Sleep(100 * time.Millisecond)
	place := func(k int, x float64, n int) float64 {
		owner.send(M{"t": "build", "c": []int{0, 0}, "p": []float64{x, 5, 16}, "k": k, "r": 0, "col": 0, "n": n})
		m := owner.want("placed", func(m M) bool { return m["t"] == "piece" && m["n"] == float64(n) })
		return m["piece"].(map[string]any)["id"].(float64)
	}
	door := place(47, 15, 1)
	juke := place(48, 17, 2)
	wall := place(3, 19, 3)
	state := func(c *tc, id float64) float64 {
		m := c.want("pstate", func(m M) bool { return m["t"] == "pstate" && m["id"] == id })
		return m["s"].(float64)
	}
	guest.send(M{"t": "use", "c": []int{0, 0}, "id": door})
	if s := state(owner, door); s != 1 {
		t.Fatalf("door state %v", s)
	}
	guest.send(M{"t": "use", "c": []int{0, 0}, "id": door})
	if s := state(owner, door); s != 0 {
		t.Fatalf("door didn't close: %v", s)
	}
	guest.send(M{"t": "use", "c": []int{0, 0}, "id": juke, "n": 4})
	if s := state(owner, juke); s != 3 {
		t.Fatalf("jukebox tune %v", s)
	}
	// plain pieces can't be used; the state is saved with the piece
	guest.send(M{"t": "use", "c": []int{0, 0}, "id": wall})
	time.Sleep(100 * time.Millisecond)
	h.mu.Lock()
	if pc := h.store.Find(0, 0, int64(juke)); pc == nil || pc.S != 3 {
		t.Fatal("jukebox state not kept")
	}
	if pc := h.store.Find(0, 0, int64(wall)); pc.S != 0 {
		t.Fatal("a wall got a state")
	}
	h.mu.Unlock()
	// the owner can keep things to themselves
	owner.send(M{"t": "chat", "text": "/claim"})
	owner.wantChat("Claimed")
	owner.send(M{"t": "chat", "text": "/plot set use owner"})
	owner.wantChat("owner only")
	guest.send(M{"t": "use", "c": []int{0, 0}, "id": door})
	guest.wantChat("keeps their things to themselves")
	owner.send(M{"t": "use", "c": []int{0, 0}, "id": door})
	if s := state(owner, door); s != 1 {
		t.Fatalf("owner couldn't open their door: %v", s)
	}
	// too far away
	guest.send(M{"t": "state", "c": []int{0, 0}, "p": []float64{30, 5, 30}, "yaw": 0, "anim": 0})
	owner.send(M{"t": "chat", "text": "/plot set use everyone"})
	owner.wantChat("everyone")
	time.Sleep(100 * time.Millisecond)
	guest.send(M{"t": "use", "c": []int{0, 0}, "id": door})
	time.Sleep(150 * time.Millisecond)
	h.mu.Lock()
	if pc := h.store.Find(0, 0, int64(door)); pc.S != 1 {
		t.Fatal("used from too far away")
	}
	h.mu.Unlock()
}

func TestCollectionJournal(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	a := dial(t, h, "Kai")
	h.mu.Lock()
	h.players[a.id].useBucket = NewBucket(100, 100)
	h.mu.Unlock()
	a.send(M{"t": "state", "c": []int{0, 0}, "p": []float64{16, 1, 16}, "yaw": 0, "anim": 0})
	time.Sleep(100 * time.Millisecond)
	spot := func(id string, c []int, p []float64) {
		a.send(M{"t": "spot", "text": id, "c": c, "p": p})
	}
	spot("hibiscus", []int{0, 0}, []float64{18, 1, 17})
	m := a.want("spotted", func(m M) bool { return m["t"] == "spotted" })
	if m["sp"] != "hibiscus" || m["n"] != float64(1) || m["of"] != float64(len(speciesList)) {
		t.Fatalf("spotted: %v", m)
	}
	spot("hibiscus", []int{0, 0}, []float64{18, 1, 17})      // already in the journal
	spot("dragon", []int{0, 0}, []float64{18, 1, 17})        // not a real species
	spot("parrot", []int{3, 0}, []float64{18, 1, 17})        // too far away from you
	spot("golden_cowrie", []int{0, 0}, []float64{18, 1, 17}) // only lives far out
	spot("conch", []int{0, 0}, []float64{20, 0, 20})
	m = a.want("conch", func(m M) bool { return m["t"] == "spotted" })
	if m["sp"] != "conch" || m["n"] != float64(2) {
		t.Fatalf("expected only the conch to count, got %v", m)
	}
	// 3.2 km out, the golden cowrie can be found
	h.mu.Lock()
	p := h.players[a.id]
	p.chunk, p.pos = [2]int64{100, 0}, [3]float64{16, 1, 16}
	h.mu.Unlock()
	spot("golden_cowrie", []int{100, 0}, []float64{17, 0, 16})
	m = a.want("golden", func(m M) bool { return m["t"] == "spotted" })
	if m["sp"] != "golden_cowrie" {
		t.Fatalf("golden cowrie: %v", m)
	}
	h.mu.Lock()
	seen := seenList(h.rec.Accounts[p.fp])
	h.mu.Unlock()
	if strings.Join(seen, ",") != "conch,golden_cowrie,hibiscus" {
		t.Fatalf("journal: %v", seen)
	}
}

func TestCrittersCanBeTurnedOff(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = true
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	admin := dial(t, h, "Admin")
	kid := dial(t, h, "Kid")
	h.mu.Lock()
	h.players[kid.id].useBucket = NewBucket(100, 100)
	h.mu.Unlock()
	kid.send(M{"t": "chat", "text": "/critters off"})
	kid.wantChat("can't turn critters on or off")
	admin.send(M{"t": "chat", "text": "/critters off"})
	m := kid.want("critters", func(m M) bool { return m["t"] == "critters" })
	if m["on"] != false {
		t.Fatalf("%v", m)
	}
	kid.wantChat("sent the critters away")
	kid.send(M{"t": "state", "c": []int{0, 0}, "p": []float64{16, 1, 16}, "yaw": 0, "anim": 0})
	time.Sleep(100 * time.Millisecond)
	kid.send(M{"t": "spot", "text": "hibiscus", "c": []int{0, 0}, "p": []float64{17, 1, 16}})
	time.Sleep(150 * time.Millisecond)
	h.mu.Lock()
	n := len(seenList(h.rec.Accounts[h.players[kid.id].fp]))
	h.mu.Unlock()
	if n != 0 {
		t.Fatal("a sighting was recorded with critters off")
	}
	admin.send(M{"t": "chat", "text": "/critters on"})
	kid.wantChat("let the critters back out")
	kid.send(M{"t": "spot", "text": "hibiscus", "c": []int{0, 0}, "p": []float64{17, 1, 16}})
	kid.want("spotted", func(m M) bool { return m["t"] == "spotted" })
}

func TestMapShowsChanges(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	a := dial(t, h, "Kai")
	h.mu.Lock()
	h.players[a.id].mapBucket = NewBucket(100, 100)
	h.players[a.id].buildBucket = NewBucket(100, 100)
	h.mu.Unlock()
	a.send(M{"t": "state", "c": []int{0, 0}, "p": []float64{16, 5, 16}, "yaw": 0, "anim": 0})
	time.Sleep(100 * time.Millisecond)
	a.send(M{"t": "chunks", "c": [][]int{{0, 0}}})
	time.Sleep(100 * time.Millisecond)
	askMap := func() []any {
		a.send(M{"t": "map_req", "c": []int{0, 0}, "i": 16})
		m := a.want("map", func(m M) bool { return m["t"] == "map" })
		ch, _ := m["changes"].([]any)
		return ch
	}
	if ch := askMap(); len(ch) != 0 {
		t.Fatalf("an untouched world has changes: %v", ch)
	}
	// a red piece at (13, 5, 17): cell (3, 4); then dig a hole nearby
	a.send(M{"t": "build", "c": []int{0, 0}, "p": []float64{13, 5, 17}, "k": 0, "r": 0, "col": 4, "n": 1})
	placed := a.want("placed", func(m M) bool { return m["t"] == "piece" && m["n"] == float64(1) })
	id := placed["piece"].(map[string]any)["id"].(float64)
	a.send(M{"t": "terrain", "v": [][]int64{{4, 4, -300, 4}}})
	time.Sleep(150 * time.Millisecond)
	ch := askMap()
	if len(ch) != 1 {
		t.Fatalf("changes: %v", ch)
	}
	e := ch[0].([]any)
	if e[0] != float64(0) || e[1] != float64(0) {
		t.Fatalf("wrong chunk: %v", e)
	}
	built, _ := base64.StdEncoding.DecodeString(e[2].(string))
	hts, _ := base64.StdEncoding.DecodeString(e[3].(string))
	pnt, _ := base64.StdEncoding.DecodeString(e[4].(string))
	if len(built) != 64 || built[4*8+3] != 5 {
		t.Fatalf("built: %v", built)
	}
	// vertex (4, 4) is ground point (2, 2): -300 cm = -12 quarter metres, path paint 4
	if len(hts) != 81 || int8(hts[2*9+2]) != -12 || pnt[2*9+2] != 4 {
		t.Fatalf("height %v paint %v", hts, pnt)
	}
	// saved to disk and dropped from memory: still on the map
	h.mu.Lock()
	h.store.Flush()
	h.store.cache = map[int64]*ChunkData{}
	h.store.sums = map[int64]*mapSum{}
	h.mu.Unlock()
	if ch := askMap(); len(ch) != 1 {
		t.Fatalf("changes after reload: %v", ch)
	}
	// take the piece away: the map forgets it straight away
	a.send(M{"t": "unbuild", "c": []int{0, 0}, "id": id})
	time.Sleep(100 * time.Millisecond)
	ch = askMap()
	e = ch[0].([]any)
	if e[2] != "" {
		t.Fatalf("removed piece still on the map: %v", e)
	}
}

func TestPlayerLandmarks(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	maker := dial(t, h, "Maker")
	visitor := dial(t, h, "Visitor")
	h.mu.Lock()
	for _, id := range []int{maker.id, visitor.id} {
		h.players[id].chatBucket = NewBucket(100, 100)
		h.players[id].travelBucket = NewBucket(100, 100)
	}
	h.mu.Unlock()
	state := func(c *tc, cx int, x, z float64) {
		c.send(M{"t": "state", "c": []int{cx, 0}, "p": []float64{x, 2, z}, "yaw": 0, "anim": 0})
		time.Sleep(60 * time.Millisecond)
	}
	state(maker, 0, 16, 16)
	maker.send(M{"t": "chunks", "c": [][]int{{0, 0}}}) // chart the land first
	time.Sleep(100 * time.Millisecond)
	// not on your own plot: refused
	maker.send(M{"t": "chat", "text": "/landmark make Old Lighthouse"})
	maker.wantChat("on your own plot")
	maker.send(M{"t": "chat", "text": "/claim"})
	maker.wantChat("Claimed")
	maker.send(M{"t": "chat", "text": "/landmark make Old Lighthouse"})
	maker.wantChat("You made a hidden landmark: Old Lighthouse")
	// the same name again, or right next to it: refused
	maker.send(M{"t": "chat", "text": "/landmark make old lighthouse"})
	maker.wantChat("already a landmark with that name")
	state(maker, 0, 20, 16)
	maker.send(M{"t": "chat", "text": "/landmark make Second"})
	maker.wantChat("already a landmark right around here")

	// the visitor, far off, knows nothing: no name works for them
	state(visitor, 0, 2, 2)
	visitor.send(M{"t": "chat", "text": "/landmark go Old Lighthouse"})
	visitor.wantChat("no landmark called Old Lighthouse in your journal")
	visitor.send(M{"t": "chat", "text": "/landmark go Old"})
	visitor.wantChat("no landmark called Old in your journal")
	// walking up to it finds it
	state(visitor, 0, 8, 8)
	state(visitor, 0, 13, 15)
	m := visitor.want("found", func(m M) bool { return m["t"] == "journal_add" })
	e := m["entry"].(map[string]any)
	if e["name"] != "Old Lighthouse" || e["type"] != "made" || !strings.HasPrefix(e["made_by"].(string), "Maker#") {
		t.Fatalf("journal entry: %v", e)
	}
	// only once
	state(visitor, 0, 14, 15)
	time.Sleep(100 * time.Millisecond)
	h.mu.Lock()
	if n := len(h.rec.Accounts[h.players[visitor.id].fp].FoundMade); n != 1 {
		h.mu.Unlock()
		t.Fatalf("found %d", n)
	}
	h.mu.Unlock()
	// now it can be travelled to, by a short name too
	state(visitor, 0, 2, 2)
	visitor.send(M{"t": "chat", "text": "/landmark go old"})
	visitor.wantChat("Welcome to Old Lighthouse, made by Maker#")
	// and it's in the journal on the next login
	h.mu.Lock()
	acct := h.rec.Accounts[h.players[visitor.id].fp]
	entries := h.foundLandmarks(acct)
	h.mu.Unlock()
	if len(entries) != 1 || entries[0]["name"] != "Old Lighthouse" {
		t.Fatalf("login journal: %v", entries)
	}
	// the visitor can't remove it; the maker can
	visitor.send(M{"t": "chat", "text": "/landmark remove Old Lighthouse"})
	visitor.wantChat("no landmark called that")
	maker.send(M{"t": "chat", "text": "/landmark remove Old Lighthouse"})
	maker.wantChat("Removed the landmark Old Lighthouse")
	h.mu.Lock()
	entries = h.foundLandmarks(acct)
	h.mu.Unlock()
	if len(entries) != 0 {
		t.Fatal("a removed landmark is still in journals")
	}
	// saved to disk
	h.mu.Lock()
	n := len(loadLandmarks(cfg.DataDir).List)
	h.mu.Unlock()
	if n != 0 {
		t.Fatalf("landmarks.json has %d", n)
	}
	// the limit: three each
	for k, x := range []float64{2, 16, 30} {
		state(maker, 0, x, 28)
		maker.send(M{"t": "chat", "text": fmt.Sprintf("/landmark make Spot %d", k)})
		maker.wantChat("You made a hidden landmark")
	}
	state(maker, 0, 16, 4)
	maker.send(M{"t": "chat", "text": "/landmark make One Too Many"})
	maker.wantChat("this server's limit")
}

func TestFacesPostcardsFramesFishing(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	cfg.MaxPhotosPerPlayer = 2
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	kai := dial(t, h, "Kai")
	mo := dial(t, h, "Mo")
	h.mu.Lock()
	for _, id := range []int{kai.id, mo.id} {
		h.players[id].chatBucket = NewBucket(100, 100)
		h.players[id].photoBucket = NewBucket(100, 100)
		h.players[id].useBucket = NewBucket(100, 100)
		h.players[id].fishBucket = NewBucket(100, 100)
	}
	h.mu.Unlock()

	// faces travel with the movement state
	kai.send(M{"t": "state", "c": []int{0, 0}, "p": []float64{16, 2, 16}, "yaw": 0, "anim": 5, "face": 1})
	mo.send(M{"t": "state", "c": []int{0, 0}, "p": []float64{18, 2, 16}, "yaw": 0, "anim": 0})
	time.Sleep(100 * time.Millisecond)
	h.mu.Lock()
	face := h.players[kai.id].face
	h.mu.Unlock()
	if face != 1 {
		t.Fatalf("face %d", face)
	}

	// photos: upload two; a third is refused (album of 2); junk is refused
	jpeg := append(append([]byte{0xFF, 0xD8, 0xFF, 0xE0}, bytes.Repeat([]byte{7}, 200)...), 0xFF, 0xD9)
	up := func(c *tc, data []byte, n int) {
		c.send(M{"t": "photo_up", "img": base64.StdEncoding.EncodeToString(data), "n": n})
	}
	up(kai, []byte("not a picture at all, clearly not a jpeg, no no no no no no no no no no no no no"), 1)
	kai.wantChat("must be a small JPEG")
	up(kai, jpeg, 2)
	ok1 := kai.want("photo ok", func(m M) bool { return m["t"] == "photo_ok" && m["n"] == float64(2) })
	id1 := ok1["photo"].(string)
	up(kai, jpeg, 3)
	kai.want("photo ok 2", func(m M) bool { return m["t"] == "photo_ok" && m["n"] == float64(3) })
	up(kai, jpeg, 4)
	kai.wantChat("album is full")

	// a postcard: to Mo (online), and to someone who doesn't exist
	kai.send(M{"t": "postcard", "photo": id1, "to": "Nobody", "note": "hi"})
	kai.wantChat("no player called Nobody")
	kai.send(M{"t": "postcard", "photo": id1, "to": "Mo", "note": "Greetings from the lagoon!"})
	kai.wantChat("Postcard sent to Mo#")
	pc := mo.want("postcard", func(m M) bool { return m["t"] == "postcard" })
	card := pc["card"].(map[string]any)
	if card["photo"] != id1 || card["note"] != "Greetings from the lagoon!" || !strings.HasPrefix(card["from"].(string), "Kai#") {
		t.Fatalf("card: %v", card)
	}
	// Mo can't send Kai's photo
	mo.send(M{"t": "postcard", "photo": id1, "to": "Kai", "note": "x"})
	mo.wantChat("isn't in your album")
	// anyone can fetch a photo by id
	mo.send(M{"t": "photo_get", "photo": id1})
	got := mo.want("photo", func(m M) bool { return m["t"] == "photo" })
	if raw, _ := base64.StdEncoding.DecodeString(got["img"].(string)); !bytes.Equal(raw, jpeg) {
		t.Fatal("photo came back different")
	}
	// kept for next time
	h.mu.Lock()
	n := len(h.postcardList(h.rec.Accounts[h.players[mo.id].fp]))
	h.mu.Unlock()
	if n != 1 {
		t.Fatalf("Mo has %d postcards", n)
	}

	// a Photo Frame on Kai's plot shows Kai's photo
	kai.send(M{"t": "chunks", "c": [][]int{{0, 0}}})
	time.Sleep(100 * time.Millisecond)
	kai.send(M{"t": "chat", "text": "/claim"})
	kai.wantChat("Claimed")
	kai.send(M{"t": "build", "c": []int{0, 0}, "p": []float64{15, 2, 15}, "k": frameKind, "r": 0, "col": 0, "n": 9})
	pl := kai.want("frame placed", func(m M) bool { return m["t"] == "piece" && m["n"] == float64(9) })
	fid := pl["piece"].(map[string]any)["id"].(float64)
	mo.send(M{"t": "frame", "c": []int{0, 0}, "id": fid, "photo": id1})
	mo.wantChat("can't change things on this plot")
	kai.send(M{"t": "frame", "c": []int{0, 0}, "id": fid, "photo": id1})
	fr := mo.want("frame", func(m M) bool { return m["t"] == "frame" })
	if fr["photo"] != id1 {
		t.Fatalf("frame: %v", fr)
	}
	h.mu.Lock()
	if pc := h.store.Find(0, 0, int64(fid)); pc.T != id1 {
		t.Fatal("frame photo not kept")
	}
	h.mu.Unlock()

	// deleting photos: the album shrinks
	kai.send(M{"t": "chat", "text": "/photos delete 1"})
	kai.wantChat("Deleted 1 photos")
	h.mu.Lock()
	left := len(h.albumOf(h.players[kai.id].fp))
	h.mu.Unlock()
	if left != 1 {
		t.Fatalf("album has %d", left)
	}

	// fishing: a real fish near you counts and joins the journal; others don't
	mo.send(M{"t": "catch", "text": "hibiscus", "c": []int{0, 0}, "p": []float64{20, 0, 20}})
	mo.send(M{"t": "catch", "text": "clownfish", "c": []int{2, 0}, "p": []float64{20, 0, 20}})  // bobber too far
	mo.send(M{"t": "catch", "text": "coelacanth", "c": []int{0, 0}, "p": []float64{20, 0, 20}}) // lives far out
	mo.send(M{"t": "catch", "text": "clownfish", "c": []int{0, 0}, "p": []float64{26, -0.5, 22}})
	c1 := mo.want("caught", func(m M) bool { return m["t"] == "caught" })
	if c1["sp"] != "clownfish" || c1["new"] != true || c1["count"] != float64(1) {
		t.Fatalf("caught: %v", c1)
	}
	mo.send(M{"t": "catch", "text": "clownfish", "c": []int{0, 0}, "p": []float64{26, -0.5, 22}})
	c2 := mo.want("caught again", func(m M) bool { return m["t"] == "caught" })
	if c2["new"] != false || c2["count"] != float64(2) {
		t.Fatalf("caught again: %v", c2)
	}
}

func TestGardensGuestbooksEventsPortalsBlueprints(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	cfg.PublicAddress = "home.example:7777"
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	kai := dial(t, h, "Kai")
	mo := dial(t, h, "Mo")
	h.mu.Lock()
	for _, id := range []int{kai.id, mo.id} {
		h.players[id].chatBucket = NewBucket(100, 100)
		h.players[id].photoBucket = NewBucket(100, 100)
		h.players[id].useBucket = NewBucket(100, 100)
		h.players[id].buildBucket = NewBucket(100, 100)
		h.players[id].travelBucket = NewBucket(100, 100)
	}
	h.mu.Unlock()
	for _, c := range []*tc{kai, mo} {
		c.send(M{"t": "state", "c": []int{0, 0}, "p": []float64{16, 2, 16}, "yaw": 0, "anim": 0})
		c.send(M{"t": "chunks", "c": [][]int{{0, 0}}})
	}
	time.Sleep(150 * time.Millisecond)

	// gardens: planted now, watering moves it on once an hour
	kai.send(M{"t": "build", "c": []int{0, 0}, "p": []float64{15, 2, 15}, "k": kindSapling, "r": 0, "col": 0, "n": 1})
	pl := kai.want("sapling", func(m M) bool { return m["t"] == "piece" && m["n"] == float64(1) })
	sap := pl["piece"].(map[string]any)
	planted := int64(sap["a"].(float64))
	if d := time.Now().Unix() - planted; d < 0 || d > 5 {
		t.Fatalf("planted %d s ago", d)
	}
	sid := sap["id"].(float64)
	mo.send(M{"t": "use", "c": []int{0, 0}, "id": sid})
	g := kai.want("grow", func(m M) bool { return m["t"] == "grow" })
	if int64(g["a"].(float64)) != planted-h.growSecs()/12 {
		t.Fatalf("watered: %v", g)
	}
	mo.send(M{"t": "use", "c": []int{0, 0}, "id": sid})
	w := mo.want("too soon", func(m M) bool { return m["t"] == "grown" })
	if w["wait"] == nil {
		t.Fatalf("watering twice: %v", w)
	}

	// guestbook: sign, cooldown, owner notified, only the owner clears
	kai.send(M{"t": "build", "c": []int{0, 0}, "p": []float64{17, 2, 15}, "k": kindGuestbook, "r": 0, "col": 0, "n": 2})
	gb := kai.want("guestbook", func(m M) bool { return m["t"] == "piece" && m["n"] == float64(2) })
	gid := gb["piece"].(map[string]any)["id"].(float64)
	mo.send(M{"t": "gb_sign", "c": []int{0, 0}, "id": gid, "text": "Lovely beach!"})
	kai.wantChat("signed your guestbook: \"Lovely beach!\"")
	book := mo.want("book", func(m M) bool { return m["t"] == "guestbook" })
	ents := book["entries"].([]any)
	if len(ents) != 1 || ents[0].(map[string]any)["text"] != "Lovely beach!" || book["can_clear"] != false {
		t.Fatalf("book: %v", book)
	}
	mo.send(M{"t": "gb_sign", "c": []int{0, 0}, "id": gid, "text": "again"})
	mo.wantChat("a moment ago")
	mo.send(M{"t": "gb_clear", "c": []int{0, 0}, "id": gid})
	mo.wantChat("Only the book's owner")
	kai.send(M{"t": "gb_clear", "c": []int{0, 0}, "id": gid})
	kai.wantChat("Guestbook cleared")

	// portals: need a sensible address that isn't this server
	for _, bad := range []string{"", "http://x.com", "two words", "home.example:7777", "x.com:99999"} {
		kai.send(M{"t": "build", "c": []int{0, 0}, "p": []float64{19, 2, 15}, "k": kindPortal, "r": 0, "col": 0, "tx": bad})
		kai.wantChat("Can't build")
	}
	kai.send(M{"t": "build", "c": []int{0, 0}, "p": []float64{19, 2, 15}, "k": kindPortal, "r": 0, "col": 0, "tx": "far.example", "n": 3})
	po := kai.want("portal", func(m M) bool { return m["t"] == "piece" && m["n"] == float64(3) })
	if tx := po["piece"].(map[string]any)["tx"]; tx != "far.example:7777" {
		t.Fatalf("portal address %v", tx)
	}

	// events: post, list, go, limit, cancel
	kai.send(M{"t": "chat", "text": "/event 30 Beach party"})
	ev := mo.want("events", func(m M) bool { return m["t"] == "events" })
	if l := ev["list"].([]any); len(l) != 1 || l[0].(map[string]any)["title"] != "Beach party" {
		t.Fatalf("events: %v", ev)
	}
	mo.wantChat("posted an event: Beach party, in 30 min")
	mo.send(M{"t": "state", "c": []int{1, 0}, "p": []float64{5, 2, 5}, "yaw": 0, "anim": 0})
	mo.send(M{"t": "chat", "text": "/event go 1"})
	mo.wantChat("You're at Beach party")
	kai.send(M{"t": "chat", "text": "/event 2h Sunset swim"})
	kai.wantChat("posted an event: Sunset swim")
	kai.send(M{"t": "chat", "text": "/event 1d Third"})
	kai.wantChat("this server's limit")
	kai.send(M{"t": "chat", "text": "/event 9d Too far"})
	kai.wantChat("at most a week")
	mo.send(M{"t": "chat", "text": "/event cancel 1"})
	mo.wantChat("no event like that")
	kai.send(M{"t": "chat", "text": "/event cancel sunset"})
	kai.wantChat("was cancelled")
	// starting: announced once, then gone two hours later
	h.mu.Lock()
	h.tickEvents(time.Now().Add(31 * time.Minute))
	h.mu.Unlock()
	mo.wantChat("Starting now: Beach party")
	h.mu.Lock()
	h.tickEvents(time.Now().Add(3 * time.Hour))
	n := len(h.events.List)
	h.mu.Unlock()
	if n != 0 {
		t.Fatalf("%d events left", n)
	}

	// blueprints go straight to someone online
	kai.send(M{"t": "bp_send", "to": "Mo", "name": "Hut", "data": `{"version":1,"pieces":[]}`})
	kai.wantChat("Sent the blueprint 'Hut' to Mo#")
	bp := mo.want("blueprint", func(m M) bool { return m["t"] == "blueprint" })
	if bp["name"] != "Hut" || !strings.HasPrefix(bp["from"].(string), "Kai#") {
		t.Fatalf("blueprint: %v", bp)
	}
	kai.send(M{"t": "bp_send", "to": "Mo", "name": "Bad", "data": `{not json`})
	kai.wantChat("can't be sent")
}

func TestPortalAddress(t *testing.T) {
	good := map[string]string{"a.b": "a.b:7777", "a.b:80": "a.b:80", "1.2.3.4:9": "1.2.3.4:9", "[::1]:7000": "[::1]:7000"}
	for in, want := range good {
		if got, why := portalAddress(in); got != want || why != "" {
			t.Errorf("%q -> %q %q", in, got, why)
		}
	}
	for _, in := range []string{"", "::1", "a b", "driftwide://x", "a.b:0", "a.b:x"} {
		if _, why := portalAddress(in); why == "" {
			t.Errorf("%q accepted", in)
		}
	}
	for in, want := range map[string]time.Duration{"30": 30 * time.Minute, "2h": 2 * time.Hour, "1d": 24 * time.Hour, "now": 0, "1h30m": 90 * time.Minute} {
		if d, ok := parseWhen(in); !ok || d != want {
			t.Errorf("when %q -> %v", in, d)
		}
	}
}

func TestHeartsPetsNotesVoice(t *testing.T) {
	cfg := DefaultConfig()
	cfg.FirstPlayerAdmin = false
	cfg.DataDir = t.TempDir()
	cfg.PowBaseBits, cfg.PowMaxBits = 4, 4
	cfg.MinFreeMB = 0
	cfg.MaxConnsPerIP = 100
	h, err := NewHub(cfg)
	if err != nil {
		t.Fatal(err)
	}
	kai := dial(t, h, "Kai")
	mo := dial(t, h, "Mo")
	far := dial(t, h, "Far")
	h.mu.Lock()
	for _, id := range []int{kai.id, mo.id, far.id} {
		pl := h.players[id]
		pl.chatBucket, pl.miscBucket, pl.travelBucket, pl.buildBucket = NewBucket(100, 100), NewBucket(100, 100), NewBucket(100, 100), NewBucket(100, 100)
	}
	h.mu.Unlock()
	for _, c := range []*tc{kai, mo} {
		c.send(M{"t": "state", "c": []int{0, 0}, "p": []float64{16, 2, 16}, "yaw": 0, "anim": 0})
		c.send(M{"t": "chunks", "c": [][]int{{0, 0}}})
	}
	far.send(M{"t": "state", "c": []int{5, 0}, "p": []float64{16, 2, 16}, "yaw": 0, "anim": 0})
	time.Sleep(150 * time.Millisecond)

	// hearts: not your own, once each (again takes it back), the showcase
	kai.send(M{"t": "chat", "text": "/claim"})
	kai.wantChat("Claimed chunk")
	kai.send(M{"t": "chat", "text": "/plot set name Sunset Villa"})
	kai.send(M{"t": "chat", "text": "/heart"})
	kai.wantChat("your own plot")
	mo.send(M{"t": "chat", "text": "/showcase"})
	mo.wantChat("No builds have hearts yet")
	mo.send(M{"t": "chat", "text": "/heart"})
	mo.wantChat("You gave Sunset Villa a heart. It has 1 now")
	kai.wantChat("gave Sunset Villa a heart (1 now)")
	mo.send(M{"t": "chat", "text": "/showcase"})
	mo.wantChat("#1 Sunset Villa by Kai#")
	mo.send(M{"t": "chat", "text": "/heart"})
	mo.wantChat("took back your heart")
	mo.send(M{"t": "chat", "text": "/heart"})
	mo.wantChat("It has 1 now")
	far.send(M{"t": "chat", "text": "/showcase go 1"})
	tp := far.want("teleport", func(m M) bool { return m["t"] == "teleport" })
	if c := tp["c"].([]any); c[0] != float64(0) || c[1] != float64(0) {
		t.Fatalf("showcase took us to %v", tp)
	}
	far.wantChat("Welcome to Sunset Villa")
	h.mu.Lock()
	h.players[far.id].chunk = [2]int64{5, 0} // back out of earshot
	h.mu.Unlock()

	// pets: only critters you've found, and only ones that walk or fly
	mo.send(M{"t": "chat", "text": "/pet parrot"})
	mo.wantChat("haven't found a Parrot")
	h.mu.Lock()
	acct := h.rec.Accounts[h.players[mo.id].fp]
	acct.Seen = map[string]int64{"parrot": 1, "clownfish": 1}
	h.mu.Unlock()
	mo.send(M{"t": "chat", "text": "/pet clownfish"})
	mo.wantChat("Pets can be birds")
	mo.send(M{"t": "chat", "text": "/pet parrot"})
	pm := kai.want("pet", func(m M) bool { return m["t"] == "pet" })
	if pm["sp"] != "parrot" || pm["id"] != float64(mo.id) {
		t.Fatalf("pet: %v", pm)
	}
	h.mu.Lock()
	if acct.Pet != "parrot" {
		t.Fatal("pet not kept")
	}
	h.mu.Unlock()

	// instruments: notes reach players nearby, not far away; not from plain pieces
	kai.send(M{"t": "build", "c": []int{0, 0}, "p": []float64{17, 2, 16}, "k": kindSteelDrum, "r": 0, "col": 0, "n": 7})
	dp := kai.want("drum", func(m M) bool { return m["t"] == "piece" && m["n"] == float64(7) })
	did := dp["piece"].(map[string]any)["id"].(float64)
	kai.send(M{"t": "note", "c": []int{0, 0}, "id": did, "n": 3})
	nm := mo.want("note", func(m M) bool { return m["t"] == "note" })
	if nm["n"] != float64(3) || nm["by"] != float64(kai.id) {
		t.Fatalf("note: %v", nm)
	}
	kai.send(M{"t": "note", "c": []int{0, 0}, "id": did, "n": 9}) // out of range: dropped

	// voice: nearby only, and a server switch
	frame := base64.StdEncoding.EncodeToString(make([]byte, 600))
	kai.send(M{"t": "voice", "d": frame})
	vm := mo.want("voice", func(m M) bool { return m["t"] == "voice" })
	if vm["id"] != float64(kai.id) || vm["d"] != frame {
		t.Fatalf("voice: %v", vm)
	}
	h.mu.Lock()
	h.cfg.Voice = false
	h.mu.Unlock()
	kai.send(M{"t": "voice", "d": frame})
	kai.send(M{"t": "chat", "text": "/pet off"})
	mo.want("pet off", func(m M) bool {
		if m["t"] == "voice" {
			t.Fatalf("voice got through with voice switched off")
		}
		return m["t"] == "pet" && m["sp"] == ""
	})
	for {
		select {
		case m := <-far.msgs:
			if m["t"] == "note" || m["t"] == "voice" {
				t.Fatalf("far away player got %v", m)
			}
		default:
			return
		}
	}
}
