// Package keystore holds the daemon's secrets: the device's WireGuard private
// key and the account token. Only the privileged daemon reads it; the desktop
// UI never receives a private key. On Windows each secret is encrypted with
// DPAPI under the LocalSystem account and stored in a SYSTEM-only directory.
// On Linux secrets live in a root-only 0700 directory with 0600 files.
package keystore

import (
	"errors"
	"os"
	"path/filepath"
	"regexp"
)

var ErrNotFound = errors.New("secret not found")

var validName = regexp.MustCompile(`^[a-z0-9][a-z0-9_.-]{0,63}$`)

type Store struct {
	dir string
}

func Open(dir string) (*Store, error) {
	if err := secureDir(dir); err != nil {
		return nil, err
	}
	return &Store{dir: dir}, nil
}

func (s *Store) path(name string) (string, error) {
	if !validName.MatchString(name) {
		return "", errors.New("invalid secret name")
	}
	return filepath.Join(s.dir, name+".secret"), nil
}

func (s *Store) Get(name string) ([]byte, error) {
	p, err := s.path(name)
	if err != nil {
		return nil, err
	}
	b, err := os.ReadFile(p)
	if errors.Is(err, os.ErrNotExist) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, err
	}
	return unprotect(b)
}

// Put writes atomically: a crash mid-write never leaves a truncated key.
func (s *Store) Put(name string, secret []byte) error {
	p, err := s.path(name)
	if err != nil {
		return err
	}
	b, err := protect(secret)
	if err != nil {
		return err
	}
	tmp := p + ".tmp"
	f, err := os.OpenFile(tmp, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0o600)
	if err != nil {
		return err
	}
	if _, err = f.Write(b); err == nil {
		err = f.Sync()
	}
	if cerr := f.Close(); err == nil {
		err = cerr
	}
	if err != nil {
		os.Remove(tmp)
		return err
	}
	return os.Rename(tmp, p)
}

func (s *Store) Delete(name string) error {
	p, err := s.path(name)
	if err != nil {
		return err
	}
	if err := os.Remove(p); err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	return nil
}
