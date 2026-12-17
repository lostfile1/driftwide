package main

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/pem"
	"math/big"
	"os"
	"path/filepath"
	"time"
)

// There is no certificate authority in Driftwide. Each server makes its own
// self-signed certificate on first run, and clients pin it the first time
// they connect (trust on first use, like SSH). If the certificate ever
// changes, clients refuse to connect until the player chooses to trust the
// server again. Owners can supply a real certificate instead via
// tls_cert_file / tls_key_file.

const tlsName = "driftwide"

func loadOrCreateCert(cfg *Config, disk *Disk) (tls.Certificate, string, error) {
	certPath, keyPath := cfg.TLSCertFile, cfg.TLSKeyFile
	if certPath == "" || keyPath == "" {
		certPath = filepath.Join(cfg.DataDir, "tls", "cert.pem")
		keyPath = filepath.Join(cfg.DataDir, "tls", "key.pem")
		if _, err := os.Stat(certPath); os.IsNotExist(err) {
			if err := createSelfSigned(certPath, keyPath, disk); err != nil {
				return tls.Certificate{}, "", err
			}
		}
	}
	cert, err := tls.LoadX509KeyPair(certPath, keyPath)
	if err != nil {
		return tls.Certificate{}, "", err
	}
	raw, err := os.ReadFile(certPath)
	if err != nil {
		return tls.Certificate{}, "", err
	}
	// send only the leaf certificate for pinning
	block, _ := pem.Decode(raw)
	leaf := string(pem.EncodeToMemory(block))
	return cert, leaf, nil
}

func createSelfSigned(certPath, keyPath string, disk *Disk) error {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return err
	}
	serial, _ := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 120))
	tpl := x509.Certificate{
		SerialNumber:          serial,
		Subject:               pkix.Name{CommonName: tlsName},
		DNSNames:              []string{tlsName},
		NotBefore:             time.Now().Add(-time.Hour),
		NotAfter:              time.Now().AddDate(25, 0, 0),
		KeyUsage:              x509.KeyUsageDigitalSignature | x509.KeyUsageCertSign,
		ExtKeyUsage:           []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		BasicConstraintsValid: true,
		IsCA:                  true, // lets TLS libraries treat the pinned cert as its own trust anchor
	}
	der, err := x509.CreateCertificate(rand.Reader, &tpl, &tpl, &key.PublicKey, key)
	if err != nil {
		return err
	}
	kb, err := x509.MarshalECPrivateKey(key)
	if err != nil {
		return err
	}
	if err := disk.WriteFile(keyPath, pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: kb})); err != nil {
		return err
	}
	_ = os.Chmod(keyPath, 0o600)
	return disk.WriteFile(certPath, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der}))
}
