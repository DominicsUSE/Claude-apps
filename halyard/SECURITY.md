# Halyard security

Halyard has **not** had an independent security audit. This page describes the design, what
has been checked, and how to report problems. The findings of the internal reviews and the
status of each are in [SECURITY_AUDIT_ROUND_3.md](SECURITY_AUDIT_ROUND_3.md) (latest) and
[SECURITY_AUDIT_ROUND_2.md](SECURITY_AUDIT_ROUND_2.md); dependencies in
[DEPENDENCY_SECURITY_REVIEW.md](DEPENDENCY_SECURITY_REVIEW.md). Halyard must not be
described as security-audited.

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
  IPC is a named pipe (`D:P(A;;GA;;;SY)(A;;GA;;;BA)(A;;0x12019b;;;IU)`: SYSTEM and
  administrators full; interactive users may read and write but not create pipe instances)
  or a Unix socket (`0660`, group `halyard`).
- The service proves its identity on every IPC answer: an Ed25519 signature over the
  client's nonce, method, path, status and body (each event of the status stream is signed
  with its sequence number). The public key is published in a file only root/SYSTEM can
  write. The CLI and the desktop app refuse any answer that does not verify, and the app
  then shows "Status unknown", never "Connected".
- The kill switch fails closed: the firewall block goes up **before** the tunnel is changed,
  stays up through reconnects, failover, failed connects and a crash of the service, and a
  protection that cannot be enabled is an error, never a silent downgrade. With "Always",
  Windows gets persistent WFP filters that stay through a service stop, crash and reboot
  (from the moment the Base Filtering Engine starts; see the limitations); `halyardd recover`
  removes them.
- "Lock protection" (optional) makes every weakening change (kill switch down, local network
  or trusted networks allowed, excluded ranges, custom configs) require an administrator;
  the service checks the caller's token or uid, not anything the caller sends.
- On Windows the CLI refuses a pipe not served by the service's process; the desktop app
  reaches the pipe through the bundled `halyard.exe ipc-stdio`, which does the same check.
- The server list is signed with Ed25519; clients pin the public key(s) and reject unsigned,
  re-signed, expired (6 h) or tampered lists. Malformed entries in a signed list are dropped.
  A list older than the highest one ever accepted is refused, also after a restart or a
  deleted cache (the high-water marks live in the protected key store), so a captured old
  list cannot be replayed to bring back a removed server or key. If the control plane cannot
  be reached, a cached list is used for at most 72 hours past its expiry.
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
  `-insecure-http` flag for local tests; clients refuse a non-https control plane URL.
- A node whose heartbeat reports a different WireGuard key than the enrolled one is
  disabled until an operator acts (a stolen node token cannot move a server), and a disabled
  node gets no peers. Admin login is limited per address and per name.
- Account numbers, node tokens and admin tokens are stored as HMAC-SHA256 with a secret
  pepper; comparisons are constant time.
- The admin API is served only on a separate listener, by default `127.0.0.1:8444`; the
  public port answers 404 for every admin path. Operators reach it through an SSH tunnel.
  A non-loopback admin address requires TLS.
- Admins: role-based (owner, operator, auditor), token **and** TOTP (RFC 6238, replay
  protected), 15-minute sessions, every action in a hash-chained audit log that is verified
  on start. Admins are created and removed (`admin-remove`) only from the server's command
  line. Root keys and revocation lists are owner-only routes. Admin requests must carry
  `Content-Type: application/json` and a loopback `Host` (no cross-site form posts or DNS
  rebinding from a browser on the server).
- With `-roots` (the base64 root public keys) the control plane verifies uploaded revocation
  lists before storing them, and always stores a root's own self-revocation.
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
- `LimitCORE=0` on the services; `provision-node.sh --reduce-persistence` also turns off swap
  and core dumps system-wide and puts `/tmp` on tmpfs; `halyard-persistence-report` lists
  what can still reach the disk. This does not make a server RAM-only.
- If the control plane refuses a node (401/403), the node drops all peers. Every peer feed
  carries a signed lease (default 10 minutes, at most 1 hour) that the node measures on its
  own monotonic clock: a node cut off from the control plane removes every peer when the
  lease runs out, and a restarted node serves nobody until it has a lease. Revocation is
  therefore bounded by one lease period, not immediate.
- A device key that was removed or replaced is recorded in an append-only file next to the
  control plane's store; it cannot be registered again, and restoring the store from an
  older backup does not bring it back.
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
| End-to-end tests: leaks, kill switch, failover, access control, compromise scenarios (relabelled, invented and revoked servers, stolen node token, replayed certificate, root key location), server-side retention, no domain names in logs, unexpected destinations (IPv4 and IPv6 where available). What they prove: [docs/testing.md](docs/testing.md) | CI (Linux) and locally: [tests/e2e-report.md](tests/e2e-report.md) |
| Windows install, persistent kill switch (packet capture, filter state, service stop and crash, recovery, uninstall) | CI (Windows), on a GitHub-hosted runner. A reboot is not tested there |
| Offline tools: root signing, revocation, release signing and downgrade refusal (`tests/offline-tools.sh`) | CI and locally |
| CycloneDX SBOM; actions pinned by commit SHA; tools pinned by version; gitleaks by checksum | CI |
| govulncheck (known Go vulnerabilities) | CI |
| staticcheck, go vet | CI and locally: clean |
| gosec (high severity) | CI and locally: clean. Path findings (G703) are excluded because those paths come from the operator's own command-line flags; integer conversions that were checked are annotated |
| npm audit (production dependencies) | CI |
| gitleaks (secrets in the repository) | CI |
| Desktop security properties (CSP, sandbox, IPC whitelist) | `desktop/test`, CI |
| SHA-256 checksums and a signed build provenance attestation (Sigstore) for the Windows build | CI, on pushes |
| Reproducible Go binaries: built on ubuntu-24.04 and ubuntu-22.04 from different paths without a cache, and on Windows; SHA-256 compared | CI |
| `--reduce-persistence` on a disposable Ubuntu VM (`tests/persistence-vm.sh`): swap, core dumps, journald, tmpfs, key permissions, logs. No reboot or power loss | CI |
| `check-home-network.sh` against simulated networks (`tests/home-network-check.sh`); not real routers | CI |
| Windows reboot with "Always" (`tests/windows-reboot-test.ps1`) | written, **not yet run** (needs a Windows VM that can reboot) |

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
- round 2 ([SECURITY_AUDIT_ROUND_2.md](SECURITY_AUDIT_ROUND_2.md)): the root key on the
  home server, a stolen node token able to move a server, IPv6 tunnel traffic accepted
  inbound by the Linux client, no kill switch on forwarded traffic, an unbounded rate
  limiter, a protection gap during a service restart, a frozen expired list;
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
gh attestation verify Halyard-VPN-Setup-<version>.exe -R DominicsUSE/Claude-apps --signer-workflow DominicsUSE/Claude-apps/.github/workflows/halyard.yml --source-ref refs/heads/main
```

This shows that the file was built by this repository's Halyard workflow from a specific
commit on `main`. Without `--signer-workflow` and `--source-ref`, any workflow in the
repository, on any branch, would pass. Only files whose service and CLI were reproduced by an
independent rebuild are attested. Artifacts from pull requests are never attested, are named
`UNTRUSTED-pull-request-build`, and should not be installed. An attestation does not replace
code signing, and it says nothing about whether that commit is safe.

## Not done yet

- Independent audit (code and infrastructure).
- Authenticode code signing of the Windows installer and binaries (costs money; see
  COSTS.md). Releases can be signed offline with `halyard-root release-sign` and checked with
  `halyard verify-release`; there are no automatic updates.
- Reproducible builds beyond the Go binaries: CI compares the Go binaries built on two
  different runner images and on Windows (identical), but the Electron app and the NSIS
  installer are not reproducible, and no unrelated party has rebuilt them.
- Fuzzing of the config parser and the control plane's JSON handlers.
- Windows filters before the Base Filtering Engine starts (WFP boot-time filters): the gap
  from early boot until BFE runs is not covered.
- RAM-only servers ([PRIVACY.md](PRIVACY.md#ram-only-servers)).
- Open red team findings ([RED_TEAM_FINDINGS.md](RED_TEAM_FINDINGS.md)): server addresses
  and ports are not in the root certificate (A-11/B-6); key rotation can be linked by
  comparing node peer feeds (F-1); the control plane sees when an account connects (F-5);
  the control plane hostname is visible in DNS and TLS SNI (F-11); Linux "Always" does not
  survive a reboot (D-10); Windows connect has never been tested end to end in CI (C2-3).
- Remote attestation of what a server runs: today nobody outside can verify a server's
  software or that its retention settings are in effect.

## Hardening checklist for operators

- Keep `signing.key` and `pepper` backed up offline; restrict SSH to keys; enable automatic
  security updates on every server.
- Give each admin their own account and the lowest role that works; review the audit log
  (`GET /v1/admin/audit`).
- Rotate node tokens after provisioning, and whenever someone with access leaves.
- Use different hosting providers for multihop entry and exit servers.
- Create the root key with `halyard-root init` on a machine that is not a server, keep it
  offline, and sign server certificates there. Pin its public key in clients (`rootKeys`).
  Older home setups made a root key on the server; `home-server.sh` now revokes and deletes
  it and asks for the public key of an offline root.
- Start the control plane with `-roots` set to the same root public keys, so uploaded
  revocation lists are verified (without it an owner session can store a forged list; the
  service warns at start).
- Keep the release-signing key (`halyard-root release-init`) offline too, separate from CI.
- Run `halyard-persistence-report` on each server; consider `--reduce-persistence`.
- Leave the admin listener on loopback; reach it with `ssh -L 8444:127.0.0.1:8444`.
- Watch the journal for `halyard-integrity` warnings.
- Home server: forward only UDP 51820/51821 and the control plane's TCP port; leave UPnP
  off; keep the CA key (`/root/halyard-home/ca.key`) offline or delete it; registration
  stays closed (accounts only via `halyard-admin account-add`).
