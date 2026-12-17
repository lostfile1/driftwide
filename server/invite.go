package main

// Invite codes and LAN discovery.
//
// An invite code is   driftwide://HOST:PORT/CERTFP?n=Server%20Name
// where CERTFP is the first 32 hex characters (128 bits) of the SHA-256 of
// the server's TLS certificate (DER). The game checks the certificate the
// server presents against it before signing in, so the first connection is
// verified too, instead of trusting whatever answers (trust on first use).
//
// LAN discovery: the game broadcasts a small UDP packet ("DWLAN1" padded to
// 64 bytes) to port 7777; servers answer with their name and player count.
// Only addresses on the local network get an answer, the request must be
// at least as big as the reply is small, and answers are rate limited, so
// this can't be used to flood anyone across the internet.

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"log"
	"net"
	"net/url"
	"strconv"
	"strings"
	"sync"
)

const lanMagic = "DWLAN1"
const lanMinRequest = 64

// certFingerprint is the invite-code fingerprint of a PEM certificate.
func certFingerprint(certPEM string) string {
	b, _ := pem.Decode([]byte(certPEM))
	if b == nil {
		return ""
	}
	sum := sha256.Sum256(b.Bytes)
	return hex.EncodeToString(sum[:])[:32]
}

// listenPort is the port part of the listen address (default 7777).
func listenPort(listen string) string {
	if _, port, err := net.SplitHostPort(listen); err == nil && port != "" {
		return port
	}
	return "7777"
}

func withPort(host, port string) string {
	if _, _, err := net.SplitHostPort(host); err == nil {
		return host // already has a port
	}
	if strings.Contains(host, ":") { // bare IPv6
		return "[" + host + "]:" + port
	}
	return host + ":" + port
}

func makeInvite(hostPort, fp, name string) string {
	s := "driftwide://" + hostPort + "/" + fp
	if name != "" {
		s += "?n=" + url.QueryEscape(name)
	}
	return s
}

// inviteCodes lists invite codes for this server: the public address from
// the config first (if set), then each local network address.
func (h *Hub) inviteCodes() []string {
	fp := certFingerprint(h.certPEM)
	port := listenPort(h.cfg.Listen)
	var out []string
	if a := strings.TrimSpace(h.cfg.PublicAddress); a != "" {
		out = append(out, makeInvite(withPort(a, port), fp, h.cfg.ServerName))
	}
	for _, ip := range localIPs() {
		out = append(out, makeInvite(withPort(ip, port), fp, h.cfg.ServerName))
	}
	return out
}

func localIPs() []string {
	var out []string
	addrs, err := net.InterfaceAddrs()
	if err != nil {
		return out
	}
	for _, a := range addrs {
		ipn, ok := a.(*net.IPNet)
		if !ok || ipn.IP.IsLoopback() || ipn.IP.To4() == nil {
			continue
		}
		out = append(out, ipn.IP.String())
	}
	return out
}

// shared address space (100.64.0.0/10): carrier-grade NAT and VPNs like Tailscale
var cgnat = &net.IPNet{IP: net.IPv4(100, 64, 0, 0), Mask: net.CIDRMask(10, 32)}

func isLocalNet(ip net.IP) bool {
	return ip.IsLoopback() || ip.IsPrivate() || ip.IsLinkLocalUnicast() || cgnat.Contains(ip)
}

// lanLoop answers discovery requests from the local network.
func (h *Hub) lanLoop() {
	pc, err := net.ListenPacket("udp", h.cfg.Listen)
	if err != nil {
		log.Printf("LAN discovery off (can't listen on UDP %s: %v)", h.cfg.Listen, err)
		return
	}
	h.lanServe(pc)
}

func (h *Hub) lanServe(pc net.PacketConn) {
	defer pc.Close()
	var mu sync.Mutex
	bucket := NewBucket(20, 40) // answers per second, burst
	port, _ := strconv.Atoi(listenPort(h.cfg.Listen))
	buf := make([]byte, 512)
	for {
		n, from, err := pc.ReadFrom(buf)
		if err != nil {
			return
		}
		ua, ok := from.(*net.UDPAddr)
		if !ok || n < lanMinRequest || string(buf[:len(lanMagic)]) != lanMagic || !isLocalNet(ua.IP) {
			continue
		}
		mu.Lock()
		allowed := bucket.Allow(1)
		mu.Unlock()
		if !allowed {
			continue
		}
		h.mu.Lock()
		reply := M{"t": "dw_lan", "name": h.cfg.ServerName, "port": port, "players": len(h.players),
			"max": h.cfg.MaxPlayers, "fp": certFingerprint(h.certPEM), "motd": h.cfg.MOTD}
		h.mu.Unlock()
		b, _ := json.Marshal(reply)
		if len(b) > 400 {
			reply["motd"] = ""
			b, _ = json.Marshal(reply)
		}
		pc.WriteTo(b, from)
	}
}
