package main

import (
	"bufio"
	"encoding/binary"
	"encoding/json"
	"errors"
	"io"
	"net"
	"sync"
	"time"
)

// Wire format: 4-byte big-endian length, then a UTF-8 JSON object with a
// "t" field naming the message type.
const MaxFrame = 1 << 20

var errFrameTooBig = errors.New("frame too big")

func readFrame(r *bufio.Reader, max int) ([]byte, error) {
	var hdr [4]byte
	if _, err := io.ReadFull(r, hdr[:]); err != nil {
		return nil, err
	}
	n := int(binary.BigEndian.Uint32(hdr[:]))
	if n > max {
		return nil, errFrameTooBig
	}
	buf := make([]byte, n)
	if _, err := io.ReadFull(r, buf); err != nil {
		return nil, err
	}
	return buf, nil
}

func writeFrame(w io.Writer, b []byte) error {
	var hdr [4]byte
	binary.BigEndian.PutUint32(hdr[:], uint32(len(b)))
	if _, err := w.Write(hdr[:]); err != nil {
		return err
	}
	_, err := w.Write(b)
	return err
}

// In is every field any client message may carry. Unused fields stay zero.
type In struct {
	T string `json:"t"`

	// auth
	Pub     string `json:"pub"`
	Name    string `json:"name"`
	Counter uint64 `json:"counter"`
	AV      int    `json:"av"` // auth version (2: the signature includes the server's certificate)
	Sig     string `json:"sig"`

	// state / build
	C      []int64   `json:"c"`
	P      []float64 `json:"p"`
	Yaw    float64   `json:"yaw"`
	Anim   int       `json:"anim"`
	Face   int       `json:"face"` // expression: 0 normal, 1 happy, 2 angry, 3 surprised (see the game's avatar.gd)
	Chunks [][]int64 `json:"chunks"`
	Kind   int       `json:"k"`
	Rot    int       `json:"r"`
	Color  int       `json:"col"`
	ID     int64     `json:"id"`
	R      []int64   `json:"rg"`

	Tx     string     `json:"tx"` // sign text
	N      int        `json:"n"`  // client nonce, echoed back for undo
	Pieces []BuildReq `json:"pieces"`
	V      [][4]int64 `json:"v"` // terrain vertices: [gx, gz, height_cm, paint]

	// chat
	Text string `json:"text"`

	// avatar transfer
	Hash string `json:"hash"`
	Size int    `json:"size"`
	I    int    `json:"i"`
	D    string `json:"d"`

	// photos and postcards
	Img   string `json:"img"`   // a JPEG, base64
	Photo string `json:"photo"` // a photo's id
	To    string `json:"to"`    // a player's name (or name#tag)
	Note  string `json:"note"`

	// blueprints sent to another player
	Data string `json:"data"`
}

// BuildReq is one piece inside a build_many (paste) request.
type BuildReq struct {
	C     []int64   `json:"c"`
	P     []float64 `json:"p"`
	Kind  int       `json:"k"`
	Rot   int       `json:"r"`
	Color int       `json:"col"`
	Tx    string    `json:"tx"`
	N     int       `json:"n"`
}

type M map[string]any

// Conn wraps a socket with a bounded, non-blocking send queue. A client
// that cannot keep up gets disconnected instead of stalling the server.
type Conn struct {
	nc     net.Conn
	mu     sync.Mutex
	out    chan []byte
	closed bool
}

func newConn(nc net.Conn) *Conn {
	c := &Conn{nc: nc, out: make(chan []byte, 2048)}
	go c.writer()
	return c
}

func (c *Conn) writer() {
	bw := bufio.NewWriterSize(c.nc, 64*1024)
	broken := false
	for b := range c.out {
		if broken {
			continue
		}
		_ = c.nc.SetWriteDeadline(time.Now().Add(15 * time.Second))
		if err := writeFrame(bw, b); err != nil {
			broken = true
			continue
		}
		if len(c.out) == 0 {
			if err := bw.Flush(); err != nil {
				broken = true
			}
		}
	}
	if !broken {
		_ = bw.Flush()
	}
	_ = c.nc.Close()
}

func (c *Conn) SendRaw(b []byte) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.closed {
		return false
	}
	select {
	case c.out <- b:
		return true
	default:
		c.closed = true
		close(c.out)
		return false
	}
}

func (c *Conn) Send(v any) bool {
	b, err := json.Marshal(v)
	if err != nil {
		return false
	}
	return c.SendRaw(b)
}

func (c *Conn) Close() {
	c.mu.Lock()
	defer c.mu.Unlock()
	if !c.closed {
		c.closed = true
		close(c.out)
	}
}
