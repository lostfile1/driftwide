package main

import (
	"math"
	"strings"
)

// Everything in this file must match client/scripts/core/hnoise.gd and
// client/scripts/core/landmarks.gd bit for bit. The hash only uses
// 32-bit unsigned arithmetic, which GDScript reproduces with & 0xFFFFFFFF.

const ChunkSize = 32.0
const RegionChunks = 8

func mix32(h uint32) uint32 {
	h ^= h >> 16
	h *= 0x7feb352d
	h ^= h >> 15
	h *= 0x5bd1e995
	h ^= h >> 16
	return h
}

func hash32(x, y int64, seed uint32) uint32 {
	h := seed
	h = mix32(h ^ uint32(x))
	h = mix32(h ^ uint32(y) ^ 0x9e3779b9)
	return h
}

func floorDiv(a, b int64) int64 {
	q := a / b
	if (a%b != 0) && ((a < 0) != (b < 0)) {
		q--
	}
	return q
}

type Landmark struct {
	OK   bool
	RX   int64
	RY   int64
	CX   int64
	CY   int64
	LX   float64
	LZ   float64
	Type int
	Name string
}

var lmSyllables = []string{"ka", "lo", "ma", "nu", "pe", "ri", "sa", "ta", "va", "wi", "ho", "le", "mo", "na", "ke", "lu"}
var lmTypes = []string{"Monolith", "Stone Circle", "Great Banyan", "Sunken Shrine"}

func landmarkFor(rx, ry int64, seed uint32) Landmark {
	h0 := hash32(rx, ry, seed^0x51ED27)
	if h0%100 >= 45 {
		return Landmark{}
	}
	h1 := hash32(rx, ry, seed+1)
	lm := Landmark{OK: true, RX: rx, RY: ry}
	lm.CX = rx*RegionChunks + int64(h1%RegionChunks)
	lm.CY = ry*RegionChunks + int64((h1>>8)%RegionChunks)
	lm.LX = 4 + float64((h1>>16)%24)
	lm.LZ = 4 + float64((h1>>24)%24)
	lm.Type = int(hash32(rx, ry, seed+2) % 4)
	hn := hash32(rx, ry, seed+3)
	n := 2 + int(hn%2)
	var sb strings.Builder
	for i := 0; i < n; i++ {
		sb.WriteString(lmSyllables[(hn>>(4*uint(i)+1))&15])
	}
	s := sb.String()
	lm.Name = strings.ToUpper(s[:1]) + s[1:] + " " + lmTypes[lm.Type]
	return lm
}

// Horizontal distance between two (chunk, local) positions.
func flatDist(c1 [2]int64, p1 [3]float64, c2 [2]int64, p2 [3]float64) float64 {
	dx := float64(c2[0]-c1[0])*ChunkSize + (p2[0] - p1[0])
	dz := float64(c2[1]-c1[1])*ChunkSize + (p2[2] - p1[2])
	return math.Hypot(dx, dz)
}

func chebyshev(a, b [2]int64) int64 {
	dx := a[0] - b[0]
	if dx < 0 {
		dx = -dx
	}
	dy := a[1] - b[1]
	if dy < 0 {
		dy = -dy
	}
	if dx > dy {
		return dx
	}
	return dy
}

// Chunk coordinates are int32 on the wire; this keeps every coordinate
// (and region*8 arithmetic) far from overflow.
const MaxChunkCoord = 1 << 30

func validChunk(c []int64) bool {
	return len(c) == 2 && c[0] > -MaxChunkCoord && c[0] < MaxChunkCoord && c[1] > -MaxChunkCoord && c[1] < MaxChunkCoord
}

// Normalise a (chunk, local) position so local x/z fall in [0, 32).
func normalizePos(c [2]int64, p [3]float64) ([2]int64, [3]float64) {
	sx := math.Floor(p[0] / ChunkSize)
	sz := math.Floor(p[2] / ChunkSize)
	c[0] += int64(sx)
	c[1] += int64(sz)
	p[0] -= sx * ChunkSize
	p[2] -= sz * ChunkSize
	return c, p
}
