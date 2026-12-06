// Package release signs and checks release manifests: which files make up
// a Halyard release, by SHA-256, signed with an offline release key that
// never touches CI. CI builds and publishes checksums and a provenance
// attestation; only the holder of the release key says "this is a release".
//
// What each layer proves:
//   - SHA256SUMS.txt (CI): the download is the file CI listed. Anyone who can
//     change the download page can change it too.
//   - Provenance attestation (CI, Sigstore): the file was built by this
//     repository's workflow from a given commit. Not that the commit is good.
//   - Release manifest (offline key, this package): the operator approved
//     exactly these files as version V. A compromised CI cannot forge it.
//   - Authenticode: not used (needs a paid certificate).
//   - Reproducible builds: not yet; nobody can rebuild and compare today.
package release

import (
	"bytes"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"regexp"
	"strconv"
	"strings"
	"time"
)

const domain = "halyard-release-v1"

type Manifest struct {
	Product  string            `json:"product"`  // "halyard-windows"
	Version  string            `json:"version"`  // MAJOR.MINOR.PATCH
	IssuedAt int64             `json:"issuedAt"` // unix seconds
	Files    map[string]string `json:"files"`    // file name -> lowercase hex SHA-256
}

type Signed struct {
	Data string `json:"data"` // base64 JSON of Manifest
	Sig  string `json:"sig"`  // base64 Ed25519 over domain + "\x00" + JSON
}

var versionRE = regexp.MustCompile(`^(\d{1,6})\.(\d{1,6})\.(\d{1,6})$`)

// ParseVersion reads MAJOR.MINOR.PATCH, ignoring build metadata after "+".
func ParseVersion(v string) ([3]int, error) {
	v, _, _ = strings.Cut(v, "+")
	m := versionRE.FindStringSubmatch(v)
	if m == nil {
		return [3]int{}, fmt.Errorf("invalid version %q", v)
	}
	var r [3]int
	for i := range r {
		r[i], _ = strconv.Atoi(m[i+1])
	}
	return r, nil
}

// Compare returns -1, 0 or 1. Invalid versions are an error, never "equal".
func Compare(a, b string) (int, error) {
	x, err := ParseVersion(a)
	if err != nil {
		return 0, err
	}
	y, err := ParseVersion(b)
	if err != nil {
		return 0, err
	}
	for i := range x {
		if x[i] != y[i] {
			if x[i] < y[i] {
				return -1, nil
			}
			return 1, nil
		}
	}
	return 0, nil
}

func Sign(m Manifest, k ed25519.PrivateKey) (*Signed, error) {
	if _, err := ParseVersion(m.Version); err != nil {
		return nil, err
	}
	if m.Product == "" || len(m.Files) == 0 {
		return nil, errors.New("manifest needs a product and files")
	}
	for name, h := range m.Files {
		if b, err := hex.DecodeString(h); err != nil || len(b) != sha256.Size || strings.ContainsAny(name, `/\`) {
			return nil, fmt.Errorf("bad file entry %q", name)
		}
	}
	b, err := json.Marshal(m)
	if err != nil {
		return nil, err
	}
	return &Signed{Data: base64.StdEncoding.EncodeToString(b), Sig: base64.StdEncoding.EncodeToString(ed25519.Sign(k, append([]byte(domain+"\x00"), b...)))}, nil
}

var (
	ErrSignature = errors.New("release manifest is not signed by a pinned release key")
	ErrDowngrade = errors.New("release is older than the installed version")
	ErrProduct   = errors.New("release manifest is for another product")
)

// Verify checks the signature against the pinned keys, the product, that
// the version is not older than installed (empty installed: no check) and
// not issued in the future.
func Verify(s *Signed, keys []ed25519.PublicKey, product, installed string, now time.Time) (*Manifest, error) {
	b, err := base64.StdEncoding.DecodeString(s.Data)
	if err != nil {
		return nil, ErrSignature
	}
	sig, err := base64.StdEncoding.DecodeString(s.Sig)
	if err != nil {
		return nil, ErrSignature
	}
	msg := append([]byte(domain+"\x00"), b...)
	ok := false
	for _, k := range keys {
		if len(k) == ed25519.PublicKeySize && ed25519.Verify(k, msg, sig) {
			ok = true
		}
	}
	if !ok {
		return nil, ErrSignature
	}
	var m Manifest
	d := json.NewDecoder(bytes.NewReader(b))
	d.DisallowUnknownFields()
	if err := d.Decode(&m); err != nil {
		return nil, fmt.Errorf("release manifest: %w", err)
	}
	if m.Product != product {
		return nil, ErrProduct
	}
	if m.IssuedAt > now.Add(10*time.Minute).Unix() {
		return nil, errors.New("release manifest issued in the future")
	}
	if installed != "" {
		c, err := Compare(m.Version, installed)
		if err != nil {
			return nil, err
		}
		if c < 0 {
			return nil, fmt.Errorf("%w (%s < %s)", ErrDowngrade, m.Version, installed)
		}
	}
	return &m, nil
}

// CheckFile compares a file's SHA-256 with the manifest's entry for name.
func (m *Manifest) CheckFile(name, path string) error {
	want, ok := m.Files[name]
	if !ok {
		return fmt.Errorf("%s is not part of release %s", name, m.Version)
	}
	f, err := os.Open(path)
	if err != nil {
		return err
	}
	defer f.Close()
	h := sha256.New()
	if _, err := io.Copy(h, f); err != nil {
		return err
	}
	if got := hex.EncodeToString(h.Sum(nil)); got != want {
		return fmt.Errorf("%s: SHA-256 %s does not match the signed manifest (%s)", name, got, want)
	}
	return nil
}
