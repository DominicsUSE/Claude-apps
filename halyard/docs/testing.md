# Testing

## How to run

```bash
go test -race ./...                      # unit tests
sudo tests/e2e.sh                        # end-to-end, writes tests/e2e-report.md
tests/offline-tools.sh                   # halyard-root and release signing
cd desktop && npm test                   # desktop security properties
```

## What is tested

**Unit tests** cover: WireGuard config parsing (scripts and multi-peer configs rejected,
redacted printing), the key store (permissions, atomic writes), server list signing (pinned
keys, expiry, tampering, malformed entries), TOTP (RFC 6238 vectors, replay), the control
plane API (account and device lifecycle, node listing only when enabled and healthy, RBAC,
audit chain tamper detection, admin API absent from the public listener, admin removal), DNS
filtering, latency and speed probes, server selection, offline root certificates (a changed
country, hosting type, diskless claim or key invalidates them; expiry; wrong root), the
client refusing uncertified servers and older lists (also after a restart, a deleted or
restored cache), revocation lists (serials, superseded certificates, revoked root), a list
expired beyond 72 hours, the `caFile` ownership check, an https-only control URL, the node
forgetting idle clients and dropping all peers when cut off, a node disabled when its key
changes, the rate limiter's bound and IPv6 grouping, per-name admin lockout, start-up
blocking before crash recovery, the protection lock, exclude-range limits, the Linux
ruleset (shape, and `nft -c` syntax as root), release manifests (signature, product,
downgrade, file hashes) and, on Windows, the persistent WFP guard, the service SID and
the state folder takeover.

**End-to-end test** (`tests/e2e.sh`): real WireGuard between Linux network namespaces with a
simulated ISP that counts packets by type. The latest result is in
[tests/e2e-report.md](../tests/e2e-report.md) (IPv6 checks are skipped on the dev kernel,
which has no IPv6; CI runs them). See
[tests/e2e-report.md](../tests/e2e-report.md) for the list. It covers the requested leak and
failure tests:

| Requested test | Covered by |
| --- | --- |
| IPv4 leak | ISP counters: zero non-VPN packets from the client, while connected, during failover, after a crash, while blocked |
| IPv6 leak | same, for IPv6 (passes in CI; skipped on the dev machine) |
| DNS leak | ISP DNS counter is zero; DNS answers come from the server's address |
| Disconnect | kill switch "on" restores normal traffic; "always" keeps it blocked |
| Network switching | client IP changes while connected; tunnel keeps working (WireGuard roaming) |
| Sleep/wake | not directly; see below |
| App crash | service killed with `kill -9`; traffic stays blocked; restart restores the connection |
| Startup failure | every server down: connect reports an error, never "connected"; traffic blocked |
| Server failure | server killed: blocked, then automatic failover in about 20 s; chosen country never silently switched |

Also: key rotation (old key removed from servers), DNS tracker blocking, multihop (exit sees
only the entry server), tampered server list rejected, malicious configs rejected, no private
key in logs, no client IP in the control plane's data or log.

## What the privacy and security tests prove

Each line says what a passing test shows and, as plainly, what it does not.

| Area | Test | Proves | Does not prove |
| --- | --- | --- | --- |
| IPv4 leaks | ISP counts every non-WireGuard packet from the client: connected, failover, crash, blocked, multihop | in these situations, on Linux, nothing left outside the tunnel | the same on Windows (shared logic, different firewall code); leaks through other software that bypasses the OS firewall |
| IPv6 leaks | same for IPv6 | as above, when the kernel has IPv6 (CI) | IPv6 behaviour of real ISPs and routers |
| DNS leaks | ISP DNS counter is zero; resolver answers come from the server; direct queries to outside resolvers are blocked | apps using the system resolver or plain DNS cannot leak queries | DNS over HTTPS inside browsers (it goes through the tunnel like any HTTPS, but to the browser's provider, not Halyard's resolver) |
| Kill switch failures | server killed, service killed with `kill -9`, every server down, chosen country unavailable | traffic stays blocked and the state is reported as blocked, never "connected" | on Windows: the time between power-on and the Base Filtering Engine starting (persistent filters apply from then); a reboot is not run in CI |
| Unexpected disconnection | dead-server detection and failover; deliberate disconnect in "on" and "always" modes | detection in about 20 s with no leak meanwhile | real sleep/wake and Wi-Fi changes |
| Unauthorised access | admin paths answer 404 on the public port; a node token gets 401 on the admin API; the service's socket is closed to other users | these doors are shut as configured | absence of bugs in the code behind them; SSH and OS hardening of real servers |
| Configuration tampering | tampered and re-signed lists rejected; scripts in imported configs rejected; older list refused (unit) | the client verifies what it is given | safety if the operator's own keys are stolen |
| Server compromise | the control plane relabels a server's country, or invents and enables a server: the client drops it; a revoked certificate is refused and replaying it after re-certification does not bring the server back; a node token used with another key disables the node, which then gets no peers; the root private key is in no online directory | a taken-over control plane cannot change what the app shows about a certified server or add a server | anything about a taken-over VPN server itself, which sees its live traffic; see [THREAT_MODEL.md](../THREAT_MODEL.md) |
| Key exposure | logs grepped for the private key; key file mode 0600; account number not stored in plaintext; key rotation removes the old key from the servers | keys are not written where the tests look | protection against malware running as the user or administrator |
| Excessive retention | an idle client's IP vanishes from both servers' WireGuard state (about 60 s with the test's 45 s setting); no client IP in node logs, the control plane's store or its log, even after a TLS error | the servers forget what the tests look for, when configured as tested | what a hosting provider or ISP records on its own network; what a modified server keeps |
| Unexpected external communication | the ISP records every destination the client sends to outside the tunnel; it must be only this network's control plane and servers | the service and CLI contact nothing else during the whole run | the desktop app (not run in this test; its CSP forbids connections and is checked in `desktop/test`); the optional privacy check and Cloudflare speed test, which are not run here |

Not testable here at all: whether a real operator configured servers as documented. Users
have to trust the operator for that, or run their own server.

**Windows smoke test** (CI, GitHub-hosted Windows runner): installer installs the service;
the CLI reaches it over the named pipe (and checks the pipe is served by SYSTEM); kill switch
"always" installs persistent WFP filters (checked with `netsh wfp show filters`); a `pktmon`
capture shows no packet to 1.1.1.1 while blocked (and some while unblocked, as a control);
the block holds after `Stop-Service` and after killing the process; `halyardd recover`
restores access; starting the service re-applies the filters; turning the setting off
removes them; uninstalling with "always" on removes everything. Not run there: a reboot.

**Home server setup** (`deploy/home-server.sh`): run in a Linux network namespace with
`apt-get` and `systemctl` replaced by stubs (the container has no systemd): the private CA
and certificate, control plane, owner login with TOTP, node registration with dynamic
address, the node reporting online, account creation and the client bundle all worked; the
signed list carried the node with ownership "home". The firewall table's redirect, which
lets tunnel clients reach the control plane at the home's public address without NAT
loopback, was tested separately with a client in another namespace. `halyard-admin` was run
against a real control plane (login, nodes, health, account, planned location, token
rotation, removal, audit).

**Desktop tests**: IPC whitelist matches what the UI uses, CSP forbids remote code and
connections, renderer sandboxed, no tracker code, fixed preload bridge.

**Static and dependency checks**: go vet, staticcheck, gosec, govulncheck, npm audit,
gitleaks: all pass in CI. govulncheck could not run locally (its database host is not
reachable from the build machine); in CI it found standard-library vulnerabilities in Go
1.26.0, fixed by requiring 1.26.11.

## What was not tested, and why

| Not tested | Why | Risk |
| --- | --- | --- |
| The full end-to-end suite on Windows | built on Linux; Windows has the smoke test only | Windows-specific connection, DNS and failover behaviour is exercised only by code shared with Linux and by the WireGuard project's own tunnel code |
| A real connection on Windows | no Windows machine with a VPN server reachable during development | first real-world use should be watched closely |
| Sleep/wake on real hardware | not possible in a container | handled by dead-tunnel detection and roaming, same code path as tested outages |
| Real Wi-Fi switching and untrusted Wi-Fi auto-connect | no Wi-Fi in the test environment | Wi-Fi name detection uses `netsh` (Windows) and `nmcli`/`iwgetid` (Linux) |
| IPv6 locally | dev kernel has no IPv6 | passes in CI |
| The desktop app inside Electron | rendered and reviewed in Chromium with a stubbed service; not run as a packaged Electron app here | the Windows CI build packages it |
| The home setup on a real home connection, router and Raspberry Pi / VM | not available here | port forwarding, CGNAT detection and dynamic DNS are untested against real routers and ISPs |
| `check-home-network.sh` against real routers | no router here; public-IP services blocked by this environment's proxy | its UPnP/NAT-PMP queries are read-only |
| Load and soak tests (thousands of peers) | not done | node sync is a diff, but untested at scale |
| A Windows reboot with "Always" on | a CI runner cannot be rebooted mid-job | the filters are persistent WFP objects that Windows restores at BFE start; not observed |
| `--reduce-persistence` on a real server | the container has no swap or systemd | `halyard-persistence-report` was run in the dev VM only |
| Independent penetration test or audit | none has taken place | see SECURITY.md and SECURITY_AUDIT_ROUND_2.md |
