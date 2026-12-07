package ipc

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
)

func keys(t *testing.T) (ed25519.PublicKey, ed25519.PrivateKey) {
	t.Helper()
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	return pub, priv
}

var api = http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
	switch r.URL.Path {
	case "/v1/events":
		w.Header().Set("Content-Type", "text/event-stream")
		io.WriteString(w, "data: {}\n\n")
	case "/v1/fail":
		http.Error(w, `{"error":"no"}`, http.StatusBadRequest)
	default:
		w.Header().Set("Content-Type", "application/json")
		io.WriteString(w, `{"state":"connected"}`)
	}
})

var stream = map[string]bool{"/v1/events": true}

func client(pub ed25519.PublicKey) *http.Client {
	return &http.Client{Transport: verifyingTransport{base: http.DefaultTransport, key: func() (ed25519.PublicKey, error) { return pub, nil }}}
}

func get(t *testing.T, c *http.Client, url string) (string, error) {
	t.Helper()
	res, err := c.Get(url)
	if err != nil {
		return "", err
	}
	defer res.Body.Close()
	b, _ := io.ReadAll(res.Body)
	return string(b), nil
}

func TestGenuineServiceAccepted(t *testing.T) {
	pub, priv := keys(t)
	srv := httptest.NewServer(Sign(api, priv, stream))
	defer srv.Close()
	c := client(pub)
	for _, p := range []string{"/v1/status", "/v1/fail", "/v1/events"} {
		if _, err := get(t, c, srv.URL+p); err != nil {
			t.Fatalf("%s: %v", p, err)
		}
	}
}

func TestFakeServerRefused(t *testing.T) {
	pub, _ := keys(t)
	_, other := keys(t)
	for name, h := range map[string]http.Handler{
		"unsigned":   api,
		"wrong key":  Sign(api, other, stream),
		"bad header": http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.Header().Set(HeaderSig, "!!"); api(w, r) }),
	} {
		srv := httptest.NewServer(h)
		_, err := get(t, client(pub), srv.URL+"/v1/status")
		srv.Close()
		if !errors.Is(err, ErrUnauthenticated) {
			t.Errorf("%s: got %v, want ErrUnauthenticated", name, err)
		}
		srv = httptest.NewServer(h)
		_, err = get(t, client(pub), srv.URL+"/v1/events")
		srv.Close()
		if !errors.Is(err, ErrUnauthenticated) {
			t.Errorf("%s stream: got %v, want ErrUnauthenticated", name, err)
		}
	}
}

// A man in the middle that keeps the genuine signature but changes the
// body, the status or the path, or replays an old signed answer.
func TestTamperedOrReplayedResponseRefused(t *testing.T) {
	pub, priv := keys(t)
	genuine := httptest.NewServer(Sign(api, priv, stream))
	defer genuine.Close()
	var saved http.Header
	relay := func(mod func(w http.ResponseWriter, r *http.Request, res *http.Response, body []byte)) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			req, _ := http.NewRequest(r.Method, genuine.URL+r.URL.Path, nil)
			req.Header = r.Header.Clone()
			res, err := http.DefaultTransport.RoundTrip(req)
			if err != nil {
				t.Error(err)
				return
			}
			body, _ := io.ReadAll(res.Body)
			res.Body.Close()
			mod(w, r, res, body)
		})
	}
	cases := map[string]func(w http.ResponseWriter, r *http.Request, res *http.Response, body []byte){
		"body": func(w http.ResponseWriter, r *http.Request, res *http.Response, body []byte) {
			w.Header().Set(HeaderSig, res.Header.Get(HeaderSig))
			io.WriteString(w, `{"state":"disconnected"}`)
		},
		"status": func(w http.ResponseWriter, r *http.Request, res *http.Response, body []byte) {
			w.Header().Set(HeaderSig, res.Header.Get(HeaderSig))
			w.WriteHeader(http.StatusTeapot)
			w.Write(body)
		},
		"replay": func(w http.ResponseWriter, r *http.Request, res *http.Response, body []byte) {
			if saved == nil {
				saved = res.Header.Clone()
			}
			w.Header().Set(HeaderSig, saved.Get(HeaderSig))
			w.Write(body)
		},
	}
	for name, mod := range cases {
		srv := httptest.NewServer(relay(mod))
		c := client(pub)
		if name == "replay" {
			if _, err := get(t, c, srv.URL+"/v1/status"); err != nil {
				t.Fatalf("first answer: %v", err)
			}
		}
		_, err := get(t, c, srv.URL+"/v1/status")
		srv.Close()
		if !errors.Is(err, ErrUnauthenticated) {
			t.Errorf("%s: got %v, want ErrUnauthenticated", name, err)
		}
	}
	// A signature for one path does not cover another.
	sig := ed25519.Sign(priv, SignedMessage("n", "GET", "/v1/status", 200, []byte("x")))
	if ed25519.Verify(pub, SignedMessage("n", "GET", "/v1/settings", 200, []byte("x")), sig) {
		t.Fatal("signature not bound to the path")
	}
}

func TestServerRejectsBadNonce(t *testing.T) {
	_, priv := keys(t)
	srv := httptest.NewServer(Sign(api, priv, stream))
	defer srv.Close()
	for _, n := range []string{"short", "!!!!!!!!!!!!!!!!!!!!!!!!", base64.RawURLEncoding.EncodeToString(make([]byte, 100))} {
		req, _ := http.NewRequest("GET", srv.URL+"/v1/status", nil)
		req.Header.Set(HeaderNonce, n)
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		res.Body.Close()
		if res.StatusCode != http.StatusBadRequest || res.Header.Get(HeaderSig) != "" {
			t.Errorf("nonce %q: status %d, signed %v", n, res.StatusCode, res.Header.Get(HeaderSig) != "")
		}
	}
}

func TestMissingOrMalformedKeyRefused(t *testing.T) {
	dir := t.TempDir()
	if _, err := ReadPublicKey(filepath.Join(dir, "none"), nil); !errors.Is(err, ErrUnauthenticated) {
		t.Errorf("missing key: %v", err)
	}
	bad := filepath.Join(dir, "bad")
	os.WriteFile(bad, []byte("not base64 at all\n"), 0o644)
	if _, err := ReadPublicKey(bad, nil); !errors.Is(err, ErrUnauthenticated) {
		t.Errorf("malformed key: %v", err)
	}
	pub, _ := keys(t)
	good := filepath.Join(dir, "good")
	if err := WritePublicKey(good, pub); err != nil {
		t.Fatal(err)
	}
	if err := WritePublicKey(good, pub); err != nil { // replaces an existing file
		t.Fatal(err)
	}
	k, err := ReadPublicKey(good, nil)
	if err != nil || !k.Equal(pub) {
		t.Fatalf("round trip: %v", err)
	}
	if _, err := ReadPublicKey(good, func(string) bool { return false }); !errors.Is(err, ErrUnauthenticated) {
		t.Errorf("untrusted key file: %v", err)
	}
	// With the key missing, the client refuses before sending anything.
	c := &http.Client{Transport: verifyingTransport{base: http.DefaultTransport, key: func() (ed25519.PublicKey, error) {
		return ReadPublicKey(filepath.Join(dir, "none"), nil)
	}}}
	sent := false
	srv := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) { sent = true }))
	defer srv.Close()
	if _, err := get(t, c, srv.URL+"/v1/status"); !errors.Is(err, ErrUnauthenticated) || sent {
		t.Errorf("missing key: err %v, request sent %v", err, sent)
	}
}

// The service restarting keeps its key (it lives in the key store), so a
// client keeps working across restarts.
func TestIdentityKeyStableAcrossRestart(t *testing.T) {
	seed := make([]byte, ed25519.SeedSize)
	rand.Read(seed)
	a, _ := IdentityKey(seed)
	b, _ := IdentityKey(seed)
	if !a.Equal(b) {
		t.Fatal("same seed, different key")
	}
	if _, err := IdentityKey(seed[:5]); err == nil {
		t.Fatal("short seed accepted")
	}
}

// Each event of a stream is signed in order; the client can detect a
// dropped, reordered or altered event.
func TestStreamEventsSigned(t *testing.T) {
	pub, priv := keys(t)
	h := Sign(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		io.WriteString(w, "data: {\"n\":0}\n\ndata: {\"n\":")
		io.WriteString(w, "1}\n\n")
	}), priv, stream)
	srv := httptest.NewServer(h)
	defer srv.Close()
	req, _ := http.NewRequest("GET", srv.URL+"/v1/events", nil)
	nonce := NewNonce()
	req.Header.Set(HeaderNonce, nonce)
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	b, _ := io.ReadAll(res.Body)
	res.Body.Close()
	evs := bytes.Split(bytes.TrimSuffix(b, []byte("\n\n")), []byte("\n\n"))
	if len(evs) != 2 {
		t.Fatalf("got %q", b)
	}
	for i, ev := range evs {
		lines := bytes.Split(ev, []byte("\n"))
		data := bytes.TrimPrefix(lines[0], []byte("data: "))
		sig, _ := base64.StdEncoding.DecodeString(string(bytes.TrimPrefix(lines[1], []byte("sig: "))))
		if !ed25519.Verify(pub, EventMessage(nonce, "/v1/events", i, data), sig) {
			t.Fatalf("event %d not verified: %q", i, ev)
		}
		if ed25519.Verify(pub, EventMessage(nonce, "/v1/events", i+1, data), sig) {
			t.Fatalf("event %d verifies at another position", i)
		}
	}
}
