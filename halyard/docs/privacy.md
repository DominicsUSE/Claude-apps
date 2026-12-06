# Privacy: what Halyard knows, keeps and cannot hide

This document is the reference for what data exists where. If the code and this page ever
disagree, the code is wrong or this page is: please report it ([SECURITY.md](../SECURITY.md)).

## Principles

1. Collect nothing that is not needed to run the service.
2. Store what is needed in a form that is useless on its own (hashes, public keys, dates).
3. Split knowledge: the system that knows *who* (control plane) never carries traffic; the
   systems that carry traffic (nodes) never learn *who*.
4. Say what cannot be protected, instead of implying everything is.

## Data inventory

### Desktop app (unprivileged)

| Data | Kept? |
| --- | --- |
| Connection state, servers, stats | in memory only, from the service |
| Privacy check results | in memory, until you close the window |
| Private keys, account number | never: the app has no access to them |
| Analytics, crash reports, telemetry | none exist |

### Halyard service (`halyardd`, on your computer)

| Data | Where | Why |
| --- | --- | --- |
| Device private key | OS key store (Windows: DPAPI for the LocalSystem account, in a folder only SYSTEM can open; Linux: 0600 file) | the tunnel |
| Account number | OS key store, encrypted | to register new keys |
| Settings, favorites, recents | `settings.json` in the state folder | your preferences |
| Trusted Wi-Fi networks | only as salted SHA-256 hashes of the network name, so the list does not reveal places you have been | auto-connect on untrusted Wi-Fi |
| Signed server list | `servers.json` | to work if the control plane is briefly unreachable |
| Last target, was-connected flag | `state.json` | to restore protection after a crash or reboot |
| Diagnostic log | in memory only, off by default, never written to disk, never sent | support, if you choose to copy it |
| Latency measurements | memory, 15 minutes | server choice |

The service writes nothing about which sites you visit; it cannot see them.

### Control plane

| Data | Stored as | Retention |
| --- | --- | --- |
| Account | HMAC-SHA256(pepper, account number), creation **date** (no time) | until deleted |
| Device | WireGuard public key, account HMAC, tunnel address index, creation date | until revoked |
| Nodes | public metadata (location, provider, IPs), node token HMAC, load, last heartbeat time | while registered |
| Admins | name, role, token HMAC, TOTP secret (used codes are remembered in memory for 90 s to stop replay) | while registered |
| Audit log | time, actor (admin name or `node:<id>`), action, target; hash-chained | permanent |
| Client IP addresses | **not stored**. No access log. The rate limiter keeps HMAC(daily random salt, IP) in memory, and the salt is replaced every day | memory, minutes |
| Connection times, servers used, bandwidth per user | **not collected** | n/a |

The end-to-end test checks that the client's IP address never appears in the control
plane's data.

Accounts are never linked to connections: the control plane learns that a device key
exists, never when or where it is used.

### VPN nodes

| Data | Where | Retention |
| --- | --- | --- |
| Device public keys and tunnel addresses (no account link) | WireGuard peer list, from the control plane | while active |
| Each peer's current endpoint (your IP) and last handshake | kernel memory, inherent to WireGuard | until the peer is removed or the interface restarts |
| Traffic, DNS queries | not logged. Unbound runs with `log-queries: no`; the filter logs nothing | none |
| System logs | journald `Storage=volatile`, 32 MB cap, 1 day, rsyslog disabled | RAM only |
| Aggregate load (peer count, bandwidth) | sent to the control plane in heartbeats | latest value only |

What a node operator could still do: a node necessarily sees, live, your IP address and
the destinations of your traffic. "No logs" is a configuration that a dishonest or compelled
operator could change. This is why the [verification program](#verification) matters, and why
multihop exists.

## RAM-only servers

The request was to investigate RAM-only (diskless) servers. Findings:

- **What it means:** the OS boots from a read-only image into RAM; nothing is written to disk;
  a power cycle erases everything.
- **What it needs:** dedicated servers or providers that allow custom PXE/iPXE boot, an image
  build pipeline (for example a Debian live image or a custom initramfs with WireGuard,
  nftables, Unbound and `halyard-node`), and a way to deliver the node token and WireGuard key
  at boot without a disk (fetched once over TLS with a one-time bootstrap token, or entered
  through the provider's out-of-band console).
- **Trade-offs:** each reboot changes the node's WireGuard key unless it is fetched from
  somewhere (Halyard handles a key change: the heartbeat updates it and the audit log records
  it); updates mean rebuilding the image; most cheap cloud VPS providers do not allow it.
- **Current state: not implemented.** `provision-node.sh` reduces what touches disk (RAM-only
  journal, no syslog, no query logs) but the OS, key and token live on disk. The app shows
  "Disk-based, no traffic logs" for such servers. The `diskless` flag in the server list must
  only be set by an operator who has actually built and verified diskless nodes; Halyard
  then shows it.

## Multihop

With multihop on, your device builds the WireGuard tunnel to the **exit** server, and the
packets travel through an **entry** server in another country first. The entry server sees
your IP but only encrypted packets addressed to the exit; the exit decrypts your traffic but
sees the entry's IP, not yours. One compromised or compelled server is not enough to link you
to your traffic. Both being run by the same operator weakens this; ideally they are at
different providers. Cost: higher latency and lower speed. Off by default.

## DNS

- DNS goes only to the resolver inside the tunnel on the server you are connected to; the
  firewall blocks every other DNS path (the leak test checks this at the packet level).
- The resolver is Unbound, recursive, with QNAME minimisation and DNSSEC validation, and no
  query logging. Queries leave from the server's address.
- Optional filtering (ads and trackers; also malware) happens on the server from block lists
  the operator installs. A blocked name gets NXDOMAIN. Nothing about blocked queries is logged.

## External services

Everything the Halyard app and service contact, and when:

| Service | When | What it learns |
| --- | --- | --- |
| Your network's control plane | loading servers, logging in, key changes, every 15 minutes while running | your IP (not stored), account hash, device public key |
| Your network's VPN nodes | while connected; UDP latency probes when you measure latency | your IP; your traffic's destinations (not logged) |
| Cloudflare (1.1.1.1 trace, speed.cloudflare.com) | only when you run the privacy check or the Cloudflare speed test | the address you connect from |
| Google DNS (o-o.myaddr.l.google.com) | only during the privacy check | which resolver asked |
| Quad9 (9.9.9.9) | only during the privacy check: one direct lookup that should be blocked | nothing if protection works |

No analytics, advertising, crash reporting or update service is built in. The desktop app has
a content security policy that forbids it from connecting anywhere at all; its only channel
is the local service.

## What a VPN cannot hide

Plainly:

- **Traffic analysis.** An observer who sees traffic entering the VPN server from you and
  leaving it to a site can match them by timing and volume. WireGuard does not pad or delay
  packets. Multihop makes this harder (two servers, two providers), not impossible. Tor is
  designed for this threat; a VPN is not.
- **Your accounts and browser.** Logging in, cookies and browser fingerprinting identify you
  regardless of your IP.
- **The VPN operator.** Whoever runs the servers can see destinations in real time. Halyard
  minimises what is kept, but cannot make an operator trustworthy.
- **VPN detection.** WireGuard traffic is recognisable. Your provider knows you use a VPN and
  which server. Some networks and countries block it.
- **Malware on your computer** sees everything before it is encrypted.

## Verification

What exists:

- Open source: all of this can be read and built.
- Automated tests that check leaks at the packet level ([testing](testing.md)).
- A tamper-evident audit log of every administrative action on the control plane.
- Static analysis, dependency and secret scanning in CI.

What should come before a commercial launch, none of which has happened yet:

- An independent security audit of the client, service, control plane and node setup, with
  the report published.
- An independent infrastructure audit of how nodes are actually configured.
- Reproducible builds and signed releases, so users can check the installer matches the code.
- A regular [transparency report](transparency-report.md) and a warrant canary.

## Legal transparency

Halyard is software; the operator of a network built with it is responsible for its legal
position. An operator should publish: the legal entity and jurisdiction, the countries and
providers each server is in (Halyard shows provider and ownership in the app), how they
respond to legal requests (what data exists to hand over is this page), and a transparency
report.
