// Command halyard-root manages the offline root key that certifies Halyard
// servers. Run it only on a machine that is not part of the VPN network,
// ideally one that is never online (an old laptop, a live USB system), and
// keep its directory on removable media.
//
// The root key never travels: certificate requests come in as small JSON
// files with a server's ID and WireGuard public key, and certificates and
// revocation lists go out the same way. Nothing here talks to a network.
package main

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"time"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/release"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/serverlist"
)

const usage = `halyard-root: the offline root key for Halyard server certificates

  halyard-root init -dir DIR
      new root key, state and an empty revocation list (DIR must not exist)
  halyard-root sign -dir DIR -request REQ.json -claims CLAIMS.json [-days 365]
      certify a server; writes the certificate to stdout and a new
      revocation list (which supersedes the server's older certificates)
  halyard-root revoke -dir DIR -serial N
      revoke one certificate; writes a new revocation list
  halyard-root crl -dir DIR [-days 90]
      re-sign the revocation list (do this before it expires)
  halyard-root revoke-root -key OLD.key [-out FILE]
      a root revokes itself: clients stop trusting it for good
  halyard-root pubkey -dir DIR
  halyard-root release-init -dir DIR
      separate release-signing key (keep it offline, like the root key)
  halyard-root release-sign -dir DIR -product halyard-windows -version X.Y.Z -sums SHA256SUMS.txt
      signs a release manifest (stdout); refuses a version not newer than
      the last one this key signed

REQ.json comes from the server: halyard-node -config ... -cert-request ID
CLAIMS.json holds what you certify: {"country":"LT","countryName":"Lithuania",
  "city":"Vilnius","physicalCountry":"LT","lat":54.69,"lon":25.28,
  "provider":"Home connection","ownership":"home","locationBasis":"operator",
  "locationEvidence":"","diskless":false}
locationBasis: operator | provider | independent (needs locationEvidence) | unknown

Upload the certificate with: halyard-admin node-patch ID cert.json
Upload the revocation list with: halyard-admin revocations DIR/revocations.json
`

// Paths that exist on Halyard servers. The root key must not be made or
// used on one: a key that has ever been on an online server is not offline.
var serverMarkers = []string{
	"/etc/halyard-control", "/var/lib/halyard-control", "/etc/halyard-node", "/etc/halyard",
	"/etc/systemd/system/halyard-control.service", "/etc/systemd/system/halyard-node.service",
	"/root/halyard-home",
}

type state struct {
	NextSerial    uint64            `json:"nextSerial"`
	CRLNumber     uint64            `json:"crlNumber"`
	Revoked       []uint64          `json:"revoked"`
	NodeMinSerial map[string]uint64 `json:"nodeMinSerial"`
	Issued        []issued          `json:"issued"`
}

type issued struct {
	Serial    uint64 `json:"serial"`
	ID        string `json:"id"`
	PublicKey string `json:"publicKey"`
	Expires   int64  `json:"expires"`
}

type request struct {
	ID        string `json:"id"`
	PublicKey string `json:"publicKey"`
	Host      string `json:"host,omitempty"`
}

func main() {
	if len(os.Args) < 2 {
		fmt.Fprint(os.Stderr, usage)
		os.Exit(2)
	}
	fs := flag.NewFlagSet(os.Args[1], flag.ExitOnError)
	dir := fs.String("dir", "", "root directory (on removable media)")
	reqFile := fs.String("request", "", "certificate request from the server")
	claimsFile := fs.String("claims", "", "claims to certify")
	days := fs.Int("days", 0, "validity in days (certificates 365, revocation lists 90)")
	serial := fs.Uint64("serial", 0, "certificate serial to revoke")
	keyFile := fs.String("key", "", "revoke-root: the root key to revoke")
	out := fs.String("out", "", "revoke-root: output file (default stdout)")
	product := fs.String("product", "", "release-sign: product name")
	version := fs.String("version", "", "release-sign: version X.Y.Z")
	sums := fs.String("sums", "", "release-sign: SHA256SUMS.txt from the build")
	fs.Parse(os.Args[2:])

	if os.Args[1] != "pubkey" {
		for _, m := range serverMarkers {
			if _, err := os.Stat(m); err == nil && os.Args[1] != "revoke-root" {
				die("%s exists: this looks like a Halyard server. The root key must live on a machine that is not part of the network.", m)
			}
		}
	}
	switch os.Args[1] {
	case "init":
		need(*dir, "-dir")
		if _, err := os.Stat(*dir); err == nil {
			die("%s already exists", *dir)
		}
		must(os.MkdirAll(*dir, 0o700))
		pub, priv, err := ed25519.GenerateKey(rand.Reader)
		must(err)
		writeExcl(filepath.Join(*dir, "root.key"), base64.StdEncoding.EncodeToString(priv.Seed())+"\n")
		writeExcl(filepath.Join(*dir, "root.pub"), base64.StdEncoding.EncodeToString(pub)+"\n")
		st := &state{NextSerial: 1, NodeMinSerial: map[string]uint64{}}
		writeCRL(*dir, priv, st, 90)
		saveState(*dir, st)
		fmt.Fprintf(os.Stderr, "Root key created in %s (keep this directory offline; back it up to a second medium).\n", *dir)
		fmt.Fprintf(os.Stderr, "Clients pin the public key below as rootKeys in halyard.json. Upload %s/revocations.json to the control plane.\n", *dir)
		fmt.Println(base64.StdEncoding.EncodeToString(pub))
	case "pubkey":
		need(*dir, "-dir")
		fmt.Println(base64.StdEncoding.EncodeToString(loadKey(filepath.Join(*dir, "root.key")).Public().(ed25519.PublicKey)))
	case "sign":
		need(*dir, "-dir")
		need(*reqFile, "-request")
		need(*claimsFile, "-claims")
		priv, st := loadKey(filepath.Join(*dir, "root.key")), loadState(*dir)
		var req request
		readStrict(*reqFile, &req)
		var c serverlist.NodeCert
		readStrict(*claimsFile, &c)
		if c.ID != "" && c.ID != req.ID || c.PublicKey != "" && c.PublicKey != req.PublicKey {
			die("the claims file names a different server or key than the request")
		}
		if k, err := base64.StdEncoding.DecodeString(req.PublicKey); err != nil || len(k) != 32 {
			die("the request has no valid WireGuard public key")
		}
		now := time.Now()
		c.ID, c.PublicKey, c.Serial = req.ID, req.PublicKey, nextCounter(st.NextSerial-1, now)
		c.IssuedAt, c.Expires = now.Unix(), now.AddDate(0, 0, orDefault(*days, 365)).Unix()
		b, err := serverlist.SignCert(c, priv)
		if err != nil {
			die("%v", err)
		}
		st.NextSerial = c.Serial + 1
		st.NodeMinSerial[c.ID] = c.Serial // older certificates for this server stop counting
		st.Issued = append(st.Issued, issued{c.Serial, c.ID, c.PublicKey, c.Expires})
		writeCRL(*dir, priv, st, 90)
		saveState(*dir, st)
		virtual := ""
		if c.PhysicalCountry != c.Country {
			virtual = " (VIRTUAL: shown as " + c.Country + ")"
		}
		fmt.Fprintf(os.Stderr, "Certified serial %d: %s, key %s\n  shown as %s, %s (%s)%s; machine claimed in %s\n  location %s; provider %q; hosting %s; diskless %t\n  valid until %s\n",
			c.Serial, c.ID, c.PublicKey, c.City, c.CountryName, c.Country, virtual, c.PhysicalCountry,
			serverlist.LocationBases[c.LocationBasis], c.Provider, c.Ownership, c.Diskless, time.Unix(c.Expires, 0).UTC().Format(time.DateOnly))
		fmt.Fprintf(os.Stderr, "Upload the certificate (stdout) and %s/revocations.json.\n", *dir)
		json.NewEncoder(os.Stdout).Encode(map[string]any{"cert": b})
	case "revoke":
		need(*dir, "-dir")
		if *serial == 0 {
			die("-serial is required")
		}
		priv, st := loadKey(filepath.Join(*dir, "root.key")), loadState(*dir)
		if !slices.ContainsFunc(st.Issued, func(i issued) bool { return i.Serial == *serial }) {
			die("serial %d was not issued by this root", *serial)
		}
		if !slices.Contains(st.Revoked, *serial) {
			st.Revoked = append(st.Revoked, *serial)
		}
		writeCRL(*dir, priv, st, 90)
		saveState(*dir, st)
		fmt.Fprintf(os.Stderr, "Serial %d revoked. Upload %s/revocations.json.\n", *serial, *dir)
	case "crl":
		need(*dir, "-dir")
		priv, st := loadKey(filepath.Join(*dir, "root.key")), loadState(*dir)
		writeCRL(*dir, priv, st, orDefault(*days, 90))
		saveState(*dir, st)
		fmt.Fprintf(os.Stderr, "Revocation list re-signed. Upload %s/revocations.json.\n", *dir)
	case "revoke-root":
		// Used on a root that must not be trusted any more, including one
		// that was ever on an online server. It can run there: that key is
		// already treated as exposed.
		need(*keyFile, "-key")
		priv := loadKey(*keyFile)
		now := time.Now()
		b, err := serverlist.SignRevocations(serverlist.Revocations{Number: serverlist.RootRevokedNumber, RootRevoked: true,
			IssuedAt: now.Unix(), Expires: now.AddDate(100, 0, 0).Unix()}, priv)
		must(err)
		j, _ := json.Marshal(b)
		if *out != "" {
			writeExcl(*out, string(j)+"\n")
		} else {
			fmt.Println(string(j))
		}
		fmt.Fprintf(os.Stderr, "Root %s revokes itself. Upload this to the control plane; then destroy the key file.\n", serverlist.KeyID(priv.Public().(ed25519.PublicKey)))
	case "release-init":
		need(*dir, "-dir")
		if _, err := os.Stat(filepath.Join(*dir, "release.key")); err == nil {
			die("%s/release.key already exists", *dir)
		}
		must(os.MkdirAll(*dir, 0o700))
		pub, priv, err := ed25519.GenerateKey(rand.Reader)
		must(err)
		writeExcl(filepath.Join(*dir, "release.key"), base64.StdEncoding.EncodeToString(priv.Seed())+"\n")
		writeExcl(filepath.Join(*dir, "release.pub"), base64.StdEncoding.EncodeToString(pub)+"\n")
		fmt.Fprintln(os.Stderr, "Release key created. Pin the public key below where releases are checked (halyard verify-release -keys).")
		fmt.Println(base64.StdEncoding.EncodeToString(pub))
	case "release-sign":
		need(*dir, "-dir")
		need(*product, "-product")
		need(*version, "-version")
		need(*sums, "-sums")
		priv := loadKey(filepath.Join(*dir, "release.key"))
		files := map[string]string{}
		b, err := os.ReadFile(*sums)
		must(err)
		for _, line := range strings.Split(strings.TrimSpace(string(b)), "\n") {
			h, name, ok := strings.Cut(strings.TrimSpace(line), "  ")
			if !ok {
				die("%s: unreadable line %q", *sums, line)
			}
			files[strings.TrimPrefix(name, "*")] = strings.ToLower(h)
		}
		// Versions only go up: a re-signed old version could be used to
		// push a downgrade to people who check signatures but not versions.
		last := filepath.Join(*dir, "release-last-"+*product)
		if prev, err := os.ReadFile(last); err == nil {
			c, err := release.Compare(*version, strings.TrimSpace(string(prev)))
			if err != nil {
				die("%v", err)
			}
			if c <= 0 {
				die("version %s is not newer than %s, the last %s release this key signed", *version, strings.TrimSpace(string(prev)), *product)
			}
		}
		sm, err := release.Sign(release.Manifest{Product: *product, Version: *version, IssuedAt: time.Now().Unix(), Files: files}, priv)
		if err != nil {
			die("%v", err)
		}
		writeAtomic(last, []byte(*version))
		for name, h := range files {
			fmt.Fprintf(os.Stderr, "  %s  %s\n", h, name)
		}
		fmt.Fprintf(os.Stderr, "Signed %s %s (%d files). Publish the manifest (stdout) next to the files.\n", *product, *version, len(files))
		j, _ := json.MarshalIndent(sm, "", "  ")
		fmt.Println(string(j))
	default:
		fmt.Fprint(os.Stderr, usage)
		os.Exit(2)
	}
}

func writeCRL(dir string, priv ed25519.PrivateKey, st *state, days int) {
	now := time.Now()
	st.CRLNumber = nextCounter(st.CRLNumber, now)
	b, err := serverlist.SignRevocations(serverlist.Revocations{Number: st.CRLNumber, IssuedAt: now.Unix(),
		Expires: now.AddDate(0, 0, days).Unix(), Serials: st.Revoked, NodeMinSerial: st.NodeMinSerial}, priv)
	must(err)
	j, _ := json.MarshalIndent(b, "", "  ")
	writeAtomic(filepath.Join(dir, "revocations.json"), j)
}

func loadKey(path string) ed25519.PrivateKey {
	b, err := os.ReadFile(path)
	must(err)
	seed, err := base64.StdEncoding.DecodeString(strings.TrimSpace(string(b)))
	if err != nil || len(seed) != ed25519.SeedSize {
		die("%s is not a root key", path)
	}
	return ed25519.NewKeyFromSeed(seed)
}

func loadState(dir string) *state {
	var st state
	readStrict(filepath.Join(dir, "state.json"), &st)
	if st.NodeMinSerial == nil {
		st.NodeMinSerial = map[string]uint64{}
	}
	if st.NextSerial == 0 {
		die("state.json is damaged")
	}
	return &st
}

func saveState(dir string, st *state) {
	j, _ := json.MarshalIndent(st, "", "  ")
	writeAtomic(filepath.Join(dir, "state.json"), j)
}

func readStrict(path string, v any) {
	f, err := os.Open(path)
	must(err)
	defer f.Close()
	d := json.NewDecoder(f)
	d.DisallowUnknownFields()
	if err := d.Decode(v); err != nil {
		die("%s: %v", path, err)
	}
}

func writeExcl(path, s string) {
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	must(err)
	_, err = f.WriteString(s)
	must(errors.Join(err, f.Close()))
}

func writeAtomic(path string, b []byte) {
	tmp := path + ".tmp"
	must(os.WriteFile(tmp, append(b, '\n'), 0o600))
	must(os.Rename(tmp, path))
}

func orDefault(v, d int) int {
	if v > 0 {
		return v
	}
	return d
}

func need(v, name string) {
	if v == "" {
		die("%s is required", name)
	}
}

func must(err error) {
	if err != nil {
		die("%v", err)
	}
}

func die(f string, a ...any) {
	fmt.Fprintf(os.Stderr, "halyard-root: "+f+"\n", a...)
	os.Exit(1)
}

// nextCounter returns a number above prev and at least the current Unix time.
// Anchoring certificate serials and revocation-list numbers to the clock
// means that restoring an older copy of the root's state cannot reissue a
// number that clients already saw: they would refuse such a revocation
// list as older, and such a certificate as a replay.
func nextCounter(prev uint64, now time.Time) uint64 {
	return max(prev+1, uint64(max(now.Unix(), 0))) // #nosec G115 -- clamped to >= 0
}
