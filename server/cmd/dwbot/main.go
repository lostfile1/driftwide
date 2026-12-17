// dwbot: a headless test/load client for the Driftwide server.
//
//	go run ./cmd/dwbot -addr 127.0.0.1:7777 -name Bot1 -script
package main

import (
	"bufio"
	"bytes"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"flag"
	"fmt"
	"io"
	"log"
	"math"
	"math/bits"
	"net"
	"os"
	"sync"
	"time"
)

type M = map[string]any

func writeMsg(w io.Writer, v any) {
	b, _ := json.Marshal(v)
	var hdr [4]byte
	binary.BigEndian.PutUint32(hdr[:], uint32(len(b)))
	w.Write(hdr[:])
	w.Write(b)
}

func readMsg(r *bufio.Reader) (M, error) {
	var hdr [4]byte
	if _, err := io.ReadFull(r, hdr[:]); err != nil {
		return nil, err
	}
	b := make([]byte, binary.BigEndian.Uint32(hdr[:]))
	if _, err := io.ReadFull(r, b); err != nil {
		return nil, err
	}
	var m M
	return m, json.Unmarshal(b, &m)
}

func lz(b []byte) int {
	n := 0
	for _, x := range b {
		if x == 0 {
			n += 8
			continue
		}
		return n + bits.LeadingZeros8(x)
	}
	return n
}

// tinyGLB builds a valid one-triangle glTF 2.0 binary.
func tinyGLB() []byte {
	bin := new(bytes.Buffer)
	for _, f := range []float32{0, 0, 0, 1, 0, 0, 0, 1.8, 0} {
		binary.Write(bin, binary.LittleEndian, f)
	}
	js := `{"asset":{"version":"2.0"},"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0}],"meshes":[{"primitives":[{"attributes":{"POSITION":0}}]}],` +
		`"accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3","min":[0,0,0],"max":[1,1.8,0]}],` +
		`"bufferViews":[{"buffer":0,"byteLength":36}],"buffers":[{"byteLength":36}]}`
	for len(js)%4 != 0 {
		js += " "
	}
	out := new(bytes.Buffer)
	total := 12 + 8 + len(js) + 8 + bin.Len()
	binary.Write(out, binary.LittleEndian, []uint32{0x46546C67, 2, uint32(total), uint32(len(js)), 0x4E4F534A})
	out.WriteString(js)
	binary.Write(out, binary.LittleEndian, []uint32{uint32(bin.Len()), 0x004E4942})
	out.Write(bin.Bytes())
	return out.Bytes()
}

func main() {
	addr := flag.String("addr", "127.0.0.1:7777", "server")
	name := flag.String("name", "Bot", "player name")
	keyPath := flag.String("key", "", "PEM private key file (generated if missing)")
	script := flag.Bool("script", false, "run the self-test script")
	useTLS := flag.Bool("tls", true, "connect with TLS")
	pinFile := flag.String("pin", "", "file holding the pinned server certificate (trust on first use)")
	explore := flag.Float64("explore", -1, "fly outward in this direction (degrees, 0 = east, 90 = south) instead of idling")
	speed := flag.Float64("speed", 20, "explore speed in metres per second")
	minutes := flag.Float64("minutes", 5, "how long to explore")
	quiet := flag.Bool("quiet", false, "don't print every message received")
	flag.Parse()

	var key *rsa.PrivateKey
	if *keyPath != "" {
		if b, err := os.ReadFile(*keyPath); err == nil {
			blk, _ := pem.Decode(b)
			key, _ = x509.ParsePKCS1PrivateKey(blk.Bytes)
		}
	}
	if key == nil {
		key, _ = rsa.GenerateKey(rand.Reader, 2048)
		if *keyPath != "" {
			os.WriteFile(*keyPath, pem.EncodeToMemory(&pem.Block{Type: "RSA PRIVATE KEY", Bytes: x509.MarshalPKCS1PrivateKey(key)}), 0o600)
		}
	}
	der, _ := x509.MarshalPKIXPublicKey(&key.PublicKey)
	fp := sha256.Sum256(der)
	pubPEM := string(pem.EncodeToMemory(&pem.Block{Type: "PUBLIC KEY", Bytes: der}))

	var nc net.Conn
	if *useTLS {
		tcfg := &tls.Config{ServerName: "driftwide", MinVersion: tls.VersionTLS12}
		pinned, _ := os.ReadFile(*pinFile)
		if *pinFile != "" && len(pinned) > 0 {
			// verify exactly like the game does: the pinned cert is the only trust anchor
			pool := x509.NewCertPool()
			pool.AppendCertsFromPEM(pinned)
			tcfg.RootCAs = pool
		} else {
			tcfg.InsecureSkipVerify = true // first contact: trust on first use
		}
		tc, err := tls.Dial("tcp", *addr, tcfg)
		if err != nil {
			log.Fatalf("TLS: %v", err)
		}
		log.Printf("TLS %s, verified against pin: %v", tls.VersionName(tc.ConnectionState().Version), !tcfg.InsecureSkipVerify)
		nc = tc
	} else {
		c, err := net.Dial("tcp", *addr)
		if err != nil {
			log.Fatal(err)
		}
		nc = c
	}
	r := bufio.NewReader(nc)
	hello, err := readMsg(r)
	if err != nil {
		log.Fatal(err)
	}
	if cert, _ := hello["cert"].(string); cert != "" && *pinFile != "" {
		if old, err := os.ReadFile(*pinFile); err != nil || len(old) == 0 {
			os.WriteFile(*pinFile, []byte(cert), 0o644)
			log.Printf("pinned server certificate")
		}
	}
	nonce, _ := base64.StdEncoding.DecodeString(hello["nonce"].(string))
	diff := int(hello["bits"].(float64))
	t0 := time.Now()
	var counter uint64
	var cb [8]byte
	for ; ; counter++ {
		binary.LittleEndian.PutUint64(cb[:], counter)
		h := sha256.New()
		h.Write(nonce)
		h.Write(fp[:])
		h.Write(cb[:])
		if lz(h.Sum(nil)) >= diff {
			break
		}
	}
	log.Printf("PoW %d bits solved in %v (counter %d)", diff, time.Since(t0), counter)
	// sign for this server: its certificate (which TLS verified) is part of
	// what's signed, so the login can't be relayed to another server
	var serverID []byte
	if cert, _ := hello["cert"].(string); cert != "" {
		if blk, _ := pem.Decode([]byte(cert)); blk != nil {
			sum := sha256.Sum256(blk.Bytes)
			serverID = sum[:]
		}
	}
	dg := sha256.New()
	dg.Write([]byte("DW2"))
	dg.Write(nonce)
	dg.Write(fp[:])
	dg.Write(cb[:])
	dg.Write(serverID)
	sig, _ := rsa.SignPKCS1v15(rand.Reader, key, crypto.SHA256, dg.Sum(nil))
	writeMsg(nc, M{"t": "auth", "av": 2, "pub": pubPEM, "name": *name, "counter": counter, "sig": base64.StdEncoding.EncodeToString(sig)})

	w, err := readMsg(r)
	if err != nil {
		log.Fatal(err)
	}
	if w["t"] != "welcome" {
		log.Fatalf("not welcomed: %v", w)
	}
	log.Printf("welcome: name=%v fp=%v seed=%v spawn=%v time=%v day_len=%v", w["name"], w["fp"], w["seed"], w["spawn"], w["time"], w["day_len"])

	var posMu sync.Mutex
	var pulledTo []float64 // set when the server teleports us
	go func() {
		for {
			m, err := readMsg(r)
			if err != nil {
				log.Printf("disconnected: %v", err)
				os.Exit(0)
			}
			if m["t"] == "teleport" {
				c, _ := m["c"].([]any)
				pp, _ := m["p"].([]any)
				if len(c) == 2 && len(pp) == 3 {
					posMu.Lock()
					pulledTo = []float64{c[0].(float64)*32 + pp[0].(float64), c[1].(float64)*32 + pp[2].(float64)}
					posMu.Unlock()
				}
			}
			if *quiet {
				continue
			}
			switch m["t"] {
			case "chunk":
				pc := 0
				if p, ok := m["p"].([]any); ok {
					pc = len(p)
				}
				fmt.Printf("CHUNK %v %v pieces=%d\n", m["c"], m["s"], pc)
			case "avatar_data":
				fmt.Printf("AVATAR_DATA part %v/%v\n", m["i"], m["n"])
			case "avatar_send":
				fmt.Println("AVATAR_SEND")
			default:
				b, _ := json.Marshal(m)
				fmt.Println("RECV", string(b))
			}
		}
	}()

	if *explore >= 0 {
		// fly in a straight line, as a player would, 10 updates a second
		ang := *explore * math.Pi / 180
		dx, dz := math.Cos(ang), math.Sin(ang)
		x, z := 16.0, 16.0
		start, last := time.Now(), time.Now()
		// like the game: ask for every chunk within view (radius 5) as we move;
		// that's what charts new land
		asked := map[[2]int64]bool{}
		const view = 5
		end := start.Add(time.Duration(*minutes * float64(time.Minute)))
		tick := time.NewTicker(100 * time.Millisecond)
		for now := range tick.C {
			if now.After(end) {
				break
			}
			posMu.Lock()
			if pulledTo != nil {
				x, z = pulledTo[0], pulledTo[1]
				pulledTo = nil
			}
			posMu.Unlock()
			x += dx * *speed * 0.1
			z += dz * *speed * 0.1
			cx, cz := math.Floor(x/32), math.Floor(z/32)
			writeMsg(nc, M{"t": "state", "c": []int64{int64(cx), int64(cz)}, "p": []float64{x - cx*32, 60, z - cz*32}, "yaw": ang, "anim": 8})
			here := [2]int64{int64(cx), int64(cz)}
			var want [][2]int64
			for ddx := int64(-view); ddx <= view; ddx++ {
				for ddz := int64(-view); ddz <= view; ddz++ {
					c := [2]int64{here[0] + ddx, here[1] + ddz}
					if !asked[c] {
						asked[c] = true
						want = append(want, c)
					}
				}
			}
			for k := range asked {
				if max(abs64(k[0]-here[0]), abs64(k[1]-here[1])) > view+2 {
					delete(asked, k)
				}
			}
			for len(want) > 0 {
				n := min(len(want), 128)
				writeMsg(nc, M{"t": "chunks", "chunks": want[:n]})
				want = want[n:]
			}
			if now.Sub(last) > 30*time.Second {
				last = now
				log.Printf("explore: %.1f km out after %v", math.Hypot(x, z)/1000, now.Sub(start).Round(time.Second))
			}
		}
		log.Printf("explore done: %.1f km out", math.Hypot(x, z)/1000)
		return
	}

	if !*script {
		for {
			writeMsg(nc, M{"t": "state", "c": []int{0, 0}, "p": []float64{16, 5, 16}, "yaw": 0, "anim": 0})
			time.Sleep(time.Second)
		}
	}

	writeMsg(nc, M{"t": "state", "c": []int{0, 0}, "p": []float64{16, 5, 16}, "yaw": 0, "anim": 0})
	writeMsg(nc, M{"t": "chunks", "chunks": [][]int{{0, 0}, {1, 0}, {3, 3}, {50, 50}}})
	time.Sleep(300 * time.Millisecond)
	writeMsg(nc, M{"t": "build", "c": []int{0, 0}, "p": []float64{17, 5, 17}, "k": 1, "r": 2, "col": 3})
	writeMsg(nc, M{"t": "build", "c": []int{0, 0}, "p": []float64{30, 5, 30}, "k": 99, "r": 0, "col": 0}) // invalid kind
	time.Sleep(300 * time.Millisecond)
	writeMsg(nc, M{"t": "chunks", "chunks": [][]int{{0, 0}}})
	writeMsg(nc, M{"t": "chat", "text": "hello island"})
	writeMsg(nc, M{"t": "chat", "text": "/storage"})
	writeMsg(nc, M{"t": "chat", "text": "/pos"})
	// speed hack: jump 500 m in one update -> should be teleported back
	time.Sleep(5200 * time.Millisecond)
	writeMsg(nc, M{"t": "state", "c": []int{0, 0}, "p": []float64{16, 5, 16}, "yaw": 0, "anim": 0})
	time.Sleep(500 * time.Millisecond)
	writeMsg(nc, M{"t": "state", "c": []int{15, 0}, "p": []float64{16, 5, 16}, "yaw": 0, "anim": 0})
	time.Sleep(300 * time.Millisecond)
	glb := tinyGLB()
	hs := sha256.Sum256(glb)
	hh := hex.EncodeToString(hs[:])
	writeMsg(nc, M{"t": "avatar_begin", "hash": hh, "size": len(glb)})
	time.Sleep(200 * time.Millisecond)
	writeMsg(nc, M{"t": "avatar_part", "hash": hh, "i": 0, "d": base64.StdEncoding.EncodeToString(glb)})
	writeMsg(nc, M{"t": "avatar_end", "hash": hh})
	time.Sleep(300 * time.Millisecond)
	writeMsg(nc, M{"t": "avatar_get", "hash": hh})
	writeMsg(nc, M{"t": "chat", "text": "/sethome"})
	writeMsg(nc, M{"t": "chat", "text": "/kick Someone"})
	time.Sleep(800 * time.Millisecond)
	log.Printf("script done")
}

func abs64(v int64) int64 {
	if v < 0 {
		return -v
	}
	return v
}
