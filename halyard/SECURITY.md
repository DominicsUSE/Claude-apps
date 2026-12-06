# Halyard security

Halyard has **not** had an independent security audit. This page describes the design, what
has been checked, and how to report problems.

## Reporting a vulnerability

Open a private security advisory on this repository (Security > Report a vulnerability).
Please include steps to reproduce. Do not test against servers you do not operate.

## Security model in brief

Full threat model: [THREAT_MODEL.md](THREAT_MODEL.md).

**Client**

- The desktop app is unprivileged and sandboxed (Electron `sandbox`, `contextIsolation`, no
  Node in the page, strict content security policy with `connect-src 'none'`, navigation and
  new windows blocked). It reaches the service through a fixed list of endpoints.
- The service (`halyardd`) runs as SYSTEM/root and owns the tunnel, firewall and keys. Its
  IPC is a named pipe (`D:P(A;;GA;;;SY)(A;;GA;;;BA)(A;;GRGW;;;IU)`: SYSTEM, administrators
  and interactively logged-on users) or a Unix socket (`0660`, group `halyard`).
- The kill switch fails closed: the firewall block goes up **before** the tunnel is changed,
  stays up through reconnects, failover, failed connects and a crash of the service (Linux),
  and a protection that cannot be enabled is an error, never a silent downgrade.
- The server list is signed with Ed25519; clients pin the public key(s) and reject unsigned,
  re-signed, expired (6 h) or tampered lists. Malformed entries in a signed list are dropped.
  A list older than the one in use is refused, so a captured old list cannot be replayed to
  bring back a removed server or key.
- With root keys pinned (`rootKeys`), each server also needs a certificate from the
  operator's **offline** root key covering its identity, country, hosting type, diskless
  claim and WireGuard key. A taken-over control plane can still sign lists but cannot
  relabel or invent servers ([ARCHITECTURE.md](ARCHITECTURE.md#trust-chain)).
- A `caFile` named in `halyard.json` is used only if the file is owned by an administrator
  and not writable by others.
- Imported WireGuard configs may not contain scripts and must be full tunnels.
- Private keys never leave the device and are never logged (the end-to-end test greps logs).

**Control plane**

- HTTPS only (Let's Encrypt or your certificate). Plain HTTP exists only behind an explicit
  `-insecure-http` flag for local tests.
- Account numbers, node tokens and admin tokens are stored as HMAC-SHA256 with a secret
  pepper; comparisons are constant time.
- The admin API is served only on a separate listener, by default `127.0.0.1:8444`; the
  public port answers 404 for every admin path. Operators reach it through an SSH tunnel.
  A non-loopback admin address requires TLS.
- Admins: role-based (owner, operator, auditor), token **and** TOTP (RFC 6238, replay
  protected), 15-minute sessions, every action in a hash-chained audit log that is verified
  on start. Admins are created and removed (`admin-remove`) only from the server's command
  line.
- Rate limiting on every public endpoint; request size limits; strict JSON decoding;
  `Cache-Control: no-store` on every response.
- No access log; Go's server error log is discarded because it prints client IPs.
- Nodes see only public keys and tunnel addresses, never accounts.

**Nodes**

- Clients cannot reach each other, the node's own services (except DNS, the latency echo and
  the speed endpoint inside the tunnel), private ranges or cloud metadata addresses.
- systemd sandboxing (`ProtectSystem=strict`, minimal capabilities, `NoNewPrivileges`).
- If the agent stops, the WireGuard interface is removed, so a node that no longer syncs
  cannot keep accepting revoked keys.
- Short memory: an idle client's address is wiped from WireGuard after 5 minutes, NAT
  entries expire after 1 hour idle (instead of 5 days), DNS answers after at most 1 hour;
  logs are in RAM. Details in [PRIVACY.md](PRIVACY.md).
- The latency probe port is rate-limited (200 packets/s); the multihop forwarding ports are
  closed on home servers, which are never multihop entries.
- An integrity tripwire (`halyard-integrity`, every 15 minutes) reports changed binaries,
  configuration and firewall rules to the journal. Root can disable it; it detects careless
  tampering only.

## What is checked automatically

| Check | Where |
| --- | --- |
| Unit tests with the race detector | CI (Linux), every push |
| End-to-end tests: leaks, kill switch, failover, access control, compromise scenarios, server-side retention, unexpected destinations (66 checks, IPv4 and IPv6 where available). What they prove: [docs/testing.md](docs/testing.md) | CI (Linux) and locally: [tests/e2e-report.md](tests/e2e-report.md) |
| Windows install, kill switch and uninstall smoke test | CI (Windows) |
| govulncheck (known Go vulnerabilities) | CI |
| staticcheck, go vet | CI and locally: clean |
| gosec (high severity) | CI and locally: clean. Path findings (G703) are excluded because those paths come from the operator's own command-line flags; integer conversions that were checked are annotated |
| npm audit (production dependencies) | CI |
| gitleaks (secrets in the repository) | CI |
| Desktop security properties (CSP, sandbox, IPC whitelist) | `desktop/test`, CI |
| SHA-256 checksums and a signed build provenance attestation (Sigstore) for the Windows build | CI, on pushes |

During development these found and fixed, among others:

- the Windows state folder inherited ProgramData's permissions, so a standard user could
  plant `halyard.json` and point the service at their own control plane and signing key.
  The service now locks the folder to SYSTEM and Administrators and ignores a config file
  not owned by them (root on Linux); CI checks the folder's permissions after install;
- Go 1.26.0 standard-library vulnerabilities (govulncheck): Go 1.26.11 is now required;
- server list ports not being range-checked before use;
- a node agent that left its WireGuard interface running after stopping;
- admin endpoints reachable on the public port (now a separate loopback listener);
- WireGuard keeping every client's last IP address on the server until the interface went
  down (now wiped after 5 minutes idle);
- the Linux default of 5 days for idle NAT entries, which kept "tunnel address ↔ site"
  pairs on the server (now 1 hour);
- the node's speed-test server using Go's default error log, which writes tunnel addresses;
- `caFile` accepted from any file a user could write;
- a signed but older server list being accepted again (replay);
- a control plane able to relabel a server's country or hosting type unnoticed (now covered
  by offline root certificates).

## Verifying a Windows build

Each CI build publishes `SHA256SUMS.txt` with the artifacts and, on pushes, a build
provenance attestation signed through GitHub's Sigstore integration (free for public
repositories). To check a downloaded file:

```bash
sha256sum -c SHA256SUMS.txt
```

```bash
gh attestation verify Halyard-VPN-Setup-<version>.exe -R DominicsUSE/Claude-apps
```

This shows that the file was built by this repository's workflow from a specific commit. It
does not replace code signing, and it says nothing about whether that commit is safe.

## Not done yet

- Independent audit (code and infrastructure).
- Code signing of the Windows installer and binaries; signed auto-updates.
- Reproducible builds.
- Fuzzing of the config parser and the control plane's JSON handlers.
- Persistent (boot-time) Windows firewall filters; see the README's limitations.
- RAM-only servers ([PRIVACY.md](PRIVACY.md#ram-only-servers)).
- Remote attestation of what a server runs: today nobody outside can verify a server's
  software or that its retention settings are in effect.

## Hardening checklist for operators

- Keep `signing.key` and `pepper` backed up offline; restrict SSH to keys; enable automatic
  security updates on every server.
- Give each admin their own account and the lowest role that works; review the audit log
  (`GET /v1/admin/audit`).
- Rotate node tokens after provisioning, and whenever someone with access leaves.
- Use different hosting providers for multihop entry and exit servers.
- Create the root key on a machine that is not a server (`halyard-control root-init`), keep
  it offline, and sign server certificates there. Pin its public key in clients
  (`rootKeys`). The home setup creates it at `/root/halyard-home/root.key`: move it off the
  server after setup.
- Leave the admin listener on loopback; reach it with `ssh -L 8444:127.0.0.1:8444`.
- Watch the journal for `halyard-integrity` warnings.
- Home server: forward only UDP 51820/51821 and the control plane's TCP port; leave UPnP
  off; keep the CA key (`/root/halyard-home/ca.key`) offline or delete it; registration
  stays closed (accounts only via `halyard-admin account-add`).
