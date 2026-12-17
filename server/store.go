package main

import (
	"bytes"
	"compress/gzip"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
)

// Terrain is generated deterministically from the seed on every client, so
// the server never stores it. What the server stores is:
//   - explored.bin: 8 bytes per chunk anyone has ever visited. A chunk only
//     becomes part of the world when it is first visited AND there is
//     storage left. Once storage runs out, the unexplored edge turns into a
//     mist wall: the world is exactly as big as the disk allows.
//   - one gzip'd JSON file per chunk that has building pieces in it.

type Piece struct {
	ID int64      `json:"id"`
	K  int        `json:"k"`
	P  [3]float32 `json:"p"`
	R  int        `json:"r"`
	C  int        `json:"col"`
	O  string     `json:"o"`            // owner fingerprint prefix
	T  string     `json:"tx,omitempty"` // sign text
}

type ChunkData struct {
	Pieces  []Piece      `json:"pieces"`
	Next    int64        `json:"next"`
	Terrain *TerrainEdit `json:"te,omitempty"`
}

type Store struct {
	disk     *Disk
	dir      string
	cfg      *Config
	explored map[int64]struct{}
	expFile  *os.File
	cache    map[int64]*ChunkData
	dirty    map[int64]bool
}

func ckey(cx, cy int64) int64 { return cx<<32 | int64(uint32(cy)) }

func NewStore(disk *Disk, cfg *Config) (*Store, error) {
	dir := filepath.Join(cfg.DataDir, "world")
	if err := os.MkdirAll(filepath.Join(dir, "chunks"), 0o755); err != nil {
		return nil, err
	}
	s := &Store{disk: disk, dir: dir, cfg: cfg, explored: map[int64]struct{}{}, cache: map[int64]*ChunkData{}, dirty: map[int64]bool{}}
	path := filepath.Join(dir, "explored.bin")
	if b, err := os.ReadFile(path); err == nil {
		for i := 0; i+8 <= len(b); i += 8 {
			s.explored[int64(binary.LittleEndian.Uint64(b[i:]))] = struct{}{}
		}
	}
	f, err := os.OpenFile(path, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o644)
	if err != nil {
		return nil, err
	}
	s.expFile = f
	return s, nil
}

func (s *Store) ExploredCount() int { return len(s.explored) }

func (s *Store) IsExplored(cx, cy int64) bool {
	_, ok := s.explored[ckey(cx, cy)]
	return ok
}

// Open reports whether a chunk is part of the world, exploring it if it is
// new and the server still has room.
func (s *Store) Open(cx, cy int64) bool {
	k := ckey(cx, cy)
	if _, ok := s.explored[k]; ok {
		return true
	}
	if r := s.cfg.MaxRadiusChunks; r > 0 && (cx > r || cx < -r || cy > r || cy < -r) {
		return false
	}
	if !s.disk.CanGrow(8) {
		return false
	}
	var b [8]byte
	binary.LittleEndian.PutUint64(b[:], uint64(k))
	if _, err := s.expFile.Write(b[:]); err != nil {
		return false
	}
	s.disk.Add(8)
	s.explored[k] = struct{}{}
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
	s.dirty[ckey(cx, cy)] = true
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
			s.dirty[ckey(cx, cy)] = true
			return p, true
		}
	}
	return Piece{}, false
}

func (s *Store) Touch(cx, cy int64) { s.dirty[ckey(cx, cy)] = true }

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
	_ = s.expFile.Sync()
}
