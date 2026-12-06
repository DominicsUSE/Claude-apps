# Architecture

## Components

| Component | Runs on | Privilege | Talks to |
| --- | --- | --- | --- |
| Desktop app (`desktop/`) | user's computer | normal user | the service, over local IPC only |
| `halyardd` service | user's computer | SYSTEM / root | control plane (HTTPS), VPN nodes (WireGuard, UDP probes) |
| `halyard` CLI | user's computer | member of `halyard` group / admin | the service |
| `halyard-control` | one small server | unprivileged user, port 443 | clients and nodes, HTTPS |
| `halyard-node` | each VPN server | `CAP_NET_ADMIN` | control plane (HTTPS), clients (WireGuard) |

Separation is deliberate: the control plane knows accounts and device keys but carries no
traffic and keeps no connection records; nodes carry traffic but know no accounts. Admin
access is only on the control plane.

## Connecting, step by step

1. **Block first.** If the kill switch is on, the service installs firewall rules that drop
   everything except: loopback, the control plane, the VPN servers' WireGuard and probe
   ports, DHCP/neighbour discovery, and (if allowed) the local network.
2. **Server list.** Fetched from the control plane if older than 10 minutes; Ed25519
   signature checked against pinned keys; expiry checked.
3. **Device key.** Created on first use in the OS key store; the public key is registered
   with the control plane, which assigns tunnel addresses.
4. **Choice.** Up to three candidates ranked by `latency × (1 + 2·(load/100)²) + loss + recent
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

## Platform backends

**Windows.** `halyardd` is a Windows service (auto start, restarts on failure). The tunnel
runs in a separate service created on demand from a DPAPI-encrypted config, using the
WireGuard project's own embeddable tunnel code (WireGuardNT driver plus its WFP firewall).
The "blocked" state uses a WFP dynamic session owned by the service. Limitation: dynamic
sessions vanish when the owning process exits.

**Linux.** wireguard-go on interface `halyard0`, packets marked 51820 and routed through table
51820. nftables: table `inet halyard` (protection while connected) and `inet halyard_block`
(the blocked state). Rules are replaced atomically and persist if the service dies. DNS is
set through `resolvectl` or by rewriting `/etc/resolv.conf` with a backup that is restored,
including after a crash.

**macOS (future).** The daemon, control plane protocol and selection logic are platform
independent; a backend implementing `tunnel.Backend` (Up, Down, Stats, Block, Unblock,
Protections) is what is missing, likely on the Network Extension framework with `pf` for the
blocked state.

## Control plane API

Public: `GET /v1/relays` (signed list), `POST /v1/accounts`, `GET/POST /v1/devices`,
`PUT/DELETE /v1/devices/{key}` (rotate/revoke, authenticated by account number).
Nodes: `GET /v1/node/peers`, `POST /v1/node/heartbeat` (node token).
Admin: `POST /v1/admin/session` (token + TOTP), nodes CRUD, token rotation, device
revocation, audit log. Storage is a single JSON file written atomically, sized for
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
(dynamic DNS); every change is in the audit log.
