# Halyard security

Halyard has **not** had an independent security audit. This page describes the design, what
has been checked, and how to report problems.

## Reporting a vulnerability

Open a private security advisory on this repository (Security > Report a vulnerability).
Please include steps to reproduce. Do not test against servers you do not operate.

## Security model in brief

Full threat model: [docs/threat-model.md](docs/threat-model.md).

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
- Imported WireGuard configs may not contain scripts and must be full tunnels.
- Private keys never leave the device and are never logged (the end-to-end test greps logs).

**Control plane**

- HTTPS only (Let's Encrypt or your certificate). Plain HTTP exists only behind an explicit
  `-insecure-http` flag for local tests.
- Account numbers, node tokens and admin tokens are stored as HMAC-SHA256 with a secret
  pepper; comparisons are constant time.
- Admins: role-based (owner, operator, auditor), token **and** TOTP (RFC 6238, replay
  protected), 15-minute sessions, every action in a hash-chained audit log that is verified
  on start. Admins are created only from the server's command line.
- Rate limiting on every public endpoint; request size limits; strict JSON decoding.
- Nodes see only public keys and tunnel addresses, never accounts.

**Nodes**

- Clients cannot reach each other, the node's own services (except DNS, the latency echo and
  the speed endpoint inside the tunnel), private ranges or cloud metadata addresses.
- systemd sandboxing (`ProtectSystem=strict`, minimal capabilities, `NoNewPrivileges`).
- If the agent stops, the WireGuard interface is removed, so a node that no longer syncs
  cannot keep accepting revoked keys.

## What is checked automatically

| Check | Where |
| --- | --- |
| Unit tests with the race detector | CI (Linux), every push |
| End-to-end leak and failure tests (59 checks, IPv4 and IPv6) | CI (Linux) and locally: [tests/e2e-report.md](tests/e2e-report.md) |
| Windows install, kill switch and uninstall smoke test | CI (Windows) |
| govulncheck (known Go vulnerabilities) | CI |
| staticcheck, go vet | CI and locally: clean |
| gosec (high severity) | CI and locally: clean. Path findings (G703) are excluded because those paths come from the operator's own command-line flags; integer conversions that were checked are annotated |
| npm audit (production dependencies) | CI |
| gitleaks (secrets in the repository) | CI |
| Desktop security properties (CSP, sandbox, IPC whitelist) | `desktop/test`, CI |

During development these found and fixed, among others:

- the Windows state folder inherited ProgramData's permissions, so a standard user could
  plant `halyard.json` and point the service at their own control plane and signing key.
  The service now locks the folder to SYSTEM and Administrators and ignores a config file
  not owned by them (root on Linux); CI checks the folder's permissions after install;
- Go 1.26.0 standard-library vulnerabilities (govulncheck): Go 1.26.11 is now required;
- server list ports not being range-checked before use;
- a node agent that left its WireGuard interface running after stopping.

## Not done yet

- Independent audit (code and infrastructure).
- Code signing of the Windows installer and binaries; signed auto-updates.
- Reproducible builds.
- Fuzzing of the config parser and the control plane's JSON handlers.
- Persistent (boot-time) Windows firewall filters; see the README's limitations.

## Hardening checklist for operators

- Keep `signing.key` and `pepper` backed up offline; restrict SSH to keys; enable automatic
  security updates on every server.
- Give each admin their own account and the lowest role that works; review the audit log
  (`GET /v1/admin/audit`).
- Rotate node tokens after provisioning, and whenever someone with access leaves.
- Use different hosting providers for multihop entry and exit servers.
- Home server: forward only UDP 51820/51821 and the control plane's TCP port; leave UPnP
  off; keep the CA key (`/root/halyard-home/ca.key`) offline or delete it; registration
  stays closed (accounts only via `halyard-admin account-add`).
