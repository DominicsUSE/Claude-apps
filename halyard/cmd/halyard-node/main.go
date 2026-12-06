//go:build linux

// halyard-node is the agent that runs on each VPN server.
package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"os"
	"os/signal"
	"syscall"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/node"
)

func main() {
	cfgPath := flag.String("config", "/etc/halyard-node/config.json", "config file")
	pubkey := flag.Bool("pubkey", false, "print this node's WireGuard public key (creating the key if needed) and exit")
	certReq := flag.String("cert-request", "", "print a certificate request for this server ID (its ID and WireGuard public key) and exit; carry it to the offline root machine yourself, not through the control plane")
	flag.Parse()
	var cfg node.Config
	b, err := os.ReadFile(*cfgPath)
	if err != nil {
		log.Fatal(err)
	}
	if err := json.Unmarshal(b, &cfg); err != nil {
		log.Fatalf("config: %v", err)
	}
	if *pubkey {
		k, err := node.LoadOrCreateKey(cfg.PrivateKeyFile)
		if err != nil {
			log.Fatal(err)
		}
		fmt.Println(k.PublicKey())
		return
	}
	if *certReq != "" {
		k, err := node.LoadOrCreateKey(cfg.PrivateKeyFile)
		if err != nil {
			log.Fatal(err)
		}
		host, _ := os.Hostname()
		json.NewEncoder(os.Stdout).Encode(map[string]string{"id": *certReq, "publicKey": k.PublicKey().String(), "host": host})
		return
	}
	// No timestamps or peer data in output; journald on nodes is volatile.
	log.SetFlags(0)
	a, err := node.New(cfg)
	if err != nil {
		log.Fatal(err)
	}
	if err := a.Setup(); err != nil {
		log.Fatal(err)
	}
	defer a.Close()
	log.Printf("node up, public key %s", a.PublicKey())
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer cancel()
	a.Run(ctx)
}
