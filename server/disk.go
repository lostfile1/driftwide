package main

import (
	"io/fs"
	"os"
	"path/filepath"
	"sync"
	"time"
)

// Disk tracks how many bytes the server's data directory uses and decides
// whether the world may still grow. Every persistent write goes through it.
type Disk struct {
	mu        sync.Mutex
	root      string
	usage     int64
	maxBytes  int64 // 0 = no configured cap
	minFree   int64
	freeCache int64
	freeAt    time.Time
}

func NewDisk(root string, maxMB, minFreeMB int64) (*Disk, error) {
	if err := os.MkdirAll(root, 0o755); err != nil {
		return nil, err
	}
	d := &Disk{root: root, maxBytes: maxMB << 20, minFree: minFreeMB << 20, freeCache: -1}
	_ = filepath.WalkDir(root, func(_ string, e fs.DirEntry, err error) error {
		if err == nil && !e.IsDir() {
			if info, ierr := e.Info(); ierr == nil {
				d.usage += info.Size()
			}
		}
		return nil
	})
	return d, nil
}

func (d *Disk) Usage() int64 {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.usage
}

func (d *Disk) Add(delta int64) {
	d.mu.Lock()
	d.usage += delta
	d.mu.Unlock()
}

// CanGrow reports whether `extra` more bytes may be stored.
func (d *Disk) CanGrow(extra int64) bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.maxBytes > 0 && d.usage+extra > d.maxBytes {
		return false
	}
	if time.Since(d.freeAt) > 5*time.Second {
		d.freeCache = freeBytes(d.root)
		d.freeAt = time.Now()
	}
	if d.freeCache >= 0 && d.freeCache-extra < d.minFree {
		return false
	}
	return true
}

// Limit returns the effective cap in bytes (configured cap, or usage+free
// space when uncapped), or -1 if unknown.
func (d *Disk) Limit() int64 {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.maxBytes > 0 {
		return d.maxBytes
	}
	f := freeBytes(d.root)
	if f < 0 {
		return -1
	}
	return d.usage + f - d.minFree
}

func fileSize(path string) int64 {
	if info, err := os.Stat(path); err == nil {
		return info.Size()
	}
	return 0
}

// WriteFile writes atomically and keeps the usage counter in step.
func (d *Disk) WriteFile(path string, data []byte) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	old := fileSize(path)
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o644); err != nil {
		return err
	}
	if err := os.Rename(tmp, path); err != nil {
		return err
	}
	d.Add(int64(len(data)) - old)
	return nil
}

func (d *Disk) Remove(path string) {
	old := fileSize(path)
	if err := os.Remove(path); err == nil {
		d.Add(-old)
	}
}
