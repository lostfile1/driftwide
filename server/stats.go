package main

import (
	"fmt"
	"log"
	"math"
	"runtime"
	"strconv"
	"strings"
	"time"
)

// statsLoop writes one line to the log every StatsLogSec seconds, so long
// runs (and the soak test) can show memory staying flat as the world grows.
func (h *Hub) statsLoop() {
	if h.cfg.StatsLogSec <= 0 {
		return
	}
	t := time.NewTicker(time.Duration(h.cfg.StatsLogSec) * time.Second)
	for range t.C {
		log.Print(h.statsLine())
	}
}

func (h *Hub) statsLine() string {
	var m runtime.MemStats
	runtime.ReadMemStats(&m)
	h.mu.Lock()
	players := len(h.players)
	charted := h.store.ExploredCount()
	groups, cached := h.store.ChartedCache()
	used := h.store.disk.Usage()
	h.mu.Unlock()
	return fmt.Sprintf("stats: %d players | %d chunks charted | %d land groups in memory (%.1f MB) | heap %.1f MB, from the OS %.1f MB | disk %.2f MB",
		players, charted, groups, float64(cached)/1e6, float64(m.HeapAlloc)/1e6, float64(m.Sys)/1e6, float64(used)/1e6)
}

// /goto <x> <z>  |  /goto <x> <y> <z>  |  /goto chunk <cx> <cy>
// Positions are absolute metres from the world's centre. Admins only by
// default (the "goto" permission): it's for testing and moderation.
func (h *Hub) gotoCmd(p *Player, args []string) {
	if p.deny("goto", "teleport anywhere") {
		return
	}
	usage := "Usage: /goto <x> <z>   /goto <x> <y> <z>   /goto chunk <cx> <cy>   (metres from the centre)"
	var c [2]int64
	pos := [3]float64{16, -9999, 16} // y -9999: land on the ground
	switch {
	case len(args) == 3 && strings.EqualFold(args[0], "chunk"):
		cx, e1 := strconv.ParseInt(args[1], 10, 64)
		cy, e2 := strconv.ParseInt(args[2], 10, 64)
		if e1 != nil || e2 != nil {
			p.notice(usage)
			return
		}
		c = [2]int64{cx, cy}
	case len(args) == 2 || len(args) == 3:
		nums := make([]float64, len(args))
		for i, a := range args {
			v, err := strconv.ParseFloat(strings.ReplaceAll(a, ",", ""), 64)
			if err != nil || math.IsNaN(v) || math.IsInf(v, 0) {
				p.notice(usage)
				return
			}
			nums[i] = v
		}
		x, z := nums[0], nums[len(nums)-1]
		if len(nums) == 3 {
			pos[1] = nums[1]
		}
		if math.Abs(x) > float64(MaxChunkCoord-2)*ChunkSize || math.Abs(z) > float64(MaxChunkCoord-2)*ChunkSize {
			p.notice(fmt.Sprintf("That's past the edge of the world (about %.0f million km from the centre).", float64(MaxChunkCoord)*ChunkSize/1e9))
			return
		}
		c = [2]int64{int64(math.Floor(x / ChunkSize)), int64(math.Floor(z / ChunkSize))}
		pos[0], pos[2] = x-float64(c[0])*ChunkSize, z-float64(c[1])*ChunkSize
	default:
		p.notice(usage)
		return
	}
	if !validChunk(c[:]) {
		p.notice("That's past the edge of the world.")
		return
	}
	if !h.store.Open(c[0], c[1]) {
		p.notice("That's in Uncharted Waters (outside the world's radius, or the server's storage is full).")
		return
	}
	h.teleport(p, c, pos)
	h.audit(p, "goto", fmt.Sprintf("chunk %d,%d", c[0], c[1]))
	p.notice(fmt.Sprintf("Whoosh: chunk %d, %d (%.1f km from the centre).", c[0], c[1],
		math.Hypot(float64(c[0])*ChunkSize, float64(c[1])*ChunkSize)/1000))
}
