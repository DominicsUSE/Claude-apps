// halyard-control is the control plane server: server registry, device
// registration, signed server list and node peer feed.
package main

import (
	"crypto/ed25519"
	"crypto/rand"
	"crypto/tls"
	"encoding/base64"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"net/netip"
	"os"
	"strings"
	"time"

	"golang.org/x/crypto/acme/autocert"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/control"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/serverlist"
)

const usage = `usage:
  halyard-control init -dir /etc/halyard-control          create pepper and list-signing key
  halyard-control serve -dir ... -listen :443 [-admin-listen 127.0.0.1:8444] [-acme host] [-cert f -key f] [-open-registration]
  halyard-control root-init -out root.key                 make an offline root key that certifies servers
  halyard-control node-cert -root root.key -node n.json [-days 365]   certify a node (prints the PATCH body)
  halyard-control pubkey -dir ...                         print the list-signing public key
  halyard-control admin-remove -dir ... -name alice        (with the control plane stopped)
  halyard-control admin-add -dir ... -name alice -role owner|operator|auditor
`

func readSecret(path string) []byte {
	b, err := os.ReadFile(path)
	if err != nil {
		log.Fatalf("%s: %v (run init first)", path, err)
	}
	st, _ := os.Stat(path)
	if st.Mode().Perm()&0o077 != 0 {
		log.Fatalf("%s must not be readable by other users (chmod 600)", path)
	}
	return b
}

func main() {
	if len(os.Args) < 2 {
		fmt.Print(usage)
		os.Exit(2)
	}
	fs := flag.NewFlagSet(os.Args[1], flag.ExitOnError)
	dir := fs.String("dir", "/etc/halyard-control", "config and data directory")
	listen := fs.String("listen", ":443", "public listen address (clients and nodes)")
	adminListen := fs.String("admin-listen", "127.0.0.1:8444", "private listen address for the admin API (loopback: plain HTTP, reach it over SSH; otherwise needs -cert/-key)")
	acme := fs.String("acme", "", "hostname for automatic Let's Encrypt certificates")
	cert := fs.String("cert", "", "TLS certificate file")
	key := fs.String("key", "", "TLS key file")
	open := fs.Bool("open-registration", false, "allow anyone to create an account (test networks)")
	insecure := fs.Bool("insecure-http", false, "serve plain HTTP (local tests only)")
	name := fs.String("name", "", "admin name")
	role := fs.String("role", "", "admin role")
	out := fs.String("out", "", "root-init: file for the new root key")
	rootFile := fs.String("root", "", "node-cert: root key file")
	nodeFile := fs.String("node", "", "node-cert: node JSON (as halyard-admin nodes prints it)")
	days := fs.Int("days", 365, "node-cert: days the certificate is valid")
	fs.Parse(os.Args[2:])
	if os.Args[1] != "root-init" && os.Args[1] != "node-cert" {
		os.MkdirAll(*dir, 0o700)
	}

	switch os.Args[1] {
	case "init":
		if _, err := os.Stat(*dir + "/signing.key"); err == nil {
			log.Fatal("already initialised")
		}
		pepper := make([]byte, 32)
		rand.Read(pepper)
		pub, priv, _ := ed25519.GenerateKey(rand.Reader)
		must(os.WriteFile(*dir+"/pepper", pepper, 0o600))
		must(os.WriteFile(*dir+"/signing.key", []byte(base64.StdEncoding.EncodeToString(priv.Seed())), 0o600))
		fmt.Println("List-signing public key (pin this in client builds / halyard.json):")
		fmt.Println(base64.StdEncoding.EncodeToString(pub))
	case "root-init":
		// The root key certifies servers. Keep it off the control plane:
		// generate it on an offline machine or move it to one afterwards.
		if *out == "" {
			log.Fatal("-out FILE is required")
		}
		pub, priv, _ := ed25519.GenerateKey(rand.Reader)
		f, err := os.OpenFile(*out, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
		must(err)
		_, err = f.WriteString(base64.StdEncoding.EncodeToString(priv.Seed()) + "\n")
		must(err)
		must(f.Close())
		fmt.Println("Root public key (clients pin it as rootKeys in halyard.json):")
		fmt.Println(base64.StdEncoding.EncodeToString(pub))
	case "node-cert":
		seed, err := base64.StdEncoding.DecodeString(strings.TrimSpace(string(readSecret(*rootFile))))
		if err != nil || len(seed) != ed25519.SeedSize {
			log.Fatal("invalid root key")
		}
		b, err := os.ReadFile(*nodeFile)
		must(err)
		var sv serverlist.Server
		must(json.Unmarshal(b, &sv))
		if sv.ID == "" || sv.PublicKey == "" || sv.Country == "" {
			log.Fatal("node JSON needs id, country and publicKey")
		}
		cert, exp := serverlist.Certify(sv, ed25519.NewKeyFromSeed(seed), time.Now().AddDate(0, 0, *days))
		fmt.Fprintf(os.Stderr, "Certifying %s: %s (%s), physically %s, %s, key %s, until %s\n",
			sv.ID, sv.City, sv.Country, sv.PhysicalCountry, sv.Ownership, sv.PublicKey, time.Unix(exp, 0).UTC().Format(time.DateOnly))
		json.NewEncoder(os.Stdout).Encode(map[string]any{"cert": cert, "certExpires": exp})
	case "pubkey":
		seed, err := base64.StdEncoding.DecodeString(strings.TrimSpace(string(readSecret(*dir + "/signing.key"))))
		if err != nil || len(seed) != ed25519.SeedSize {
			log.Fatal("invalid signing key")
		}
		fmt.Println(base64.StdEncoding.EncodeToString(ed25519.NewKeyFromSeed(seed).Public().(ed25519.PublicKey)))
	case "admin-remove":
		st, err := control.OpenStore(*dir + "/store.json")
		must(err)
		must(st.RemoveAdmin(*name))
		fmt.Printf("admin %s removed; restart the control plane to end their sessions\n", *name)
	case "admin-add":
		st, err := control.OpenStore(*dir + "/store.json")
		must(err)
		tok, secret, err := st.AddAdmin(readSecret(*dir+"/pepper"), *name, *role)
		must(err)
		fmt.Printf("Admin token (shown once): %s\n", tok)
		fmt.Printf("TOTP secret (add to an authenticator app): %s\n", secret)
		fmt.Printf("otpauth://totp/Halyard:%s?secret=%s&issuer=Halyard\n", *name, secret)
	case "serve":
		seed, err := base64.StdEncoding.DecodeString(strings.TrimSpace(string(readSecret(*dir + "/signing.key"))))
		if err != nil || len(seed) != ed25519.SeedSize {
			log.Fatal("invalid signing key")
		}
		st, err := control.OpenStore(*dir + "/store.json")
		must(err)
		srv := control.New(control.Config{Pepper: readSecret(*dir + "/pepper"), SigningKey: ed25519.NewKeyFromSeed(seed), OpenRegistration: *open}, st)
		go serveAdmin(*adminListen, srv.Admin(), *cert, *key)
		hs := &http.Server{Addr: *listen, Handler: srv, ReadHeaderTimeout: 10 * time.Second, ReadTimeout: 30 * time.Second, WriteTimeout: 60 * time.Second,
			// No access log anywhere: the server never records client IPs.
			ErrorLog: log.New(discard{}, "", 0)}
		switch {
		case *acme != "":
			m := &autocert.Manager{Prompt: autocert.AcceptTOS, HostPolicy: autocert.HostWhitelist(*acme), Cache: autocert.DirCache(*dir + "/acme")}
			hs.TLSConfig = &tls.Config{GetCertificate: m.GetCertificate, MinVersion: tls.VersionTLS12, NextProtos: []string{"h2", "http/1.1", "acme-tls/1"}}
			log.Printf("serving https on %s for %s", *listen, *acme)
			log.Fatal(hs.ListenAndServeTLS("", ""))
		case *cert != "":
			hs.TLSConfig = &tls.Config{MinVersion: tls.VersionTLS12}
			log.Printf("serving https on %s", *listen)
			log.Fatal(hs.ListenAndServeTLS(*cert, *key))
		case *insecure:
			log.Printf("WARNING: plain HTTP on %s (tests only)", *listen)
			log.Fatal(hs.ListenAndServe())
		default:
			log.Fatal("TLS is required: use -acme or -cert/-key")
		}
	default:
		fmt.Print(usage)
		os.Exit(2)
	}
}

// serveAdmin runs the admin API on a private address. On loopback it is plain
// HTTP: only local processes can reach it, and administrators come in through
// an SSH tunnel, which encrypts it. Anywhere else it needs TLS.
func serveAdmin(addr string, h http.Handler, cert, key string) {
	host, _, err := net.SplitHostPort(addr)
	if err != nil {
		log.Fatalf("-admin-listen: %v", err)
	}
	ip, _ := netip.ParseAddr(host)
	hs := &http.Server{Addr: addr, Handler: h, ReadHeaderTimeout: 10 * time.Second, ReadTimeout: 30 * time.Second,
		WriteTimeout: 60 * time.Second, ErrorLog: log.New(discard{}, "", 0)}
	switch {
	case ip.IsLoopback():
		log.Printf("admin API on http://%s (loopback only)", addr)
		log.Fatal(hs.ListenAndServe())
	case cert != "":
		hs.TLSConfig = &tls.Config{MinVersion: tls.VersionTLS12}
		log.Printf("admin API on https://%s: restrict this address with a firewall", addr)
		log.Fatal(hs.ListenAndServeTLS(cert, key))
	default:
		log.Fatal("-admin-listen must be a loopback address unless -cert/-key are given")
	}
}

type discard struct{}

func (discard) Write(p []byte) (int, error) { return len(p), nil }

func must(err error) {
	if err != nil {
		log.Fatal(err)
	}
}
