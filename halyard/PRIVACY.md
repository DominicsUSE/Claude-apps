# Privacy: what Halyard knows, keeps and cannot hide

The reference for what data exists where. If the code and this page disagree, one of them is
wrong: please report it ([SECURITY.md](SECURITY.md)). Threats and attackers are in
[THREAT_MODEL.md](THREAT_MODEL.md).

Halyard does not claim "zero logs". It claims that it keeps as little as it can, says
exactly what that is below, and that the automated tests check the parts that can be
checked ([docs/testing.md](docs/testing.md)).

## Principles

1. Collect nothing that is not needed to run the service.
2. Keep what is needed in a form that is useless on its own (hashes, public keys, dates).
3. Split knowledge: the control plane knows *which devices exist* but carries no traffic;
   VPN servers carry traffic but never learn accounts.
4. Forget operational data as soon as it is no longer needed, not "eventually".
5. Say what cannot be protected instead of implying everything is.

## Data inventory

### Desktop app (unprivileged)

| Data | Kept |
| --- | --- |
| Connection state, servers, stats | memory only, from the service |
| Privacy check results | memory, until you close the window |
| Private keys, account number | never: the app has no access to them |
| Analytics, crash reports, telemetry | none exist |

### Halyard service (`halyardd`, on your computer)

| Data | Where | Why | Can you remove it |
| --- | --- | --- | --- |
| Device private key | Windows: DPAPI (LocalSystem), in a folder only SYSTEM can open. Linux: 0600 file | the tunnel | logging out deletes it |
| Account number | same, encrypted | registering new device keys | logging out deletes it |
| Settings and favourites | `settings.json` | your preferences | |
| Recently used servers (last 5, no times) | `settings.json` | the Recent list | Settings: "Don't keep a list of recently used servers" deletes it and stops recording. This setting does **not** affect the Windows records listed below |
| Trusted Wi-Fi networks | salted SHA-256 hashes of the names only | auto-connect on untrusted Wi-Fi | |
| Signed server list | `servers.json` | works if the control plane is briefly unreachable | |
| Last target, was-connected flag | `state.json` | restoring protection after a crash or reboot | |
| Control plane's resolved addresses | `control-addrs.json` | reaching the control plane through the kill switch after a reboot, when DNS is blocked | |
| Service identity public key | `ipc.pub` (public, no secret) | lets the app and CLI check they talk to the real service | |
| Diagnostic log | memory only, off by default, never written or sent | support, if you copy it yourself. Each line has URLs, WireGuard keys and IP addresses replaced before it is stored. The support bundle leaves out the device key, tunnel addresses, expected exit address, excluded ranges, trusted networks, the current server and connection time | |
| Windows only: tunnel service log (`tunnel\log.bin`) | disk, in a folder only SYSTEM and Administrators can open | written by the WireGuard tunnel service: start/stop times and the server's address | deleted after each disconnect and when the service starts; exists **while connected**, and deleted contents may be recoverable from the disk |
| Windows only: Windows event log | Windows System log | the Service Control Manager records the "Halyard VPN tunnel" service being installed, started and stopped at every connect and disconnect | **not** removed by Halyard; an administrator can clear the System log |
| Windows only: notifications | Windows notification history | "Connected", "Server changed" (no location) | Windows keeps the times; turn notifications off in Settings |
| Latency measurements | memory, 15 minutes | server choice | |

On Windows the files in the service's folder can be read only by SYSTEM and Administrators,
except `ipc.pub`. Other users of the same PC can still ask the service, over its pipe, for
settings (Favorites, Recents) and, unless the protection lock is on, the account's device list.

The service never sees which sites you visit beyond what passes through the tunnel, and
writes nothing about them.

### Control plane

| Data | Stored as | Retention |
| --- | --- | --- |
| Account | HMAC-SHA256(pepper, account number) and creation **date** (no time) | until deleted |
| Device | WireGuard public key, account HMAC, tunnel address index, creation date | until revoked |
| Revoked device keys | SHA-256 of each removed or replaced device public key, no account link, no time | permanent (append-only file `store.json.revoked-keys`), so a revoked key never comes back |
| Nodes | public metadata (location, provider, IPs, certificate), node token HMAC, load, last heartbeat time | while registered |
| Admins | name, role, token HMAC, TOTP secret (used codes remembered in memory for 90 s against replay) | while registered |
| Audit log | time, actor (admin name, `cli` or `node:<id>`), action, target. Never client IPs; address changes of home servers are recorded **without** the address | permanent, hash-chained |
| Client IP addresses | **not stored, not logged.** No access log; Go's server error log (which would print client IPs on TLS errors) is discarded. The rate limiter keeps HMAC(random salt, IP + route) in memory; idle entries are dropped after about 10 minutes and the salt (with every entry) is replaced every hour. Someone who takes a memory image of the running control plane can recover roughly the last hour of client IPv4 addresses by trying every address | memory, up to about an hour |
| Connection times, servers used, bandwidth per user | **not stored**. They are, however, observable live by whoever runs the control plane: see below | |
| Device allocations per account | count of device adds and key rotations for the current UTC day (date only) | today only |

Rotating a device key gives the device new tunnel addresses (an address is never handed out
twice). This does **not** stop a server operator from linking the old and new key: every node
receives the full peer list about every 10 seconds, and a rotation shows up as exactly one key
removed and one added, with the new address being the newest one handed out. The control
plane itself knows both keys belong to the same account. Rotation is **not** anonymity.

What the control plane can observe live, without storing it:

- When a device connects: the weekly key rotation and the device check happen at connect
  time, from your real IP address, authenticated with your account number; within about
  20 seconds the chosen node's peer count goes up by one.
- After that, the app's list refreshes arrive through the tunnel from the VPN server's
  address. On a **home server** where the control plane runs on the same machine, the node
  rewrites these requests to its gateway address, so the control plane does not see which
  device asks; it is still the same machine as the VPN server.
- Each node's approximate load, which it publishes in coarse steps (25 %) and as 0 for home
  servers.

On untrusted networks the control plane's host name is visible in plaintext DNS and in the TLS
handshake (SNI) whenever the app refreshes the list while disconnected; for a home server
this is your dynamic DNS name.

The end-to-end test checks that the client's IP appears neither in the control plane's store
nor in its log, even after the client provoked a TLS error.

### VPN servers (nodes)

| Data | Where | Retention |
| --- | --- | --- |
| Device public keys and tunnel addresses (no account link) | WireGuard peer list, from the control plane | while the device exists |
| A connected client's current IP and port, last handshake time, byte counters | WireGuard, in kernel memory | **wiped 5 minutes after the client goes idle** (no traffic and no handshake): the node removes and re-adds the peer. Without this, WireGuard keeps the last address until the interface goes down |
| Connection tracking (NAT) entries: client tunnel address ↔ destination | kernel memory | for the life of each flow; idle TCP entries **1 hour** (Linux default: 5 days), UDP streams 60 s |
| DNS answers | Unbound cache, in memory | **at most 1 hour** per name (5 minutes for negative answers). Queries are not logged |
| Traffic content | not recorded | |
| System logs | journald in RAM (`Storage=volatile`, 32 MB, 1 day), rsyslog off. The node's speed-test server writes no error log (Go's default would log tunnel addresses) | RAM only |
| Aggregate load (peer count, bandwidth) | sent to the control plane every 20 s | latest value only; published to anyone in coarse steps (25 %), 0 for home servers |

The end-to-end test checks that an idle client's IP disappears from the servers' WireGuard
state, and that no client IP appears in the servers' logs.

## Information that cannot be eliminated

Stated so nobody mistakes "minimised" for "none":

- **A VPN server must know a connected client's IP address** to send packets back, and sees
  the destinations of its traffic live. Someone who controls the server can record both from
  that moment on. Multihop splits these between two servers.
- **The control plane sees the IP of every request it receives** (clients refreshing the
  server list while disconnected, about every 15 minutes while the app runs). It does not
  keep them, but someone controlling it could.
- **Hosting providers and ISPs** can log network flows (NetFlow/IPFIX) at their level,
  independently of anything Halyard does on the server.
- **DNS recursion** from a VPN server is visible to the server's provider and to the
  authoritative name servers it asks (from the server's IP, not yours).
- **WireGuard is recognisable.** Networks can see that you use a VPN and which server.
- **The account ↔ device link** exists on the control plane (needed for device limits and
  revocation). An account number is not tied to a name, email or payment.
- **Your own computer** keeps settings, favourites and (unless turned off) the last 5
  servers used.

## Privacy you get locally vs. with separately operated servers

| Benefit | Personal home server (€0) | Needs servers operated elsewhere |
| --- | --- | --- |
| Untrusted networks (café, hotel, airport) cannot read or alter your traffic | yes | |
| DNS and IPv6 do not leak to the local network | yes | |
| Kill switch, leak tests, signed server list, admin hardening | yes | |
| Sites do not see your home IP | **no**: they see it | yes |
| Your home ISP does not see your browsing destinations | **no**: traffic leaves from home | yes (that server's ISP sees them instead) |
| A location in another country | no | yes |
| Multihop (no single server knows both your IP and destinations) | no | needs two servers, ideally different operators and providers |
| Resistance to traffic correlation | no | partial at best; no VPN provides it fully |

## RAM-only servers

Not implemented. Findings of the investigation:

- **What it means:** the OS boots from a read-only image into RAM; nothing is written to disk;
  a power cycle erases everything.
- **What it needs:** hardware or providers that allow custom network boot, an image pipeline
  (a live image with WireGuard, nftables, Unbound and `halyard-node`), and a way to deliver
  the node token and key at boot without a disk.
- **Current state:** `provision-node.sh` keeps logs in RAM and wipes client state from
  memory, but the OS, the node key and the token are on disk. Services run with
  `LimitCORE=0`. The optional `--reduce-persistence` profile also turns off swap and core
  dumps for the whole system and mounts `/tmp` and `/var/tmp` as tmpfs.
  `halyard-persistence-report` prints what can still reach the disk on a given machine
  (swap, core dumps, journal storage, tmp mounts, key files). It reduces what lands on disk;
  it does not make the server RAM-only, and Halyard does not describe it so.
- **Works at €0:** the reduced profile works on the home server and any VPS. A true
  RAM-boot image would need a second machine or a provider that allows custom images; it
  was not built. The app shows such servers as
  disk-based. A server's `diskless` claim is covered by its root certificate, so it can only
  be shown if the holder of the offline root key signed it.

## External services

Everything the Halyard app and service contact, and when:

| Service | When | What it learns |
| --- | --- | --- |
| Your network's control plane | loading servers, logging in, key changes, every 15 minutes while running | your IP when not connected (not stored), account hash, device public key |
| Your network's VPN servers | while connected; UDP latency probes (plaintext, recognisable as Halyard) when you measure latency, and before connecting by quick connect or to a country (only that choice's candidates; never when you pick a server, never to a multihop exit) | your IP; your traffic's destinations (not logged) |
| Cloudflare (1.1.1.1 trace, speed.cloudflare.com) | only when you run the privacy check or the Cloudflare speed test | the address you connect from |
| Google DNS (o-o.myaddr.l.google.com) | only during the privacy check | which resolver asked |
| Quad9 (9.9.9.9) | only during the privacy check: one direct lookup that should be blocked | nothing if protection works |

No analytics, advertising, crash reporting or update service is built in. The desktop app's
content security policy forbids it from connecting anywhere; its only channel is the local
service. The end-to-end test checks that the client sends nothing to any address other than
the network's control plane and servers.

## What a VPN cannot hide

- **Traffic analysis.** An observer who sees traffic entering the VPN server from you and
  leaving it to a site can match them by timing and volume. WireGuard does not pad or delay
  packets. Tor is designed for this threat; a VPN is not.
- **Your accounts and browser.** Logging in, cookies and fingerprinting identify you
  regardless of IP.
- **The VPN operator** can see destinations in real time.
- **VPN detection.** Your network sees that you use WireGuard.
- **Malware on your computer** sees everything before it is encrypted.

## Verification

What exists:

- Open source: all of this can be read and built.
- Automated tests that check leaks at the packet level, data retention on the servers, and
  compromise scenarios ([docs/testing.md](docs/testing.md)).
- Offline-signed server certificates: what the app shows about a server (country, physical
  country, hosting type, diskless) is signed by a key that never sits on an online server.
- A tamper-evident audit log of every administrative action.
- Build provenance attestations and checksums for the Windows installer.
- Static analysis, dependency and secret scanning in CI.

Not done, and needed before anyone should rely on Halyard commercially: an independent
security audit, an independent infrastructure audit, reproducible builds, code signing, and
a regular [transparency report](docs/transparency-report.md).

## Legal transparency

Halyard is software; the operator of a network built with it is responsible for its legal
position. An operator should publish the legal entity and jurisdiction, where each server is
and who hosts it (the app shows provider and hosting type), how legal requests are handled
(what data exists is this page), and a transparency report.
