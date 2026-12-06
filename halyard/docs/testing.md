# Testing

## How to run

```bash
go test -race ./...                      # unit tests
sudo tests/e2e.sh                        # end-to-end, writes tests/e2e-report.md
cd desktop && npm test                   # desktop security properties
```

## What is tested

**Unit tests** cover: WireGuard config parsing (scripts and multi-peer configs rejected,
redacted printing), the key store (permissions, atomic writes), server list signing (pinned
keys, expiry, tampering, malformed entries), TOTP (RFC 6238 vectors, replay), the control
plane API (account and device lifecycle, node listing only when enabled and healthy, RBAC,
audit chain tamper detection), DNS filtering, latency and speed probes, and server selection.

**End-to-end test** (`tests/e2e.sh`): real WireGuard between Linux network namespaces with a
simulated ISP that counts packets by type. Latest runs: 58 of 58 passed in CI (with IPv6) before
the planned-location check was added; 57 passed and 2 skipped locally after it (no IPv6 kernel). See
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
key in logs, no client IP in the control plane's data.

**Windows smoke test** (CI, real Windows runner): installer installs the service; the CLI
reaches it over the named pipe; kill switch "always" blocks internet access; stopping the
service lifts the block; starting it re-applies the block; uninstall removes the service and
restores access.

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
| Independent penetration test or audit | none has taken place | see SECURITY.md |
