package main

import (
	"crypto"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
	"encoding/pem"
	"errors"
	"math/bits"
)

// Identity = an RSA public key (2048–4096 bit). A player's id is the
// SHA-256 of the key's DER (SubjectPublicKeyInfo) bytes. No passwords and
// no central account server: whoever holds the private key is the player.

func parsePublicKey(pemStr string) (*rsa.PublicKey, []byte, error) {
	block, _ := pem.Decode([]byte(pemStr))
	if block == nil || block.Type != "PUBLIC KEY" {
		return nil, nil, errors.New("expected a PEM PUBLIC KEY")
	}
	k, err := x509.ParsePKIXPublicKey(block.Bytes)
	if err != nil {
		return nil, nil, err
	}
	rk, ok := k.(*rsa.PublicKey)
	if !ok {
		return nil, nil, errors.New("only RSA keys are supported")
	}
	if n := rk.N.BitLen(); n < 2048 || n > 4096 {
		return nil, nil, errors.New("RSA key must be 2048-4096 bits")
	}
	return rk, block.Bytes, nil
}

func fingerprint(der []byte) (raw [32]byte, hexs string) {
	raw = sha256.Sum256(der)
	return raw, hex.EncodeToString(raw[:])
}

// Proof of work: SHA256(nonce || fp || counter_le64) must start with
// `difficulty` zero bits. Binding the key's fingerprint means a solution
// cannot be reused for another identity, and the fresh nonce means it
// cannot be reused for another connection.
func powHash(nonce, fp []byte, counter uint64) [32]byte {
	var cb [8]byte
	binary.LittleEndian.PutUint64(cb[:], counter)
	h := sha256.New()
	h.Write(nonce)
	h.Write(fp)
	h.Write(cb[:])
	var out [32]byte
	copy(out[:], h.Sum(nil))
	return out
}

func leadingZeroBits(b []byte) int {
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

func powOK(nonce, fp []byte, counter uint64, difficulty int) bool {
	h := powHash(nonce, fp, counter)
	return leadingZeroBits(h[:]) >= difficulty
}

// The client signs
//
//	SHA256("DW2" || nonce || fp || counter_le64 || serverID)
//
// with RSASSA-PKCS1-v1_5 (what Godot's Crypto.sign produces). serverID is
// the SHA-256 of this server's certificate (DER), which the client has
// already verified over TLS (pinned, or checked against an invite code).
// Binding it in means a signature made for one server is worthless on any
// other: a dishonest server can't relay your login to a third server.
func authDigest(nonce, fp []byte, counter uint64, serverID []byte) []byte {
	var cb [8]byte
	binary.LittleEndian.PutUint64(cb[:], counter)
	h := sha256.New()
	h.Write([]byte("DW2"))
	h.Write(nonce)
	h.Write(fp)
	h.Write(cb[:])
	h.Write(serverID)
	return h.Sum(nil)
}

func verifyAuth(pub *rsa.PublicKey, nonce, fp []byte, counter uint64, serverID []byte, sigB64 string) error {
	sig, err := base64.StdEncoding.DecodeString(sigB64)
	if err != nil {
		return errors.New("bad signature encoding")
	}
	return rsa.VerifyPKCS1v15(pub, crypto.SHA256, authDigest(nonce, fp, counter, serverID), sig)
}

// serverIDOf is the SHA-256 of a PEM certificate's DER bytes (empty without
// a certificate, i.e. with encryption turned off).
func serverIDOf(certPEM string) []byte {
	b, _ := pem.Decode([]byte(certPEM))
	if b == nil {
		return nil
	}
	sum := sha256.Sum256(b.Bytes)
	return sum[:]
}
