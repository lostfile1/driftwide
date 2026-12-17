// Driftwide server: an infinite, storage-bounded island world.
package main

import (
	"crypto/tls"
	"flag"
	"log"
	"net"
	"os"
	"os/signal"
	"syscall"
	"time"
)

func main() {
	cfgPath := flag.String("config", "server.json", "path to config file (created with defaults if missing)")
	parent := flag.Int("watch-parent", 0, "save and exit when the process with this id ends (used by the game's \"Play locally\")")
	flag.Parse()

	cfg, err := LoadConfig(*cfgPath)
	if err != nil {
		log.Fatalf("config: %v", err)
	}
	hub, err := NewHub(cfg)
	if err != nil {
		log.Fatalf("start: %v", err)
	}
	hub.cfgPath = *cfgPath
	ln, err := net.Listen("tcp", cfg.Listen)
	if err != nil {
		log.Fatalf("listen: %v", err)
	}
	if cfg.TLS {
		cert, leaf, err := loadOrCreateCert(&cfg, hub.disk)
		if err != nil {
			log.Fatalf("tls: %v", err)
		}
		hub.certPEM = leaf
		ln = tls.NewListener(ln, &tls.Config{Certificates: []tls.Certificate{cert}, MinVersion: tls.VersionTLS12})
		log.Printf("TLS on: players will pin this server's certificate on first connect")
	} else {
		log.Printf("WARNING: tls is off; chat and positions travel unencrypted")
	}
	lim := hub.disk.Limit()
	log.Printf("%s listening on %s | seed %d | %d chunks charted | %.1f MB used, limit %.1f MB | mode %s",
		cfg.ServerName, cfg.Listen, hub.seed, hub.store.ExploredCount(),
		float64(hub.disk.Usage())/1048576, float64(lim)/1048576, cfg.Mode)
	if len(cfg.Admins) == 0 && cfg.FirstPlayerAdmin && !hub.rec.Meta.AdminAssigned {
		log.Printf("no admins yet: the FIRST player to join becomes admin. Join now, before sharing this server's address.")
	} else if len(cfg.Admins) == 0 {
		log.Printf("no admins configured: copy your key fingerprint from the game's title screen into \"admins\" in %s", cfg.PermPath)
	}

	if codes := hub.inviteCodes(); cfg.TLS && len(codes) > 0 {
		log.Printf("invite codes (share one; it lets friends verify this server):")
		for _, c := range codes {
			log.Printf("   %s", c)
		}
		if cfg.PublicAddress == "" {
			log.Printf("   (these are local network addresses; set \"public_address\" under \"server\" in %s for friends over the internet)", *cfgPath)
		}
	}
	if cfg.LANDiscovery {
		go hub.lanLoop()
	}
	go hub.statsLoop()
	go hub.tickLoop()
	go hub.flushLoop()
	go hub.backupLoop()

	sig := make(chan os.Signal, 1)
	signal.Notify(sig, os.Interrupt, syscall.SIGTERM)
	go func() {
		<-sig
		log.Printf("saving and shutting down")
		hub.Flush()
		os.Exit(0)
	}()
	if *parent > 0 {
		// started by the game for local play: stop when the game does
		go func() {
			for processAlive(*parent) {
				time.Sleep(2 * time.Second)
			}
			log.Printf("the game that started this server has closed: saving and shutting down")
			hub.Flush()
			os.Exit(0)
		}()
	}

	for {
		c, err := ln.Accept()
		if err != nil {
			continue
		}
		go hub.serveConn(c)
	}
}
