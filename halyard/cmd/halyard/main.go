// halyard is the command-line client for the Halyard daemon. It runs
// unprivileged and talks to halyardd over the local IPC socket.
package main

import (
	"bufio"
	"bytes"
	"context"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"text/tabwriter"
	"time"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/ipc"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/release"
)

const usage = `usage: halyard <command>

  status                      connection state and active protections
  servers                     available servers with measured latency
  probe                       measure latency to every server (while disconnected)
  connect [target]            fastest server, or a server id, country (DE) or DE/Berlin
  connect --custom            the imported self-hosted config
  disconnect
  create-account              new anonymous account (if the network allows it)
  login                       (reads the account number from standard input)
  logout                      removes this device from the account
  devices                     devices on the account
  revoke <public-key>
  rotate-key                  new WireGuard key for this device now
  import <file.conf>          use your own WireGuard server
  settings                    show settings
  set <name> <value>          e.g. set killSwitch always, set dnsBlocking 1
  speedtest [vpn|cloudflare]
  diagnostics                 redacted support information
  verify-release KEYS PRODUCT INSTALLED MANIFEST FILE...
                              check downloaded files against a release manifest
                              signed with the offline release key (KEYS: comma-
                              separated base64 public keys; INSTALLED: your
                              current version, or - to skip the downgrade check)
`

var client = ipc.Client()

var helloDone bool

// hello checks, once, that the service speaks the protocol this client
// was built for. Every reply, this one included, is signature-checked by
// the client's transport.
func hello() error {
	if helloDone {
		return nil
	}
	var h struct{ Protocol int }
	helloDone = true
	if err := call("GET", "/v1/hello", nil, &h); err != nil {
		return err
	}
	if h.Protocol != ipc.Protocol {
		return fmt.Errorf("the Halyard service speaks IPC protocol %d, this program protocol %d: install matching versions", h.Protocol, ipc.Protocol)
	}
	return nil
}

func call(method, path string, body any, out any) error {
	if err := hello(); err != nil {
		return err
	}
	var rd io.Reader
	if body != nil {
		b, _ := json.Marshal(body)
		rd = bytes.NewReader(b)
	}
	req, _ := http.NewRequest(method, "http://halyard"+path, rd)
	req.Header.Set("Content-Type", "application/json")
	res, err := client.Do(req)
	if err != nil {
		return fmt.Errorf("cannot reach the Halyard daemon (%s): %v", ipc.Path, err)
	}
	defer res.Body.Close()
	raw, _ := io.ReadAll(res.Body)
	if res.StatusCode >= 400 {
		var e struct{ Error string }
		json.Unmarshal(raw, &e)
		return fmt.Errorf("%s", e.Error)
	}
	if out != nil {
		return json.Unmarshal(raw, out)
	}
	return nil
}

func printJSON(v any) {
	b, _ := json.MarshalIndent(v, "", "  ")
	fmt.Println(string(b))
}

func main() {
	if s := os.Getenv("HALYARD_SOCKET"); s != "" {
		ipc.Path = s
	}
	if s := os.Getenv("HALYARD_IPC_KEY"); s != "" {
		ipc.KeyPath = s
	}
	args := os.Args[1:]
	if len(args) == 0 {
		fmt.Print(usage)
		os.Exit(2)
	}
	var err error
	var out any
	switch args[0] {
	case "ipc-stdio":
		// Used by the desktop app on Windows: Node cannot ask which process
		// serves a named pipe, so it talks through this helper, whose Dial
		// checks that the server is the SYSTEM service.
		if err := ipcStdio(); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		return
	case "verify-release":
		err = verifyRelease(args[1:])
		if err == nil {
			return
		}
	case "status":
		err = call("GET", "/v1/status", nil, &out)
	case "servers", "probe":
		var list []map[string]any
		if args[0] == "probe" {
			err = call("POST", "/v1/servers/probe", nil, &list)
		} else {
			err = call("GET", "/v1/servers", nil, &list)
		}
		if err == nil {
			tw := tabwriter.NewWriter(os.Stdout, 2, 4, 2, ' ', 0)
			fmt.Fprintln(tw, "ID\tLOCATION\tLOAD\tLATENCY\tPROVIDER")
			for _, s := range list {
				lat := "-"
				if l, _ := s["latencyMs"].(float64); l >= 0 {
					lat = strconv.FormatFloat(l, 'f', 1, 64) + " ms"
				}
				loc := fmt.Sprintf("%v, %v", s["city"], s["countryName"])
				if v, _ := s["virtual"].(bool); v {
					loc += fmt.Sprintf(" (virtual, hosted in %v)", s["physicalCountry"])
				}
				fmt.Fprintf(tw, "%v\t%s\t%v%%\t%s\t%v\n", s["id"], loc, s["load"], lat, s["provider"])
			}
			tw.Flush()
			return
		}
	case "connect":
		req := map[string]any{"target": "", "custom": false}
		if len(args) > 1 {
			if args[1] == "--custom" {
				req["custom"] = true
			} else {
				req["target"] = args[1]
			}
		}
		err = call("POST", "/v1/connect", req, &out)
	case "disconnect":
		err = call("POST", "/v1/disconnect", nil, &out)
	case "create-account":
		err = call("POST", "/v1/account/create", nil, &out)
		if err == nil {
			fmt.Println("Write this account number down. It is the only way to log in, and it is not shown again:")
		}
	case "login":
		// The account number is read from standard input: on the command
		// line every user of the computer could read it (ps, /proc).
		if len(args) > 1 {
			err = fmt.Errorf("give the account number on standard input, not on the command line (other users can see command lines): halyard login, then type it")
			break
		}
		var acct string
		if acct, err = readAccount(os.Stdin); err == nil {
			err = call("POST", "/v1/account/login", map[string]string{"Account": acct}, nil)
		}
	case "logout":
		err = call("POST", "/v1/account/logout", nil, nil)
	case "devices":
		err = call("GET", "/v1/devices", nil, &out)
	case "revoke":
		if len(args) < 2 {
			err = fmt.Errorf("revoke needs a public key")
			break
		}
		err = call("POST", "/v1/devices/revoke", map[string]string{"PublicKey": args[1]}, nil)
	case "rotate-key":
		err = call("POST", "/v1/keys/rotate", nil, &out)
	case "import":
		if len(args) < 2 {
			err = fmt.Errorf("import needs a file")
			break
		}
		var b []byte
		if b, err = os.ReadFile(args[1]); err == nil {
			err = call("POST", "/v1/custom", map[string]string{"Config": string(b)}, nil)
		}
	case "settings":
		err = call("GET", "/v1/settings", nil, &out)
	case "set":
		if len(args) < 3 {
			err = fmt.Errorf("set needs a name and a value")
			break
		}
		var s map[string]any
		if err = call("GET", "/v1/settings", nil, &s); err != nil {
			break
		}
		cur, known := s[args[1]]
		if !known {
			err = fmt.Errorf("unknown setting %q", args[1])
			break
		}
		// Parse the value as the type the setting already has.
		var v any = args[2]
		switch cur.(type) {
		case bool:
			v, err = strconv.ParseBool(args[2])
		case float64:
			v, err = strconv.Atoi(args[2])
		case []any, nil:
			var arr []string
			err = json.Unmarshal([]byte(args[2]), &arr)
			v = arr
		}
		if err != nil {
			err = fmt.Errorf("%s: %w", args[1], err)
			break
		}
		s[args[1]] = v
		err = call("PUT", "/v1/settings", s, &out)
	case "speedtest":
		t := "vpn"
		if len(args) > 1 {
			t = args[1]
		}
		err = call("POST", "/v1/speedtest", map[string]string{"Target": t}, &out)
	case "diagnostics":
		err = call("GET", "/v1/diagnostics", nil, &out)
	default:
		fmt.Print(usage)
		os.Exit(2)
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "error:", err)
		os.Exit(1)
	}
	if out != nil {
		printJSON(out)
	}
}

// verifyRelease works offline and needs no daemon. It never installs
// anything: Halyard has no automatic updates.
func verifyRelease(a []string) error {
	if len(a) < 5 {
		return fmt.Errorf("usage: halyard verify-release KEYS PRODUCT INSTALLED MANIFEST FILE[...]")
	}
	var keys []ed25519.PublicKey
	for _, k := range strings.Split(a[0], ",") {
		b, err := base64.StdEncoding.DecodeString(strings.TrimSpace(k))
		if err != nil || len(b) != ed25519.PublicKeySize {
			return fmt.Errorf("invalid release key %q", k)
		}
		keys = append(keys, b)
	}
	installed := a[2]
	if installed == "-" {
		installed = ""
	}
	raw, err := os.ReadFile(a[3])
	if err != nil {
		return err
	}
	var sm release.Signed
	if err := json.Unmarshal(raw, &sm); err != nil {
		return fmt.Errorf("manifest: %w", err)
	}
	m, err := release.Verify(&sm, keys, a[1], installed, time.Now())
	if err != nil {
		return err
	}
	for _, f := range a[4:] {
		if err := m.CheckFile(filepath.Base(f), f); err != nil {
			return err
		}
		fmt.Printf("OK  %s\n", filepath.Base(f))
	}
	fmt.Printf("All files match %s %s, signed %s.\n", m.Product, m.Version, time.Unix(m.IssuedAt, 0).UTC().Format(time.DateOnly))
	return nil
}

// ipcStdio connects to the service and relays bytes between it and
// stdin/stdout until the service closes the connection.
func ipcStdio() error {
	// The desktop app reads ipc.pub itself to verify every answer; it can
	// only check the file's owner through us.
	if !ipc.KeyTrusted() {
		return fmt.Errorf("the service's identity key (%s) is missing or could have been written by an ordinary user; restart the Halyard service", ipc.KeyPath)
	}
	c, err := ipc.Dial(context.Background())
	if err != nil {
		return err
	}
	defer c.Close()
	go func() {
		io.Copy(c, os.Stdin)
		if cw, ok := c.(interface{ CloseWrite() error }); ok {
			cw.CloseWrite()
		}
	}()
	_, err = io.Copy(os.Stdout, c)
	return err
}

func readAccount(r io.Reader) (string, error) {
	fmt.Fprint(os.Stderr, "Account number: ")
	line, err := bufio.NewReader(io.LimitReader(r, 256)).ReadString('\n')
	if err != nil && line == "" {
		return "", fmt.Errorf("no account number given")
	}
	acct := strings.Map(func(c rune) rune {
		if c == ' ' || c == '-' || c == '\r' || c == '\n' {
			return -1
		}
		return c
	}, line)
	if acct == "" {
		return "", fmt.Errorf("no account number given")
	}
	return acct, nil
}
