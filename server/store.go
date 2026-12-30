package main

import (
	"bytes"
	"compress/gzip"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"os"
	"path/filepath"
)

// Terrain is generated deterministically from the seed on every client, so
// the server never stores it. What the server stores is:
//   - charted land (charted.go): one bit per chunk anyone has ever visited,
//     in tiles that load only where people are. A chunk only becomes part of
//     the world when it is first visited AND there is storage left. Once
//     storage runs out, the unexplored edge turns into Uncharted Waters:
//     the world is exactly as big as the disk allows.
//   - one gzip'd JSON file per chunk that has building pieces in it.

type Piece struct {
	ID int64      `json:"id"`
	K  int        `json:"k"`
	P  [3]float32 `json:"p"`
	R  int        `json:"r"`
	C  int        `json:"col"`
	O  string     `json:"o"`            // owner fingerprint prefix
	T  string     `json:"tx,omitempty"` // sign text
	S  int        `json:"s,omitempty"`  // state of interactive pieces (door open, lamp off, jukebox tune)
	A  int64      `json:"a,omitempty"`  // garden pieces: unix time it counts as planted (watering moves it earlier)
	W  int64      `json:"w,omitempty"`  // garden pieces: unix time it was last watered
}

type ChunkData struct {
	Pieces  []Piece      `json:"pieces"`
	Next    int64        `json:"next"`
	Terrain *TerrainEdit `json:"te,omitempty"`
}

type Store struct {
	disk    *Disk
	dir     string
	cfg     *Config
	charted *Charted
	cache   map[int64]*ChunkData
	dirty   map[int64]bool
	sums    map[int64]*mapSum // minimap summaries (see mapsum.go)
}

func ckey(cx, cy int64) int64 { return cx<<32 | int64(uint32(cy)) }

func NewStore(disk *Disk, cfg *Config) (*Store, error) {
	dir := filepath.Join(cfg.DataDir, "world")
	if err := os.MkdirAll(filepath.Join(dir, "chunks"), 0o755); err != nil {
		return nil, err
	}
	s := &Store{disk: disk, dir: dir, cfg: cfg, cache: map[int64]*ChunkData{}, dirty: map[int64]bool{}, sums: map[int64]*mapSum{}}
	budget := cfg.ChartedCacheMB
	if budget < 1 {
		budget = 64
	}
	ch, err := NewCharted(disk, filepath.Join(dir, "charted"), budget)
	if err != nil {
		return nil, err
	}
	if err := ch.migrateExplored(filepath.Join(dir, "explored.bin")); err != nil {
		return nil, fmt.Errorf("converting explored.bin: %w", err)
	}
	s.charted = ch
	return s, nil
}

func (s *Store) ExploredCount() int { return int(s.charted.Count()) }

func (s *Store) IsExplored(cx, cy int64) bool { return s.charted.Has(cx, cy) }

func (s *Store) ChartedCache() (int, int64) { return s.charted.Cached() }

// KeepNear keeps charted land loaded where players are (see Charted).
func (s *Store) KeepNear(chunks [][2]int64) { s.charted.KeepNear(chunks) }

// Open reports whether a chunk is part of the world, exploring it if it is
// new and the server still has room.
func (s *Store) Open(cx, cy int64) bool {
	if s.charted.Has(cx, cy) {
		return true
	}
	if r := s.cfg.MaxRadiusChunks; r > 0 && (cx > r || cx < -r || cy > r || cy < -r) {
		return false
	}
	// a charted chunk costs about a bit on disk; count what isn't saved yet,
	// plus a little headroom so the files can always be written
	if !s.disk.CanGrow(s.charted.Unsaved() + 4096) {
		return false
	}
	s.charted.Add(cx, cy)
	return true
}

func (s *Store) chunkPath(cx, cy int64) string {
	return filepath.Join(s.dir, "chunks", fmt.Sprintf("%d_%d", floorDiv(cx, 32), floorDiv(cy, 32)), fmt.Sprintf("%d_%d.json.gz", cx, cy))
}

func (s *Store) Get(cx, cy int64) *ChunkData {
	k := ckey(cx, cy)
	if d, ok := s.cache[k]; ok {
		return d
	}
	d := &ChunkData{Pieces: []Piece{}, Next: 1}
	if f, err := os.Open(s.chunkPath(cx, cy)); err == nil {
		if zr, zerr := gzip.NewReader(f); zerr == nil {
			if raw, rerr := io.ReadAll(io.LimitReader(zr, 8<<20)); rerr == nil {
				_ = json.Unmarshal(raw, d)
			}
			zr.Close()
		}
		f.Close()
	}
	if d.Pieces == nil {
		d.Pieces = []Piece{}
	}
	s.cache[k] = d
	s.evict()
	return d
}

func (s *Store) evict() {
	if len(s.cache) < 8192 {
		return
	}
	for k := range s.cache {
		if !s.dirty[k] {
			delete(s.cache, k)
		}
		if len(s.cache) < 6144 {
			return
		}
	}
}

func (s *Store) AddPiece(cx, cy int64, p Piece) (Piece, error) {
	d := s.Get(cx, cy)
	if len(d.Pieces) >= s.cfg.Limits.MaxPiecesPerChunk {
		return p, fmt.Errorf("this spot is full (%d pieces per chunk)", s.cfg.Limits.MaxPiecesPerChunk)
	}
	if !s.disk.CanGrow(256) {
		return p, fmt.Errorf("the server's storage is full")
	}
	p.ID = d.Next
	d.Next++
	d.Pieces = append(d.Pieces, p)
	s.Touch(cx, cy)
	return p, nil
}

// Find returns the piece with the given id, or nil.
func (s *Store) Find(cx, cy, id int64) *Piece {
	d := s.Get(cx, cy)
	for i := range d.Pieces {
		if d.Pieces[i].ID == id {
			return &d.Pieces[i]
		}
	}
	return nil
}

func (s *Store) Remove(cx, cy, id int64) (Piece, bool) {
	d := s.Get(cx, cy)
	for i, p := range d.Pieces {
		if p.ID == id {
			d.Pieces = append(d.Pieces[:i], d.Pieces[i+1:]...)
			s.Touch(cx, cy)
			return p, true
		}
	}
	return Piece{}, false
}

func (s *Store) Touch(cx, cy int64) {
	k := ckey(cx, cy)
	s.dirty[k] = true
	delete(s.sums, k) // the minimap summary is out of date
}

func (s *Store) Flush() {
	for k := range s.dirty {
		cx, cy := k>>32, int64(int32(uint32(k)))
		d := s.cache[k]
		path := s.chunkPath(cx, cy)
		if d != nil && d.Terrain != nil && d.Terrain.empty() {
			d.Terrain = nil
		}
		if d == nil || (len(d.Pieces) == 0 && d.Terrain == nil) {
			s.disk.Remove(path)
		} else {
			raw, _ := json.Marshal(d)
			var buf bytes.Buffer
			zw := gzip.NewWriter(&buf)
			zw.Write(raw)
			zw.Close()
			if err := s.disk.WriteFile(path, buf.Bytes()); err != nil {
				continue
			}
		}
		delete(s.dirty, k)
	}
	if err := s.charted.Flush(); err != nil {
		log.Printf("saving charted land: %v", err)
	}
}
