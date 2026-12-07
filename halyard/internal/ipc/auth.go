package ipc

// Server authentication for the local IPC channel.
//
// Reaching a pipe or socket with the expected name does not prove that the
// Halyard service is at the other end: while the service is stopped, any
// local user can create a Windows named pipe with that name. So the service
// signs every response with an Ed25519 key kept in its protected key store,
// over a fresh nonce chosen by the client, the request and a hash of the
// body. Clients verify with the public key the service writes into its
// state folder, which only administrators (root) can write.

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"strconv"
	"strings"
)

// Protocol is the IPC protocol version a client must see in /v1/hello.
const Protocol = 1

const (
	HeaderNonce = "X-Halyard-Nonce"
	HeaderSig   = "X-Halyard-Sig"
	sigDomain   = "halyard-ipc-v1"
	maxBody     = 16 << 20
)

// ErrUnauthenticated means the IPC endpoint could not prove it is the
// Halyard service. Nothing it sent may be trusted or shown as status.
var ErrUnauthenticated = errors.New("the Halyard service could not prove its identity on the local channel; another program may be impersonating it")

// SignedMessage is what the service signs. body is the response body, or
// nil for an event stream (whose headers are signed before it starts).
func SignedMessage(nonce, method, path string, status int, body []byte) []byte {
	h := "stream"
	if body != nil {
		s := sha256.Sum256(body)
		h = hex.EncodeToString(s[:])
	}
	return []byte(sigDomain + "\n" + nonce + "\n" + method + " " + path + "\n" + strconv.Itoa(status) + "\n" + h)
}

// EventMessage is what the service signs for each server-sent event of a
// stream: seq counts events from 0, so none can be dropped, reordered or
// replayed from another stream without the client noticing.
func EventMessage(nonce, path string, seq int, data []byte) []byte {
	s := sha256.Sum256(data)
	return []byte(sigDomain + "\n" + nonce + "\nEVENT " + path + "\n" + strconv.Itoa(seq) + "\n" + hex.EncodeToString(s[:]))
}

// eventSigner rewrites each "data: X\n\n" event the handler writes into
// "data: X\nsig: S\n\n".
type eventSigner struct {
	http.ResponseWriter
	priv        ed25519.PrivateKey
	nonce, path string
	seq         int
	buf         []byte
}

func (e *eventSigner) Write(b []byte) (int, error) {
	e.buf = append(e.buf, b...)
	for {
		i := bytes.Index(e.buf, []byte("\n\n"))
		if i < 0 {
			return len(b), nil
		}
		ev := e.buf[:i]
		data, ok := bytes.CutPrefix(ev, []byte("data: "))
		if !ok || bytes.Contains(data, []byte("\n")) {
			return 0, errors.New("ipc: unsupported event")
		}
		sig := base64.StdEncoding.EncodeToString(ed25519.Sign(e.priv, EventMessage(e.nonce, e.path, e.seq, data)))
		e.seq++
		if _, err := fmt.Fprintf(e.ResponseWriter, "data: %s\nsig: %s\n\n", data, sig); err != nil {
			return 0, err
		}
		e.buf = e.buf[i+2:]
	}
}

func (e *eventSigner) Flush() {
	if f, ok := e.ResponseWriter.(http.Flusher); ok {
		f.Flush()
	}
}

func validNonce(n string) bool {
	b, err := base64.RawURLEncoding.DecodeString(n)
	return err == nil && len(b) >= 16 && len(b) <= 64
}

// Sign wraps the service's handler: every response to a request carrying a
// nonce is signed. Paths in stream are sent unbuffered (server-sent events).
func Sign(next http.Handler, priv ed25519.PrivateKey, stream map[string]bool) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		nonce := r.Header.Get(HeaderNonce)
		if nonce == "" {
			next.ServeHTTP(w, r)
			return
		}
		if !validNonce(nonce) {
			http.Error(w, "bad nonce", http.StatusBadRequest)
			return
		}
		if stream[r.URL.Path] {
			w.Header().Set(HeaderSig, base64.StdEncoding.EncodeToString(ed25519.Sign(priv, SignedMessage(nonce, r.Method, r.URL.Path, http.StatusOK, nil))))
			next.ServeHTTP(&eventSigner{ResponseWriter: w, priv: priv, nonce: nonce, path: r.URL.Path}, r)
			return
		}
		rec := httptest.NewRecorder()
		next.ServeHTTP(rec, r)
		body := rec.Body.Bytes()
		for k, v := range rec.Header() {
			w.Header()[k] = v
		}
		w.Header().Set(HeaderSig, base64.StdEncoding.EncodeToString(ed25519.Sign(priv, SignedMessage(nonce, r.Method, r.URL.Path, rec.Code, body))))
		w.WriteHeader(rec.Code)
		w.Write(body)
	})
}

// NewNonce returns a fresh random nonce.
func NewNonce() string {
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	return base64.RawURLEncoding.EncodeToString(b)
}

// verifyingTransport checks every response's signature before handing it
// to the caller. The key is read for every request, so a service installed
// or restarted after the client started is picked up.
type verifyingTransport struct {
	base http.RoundTripper
	key  func() (ed25519.PublicKey, error)
}

func (t verifyingTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	pub, err := t.key()
	if err != nil {
		return nil, err
	}
	nonce := NewNonce()
	req = req.Clone(req.Context())
	req.Header.Set(HeaderNonce, nonce)
	res, err := t.base.RoundTrip(req)
	if err != nil {
		return nil, err
	}
	sig, err := base64.StdEncoding.DecodeString(res.Header.Get(HeaderSig))
	if err != nil || len(sig) != ed25519.SignatureSize {
		res.Body.Close()
		return nil, ErrUnauthenticated
	}
	if strings.HasPrefix(res.Header.Get("Content-Type"), "text/event-stream") {
		if !ed25519.Verify(pub, SignedMessage(nonce, req.Method, req.URL.Path, res.StatusCode, nil), sig) {
			res.Body.Close()
			return nil, ErrUnauthenticated
		}
		return res, nil
	}
	body, err := io.ReadAll(io.LimitReader(res.Body, maxBody+1))
	res.Body.Close()
	if err != nil {
		return nil, err
	}
	if len(body) > maxBody || !ed25519.Verify(pub, SignedMessage(nonce, req.Method, req.URL.Path, res.StatusCode, body), sig) {
		return nil, ErrUnauthenticated
	}
	res.Body = io.NopCloser(bytes.NewReader(body))
	return res, nil
}

// WritePublicKey stores the service's public key where clients read it.
// Any existing file (one planted before the folder was locked) is replaced.
func WritePublicKey(path string, pub ed25519.PublicKey) error {
	if err := os.Remove(path); err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o644) // #nosec G302 G304 -- a public key clients must read, in the service's own folder
	if err != nil {
		return err
	}
	if _, err := f.WriteString(base64.StdEncoding.EncodeToString(pub) + "\n"); err != nil {
		f.Close()
		return err
	}
	if err := f.Close(); err != nil {
		return err
	}
	return makePublicReadable(path)
}

// IdentityKey derives the service's IPC signing key from a 32-byte seed
// kept in its key store.
func IdentityKey(seed []byte) (ed25519.PrivateKey, error) {
	if len(seed) != ed25519.SeedSize {
		return nil, errors.New("bad IPC identity seed")
	}
	return ed25519.NewKeyFromSeed(seed), nil
}

// ReadPublicKey loads the service's public key. trusted reports whether the
// file can only have been written by an administrator (root).
func ReadPublicKey(path string, trusted func(string) bool) (ed25519.PublicKey, error) {
	if trusted != nil && !trusted(path) {
		return nil, fmt.Errorf("%s may have been written by a non-administrator: %w", path, ErrUnauthenticated)
	}
	b, err := os.ReadFile(path) // #nosec G304 -- fixed path in the service's state folder
	if err != nil {
		return nil, fmt.Errorf("the service's identity key is missing (%v): %w", err, ErrUnauthenticated)
	}
	k, err := base64.StdEncoding.DecodeString(strings.TrimSpace(string(b)))
	if err != nil || len(k) != ed25519.PublicKeySize {
		return nil, fmt.Errorf("the service's identity key is malformed: %w", ErrUnauthenticated)
	}
	return k, nil
}
