package main

import (
	"encoding/binary"
	"os"
	"path/filepath"
	"runtime"
	"testing"
	"time"
)

func newTestCharted(t testing.TB, budgetMB int64) (*Charted, *Disk, string) {
	dir := t.TempDir()
	disk, _ := NewDisk(dir, 0, 0)
	c, err := NewCharted(disk, filepath.Join(dir, "charted"), budgetMB)
	if err != nil {
		t.Fatal(err)
	}
	return c, disk, dir
}

// Chunks far apart, across group edges and negative coordinates, survive a
// save and a fresh start.
func TestChartedPersists(t *testing.T) {
	c, disk, dir := newTestCharted(t, 64)
	pts := [][2]int64{{0, 0}, {-1, -1}, {4095, 4095}, {4096, 0}, {-4097, 12}, {1 << 29, -(1 << 29)}, {-(1 << 30) + 1, (1 << 30) - 1}, {255, 256}}
	for _, p := range pts {
		if !c.Add(p[0], p[1]) {
			t.Fatalf("%v already charted", p)
		}
	}
	if c.Add(0, 0) {
		t.Fatal("adding twice should report false")
	}
	if err := c.Flush(); err != nil {
		t.Fatal(err)
	}
	c2, err := NewCharted(disk, filepath.Join(dir, "charted"), 64)
	if err != nil {
		t.Fatal(err)
	}
	if c2.Count() != int64(len(pts)) {
		t.Fatalf("count after restart %d, want %d", c2.Count(), len(pts))
	}
	for _, p := range pts {
		if !c2.Has(p[0], p[1]) {
			t.Fatalf("%v lost after restart", p)
		}
	}
	for _, p := range [][2]int64{{1, 0}, {0, 1}, {-2, -1}, {4097, 0}, {1 << 29, 1 << 29}} {
		if c2.Has(p[0], p[1]) {
			t.Fatalf("%v wrongly charted", p)
		}
	}
}

// With a tiny memory budget, groups are dropped and reloaded as needed,
// nothing is lost, and memory stays near the budget.
func TestChartedEvictsAndReloads(t *testing.T) {
	c, _, _ := newTestCharted(t, 1) // 1 MB: about 120 tiles
	clock := time.Unix(0, 0)
	c.now = func() time.Time { return clock }
	n := 0
	for g := int64(0); g < 40; g++ { // 40 groups, 4 tiles each
		for t2 := int64(0); t2 < 4; t2++ {
			for i := int64(0); i < 50; i++ {
				c.Add(g*groupChunks+t2*tileChunks+i, i)
				n++
			}
		}
		clock = clock.Add(2 * time.Minute) // nobody stays: older groups may go
	}
	c.trim()
	if c.cached > c.budget+groupTiles*groupTiles*tileBytes {
		t.Fatalf("cache %d bytes over a %d budget", c.cached, c.budget)
	}
	if len(c.groups) >= 40 {
		t.Fatal("nothing was dropped")
	}
	for g := int64(0); g < 40; g++ {
		for t2 := int64(0); t2 < 4; t2++ {
			for i := int64(0); i < 50; i++ {
				if !c.Has(g*groupChunks+t2*tileChunks+i, i) {
					t.Fatalf("lost chunk in group %d after eviction", g)
				}
			}
		}
		clock = clock.Add(2 * time.Minute)
	}
	if c.Count() != int64(n) {
		t.Fatalf("count %d, want %d", c.Count(), n)
	}
}

// Groups where players are never get dropped, and the next group is read
// in the background before a player reaches its edge.
func TestChartedKeepsPlayersAndPrefetches(t *testing.T) {
	c, disk, dir := newTestCharted(t, 1)
	c.Add(10, 10)            // group 0,0
	c.Add(groupChunks+5, 10) // group 1,0
	c.Flush()
	c2, _ := NewCharted(disk, filepath.Join(dir, "charted"), 1)
	// a player near the east edge of group 0,0
	c2.KeepNear([][2]int64{{groupChunks - 10, 10}})
	deadline := time.Now().Add(2 * time.Second)
	for {
		c2.take()
		_, own := c2.groups[groupKey{0, 0}]
		if _, next := c2.groups[groupKey{1, 0}]; next && own {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("the player's group and the next one weren't loaded in the background")
		}
		time.Sleep(5 * time.Millisecond)
	}
	if !c2.Has(groupChunks+5, 10) {
		t.Fatal("prefetched group has the wrong contents")
	}
	// fill memory far past the budget with other groups: the player's stays
	for g := int64(10); g < 200; g++ {
		for i := int64(0); i < 16; i++ {
			c2.Add(g*groupChunks+i*tileChunks, 0)
		}
	}
	c2.KeepNear([][2]int64{{groupChunks - 10, 10}})
	if _, ok := c2.groups[groupKey{0, 0}]; !ok {
		t.Fatal("the group a player is in was dropped")
	}
}

// A damaged or half-written group file doesn't crash the server, and a
// leftover .tmp from a crash mid-save is ignored (the old file is intact).
func TestChartedSurvivesDamage(t *testing.T) {
	c, disk, dir := newTestCharted(t, 64)
	c.Add(1, 1)
	c.Add(groupChunks*3, 7)
	c.Flush()
	// crash in the middle of a save: a .tmp next to the real file
	p := c.path(groupKey{0, 0})
	os.WriteFile(p+".tmp", []byte("half a file"), 0o644)
	// and a damaged file elsewhere
	os.WriteFile(c.path(groupKey{3, 0}), []byte("garbage"), 0o644)
	c2, err := NewCharted(disk, filepath.Join(dir, "charted"), 64)
	if err != nil {
		t.Fatal(err)
	}
	if !c2.Has(1, 1) {
		t.Fatal("the saved file should be untouched by a crashed save")
	}
	if c2.Has(groupChunks*3, 7) {
		t.Fatal("a damaged group should read as empty, not crash")
	}
	c2.Add(groupChunks*3, 7) // and can be charted again
	if err := c2.Flush(); err != nil {
		t.Fatal(err)
	}
}

// An old explored.bin converts, keeps every chunk, and is set aside.
func TestChartedMigratesExploredBin(t *testing.T) {
	dir := t.TempDir()
	cfg := DefaultConfig()
	cfg.DataDir = dir
	world := filepath.Join(dir, "world")
	os.MkdirAll(world, 0o755)
	pts := [][2]int64{{0, 0}, {-5, 3}, {100000, -7}, {-(1 << 29), 1 << 29}}
	var buf []byte
	for _, p := range pts {
		var b [8]byte
		binary.LittleEndian.PutUint64(b[:], uint64(ckey(p[0], p[1])))
		buf = append(buf, b[:]...)
	}
	buf = append(buf, buf[:8]...) // a duplicate, as the old format could have
	os.WriteFile(filepath.Join(world, "explored.bin"), buf, 0o644)
	disk, _ := NewDisk(dir, 0, 0)
	s, err := NewStore(disk, &cfg)
	if err != nil {
		t.Fatal(err)
	}
	if s.ExploredCount() != len(pts) {
		t.Fatalf("count %d, want %d", s.ExploredCount(), len(pts))
	}
	for _, p := range pts {
		if !s.IsExplored(p[0], p[1]) {
			t.Fatalf("%v lost in conversion", p)
		}
	}
	if _, err := os.Stat(filepath.Join(world, "explored.bin.old")); err != nil {
		t.Fatal("explored.bin.old not kept")
	}
	if _, err := os.Stat(filepath.Join(world, "explored.bin")); err == nil {
		t.Fatal("explored.bin should be gone")
	}
	// starting again doesn't convert twice
	if s2, err := NewStore(disk, &cfg); err != nil || s2.ExploredCount() != len(pts) {
		t.Fatalf("restart after conversion: %v %d", err, s2.ExploredCount())
	}
}

// ---- old vs new: the old store, kept here only to compare against ----

type oldExplored struct{ m map[int64]struct{} }

func (o *oldExplored) Has(cx, cy int64) bool { _, ok := o.m[ckey(cx, cy)]; return ok }
func (o *oldExplored) Add(cx, cy int64)      { o.m[ckey(cx, cy)] = struct{}{} }

// a believable explored world: a big blob around spawn plus trails
func chartWorld(add func(cx, cy int64), n int) {
	side := int64(1)
	for side*side < int64(n) {
		side++
	}
	k := 0
	for y := int64(0); y < side && k < n; y++ {
		for x := int64(0); x < side && k < n; x++ {
			add(x-side/2, y-side/2)
			k++
		}
	}
}

const benchChunks = 4_000_000

func BenchmarkLookupOld(b *testing.B) {
	o := &oldExplored{m: map[int64]struct{}{}}
	chartWorld(o.Add, benchChunks)
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		o.Has(int64(i%2000)-1000, int64((i/2000)%2000)-1000)
	}
}

func BenchmarkLookupNew(b *testing.B) {
	c, _, _ := newTestCharted(b, 64)
	chartWorld(func(x, y int64) { c.Add(x, y) }, benchChunks)
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		c.Has(int64(i%2000)-1000, int64((i/2000)%2000)-1000)
	}
}

// what a minimap request does: every chunk in a 129 x 129 square
func BenchmarkMapAreaOld(b *testing.B) {
	o := &oldExplored{m: map[int64]struct{}{}}
	chartWorld(o.Add, benchChunks)
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		for y := int64(-64); y <= 64; y++ {
			for x := int64(-64); x <= 64; x++ {
				o.Has(x+500, y)
			}
		}
	}
}

func BenchmarkMapAreaNew(b *testing.B) {
	c, _, _ := newTestCharted(b, 64)
	chartWorld(func(x, y int64) { c.Add(x, y) }, benchChunks)
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		for y := int64(-64); y <= 64; y++ {
			for x := int64(-64); x <= 64; x++ {
				c.Has(x+500, y)
			}
		}
	}
}

func BenchmarkChartNewOld(b *testing.B) {
	o := &oldExplored{m: map[int64]struct{}{}}
	for i := 0; i < b.N; i++ {
		o.Add(int64(i%5000), int64(i/5000))
	}
}

func BenchmarkChartNewNew(b *testing.B) {
	c, _, _ := newTestCharted(b, 64)
	for i := 0; i < b.N; i++ {
		c.Add(int64(i%5000), int64(i/5000))
	}
}

// Memory and start-up for a world of benchChunks charted chunks.
func TestChartedMemoryAndStartup(t *testing.T) {
	if testing.Short() {
		t.Skip("slow")
	}
	heap := func() uint64 {
		runtime.GC()
		var m runtime.MemStats
		runtime.ReadMemStats(&m)
		return m.HeapAlloc
	}
	// old: everything in a map, loaded from an 8-byte-per-chunk file
	dir := t.TempDir()
	var buf []byte
	chartWorld(func(x, y int64) {
		var b [8]byte
		binary.LittleEndian.PutUint64(b[:], uint64(ckey(x, y)))
		buf = append(buf, b[:]...)
	}, benchChunks)
	os.WriteFile(filepath.Join(dir, "explored.bin"), buf, 0o644)
	buf = nil
	base := heap()
	t0 := time.Now()
	b, _ := os.ReadFile(filepath.Join(dir, "explored.bin"))
	o := &oldExplored{m: map[int64]struct{}{}}
	for i := 0; i+8 <= len(b); i += 8 {
		o.m[int64(binary.LittleEndian.Uint64(b[i:]))] = struct{}{}
	}
	b = nil
	oldStart := time.Since(t0)
	oldMem := heap() - base
	oldDisk := fileSize(filepath.Join(dir, "explored.bin"))
	runtime.KeepAlive(o)
	o = nil

	// new: tiles on disk, nothing loaded until someone visits
	c, disk, cdir := newTestCharted(t, 64)
	chartWorld(func(x, y int64) { c.Add(x, y) }, benchChunks)
	if err := c.Flush(); err != nil {
		t.Fatal(err)
	}
	c = nil
	base = heap()
	t0 = time.Now()
	c2, err := NewCharted(disk, filepath.Join(cdir, "charted"), 64)
	if err != nil {
		t.Fatal(err)
	}
	newStart := time.Since(t0)
	c2.Has(0, 0) // a player arrives at spawn: their group loads
	newMem := heap() - base
	runtime.KeepAlive(c2)
	t.Logf("%d charted chunks:", benchChunks)
	t.Logf("  old: start-up %v, memory %.1f MB, disk %.1f MB", oldStart.Round(time.Millisecond), float64(oldMem)/1e6, float64(oldDisk)/1e6)
	t.Logf("  new: start-up %v, memory %.2f MB (one group loaded), disk %.3f MB", newStart.Round(time.Microsecond), float64(newMem)/1e6, float64(disk.Usage())/1e6)
	if newMem*20 > oldMem {
		t.Fatalf("new memory %d isn't far below old %d", newMem, oldMem)
	}
	if newStart > oldStart {
		t.Fatalf("new start-up %v slower than old %v", newStart, oldStart)
	}
}
