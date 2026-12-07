# Halyard security assessment, December 2026 ("Black Ice")

**This is not an independent audit.** The developers ran it with AI-assisted teams working on
their own code. Every team had the same access and the same blind spots. No outside firm, no
bug bounty and no unrelated reviewer took part. Treat this report as a careful self-assessment
that an independent review should check, not as proof that Halyard is secure. Halyard is not
unhackable. A VPN does not make you anonymous, and it does not stop governments or large
network operators from identifying users.

The finding-by-finding details are in [RED_TEAM_FINDINGS.md](RED_TEAM_FINDINGS.md). The
attack surface is mapped in [RED_TEAM_ATTACK_SURFACE.md](RED_TEAM_ATTACK_SURFACE.md). A
plain-language summary is in [RED_TEAM_EXECUTIVE_SUMMARY.md](RED_TEAM_EXECUTIVE_SUMMARY.md).

## 1. Scope and method

- **In scope:**
  - the Go code (client service, CLI, control plane, node agent, offline root tool);
  - the Electron desktop app and the Windows installer;
  - the deploy and provisioning scripts;
  - the CI workflow and the documentation's security claims.
- **Not in scope:**
  - any system the developers do not own;
  - real users' data;
  - production servers (none were attacked);
  - denial-of-service against anything but local test processes.
- **Teams:**
  - A: control plane;
  - B: cryptography and trust;
  - C and C2: Windows client, two passes;
  - D: Linux client and node;
  - E: chains;
  - F: privacy;
  - G: supply chain;
  - H: tried to break the fixes after they were made, with the code but not the authors'
    reasoning.
- **Attacker positions:** external, unprivileged local user, compromised control plane,
  compromised node, malicious administrator without the root key, malicious dependency or CI,
  and hosting provider or ISP.
- **Rules followed:**
  - existing security claims were not trusted, and each was checked against the code;
  - PoCs ran only against local processes, network namespaces and throwaway copies;
  - no secrets, keys or user data appear in any report.

## 2. Attack surface (summary)

| Surface | Reachable by | Main assets |
| --- | --- | --- |
| Control plane public API (`/v1/relays`, accounts, devices, node endpoints) | anyone on the internet; nodes with a token | server list, device keys, tunnel addresses, account HMACs |
| Control plane admin API (loopback) | local users and SSH users on the control host | everything the control plane decides |
| Node: WireGuard, probe port, speed server, Unbound, multihop forwards | internet; connected clients | client traffic, peer list, the host's network |
| Client service IPC (Unix socket / named pipe) | local users | connect, settings, kill switch, account |
| Client files (`halyard.json`, state folder, tunnel folder) | local users, the installer | which control plane and CA the service trusts |
| Signed server list, root certificates, revocation lists | the control plane; offline root keys | which servers clients accept |
| Build and release (GitHub Actions, npm, Go modules) | dependency authors, repository writers | the binaries users install |

## 3. Confirmed vulnerabilities

By severity, before the fixes:

- **HIGH (2):**
  - A-1: one signed list could stop every client from accepting new lists, for good;
  - C2-3: every Windows connection failed, which fails closed.
- **MEDIUM (18):** revocation blocking (A-2, B-1), the serial floor (B-3), address
  exhaustion (A-3), rate-limiter lockout and IP retention (A-4/F-2), node flooding (A-5),
  feed address takeover (A-10), uncertified endpoints (A-11), Windows `halyard.json`
  control (C-1/C-5, C2-2), PowerShell injection on import (C2-1), the home node reaching the
  home LAN (D-1), the DHCP route leak with the kill switch off (D-2), neighbour denial of
  service (D-3, D-4), rotation linkability (F-1), probing every server from the real IP
  (F-4), and the persistent Windows tunnel log (F-7).
- **LOW (35)** and **INFORMATIONAL (18):** see the tables in the findings file.
- **Team H, after the fixes (12):** two MEDIUM bypasses of the fixes:
  - H-1: two-step feed address takeover;
  - H-2: Windows conditional allow entries.

  Plus six LOW gaps (H-3 to H-8), all fixed, and four open notes (H-9 to H-12).
- **False positives:** 13 suspected issues were checked and rejected. They are listed in the
  findings file.

## 4. Confirmed attack chains

| Chain | Steps | Status |
| --- | --- | --- |
| AC-1: one seized home node takes the network down | stolen node token; heartbeat flood; store lock held; other nodes' peer leases expire | fixed (node endpoint limits, address throttle) |
| AC-2: compromised control plane intercepts return traffic | feed gives an attacker key the victim's address; WireGuard routes replies to the last peer | fixed (A-10), and fixed again after team H's two-step bypass (H-1). A-11 (relay to a chosen address) remains |
| AC-3: list serial freeze | signed list with serial MaxUint64; clients refuse every later list | fixed (serial bounded to 24 h ahead) |
| AC-4: stolen root blocks its own revocation | maximum-number list stored first | fixed on clients and control plane |
| AC-5: hostile Wi-Fi with the kill switch off | DHCP option 121 /1 routes; traffic leaves the tunnel in cleartext | fixed for own traffic (D-2) and forwarded traffic (H-4) |
| AC-6: local user controls the Windows service's configuration | pre-created ProgramData folder; inherited user ACL; admin-owned but user-writable `halyard.json` | fixed (install-config, DACL check, H-2) |

## 5. Fixes

Each fix has a regression test. Where practical, the test was run against the code before
the fix and failed there. The list with test names is in
[docs/testing.md](docs/testing.md#red-team-december-2026-additions-with-evidence-labels).
The most important fixes:

- **Trust:**
  - a root's self-revocation wins whatever the list number;
  - certificate serial floors are kept per root;
  - list serials may be at most 24 hours ahead of the clock;
  - the control plane verifies revocation lists with `-roots`;
  - the root tool's counters follow the clock.
- **Control plane:**
  - the rate limiter is bounded, forgets idle clients and changes its salt hourly;
  - admin routes have roles (owner-only for trust, deletions and node tokens);
  - the admin API checks the cross-site request headers;
  - node addresses must be public;
  - node endpoints are rate limited;
  - a daily allocation budget applies per account;
  - the public list shows only coarse load.
- **Node:**
  - feeds are validated, and known peers are reconfigured when their addresses change;
  - home networks are blocked;
  - per-address and per-source limits;
  - timeouts on the speed server;
  - Unbound refuses private addresses;
  - systemd hardening.
- **Client:**
  - probes go only to the candidates of the current choice;
  - kill-switch exceptions are narrowed to one protocol per destination;
  - IPv4 and IPv6 leak drops apply with the kill switch off, including forwarded traffic and
    split configs;
  - diagnostic logs are redacted;
  - device addresses are checked;
  - the protection lock covers every route that can leave traffic unprotected.
- **Windows:**
  - `halyard.json` is installed through the service;
  - files are trusted only if no non-administrator can write them;
  - the state folder is hidden from users;
  - the tunnel folder is created and its log removed;
  - the service survives a squatted pipe name;
  - custom imports need an administrator, through a fixed PowerShell command;
  - Electron fuses are set;
  - `netsh` is called by its full path.
- **CI:**
  - pull-request artifacts are marked untrusted;
  - attestation needs a reproduced build;
  - link-time values are validated;
  - root keys can be linked in.

## 6. Tests performed

Evidence labels:

- **real Linux:** this development container, as root, with network namespaces;
- **real Windows:** GitHub's hosted Windows runner;
- **VM:** GitHub's hosted Ubuntu runner used as a disposable server;
- **simulated:** network namespaces or fakes standing in for hardware;
- **not run.**

| Test | Label | Result |
| --- | --- | --- |
| Go unit tests, all packages (`go test ./...`) | real Linux | pass, after the team H fixes |
| `go vet ./...` and `GOOS=windows go vet ./...` | real Linux | pass |
| End-to-end suite (`tests/e2e.sh`): real WireGuard between namespaces, leak counters, failover, revocation, multihop, compromise cases | real Linux, simulated network | 83 passed, 0 failed after the team H fixes (two IPv6 checks skipped: this kernel has no IPv6 stack; they run in CI). See [tests/e2e-report.md](tests/e2e-report.md) |
| Home-network simulation (`tests/home-network-check.sh`) | simulated | 37/37 |
| Offline root tool (`tests/offline-tools.sh`) | real Linux, real binaries | 23/23 |
| Desktop unit tests (`npm test`) | real Linux (node) | 25/25 |
| Windows unit tests, installer build, service smoke test, install-config ACL check, state-file visibility check, Electron fuse check | real Windows | runs on every push. Earlier runs in this round exposed a CI-only test problem and a real serial bug (fixed). See the latest workflow run for the final state |
| Reduced-persistence node (`tests/persistence-vm.sh`) | VM | passes on the runner; reboot and power loss not tested |
| Reproducible Go binaries (two Ubuntu images compared with the Windows build) | VM, real Windows | identical |
| gosec, govulncheck, gitleaks | real Linux (CI) | pass |
| A real VPN connection on Windows | not run | CI does not connect, and no Windows machine with a server was available |
| Windows reboot with "Always" (`tests/windows-reboot-test.ps1`) | not run | written, never executed |
| Real routers, real ISPs, sleep/wake, real Wi-Fi | not run | no such hardware here |
| Load tests with thousands of peers | not run | |

## 7. Unresolved weaknesses

These are known and open. Most are documented where a user or operator would look.

- **A-11 / B-6:** server addresses and forwarding ports are not in the root certificate. A
  compromised control plane can send a client through a relay of its choosing. The relay
  cannot decrypt, but it learns the client's IP.
- **F-1:** a node operator can link a device's key before and after rotation by comparing
  peer feeds.
- **F-5:** the control plane sees when, and from which IP, an account connects. Rotation and
  list fetches happen at connect time.
- **F-11:** the control plane's hostname is visible in plaintext DNS and TLS SNI.
- **F-13, F-15:** the audit log keeps key prefixes, and one device key is used on all nodes.
- **D-10:** Linux "Always" does not survive a reboot. The README says so.
- **C2-6:** the Windows folder securing has a time-of-check/time-of-use gap (theoretical). The
  CA file's parent folder is not checked (team H, theoretical).
- **C2-11:** custom configs with a hostname endpoint resolve it outside the tunnel.
- **H-9 to H-11:**
  - the allocation budget is per account;
  - all clients of a home node share one control-plane rate-limit bucket;
  - home firewall gaps: the router's WAN IPv6 address, a 5-minute delay after a new WAN IPv4
    address, IPv4-mapped rebinding answers, SSH limit sets that fail open when full.
- **G-3, G-4, G-5, G-8:**
  - release manifests are offline only;
  - the version is frozen at 0.1.0;
  - a sibling workflow in this repository has write access;
  - node provisioning installs an unverified binary.
- **Not code-signed:** Windows SmartScreen warns.
- **Without `-roots`:** an owner session can still replace a root's genuine revocation list
  with a forged one of a higher number. The deploy scripts do not pass `-roots` yet, and the
  service warns at start.
- **Windows connect never verified end to end** (C2-3 was found only by reading the code).

## 8. Unverified assumptions

- WireGuard (wireguard-go, WireGuardNT, the kernel module) and Go's crypto libraries are
  correct.
- WireGuard gives an address to the last peer that lists it. H-1 and A-10 rely on that
  documented behaviour; it was not observed on a real kernel here.
- Windows restores persistent WFP filters at BFE start. This was not observed after a reboot.
- The Windows DACL logic (`AdminOnly`, the state folder SDDL, install-config) matches what
  Windows enforces. It was tested on a GitHub runner, which runs elevated, not on a machine
  with several real users.
- GitHub Actions, its runners and Sigstore are trustworthy.
- Hosting providers and ISPs do not log more than the operator configures. Nothing in Halyard
  can check this.
- Servers run the code in this repository. There is no remote attestation.

## 9. Platform limitations

- **Windows:**
  - WFP dynamic sessions end with the process; the persistent guard covers "Always";
  - there are no filters before the Base Filtering Engine starts at boot;
  - LAN access and exclusions are not supported;
  - interactive users can open the pipe, and the protection lock limits what they can
    change.
- **Linux:**
  - nftables tables persist if the service dies;
  - "Always" does not apply before the service starts after a reboot.
- **macOS:** no backend.
- **Electron:** the renderer is sandboxed with a CSP, but the app shares the user's account
  with any malware the user runs.

## 10. Privacy risks

Corrected in [PRIVACY.md](PRIVACY.md) during this round. Several earlier claims there were
false:

- automatic probes reveal Halyard and the candidate servers from your real IP before you
  connect;
- the control plane sees connection times live;
- the Windows tunnel log and System event log record connections. The tunnel log is now
  deleted after each disconnect; event log entries remain;
- notifications stay in the Windows Action Center;
- other local users can read Recents through the pipe;
- a node operator can link key rotations;
- the control plane hostname is visible in DNS and TLS SNI.

A home server gives you no separate identity: websites see your home IP, and your home ISP
sees where your traffic goes.

## 11. Recommendations for an independent review

Ask a reviewer with no ties to this project to:

1. Run Windows end to end on real hardware: install, connect, kill switch, "Always" across a
   reboot, several local users, and the DACL checks.
2. Review the trust chain (`internal/serverlist`, `cmd/halyard-root`): revocation, serial
   rules and root rotation. Pay particular attention to the 24-hour serial bound and the
   self-revocation precedence.
3. Fuzz the control plane's JSON handlers, the WireGuard config parser and the peer-feed
   handling.
4. Load the node's nftables rules and Unbound config on real hosts. Check the home-network
   blocks with real routers and real IPv6 delegation.
5. Judge whether A-11 (endpoints in certificates) and F-1 (rotation linkability) should be
   designed out before wider use.
6. Rebuild the release independently, compare the hashes, and review the CI workflows,
   including the sibling workflow (G-5).
7. Check the privacy claims against a running deployment: logs, journald, conntrack, Unbound
   and the hosting provider's own records.
