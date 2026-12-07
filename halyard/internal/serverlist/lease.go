package serverlist

import (
	"crypto/ed25519"
	"errors"
)

const leaseDomain = "halyard-peer-lease-v1"

// MaxLeaseSeconds caps how long a node may keep serving a peer set
// without hearing from the control plane again, whatever a lease says.
const MaxLeaseSeconds = 3600

// PeerLease authorizes a node to serve one exact peer set for a limited
// time. The node chose Nonce for the request, so a lease cannot be
// replayed to it later; it counts Seconds on its own monotonic clock from
// the moment it sent the request, so neither its wall clock nor the
// control plane's matters.
type PeerLease struct {
	Nonce     string `json:"nonce"`
	Revision  uint64 `json:"revision"`
	PeersHash string `json:"peersHash"`
	IssuedAt  int64  `json:"issuedAt"` // informational
	Seconds   int64  `json:"seconds"`
}

// SignLease signs a lease with the control plane's list key.
func SignLease(l PeerLease, k ed25519.PrivateKey) (*SignedBlob, error) {
	return signBlob(leaseDomain, l, k)
}

// OpenLease checks a lease's signature and bounds. It does not check the
// nonce, revision or peer hash: the caller compares those with what it
// asked for and what it received.
func OpenLease(b *SignedBlob, keys []ed25519.PublicKey) (*PeerLease, error) {
	data, _, err := openBlob(leaseDomain, b, keys)
	if err != nil {
		return nil, err
	}
	var l PeerLease
	if err := strictJSON(data, &l); err != nil {
		return nil, err
	}
	if l.Seconds <= 0 || l.Seconds > MaxLeaseSeconds {
		return nil, errors.New("lease length out of range")
	}
	return &l, nil
}
