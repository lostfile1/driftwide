package main

// Charted land: which chunks are part of the world.
//
// One bit per chunk. Bits live in tiles of 256 x 256 chunks (8 KB, about
// 8 km across), and tiles are packed into group files of 16 x 16 tiles
// (4096 x 4096 chunks, about 131 km across): world/charted/<a>_<b>/g_<gx>_<gy>.bin.gz.
// Only tiles with something charted are stored, and files are gzipped, so
// empty ocean costs nothing and solid land costs about one bit per chunk.
//
// Memory doesn't grow with the world: groups are loaded when someone is in
// or near them (the next one is read in the background before a player
// reaches it) and dropped when the cache is over budget and nobody has used
// them lately. index.json lists every group with its chunk count, so
// unexplored areas are answered without touching the disk and the total is
// always known.
//
// Files are always rewritten whole (write to .tmp, then rename), never
// edited in place: backups hard-link files, and an in-place edit would
// quietly change old backups too.

import (
	"bytes"
	"compress/gzip"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"math/bits"
	"os"
	"path/filepath"
	"time"
)

const (
	tileChunks  = 256 // chunks per tile side
	groupTiles  = 16  // tiles per group side
	groupChunks = tileChunks * groupTiles
	tileWords   = tileChunks * tileChunks / 64
	tileBytes   = tileWords * 8
	chartMagic  = "DWC1"
)

type tileBits [tileWords]uint64

type chartGroup struct {
	tiles   [groupTiles * groupTiles]*tileBits // local tile y*16 + x; nil = nothing charted
	ntiles  int
	count   int64
	dirty   bool
	lastUse time.Time
}

func (g *chartGroup) bytes() int64 { return int64(g.ntiles)*tileBytes + 2048 }

func (g *chartGroup) setTile(pos uint16, t *tileBits) {
	if g.tiles[pos] == nil {
		g.ntiles++
	}
	g.tiles[pos] = t
}

type groupKey [2]int64

type loadedGroup struct {
	key groupKey
	g   *chartGroup
	err error
}

// Charted is the set of charted chunks. Not safe for concurrent use: the
// hub calls it under its lock; background reads only hand results over a
// channel that the next call picks up.
type Charted struct {
	disk     *Disk
	dir      string
	budget   int64 // bytes of tiles kept in memory before old groups are dropped
	groups   map[groupKey]*chartGroup
	index    map[groupKey]int64 // every group on disk -> chunks charted in it
	total    int64
	idxDirty bool
	cached   int64
	loading  map[groupKey]bool
	loaded   chan loadedGroup
	now      func() time.Time
	clock    time.Time // "now" as of the last KeepNear/take: cheap to read on every lookup
	lastKey  groupKey  // the group used most recently, for back-to-back lookups
	lastG    *chartGroup
	// growth not yet on disk, for the storage limit: a generous estimate of
	// what the next save will add (it's replaced by real sizes on saving)
	newTiles  int64
	newChunks int64
}

// Unsaved is an upper bound, in bytes, on what saving will add: 64 bytes per
// new tile plus 2 bytes per new chunk. A sparse tile is stored as a list of
// 2-byte positions, and a tile only switches to its 8 KB bit map once that's
// smaller, so no chunk ever costs more than 2 bytes (contiguous land, the
// usual case, compresses to a fraction of a bit each).
func (c *Charted) Unsaved() int64 { return c.newTiles*64 + c.newChunks*2 }

// splitChunk: sizes are powers of two, so shifts and masks do the work
// (an arithmetic shift rounds toward minus infinity, as floorDiv does).
func splitChunk(cx, cy int64) (gk groupKey, tile uint16, word int, bit uint) {
	lx, ly := cx&(groupChunks-1), cy&(groupChunks-1) // 0..4095
	idx := (ly&(tileChunks-1))*tileChunks + lx&(tileChunks-1)
	return groupKey{cx >> 12, cy >> 12}, uint16((ly>>8)*groupTiles + lx>>8), int(idx >> 6), uint(idx & 63)
}

func NewCharted(disk *Disk, dir string, budgetMB int64) (*Charted, error) {
	c := &Charted{disk: disk, dir: dir, budget: budgetMB << 20, groups: map[groupKey]*chartGroup{},
		index: map[groupKey]int64{}, loading: map[groupKey]bool{}, loaded: make(chan loadedGroup, 64), now: time.Now}
	c.clock = c.now()
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return nil, err
	}
	b, err := os.ReadFile(filepath.Join(dir, "index.json"))
	if err == nil {
		var raw map[string]int64
		if err := json.Unmarshal(b, &raw); err != nil {
			return nil, fmt.Errorf("charted index: %w", err)
		}
		for k, n := range raw {
			var gk groupKey
			if _, err := fmt.Sscanf(k, "%d,%d", &gk[0], &gk[1]); err == nil {
				c.index[gk] = n
				c.total += n
			}
		}
	} else if !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}
	return c, nil
}

func (c *Charted) path(gk groupKey) string {
	return filepath.Join(c.dir, fmt.Sprintf("%d_%d", floorDiv(gk[0], 32), floorDiv(gk[1], 32)), fmt.Sprintf("g_%d_%d.bin.gz", gk[0], gk[1]))
}

func (c *Charted) Count() int64 { return c.total }

// Cached reports how many groups and bytes of tiles are in memory.
func (c *Charted) Cached() (groups int, bytes int64) { return len(c.groups), c.cached }

// take adopts groups that finished loading in the background.
func (c *Charted) take() {
	c.clock = c.now()
	for {
		select {
		case l := <-c.loaded:
			delete(c.loading, l.key)
			if l.err != nil {
				log.Printf("charted land: %v", l.err)
				continue
			}
			if _, have := c.groups[l.key]; !have {
				l.g.lastUse = c.clock
				c.groups[l.key] = l.g
				c.cached += l.g.bytes()
			}
		default:
			return
		}
	}
}

// group returns a group, loading it from disk if needed; nil if nothing in
// it has ever been charted and create is false.
func (c *Charted) group(gk groupKey, create bool) *chartGroup {
	if c.lastG != nil && gk == c.lastKey {
		return c.lastG
	}
	if g, ok := c.groups[gk]; ok {
		g.lastUse = c.clock
		c.lastKey, c.lastG = gk, g
		return g
	}
	c.take()
	if g, ok := c.groups[gk]; ok { // it just finished loading in the background
		g.lastUse = c.clock
		c.lastKey, c.lastG = gk, g
		return g
	}
	if _, onDisk := c.index[gk]; onDisk {
		g, err := readGroup(c.path(gk))
		if err != nil {
			log.Printf("charted land: %v (treating group %d,%d as empty)", err, gk[0], gk[1])
			g = &chartGroup{}
		}
		g.lastUse = c.clock
		c.groups[gk] = g
		c.cached += g.bytes()
		c.trim()
		c.lastKey, c.lastG = gk, g
		return g
	}
	if !create {
		return nil
	}
	g := &chartGroup{lastUse: c.clock}
	c.groups[gk] = g
	c.cached += g.bytes()
	c.lastKey, c.lastG = gk, g
	return g
}

func (c *Charted) Has(cx, cy int64) bool {
	gk, t, w, b := splitChunk(cx, cy)
	g := c.group(gk, false)
	if g == nil {
		return false
	}
	tile := g.tiles[t]
	return tile != nil && tile[w]&(1<<b) != 0
}

// Add charts a chunk. Returns false if it already was.
func (c *Charted) Add(cx, cy int64) bool {
	gk, t, w, b := splitChunk(cx, cy)
	g := c.group(gk, true)
	tile := g.tiles[t]
	if tile == nil {
		tile = new(tileBits)
		g.setTile(t, tile)
		c.cached += tileBytes
		c.newTiles++
	}
	if tile[w]&(1<<b) != 0 {
		return false
	}
	tile[w] |= 1 << b
	g.count++
	g.dirty = true
	c.index[gk] = g.count
	c.idxDirty = true
	c.total++
	c.newChunks++
	return true
}

// KeepNear marks the groups players are in as in use, and starts reading
// the next group in the background for anyone within a tile of an edge.
func (c *Charted) KeepNear(chunks [][2]int64) {
	c.take()
	for _, ch := range chunks {
		gk, _, _, _ := splitChunk(ch[0], ch[1])
		if g, ok := c.groups[gk]; ok {
			g.lastUse = c.clock
		} else {
			c.prefetch(gk) // their own group, ready before the next lookup
		}
		lx, ly := ch[0]-gk[0]*groupChunks, ch[1]-gk[1]*groupChunks
		for _, dx := range []int64{-1, 0, 1} {
			for _, dy := range []int64{-1, 0, 1} {
				if (dx == -1 && lx >= tileChunks) || (dx == 1 && lx < groupChunks-tileChunks) ||
					(dy == -1 && ly >= tileChunks) || (dy == 1 && ly < groupChunks-tileChunks) || (dx == 0 && dy == 0) {
					continue
				}
				c.prefetch(groupKey{gk[0] + dx, gk[1] + dy})
			}
		}
	}
	c.trim()
}

func (c *Charted) prefetch(gk groupKey) {
	if _, ok := c.groups[gk]; ok || c.loading[gk] {
		return
	}
	if _, onDisk := c.index[gk]; !onDisk {
		return
	}
	c.loading[gk] = true
	path := c.path(gk)
	go func() {
		g, err := readGroup(path)
		c.loaded <- loadedGroup{key: gk, g: g, err: err}
	}()
}

// trim drops the least recently used clean groups while over budget.
// Groups touched in the last minute (where players are) always stay.
func (c *Charted) trim() {
	if c.cached <= c.budget {
		return
	}
	cutoff := c.clock.Add(-time.Minute)
	for c.cached > c.budget {
		var oldest groupKey
		var og *chartGroup
		for k, g := range c.groups {
			if g.lastUse.After(cutoff) {
				continue
			}
			if og == nil || g.lastUse.Before(og.lastUse) {
				oldest, og = k, g
			}
		}
		if og == nil {
			return // everything cached is in use
		}
		if og.dirty {
			if err := c.writeGroup(oldest, og); err != nil {
				log.Printf("charted land: %v", err)
				return
			}
		}
		c.cached -= og.bytes()
		delete(c.groups, oldest)
		if c.lastG == og {
			c.lastG = nil
		}
	}
}

// Flush writes every changed group and the index.
func (c *Charted) Flush() error {
	c.take()
	var first error
	for gk, g := range c.groups {
		if g.dirty {
			if err := c.writeGroup(gk, g); err != nil && first == nil {
				first = err
			}
		}
	}
	if first == nil {
		c.newTiles, c.newChunks = 0, 0
	}
	if c.idxDirty {
		raw := make(map[string]int64, len(c.index))
		for gk, n := range c.index {
			raw[fmt.Sprintf("%d,%d", gk[0], gk[1])] = n
		}
		b, _ := json.Marshal(raw)
		if err := c.disk.WriteFile(filepath.Join(c.dir, "index.json"), b); err != nil {
			if first == nil {
				first = err
			}
		} else {
			c.idxDirty = false
		}
	}
	return first
}

// File layout (inside gzip): "DWC1", uint16 tile count, then per tile a
// uint16 position and a uint8 kind:
//
//	0: bit map, 8192 bytes (1024 little-endian words)
//	1: list, uint16 n, then n uint16 gaps between sorted chunk indices
//
// A tile is written as a list while that's smaller than its bit map.
func (c *Charted) writeGroup(gk groupKey, g *chartGroup) error {
	var raw bytes.Buffer
	raw.WriteString(chartMagic)
	binary.Write(&raw, binary.LittleEndian, uint16(g.ntiles))
	for i, t := range g.tiles {
		if t == nil {
			continue
		}
		binary.Write(&raw, binary.LittleEndian, uint16(i))
		n := 0
		for _, w := range t {
			n += bits.OnesCount64(w)
		}
		if n*2+2 < tileBytes {
			raw.WriteByte(1)
			binary.Write(&raw, binary.LittleEndian, uint16(n))
			prev := 0
			for wi, w := range t {
				for w != 0 {
					idx := wi*64 + bits.TrailingZeros64(w)
					binary.Write(&raw, binary.LittleEndian, uint16(idx-prev))
					prev = idx
					w &= w - 1
				}
			}
		} else {
			raw.WriteByte(0)
			binary.Write(&raw, binary.LittleEndian, t[:])
		}
	}
	var out bytes.Buffer
	zw, _ := gzip.NewWriterLevel(&out, gzip.BestSpeed)
	zw.Write(raw.Bytes())
	zw.Close()
	if err := c.disk.WriteFile(c.path(gk), out.Bytes()); err != nil {
		return err
	}
	g.dirty = false
	return nil
}

func readGroup(path string) (*chartGroup, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	zr, err := gzip.NewReader(f)
	if err != nil {
		return nil, fmt.Errorf("%s: %w", path, err)
	}
	defer zr.Close()
	r := io.LimitReader(zr, 4+2+int64(groupTiles*groupTiles)*(3+tileBytes))
	var magic [4]byte
	var n uint16
	if _, err := io.ReadFull(r, magic[:]); err != nil || string(magic[:]) != chartMagic {
		return nil, fmt.Errorf("%s: not a charted-land file", path)
	}
	if err := binary.Read(r, binary.LittleEndian, &n); err != nil || int(n) > groupTiles*groupTiles {
		return nil, fmt.Errorf("%s: damaged", path)
	}
	g := &chartGroup{}
	for i := 0; i < int(n); i++ {
		var pos uint16
		t := new(tileBits)
		if err := binary.Read(r, binary.LittleEndian, &pos); err != nil || int(pos) >= groupTiles*groupTiles {
			return nil, fmt.Errorf("%s: damaged", path)
		}
		var kind [1]byte
		if _, err := io.ReadFull(r, kind[:]); err != nil {
			return nil, fmt.Errorf("%s: damaged", path)
		}
		switch kind[0] {
		case 0:
			if err := binary.Read(r, binary.LittleEndian, t[:]); err != nil {
				return nil, fmt.Errorf("%s: damaged", path)
			}
		case 1:
			var cnt uint16
			if err := binary.Read(r, binary.LittleEndian, &cnt); err != nil {
				return nil, fmt.Errorf("%s: damaged", path)
			}
			gaps := make([]uint16, cnt)
			if err := binary.Read(r, binary.LittleEndian, gaps); err != nil {
				return nil, fmt.Errorf("%s: damaged", path)
			}
			idx := 0
			for _, gp := range gaps {
				idx += int(gp)
				if idx >= tileChunks*tileChunks {
					return nil, fmt.Errorf("%s: damaged", path)
				}
				t[idx>>6] |= 1 << uint(idx&63)
			}
		default:
			return nil, fmt.Errorf("%s: damaged", path)
		}
		g.setTile(pos, t)
		for _, w := range t {
			g.count += int64(bits.OnesCount64(w))
		}
	}
	return g, nil
}

// migrateExplored converts the old explored.bin (8 bytes per chunk, all in
// memory) into charted groups, then keeps the old file as explored.bin.old.
func (c *Charted) migrateExplored(path string) error {
	b, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	added := 0
	for i := 0; i+8 <= len(b); i += 8 {
		k := int64(binary.LittleEndian.Uint64(b[i:]))
		cx, cy := k>>32, int64(int32(uint32(k)))
		if c.Add(cx, cy) {
			added++
		}
	}
	if err := c.Flush(); err != nil {
		return err
	}
	if err := os.Rename(path, path+".old"); err != nil {
		return err
	}
	log.Printf("charted land: converted %d chunks from explored.bin to the tiled format. The old file is kept as explored.bin.old; once you're happy, delete it to free its space.", added)
	// drop everything from memory; groups load again when people visit them
	c.groups = map[groupKey]*chartGroup{}
	c.cached = 0
	c.lastG = nil
	return nil
}
