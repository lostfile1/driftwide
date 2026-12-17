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
	opened := 0
	for i := int64(0); i < 200000; i++ {
		if s.Open(i, 0) {
			opened++
		} else {
			break
		}
	}
	// 1 MiB / 8 bytes per explored chunk
	if opened != (1<<20)/8 {
		t.Fatalf("opened %d chunks before sealing", opened)
	}
	if !s.Open(0, 0) {
		t.Fatal("already-charted chunk must stay open")
	}
}
