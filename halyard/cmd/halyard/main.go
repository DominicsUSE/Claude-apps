// halyard is the command-line client for the Halyard daemon. It runs
// unprivileged and talks to halyardd over the local IPC socket.
package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"strconv"
	"text/tabwriter"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/ipc"
)

const usage = `usage: halyard <command>

  status                      connection state and active protections
  servers                     available servers with measured latency
  probe                       measure latency to every server (while disconnected)
  connect [target]            fastest server, or a server id, country (DE) or DE/Berlin
  connect --custom            the imported self-hosted config
  disconnect
  create-account              new anonymous account (if the network allows it)
  login <account-number>
  logout                      removes this device from the account
  devices                     devices on the account
  revoke <public-key>
  rotate-key                  new WireGuard key for this device now
  import <file.conf>          use your own WireGuard server
  settings                    show settings
  set <name> <value>          e.g. set killSwitch always, set dnsBlocking 1
  speedtest [vpn|cloudflare]
  diagnostics                 redacted support information
`

var client = ipc.Client()

func call(method, path string, body any, out any) error {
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
	args := os.Args[1:]
	if len(args) == 0 {
		fmt.Print(usage)
		os.Exit(2)
	}
	var err error
	var out any
	switch args[0] {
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
		if len(args) < 2 {
			err = fmt.Errorf("login needs an account number")
			break
		}
		err = call("POST", "/v1/account/login", map[string]string{"Account": args[1]}, nil)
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
