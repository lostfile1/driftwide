package main

import (
	"fmt"
	"testing"
)

// Prints reference values that tools/check_hash.py compares against a
// line-by-line port of the GDScript implementation.
func TestPrintLandmarks(t *testing.T) {
	for _, seed := range []uint32{1, 2645517635, 0xFFFFFFFF} {
		for _, r := range [][2]int64{{0, 0}, {-1, 0}, {3, -7}, {-134217727, 134217727}, {99999, -99999}, {5, 5}, {-2, -3}} {
			lm := landmarkFor(r[0], r[1], seed)
			fmt.Printf("LM %d %d %d %v %d %d %.0f %.0f %d %s\n", seed, r[0], r[1], lm.OK, lm.CX, lm.CY, lm.LX, lm.LZ, lm.Type, lm.Name)
		}
		fmt.Printf("H %d %d\n", seed, hash32(-5, 123456789, seed))
	}
}

func TestFloorDiv(t *testing.T) {
	cases := [][3]int64{{-1, 8, -1}, {-8, 8, -1}, {-9, 8, -2}, {7, 8, 0}, {8, 8, 1}}
	for _, c := range cases {
		if got := floorDiv(c[0], c[1]); got != c[2] {
			t.Fatalf("floorDiv(%d,%d)=%d want %d", c[0], c[1], got, c[2])
		}
	}
}

func TestQuotaSealsWorld(t *testing.T) {
	dir := t.TempDir()
	cfg := DefaultConfig()
	cfg.DataDir = dir
	cfg.MaxStorageMB = 1
	disk, _ := NewDisk(dir, cfg.MaxStorageMB, 0)
	s, err := NewStore(disk, &cfg)
	if err != nil {
		t.Fatal(err)
	}
	// worst case for compression: chunks scattered at random over 16 groups,
	// saved now and then like the server does. The limit must hold exactly.
	opened := 0
	x := uint64(88172645463325252)
	for i := 0; i < 20_000_000; i++ {
		x ^= x << 13
		x ^= x >> 7
		x ^= x << 17
		cx, cy := int64(x%16384)-8192, int64((x>>20)%16384)-8192
		if s.Open(cx, cy) {
			opened++
		} else {
			break
		}
		if i%250_000 == 0 {
			s.Flush()
		}
	}
	if opened == 20_000_000 {
		t.Fatal("the world never sealed")
	}
	s.Flush()
	if used := disk.Usage(); used > 1<<20 {
		t.Fatalf("storage limit overshot: %d bytes used of %d", used, 1<<20)
	}
	t.Logf("1 MiB held %d randomly scattered charted chunks (the old format held 131,072 of any shape)", opened)
	if opened < 131072 {
		t.Fatalf("only %d chunks fit in 1 MiB, fewer than before", opened)
	}

	// ordinary exploration (a solid band) compresses far better
	dir2 := t.TempDir()
	cfg2 := DefaultConfig()
	cfg2.DataDir = dir2
	disk2, _ := NewDisk(dir2, 1, 0)
	s2, _ := NewStore(disk2, &cfg2)
	for i := int64(0); i < 4_000_000; i++ {
		if !s2.Open(i/64, i%64) {
			t.Fatalf("a solid band filled 1 MiB after only %d chunks", i)
		}
		if i%100_000 == 0 {
			s2.Flush() // the server saves every 10 seconds
		}
	}
	s2.Flush()
	t.Logf("a solid band of 4,000,000 charted chunks uses %d bytes", disk2.Usage())
	if !s.Open(0, 0) {
		t.Fatal("already-charted chunk must stay open")
	}
}
