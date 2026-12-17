package main

import (
	"archive/tar"
	"compress/gzip"
	"fmt"
	"io"
	"io/fs"
	"log"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

// Automatic backups: every backup_interval_min the server saves everything,
// snapshots the data folder (hard links + a fixed length for the one
// append-only file, taken under the lock, so it costs the game almost
// nothing), then writes a .tar.gz in the backups folder outside the world's
// storage quota and keeps the newest backup_keep archives. Admins can also
// run /backup.

func (h *Hub) backupLoop() {
	if h.cfg.BackupIntervalMin <= 0 {
		return
	}
	t := time.NewTicker(time.Duration(h.cfg.BackupIntervalMin) * time.Minute)
	for range t.C {
		if path, err := h.Backup(); err != nil {
			log.Printf("backup failed: %v", err)
		} else {
			log.Printf("backup written: %s", path)
		}
	}
}

type snapFile struct {
	rel  string
	path string
	size int64 // bytes to include (explored.bin grows while we write)
}

func (h *Hub) Backup() (string, error) {
	if err := os.MkdirAll(h.cfg.BackupDir, 0o755); err != nil {
		return "", err
	}
	stamp := time.Now().Format("20060102-150405")
	snapDir := filepath.Join(h.cfg.BackupDir, ".snap-"+stamp)
	var files []snapFile

	// 1) consistent snapshot under the lock: flush, then hard-link every file
	h.mu.Lock()
	h.store.Flush()
	h.rec.Save()
	h.saveSpots()
	err := filepath.WalkDir(h.cfg.DataDir, func(path string, d fs.DirEntry, err error) error {
		if err != nil || d.IsDir() || strings.HasSuffix(path, ".tmp") {
			return nil
		}
		rel, _ := filepath.Rel(h.cfg.DataDir, path)
		info, ierr := d.Info()
		if ierr != nil {
			return nil
		}
		dst := filepath.Join(snapDir, rel)
		_ = os.MkdirAll(filepath.Dir(dst), 0o755)
		if os.Link(path, dst) != nil {
			// hard links unsupported (e.g. across filesystems): copy instead
			if cerr := copyFile(path, dst, info.Size()); cerr != nil {
				return cerr
			}
		}
		files = append(files, snapFile{rel: rel, path: dst, size: info.Size()})
		return nil
	})
	h.mu.Unlock()
	defer os.RemoveAll(snapDir)
	if err != nil {
		return "", err
	}

	// 2) archive the snapshot without holding the lock
	out := filepath.Join(h.cfg.BackupDir, "driftwide-"+stamp+".tar.gz")
	f, err := os.Create(out + ".part")
	if err != nil {
		return "", err
	}
	zw := gzip.NewWriter(f)
	tw := tar.NewWriter(zw)
	for _, sf := range files {
		src, err := os.Open(sf.path)
		if err != nil {
			continue
		}
		hdr := &tar.Header{Name: filepath.ToSlash(sf.rel), Mode: 0o644, Size: sf.size, ModTime: time.Now()}
		if err := tw.WriteHeader(hdr); err == nil {
			_, _ = io.CopyN(tw, src, sf.size)
		}
		src.Close()
	}
	tw.Close()
	zw.Close()
	f.Close()
	if err := os.Rename(out+".part", out); err != nil {
		return "", err
	}
	h.pruneBackups()
	return out, nil
}

func copyFile(src, dst string, n int64) error {
	in, err := os.Open(src)
	if err != nil {
		return err
	}
	defer in.Close()
	o, err := os.Create(dst)
	if err != nil {
		return err
	}
	defer o.Close()
	_, err = io.CopyN(o, in, n)
	return err
}

func (h *Hub) pruneBackups() {
	if h.cfg.BackupKeep <= 0 {
		return
	}
	entries, _ := os.ReadDir(h.cfg.BackupDir)
	var names []string
	for _, e := range entries {
		if strings.HasPrefix(e.Name(), "driftwide-") && strings.HasSuffix(e.Name(), ".tar.gz") {
			names = append(names, e.Name())
		}
	}
	sort.Strings(names) // timestamps sort chronologically
	for len(names) > h.cfg.BackupKeep {
		_ = os.Remove(filepath.Join(h.cfg.BackupDir, names[0]))
		names = names[1:]
	}
}

func (h *Hub) backupCmd(p *Player) {
	p.notice("Backing up the world...")
	go func() {
		path, err := h.Backup()
		h.mu.Lock()
		defer h.mu.Unlock()
		if err != nil {
			p.notice("Backup failed: " + err.Error())
			return
		}
		p.notice(fmt.Sprintf("Backup saved: %s", filepath.Base(path)))
	}()
}
