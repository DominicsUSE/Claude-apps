# Architecture

## Components

| Component | Runs on | Privilege | Talks to |
| --- | --- | --- | --- |
| Desktop app (`desktop/`) | user's computer | normal user | the service, over local IPC only |
| `halyardd` service | user's computer | SYSTEM / root | control plane (HTTPS), VPN nodes (WireGuard, UDP probes) |
| `halyard` CLI | user's computer | member of `halyard` group / admin | the service |
| `halyard-control` | one small server | unprivileged user, port 443 (public) and 127.0.0.1:8444 (admin) | clients and nodes, HTTPS; operators only through the loopback admin listener |
| `halyard-node` | each VPN server | `CAP_NET_ADMIN` | control plane (HTTPS), clients (WireGuard) |

Separation is deliberate: the control plane knows accounts and device keys but carries no
traffic and keeps no connection records; nodes carry traffic but know no accounts. Admin
access is only on the control plane, and only from its own host (reach it through an SSH
tunnel). What each part can see, and what an attacker who takes it over gains, is in
[THREAT_MODEL.md](THREAT_MODEL.md).

## Trust chain

```
offline root key (operator's laptop or USB stick, never on a server)
  └─ signs each server's certificate: id, country, physical country, city,
     hosting type, diskless claim, WireGuard public key, expiry
online list key (control plane)
  └─ signs the server list every few hours: addresses, load, certificates
client
  ├─ checks the list signature against pinned list keys and its expiry
  ├─ refuses a list older than the one it already has (replay)
  └─ drops every server whose certificate does not match the pinned root key
```

The list key must be online to keep the list fresh, so it is the weaker of the two. Someone
who takes over the control plane can sign lists, take servers out of them, or point the
app at an address that is not a real server, but cannot certify a server's identity: a
relabelled country or a new key fails the root check. Addresses are deliberately not in the
certificate so home servers can change address without the root key.

The root key is made and used only by `halyard-root`, on a machine that is not part of the
network (it refuses to run where Halyard server files exist). Certificate requests (server ID
and WireGuard public key, from `halyard-node -cert-request`) go to it as files; certificates
and a signed revocation list come back the same way. Certificates (format v2) carry a serial
number unique per root, an expiry, the claims shown to users and a `locationBasis`
(operator, provider, independent, unknown). The revocation list has a monotonic number and
can revoke single serials, every older certificate of a server (`nodeMinSerial`, set
automatically on re-certification), or the root itself (`revoke-root`). Clients remember the
highest list serial, revocation number and certificate serial per server in their key
store, so an older list, revocation list or certificate is refused even after a restart.
Clients pin root public keys with `rootKeys` in `halyard.json` (or `-roots`); several can be
pinned for a root rotation. Without pinned root keys the app trusts the list key alone and
shows servers as uncertified.

Versions before December 2026 created the root key on the home server. `home-server.sh` now
revokes such a key (`revoke-root`), destroys it and requires the public key of a new offline
root.

## Connecting, step by step

1. **Block first.** If the kill switch is on, the service installs firewall rules that drop
   everything except: loopback, the control plane, the VPN servers' WireGuard and probe
   ports, DHCP/neighbour discovery, and (if allowed) the local network.
2. **Server list.** Fetched from the control plane if older than 10 minutes; Ed25519
   signature checked against pinned keys; expiry checked; never older than the list already
   in use; servers without a valid root certificate dropped.
3. **Device key.** Created on first use in the OS key store; the public key is registered
   with the control plane, which assigns tunnel addresses.
4. **Choice.** For quick connect or a country/city, the candidates of that choice are probed
   (UDP, from your real IP) before connecting; an explicitly chosen server and a multihop
   exit are not probed. Up to three candidates ranked by `latency × (1 + 2·(load/100)²) + loss + recent
   failures` (+ a small penalty for virtual locations, a bonus for favorites). Servers at 95%+
   load, or not measurable, are skipped.
5. **Tunnel.** WireGuard is configured (Windows: WireGuardNT through the embeddable tunnel
   service `WireGuardTunnel$Halyard`; Linux: wireguard-go with fwmark policy routing). The
   service waits up to 20 seconds for a **real handshake**; no handshake, no "connected".
6. **Protection.** Full-tunnel firewall: only the tunnel and the VPN endpoint; DNS only to the
   tunnel resolver; IPv6 through the tunnel or blocked.
7. **Watch.** Every few seconds: handshake age (dead after 3 min 10 s) and, if no data has
   arrived, an echo probe to the gateway inside the tunnel (dead after 3 misses). Dead →
   reconnect, then the next server; quick connect may move to another country, a chosen
   country never silently changes. Traffic stays blocked throughout.

## Address plan

| Range | Use |
| --- | --- |
| 10.64.0.0/10, fd68:616c::/64 | device tunnel addresses (one per device, same on every node) |
| 10.64.0.1, fd68:616c::1 | gateway on each node (echo probe :7, speed test :8080) |
| 10.127.255.1 / .2 / .3 | resolver: standard / ads and trackers / also malware |
| fd68:616c::53:1 / :2 / :3 | IPv6 equivalents |

Because a device has the same address on every node, failover needs no new registration.
Rotating the device key moves it to a new index (new addresses); indexes only grow and are
never reused.

## Service identity (IPC)

The service keeps an Ed25519 identity key in its key store and writes the public half to
`ipc.pub` in its state folder (owned by root or SYSTEM). Every IPC request carries a random
nonce; every answer carries `X-Halyard-Sig`, a signature over
`halyard-ipc-v1\n<nonce>\n<METHOD> <path>\n<status>\n<sha256(body)>`. The status stream
signs each event with its sequence number. `GET /v1/hello` returns the protocol version. The
CLI (`internal/ipc`) and the desktop app (`desktop/daemon-client.js`) verify every answer and
treat anything else as "not the service". On Windows the app talks through
`halyard.exe ipc-stdio`, because Node cannot open the pipe with the narrower rights its ACL
grants to users.

## Node peer leases

A node asks for peers with a fresh nonce (`GET /v1/node/peers?nonce=…&since=<revision>`).
The answer holds the feed (omitted if unchanged) and a lease signed with the list-signing key
under the domain `halyard-peer-lease-v1`: nonce, revision, SHA-256 of the sorted peer set,
issue time and duration (default 10 minutes, at most 1 hour). The node takes the deadline as
"when I sent the request + duration" on its monotonic clock, renews every sync, and removes
every peer when the deadline passes or when it starts.

Before applying a feed the node checks it (`checkFeed`): every key at most once, and each
peer at most one IPv4 /32 and one IPv6 /128 inside the tunnel ranges, never one of the
node's own addresses, no address twice. A feed that fails is refused whole, so a compromised
control plane cannot give one peer another device's address and receive its return traffic.

## Recovery data

- `store.json.revoked-keys` (control plane): append-only SHA-256 of every removed or replaced
  device key; written and synced before the store; reconciled when the store opens.
- `control-addrs.json` (client): the control plane's last resolved addresses, so the kill
  switch can let the service reach it after a reboot while DNS is blocked.
- The client's rollback-protection state lives in the key store; if it is damaged it is
  rebuilt from the saved signed list and the status carries a warning.

## Platform backends

**Windows.** `halyardd` is a Windows service (auto start, restarts on failure). The tunnel
runs in a separate service created on demand from a DPAPI-encrypted config, using the
WireGuard project's own embeddable tunnel code (WireGuardNT driver plus its WFP firewall).
The "blocked" state uses a WFP dynamic session owned by the service. Limitation: dynamic
sessions vanish when the owning process exits.
The installer writes `halyard.json` through `halyardd install-config`, which first secures
`%ProgramData%\Halyard` (SYSTEM and Administrators full control, users list and read the
folder only; planted junctions and user-owned files removed) and accepts the result only if
no non-administrator can write it. The tunnel service's folder `<state>\tunnel` is
SYSTEM/Administrators only, and its log (`log.bin`) is deleted at start and after every
disconnect. If another process holds the pipe name, the service keeps the block in place and
retries with backoff instead of exiting.

**Linux.** wireguard-go on interface `halyard0`, packets marked 51820 and routed through table
51820. nftables: table `inet halyard` (protection while connected) and `inet halyard_block`
(the blocked state). Rules are replaced atomically and persist if the service dies. DNS is
set through `resolvectl` or by rewriting `/etc/resolv.conf` with a backup that is restored,
including after a crash. With the kill switch off, the connected table still drops IPv6
outside the tunnel and, for a full IPv4 tunnel, IPv4 outside it (`halyard-leak`), so DHCP
classless routes (option 121) cannot pull traffic out of the tunnel.

**macOS (future).** The daemon, control plane protocol and selection logic are platform
independent; a backend implementing `tunnel.Backend` (Up, Down, Stats, Block, Unblock,
Protections) is what is missing, likely on the Network Extension framework with `pf` for the
blocked state.

## Control plane API

Public listener (port 443, `-listen`): `GET /v1/relays` (signed list), `POST /v1/accounts`,
`GET/POST /v1/devices`, `PUT/DELETE /v1/devices/{key}` (rotate/revoke, authenticated by
account number). Nodes: `GET /v1/node/peers`, `POST /v1/node/heartbeat` (node token).
`/v1/admin/*` does not exist here.

Admin listener (`-admin-listen`, default `127.0.0.1:8444`; plain HTTP is allowed only on a
loopback address, anything else needs `-cert`/`-key`): `POST /v1/admin/session` (token +
TOTP), nodes CRUD including certificates, token rotation, device revocation, planned
locations, admin accounts, audit log. `deploy/halyard-admin` talks to it; from another
machine use `ssh -L 8444:127.0.0.1:8444 control-host`.

Every response carries `Cache-Control: no-store`; request bodies are capped at 64 KiB; no
access log is written and Go's server error log is discarded (it would print client IPs). Storage is a single JSON file written atomically, sized for
thousands of users; a larger network would move it to PostgreSQL behind the same store
interface.

## Server availability

The signed server list has two parts, and the app keeps them apart:

| State | Where it comes from | In the app |
| --- | --- | --- |
| Working | a node that is enabled and sent a heartbeat in the last 90 s | in the location list, connectable |
| Unavailable | a node that is enabled but silent | under "Not available" as Offline; its address and key are left out of the list |
| Planned | an operator entry (`halyard-admin planned-set`), no server exists | under "Not available" as "Planned, no server yet" |
| Disabled | a node an operator turned off | not shown |

Each server also says who controls the machine, shown on every row: `home` (your own
hardware on a home connection), `community` (someone else's machine, run with their
permission), `free-tier` (a free cloud plan), `rented`, `colocated` or `owned`. The control
plane rejects any other value. A home node can be allowed to report a new public address
(dynamic DNS); every change is in the audit log, without the address.

## What a VPN server keeps, and for how long

| State | Lifetime |
| --- | --- |
| A client's last IP and port, handshake time, counters (WireGuard) | until 5 minutes after the client stops sending (`forgetAfterSeconds`); the node then removes and re-adds the peer. Only received traffic counts, so the server's own retries to a departed client do not keep it alive |
| NAT connection tracking | idle TCP 1 hour (Linux default 5 days), UDP streams 60 s |
| DNS cache (Unbound) | at most 1 hour per name, 5 minutes for negative answers; no query log |
| System journal | RAM only, 32 MB, 1 day |

`provision-node.sh` also installs `halyard-integrity`: a SHA-256 baseline of the node's
binaries, configuration, firewall and unit files, checked every 15 minutes by a systemd timer.
A change is written to the journal. It catches careless tampering; an attacker with root can
switch it off, so it is a tripwire, not a defence.
