# Red team: attack surface and trust boundaries

Part of the "Black Ice" internal red-team assessment (December 2026). This is **not** an
independent audit. Findings are in [RED_TEAM_FINDINGS.md](RED_TEAM_FINDINGS.md); the
consolidated result is in [SECURITY_AUDIT_FINAL.md](SECURITY_AUDIT_FINAL.md).

Everything below was mapped from the code at commit `867e201` (routes from the
`HandleFunc` registrations, listeners from `net.Listen*`/`ListenAndServe*`, credentials from
the key store and config loaders), not from the existing documentation.

## Diagram

```
 ┌──────────────────────────── user's computer ─────────────────────────────┐
 │                                                                          │
 │  Desktop app (Electron, user)          halyard CLI (user/admin)          │
 │   renderer ──contextBridge── main.js         │                           │
 │                 │ spawns                     │                           │
 │                 ▼                            │                           │
 │   halyard.exe ipc-stdio (Windows)            │                           │
 │                 │                            │                           │
 │ ═════════ B1: local IPC (pipe \\.\pipe\halyard / /run/halyard/halyard.sock)│
 │                 ▼  answers Ed25519-signed (ipc.pub)                       │
 │   halyardd (SYSTEM / root)                                                │
 │    ├─ key store (DPAPI machine / 0700 files): device key, account,        │
 │    │   ipc-identity, rollback state                                       │
 │    ├─ firewall: WFP sublayer (Windows) / nftables table (Linux)           │
 │    ├─ WireGuard: wireguard-nt tunnel service / wireguard-go               │
 │    └─ state dir: settings, servers.json, control-addrs.json, state.json   │
 └────────────────│───────────────────────────────│─────────────────────────┘
       B2: HTTPS to control plane            B3: WireGuard UDP + UDP echo probe
                  │  (account number as bearer)    │  (device key ⇄ node key, pinned
                  ▼                                ▼   by root-signed certificate)
 ┌──────── control plane host ────────┐   ┌──────────── VPN node ─────────────┐
 │ halyard-control (unprivileged)     │   │ halyard-node (CAP_NET_ADMIN)      │
 │  public :443                       │   │  wg0 :51820/udp (public)          │
 │   /v1/relays  (signed list)        │◄──┤  echo probe :PingPort/udp (public)│
 │   /v1/accounts, /v1/devices*       │B4 │  10.x gateway: :7 echo, :8080     │
 │   /v1/node/peers, /heartbeat       │   │     speed test (tunnel only)      │
 │     (node token + signed leases)   │   │  Unbound 127.0.0.1:5335 + filter  │
 │  admin 127.0.0.1:8444 only         │   │  nftables: isolation, NAT         │
 │   /v1/admin/* (password+TOTP       │   │  /etc/halyard-node: wg.key, token │
 │    → HMAC session)                 │   └───────────────────────────────────┘
 │  store.json + .revoked-keys,       │
 │  list signing key, lease key,      │   ┌──── offline root machine ────────┐
 │  pepper, audit chain               │   │ halyard-root: root key,           │
 └────────────────────────────────────┘   │  signs node certs, CRL, release   │
          ▲ B5: SSH tunnel (operators)    │  manifests; files carried by hand │
                                          └───────────────────────────────────┘
 ┌──── GitHub (B6: build) ────┐
 │ Actions: build, sign SBOM, │ ──► installer (unsigned Authenticode), binaries
 │ attest provenance          │
 └────────────────────────────┘
```

Trust boundaries: **B1** local IPC (unprivileged user ⇄ SYSTEM/root), **B2** client ⇄
control plane over the internet, **B3** client ⇄ node, **B4** node ⇄ control plane, **B5**
operator ⇄ admin API, **B6** source/CI ⇄ shipped artifacts, plus the offline transfer of
certificates from the root machine.

## Components

For each: what it does · what it trusts · credentials it holds · what it exposes · what it
observes · impact if compromised.

| # | Component | Trusts | Holds | Exposes | Observes | If compromised |
|---|---|---|---|---|---|---|
| 1 | Desktop app (Electron renderer + main) | the service, *if* its answers verify against `ipc.pub` | nothing secret; sees account number during login | nothing on the network (CSP `connect-src 'none'`) | status, settings, server list | shows false status to the user; can ask the service to do anything an interactive user may (connect, disconnect, settings, login) |
| 2 | `halyardd` service (Windows SYSTEM, Linux root) | pinned list keys and root keys (build-time + `halyard.json`), control-plane TLS | device private key, account number, IPC identity key, rollback state | IPC endpoint (B1); outbound only on the network | all of the user's traffic metadata, account | full control of the machine's traffic; the user's account and device key |
| 3 | Windows IPC (named pipe) | pipe SDDL: SYSTEM/Admins full, Interactive Users read/write without create-instance | — | `\\.\pipe\halyard` to every interactive user | — | an impostor pipe server could fake status (mitigated by signatures + service-PID check) |
| 4 | Windows firewall integration (WFP) | Base Filtering Engine | — | persistent sublayer/filters | — | traffic outside the tunnel |
| 5 | Linux client | same as 2 | same as 2 | — | — | — |
| 6 | Linux daemon | systemd, nftables | same as 2 | — | — | same as 2 |
| 7 | Linux IPC | socket 0660 root:halyard, `SO_PEERCRED` | — | `/run/halyard/halyard.sock` to the `halyard` group | — | as 3 |
| 8 | WireGuard engine (wireguard-nt / kernel / wireguard-go) | upstream code | session keys | UDP ports | — | traffic confidentiality |
| 9–10 | VPN node + node agent | control plane (peer lists, signed leases), its own key | WireGuard private key, node token, lease verification key | WireGuard UDP, echo UDP (public); echo, speed test, DNS on the tunnel gateway | client source IPs and ports, handshake times, destinations and DNS queries in transit | everything that passes through it unencrypted at that point; it cannot sign lists or certificates |
| 11 | Control plane | list signing key, lease signing key, pepper | all of those, admin password hashes + TOTP secrets, node token hashes | public HTTPS 443; admin on 127.0.0.1:8444 | account numbers (hashed with pepper), device public keys, tunnel addresses, request source IPs in transit (rate limiting) | sign lists (drop/redirect servers), enroll devices, issue leases; cannot certify a server without the root key |
| 12 | Admin API | loopback + password + TOTP + credential-bound HMAC session | — | `/v1/admin/*` | audit log, accounts, devices | as 11 within the admin's role |
| 13 | User authentication | account number (bearer) | — | `/v1/accounts`, device routes | — | account takeover = device management for that account |
| 14 | Device enrollment | account number | — | `POST/PUT/DELETE /v1/devices` | device keys | adding keys to someone else's account |
| 15 | DNS resolver (node Unbound + Halyard filter) | root trust anchor | — | tunnel gateway :53 | every DNS query of connected clients | DNS answers for clients |
| 16 | Server registry (store.json) | — | nodes, certificates, planned servers | — | — | as 11 |
| 17 | Offline root | operator's discipline | root private key | nothing (file transfer) | — | certify any server, revoke anything: total trust compromise |
| 18 | Release signing | offline root / release key | release key | `release.json` manifests | — | ship signed malicious binaries (only where someone verifies manifests) |
| 19 | Deployment scripts | the operator running them as root | write node/control secrets | — | — | root on the server |
| 20 | CI/CD | pinned actions, GitHub | `GITHUB_TOKEN`, attestation | artifacts | — | malicious artifacts |
| 21 | Dynamic DNS (`ddns-update.sh`) | DDNS provider token | provider token | DNS name → home IP | — | redirect the name (clients still need the node's certified key) |
| 22 | Installer / uninstaller (NSIS) | runs elevated | — | install dir, service registration | — | SYSTEM on the machine |
| 23 | Local configuration (`halyard.json`, settings) | owner/ACL checks | control URL, pinned keys | — | — | redirect to another control plane / trust another root |
| 24 | Logging and diagnostics | — | — | journal / Event Log / diagnostics view | whatever is logged | what was logged |
| 25 | External dependencies | go.sum, package-lock, pinned SHAs | — | — | — | code execution in the build or the shipped app |

## Attacker positions assessed

1. External attacker (knows the source): B2, B3, public node and control-plane ports.
2. Unprivileged local user on a client: B1, state directory, install directory.
3. Compromised control plane: what clients and nodes accept from it.
4. Compromised VPN node: what it sees and what it can reach.
5. Malicious administrator (no offline root key): role boundaries in `/v1/admin/*`.
6. Malicious dependency or CI component: B6.
7. Hosting provider / ISP: metadata.

Results per position are in [RED_TEAM_FINDINGS.md](RED_TEAM_FINDINGS.md#results-by-attacker-position).
