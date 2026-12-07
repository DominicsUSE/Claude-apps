# Security review, round 3

This is an **internal** review by the developers, with AI-assisted reviewers reading the
code. It is **not** an independent audit; no independent audit of Halyard has taken place,
and Halyard must not be described or released as "security-audited". Budget: €0. Nothing was
bought: no servers, domains, certificates, tools or trials.

Round 3 started from the open items of [SECURITY_AUDIT_ROUND_2.md](SECURITY_AUDIT_ROUND_2.md)
and from a fresh review of the code (findings F1 to F17 below), and ended with a second
review of the round-3 changes themselves (F18 to F26, all fixed in this round).

## Evidence labels

Every result carries one of these:

- **unit-tested**: Go or Node unit tests, run locally and in CI.
- **integration-tested**: `tests/e2e.sh` (real WireGuard between Linux network namespaces
  with a simulated ISP), or a script run against real binaries.
- **real Windows machine**: GitHub's hosted Windows runner (a real Windows Server VM, run as
  an administrator, installed as a service). There is no other Windows machine.
- **VM**: GitHub's hosted Ubuntu runner, used as a disposable VM.
- **simulated**: commands or network answers replaced by stubs.
- **not tested**: as written.

## Results of this round

| # | Item | Final status | Evidence |
| --- | --- | --- | --- |
| P1 | Dependabot and dependency vulnerabilities ([DEPENDENCY_SECURITY_REVIEW.md](DEPENDENCY_SECURITY_REVIEW.md)) | Partially mitigated | Halyard: govulncheck clean (Linux and Windows builds, CI); npm: 0 high/critical, 3 build-time moderate advisories accepted with analysis. The 109 alerts are on the default branch, in other projects, and are **still open** there |
| P2 | Desktop and CLI cannot tell the real service from an impostor on the IPC endpoint | Fixed and tested | unit-tested (Go 6 tests, Node 12 tests), integration-tested (e2e: genuine accepted; fake socket server refused by CLI and desktop client; loose key folder refused), real Windows machine (signed pipe answers, new pipe ACL, CLI through it) |
| P3 | Rotated key kept its tunnel address (linkable across rotations) | Fixed and tested | unit-tested (control plane: 20 rotations, no address reuse, failed write; client: lost request, lost reply), integration-tested (e2e: address changes, old one gone from servers) |
| P4 | Node kept its last peer set while cut off from the control plane (revoked devices kept working) | Fixed and tested (bounded, not immediate) | unit-tested (renewal, expiry, bad signature, replay, wrong set, over-long lease, revoked device, wall-clock jumps, restart, missing keys), integration-tested (e2e: control plane killed, node empties within the lease, recovers) |
| P5 | `--reduce-persistence` never run on a real system | Fixed but not fully tested | VM (CI job "Reduced-persistence node", 24 of 24 checks on the final commit); reboot and power loss not tested. The VM run found two real provisioning bugs (duplicate Unbound trust anchor; F18). See below |
| P6 | Windows "Always" not observed across a reboot; nothing before BFE starts | Partially mitigated (reboot procedure written, not run) / Cannot realistically be eliminated (pre-BFE window, by Halyard) | not tested (`tests/windows-reboot-test.ps1` written; CI runners cannot reboot) |
| P7 | Recovery scenarios | Fixed and tested (control plane store, client trust store, admin removal); documented and tested earlier (root, node, outage) | unit-tested, integration-tested; see the table below |
| P8 | Reproducible builds | Fixed and tested for the Go binaries; Electron/NSIS installer not reproducible | VM (two different Ubuntu images, different checkout paths, no cache: identical SHA-256; the Windows job's `halyardd.exe`/`halyard.exe` identical to a Linux rebuild) |
| P9 | `check-home-network.sh` incomplete (UPnP, IPv6, firewall, DDNS) | Fixed and tested (logic only) | simulated (34 checks with stubbed `curl`, `ip`, `upnpc`, `ss`, `nft`, `getent`); not tested against real routers |
| F1 | Linux kill switch "always" could lock a machine out for good after a reboot | Fixed and tested | unit-tested (reboot with DNS blocked and an expired list) |
| F2 | A slow request body held the store lock (account API DoS) | Fixed and tested | unit-tested |
| F3 | Desktop trusted any pipe server; users could create pipe instances | Fixed and tested | as P2 |
| F4 | List times unchecked (future-dated list froze clients; unbounded lifetime; serial reuse after a restore; unchecked save) | Fixed and tested | unit-tested |
| F5 | Windows: files planted in the state folder before install kept the user as owner; key store folder took no ownership, followed junctions | Fixed but not fully tested | real Windows machine (smoke test passes with the change; the junction case runs only when the runner is elevated, the user-owned file case needs a privilege the runner may lack) |
| F6 | Windows "on" mode leaks for up to 5 s if the tunnel service dies | Unresolved | not tested |
| F7 | Disconnect does not wait for a connect in progress | Unresolved | not tested |
| F8 | Some reads of daemon state without the lock | Unresolved | not tested (race detector clean on the tested paths) |
| F9 | While blocked, every local process may reach the control plane and server addresses | Unresolved | not tested |
| F10 | Diagnostics contained tunnel addresses, expected exit address, excluded ranges | Fixed and tested | unit-tested |
| F11 | CLI login put the account number on the command line | Fixed and tested | unit-tested |
| F12 | Latency echo usable to reflect packets at spoofed victims | Partially mitigated | unit-tested (global cap); reflection of 16-byte answers within the cap remains |
| F13 | Multihop port not checked for uniqueness | Fixed and tested | unit-tested |
| F14 | Audit hash chain unkeyed | Unresolved | not tested (see below) |
| F15 | Admin sessions survived removing and re-adding the same name | Fixed and tested | unit-tested |
| F16 | Revoked device keys came back when the control plane store was restored from a backup | Fixed and tested | unit-tested |
| F17 | Damaged client rollback-protection store was silently reset | Fixed and tested | unit-tested |
| F18 | Node service never started on a kernel-WireGuard host: `ReadWritePaths` named a missing `/var/run/wireguard` (systemd status 226/NAMESPACE) | Fixed and tested | VM (found by the persistence job; see P5) |
| F19 | Windows: a standard user's CLI/desktop could not identify the genuine service (opening a SYSTEM token needs rights they lack), so the app would have shown "Status unknown" for everyone non-elevated | Fixed but not fully tested | real Windows machine (CI: `servicePID` finds a running service's process, 0 for a missing one); not run as a non-elevated user |
| F20 | An interrupted rotation followed by a failed device check orphaned a device key on the account (took a device slot for good) | Fixed and tested | unit-tested (reply lost, then device list refused with 429) |
| F21 | Windows: user-owned files planted in `secrets\` before install survived; a garbage `ipc-identity.secret` stopped the service | Fixed but not fully tested | real Windows machine (test runs only where the runner may hand a file to Users) |
| F22 | Windows desktop read `ipc.pub` without the owner check the CLI does | Fixed and tested | unit-tested (helper refusal reported as unauthenticated); the owner check itself is the CLI's existing `trustedKey` |
| F23 | A torn append to the revocation file (full disk, crash) stopped the control plane at its next start | Fixed and tested | unit-tested |
| F24 | The echo's global cap could be used up by one host with many addresses, hiding a node from automatic selection | Partially mitigated | unit-tested (limit counted per /24 and /64); an attacker with many prefixes, or spoofing, can still use up the cap. Latency only orders servers; it grants nothing |
| F25 | Desktop in "Status unknown" still showed cached protections and a login prompt | Fixed and tested | unit-tested in a browser (Playwright; runs where Playwright is installed, skipped in CI) |
| F26 | `check-home-network.sh` skipped iptables when nft answered and called firewalld-style rules "no firewall" | Fixed and tested (logic only) | simulated (37 checks) |

Round 2 items still open are listed at the end.

## P2 IPC identity

**Weakness.** The desktop app and CLI talked to whatever listened on the socket or pipe.
On Windows a user could create the pipe while the service was stopped (the pipe's ACL gave
users `FILE_CREATE_PIPE_INSTANCE` through `GENERIC_WRITE`), and the desktop app did not
check the server process at all. A fake server could show "Connected" while traffic went
out unprotected.

**Fix.**

- The service has an Ed25519 identity key in its key store (`ipc-identity`), stable across
  restarts. On every start it writes the public key to `/var/lib/halyard/ipc.pub` or
  `%ProgramData%\Halyard\ipc.pub` (removed and re-created; owned by root or SYSTEM).
- Every answer is signed over `halyard-ipc-v1`, the client's random nonce (16 to 64 bytes),
  method, path, status and the SHA-256 of the body. The event stream signs each event with
  its sequence number, so dropped, reordered or altered events are detected.
- Both clients read the key only from a file that root/SYSTEM/Administrators own in a folder
  others cannot write, verify every answer, and refuse otherwise (`GET /v1/hello` also
  checks the protocol version).
- Windows pipe ACL: `D:P(A;;GA;;;SY)(A;;GA;;;BA)(A;;0x12019b;;;IU)`: interactive users get
  read, write-data and attributes, not create-instance. (Round 2's suggested "FRFW" would
  have been wrong: `FILE_WRITE` includes `FILE_CREATE_PIPE_INSTANCE`.) Because Node opens
  pipes with `GENERIC_WRITE`, the desktop app on Windows goes through the bundled
  `halyard.exe ipc-stdio`, which opens the pipe with the narrower rights and checks that
  the pipe server's process is the service.
- The UI shows **"Status unknown"** (never "Connected") whenever the endpoint is not
  authenticated, missing, restarting, or answers with an unexpected protocol.

**Tests.** genuine; missing service; missing key; malformed key; key file others can
replace; unsigned server; wrong key; bad signature header; tampered body; tampered status;
replayed answer; signature for another path; malformed nonce rejected by the server;
stream events dropped/reordered/altered; restart keeps the key; unexpected protocol;
helper refusing a foreign pipe server. On Windows the helper test is skipped in CI
(it needs the installed service layout); the CLI path is exercised by the smoke test.

**Residual.** An attacker with root/SYSTEM can read the key store and impersonate the
service; that attacker already controls the machine.

## P3 New tunnel address on rotation

The device index (from which the tunnel addresses come) now comes from the store's
monotonic `NextIndex`; it is never handed out twice, also when a write fails. The client
saves the pending key (`device-next`) before the request and resolves an interrupted
rotation on the next attempt (request lost: retry; reply lost: adopt the new key).

**Not anonymity.** The control plane still knows that the old and new keys belong to the same
account. Rotation only stops a server operator who logs tunnel addresses from linking traffic
across the rotation by address.

## P4 Signed short-lived peer leases

The control plane signs every peer feed with a lease: the node's nonce, the feed revision,
a hash of the exact peer set, issue time, and a duration (default 10 minutes, at most one
hour), with domain separation (`halyard-peer-lease-v1`) under the list-signing key.

The node:

- sends a fresh nonce with every request;
- verifies signature, nonce and peer-set hash;
- measures the deadline on its own **monotonic** clock from when it sent the request, so
  neither its wall clock nor the control plane's affects it;
- removes every peer when the lease runs out, and on every start until a lease arrives.

**Trade-off.** Immediate revocation is not possible. A revoked device keeps working on a node
that cannot reach the control plane for **at most one lease period** (default 10 minutes;
operator-configurable with `-peer-lease`). The price is availability: if the control plane is
down for longer than a lease, every node stops serving. Nothing about traffic is logged to
make this work.

## P5 Reduced persistence on a disposable VM

`tests/persistence-vm.sh` runs `provision-node.sh --reduce-persistence` as root on a fresh
GitHub Ubuntu 24.04 VM (adds a swap file first if there is none) and checks: no active swap,
none in `/etc/fstab`, none after memory pressure; `core_pattern` and `suid_dumpable`; settings
persisted in sysctl.d/systemd/limits; a crashing process with `ulimit -c unlimited` leaves no
core file anywhere; no systemd-coredump entry; the service has `LimitCORE=0`; journald is
volatile; no persistent journal; no key or token in the logs; rsyslog off; `/tmp` and
`/var/tmp` tmpfs from the next boot; the node writes nothing in temp folders; key and token
0600, folder 0700; service running, WireGuard up, firewall loaded, outbound HTTPS and the
resolver work.

**Result on the final commit:** 24 passed, 0 failed (VM). Earlier runs on the same VM image
failed and found two real bugs, both fixed: `provision-node.sh` added a second Unbound
`auto-trust-anchor-file` line next to Ubuntu's own, so Unbound refused to start; and the
node's unit file named a missing `/var/run/wireguard`, so the node agent never started
(F18). One check was corrected, not loosened: systemd's `PrivateTmp` folders for the node
(`/tmp/systemd-private-*-halyard-node.service-*`) matched the old name pattern; the check
now looks at the files inside them, which it did not before.

**Remaining exposure (not tested):** a reboot and a power cut (the VM cannot be rebooted
inside a job); `/tmp` tmpfs takes effect only after a reboot; the WireGuard private key and
the node token **are on disk** (0600), so the node is not diskless; the kernel's own crash
dumps (kdump) if installed; the hosting provider's snapshots and memory.

## P6 Windows reboot

`tests/windows-reboot-test.ps1` performs the 14 steps (service running, online, set "always",
blocked, filters present, schedule the after-boot half as SYSTEM, reboot, sample connectivity
every 250 ms for 90 s after boot, service started, filters present, status reports blocking,
"always" off restores access, clean up) and writes a report. **It has not been run**: hosted
runners cannot reboot and there is no other Windows machine.

**Before BFE starts.** Halyard's filters are persistent WFP objects that the Base Filtering
Engine restores when it starts. Between power-on and that moment they are not in force. WFP
has boot-time filters (`FWPM_FILTER_FLAG_BOOTTIME`) for this window, but how they interact
with the persistent set and with the service while BFE runs could not be observed without
rebooting a Windows machine, and a mistake there blocks the service itself. It was not added
blind; this stays a known limitation.

## P7 Recovery scenarios

| Scenario | What recovery does | Must not happen | Test |
| --- | --- | --- | --- |
| Stolen device key | User removes the device or rotates the key; the key is recorded in `store.json.revoked-keys`; nodes drop it at the next sync, at the latest when their lease runs out | the key coming back, or being registered again | unit-tested (`TestRestoredBackupDoesNotReviveRevokedDevices`, lease tests), integration-tested (e2e rotation) |
| Compromised server (node) key or token | Root revokes the certificate (offline); operator rotates the node token; a heartbeat with another key disables the node | the server returning through a replayed certificate | integration-tested (e2e: revoked certificate refused, replay refused, key change disables) |
| Compromised administrator | `halyard-control admin-remove`; sessions of that credential stop working, also if the name is added again; their actions are in the audit chain | old sessions working again; control-plane admins forging servers (they cannot sign certificates) | unit-tested (`TestCompromisedAdminRecovery`), integration-tested (e2e: invented server refused) |
| Lost root key | Clients pin more than one root; the second root re-certifies and revokes the first (`revoke-root`). With only one root: ship a client update with a new root (signed with the separate release key) | trusting servers without a valid certificate meanwhile | unit-tested (`TestTrust` "root revokes itself" / second root keeps working) |
| Revoked node | CRL from the offline root; nodes below `NodeMinSerial` refused | replayed old certificate or CRL | integration-tested (e2e) |
| Control plane down | Clients keep the last signed list for its lifetime plus 72 h grace; nodes serve until their lease runs out, then stop; kill switch keeps traffic blocked and, after a reboot, still reaches the saved control plane addresses | clients falling back to unprotected traffic; nodes serving revoked devices indefinitely | unit-tested, integration-tested (e2e lease and failure sections) |
| Corrupted registry (`store.json`, revocation file) | Control plane refuses to start; restore from backup; revoked keys stay revoked; list serials stay above what clients saw | starting with guessed data; re-enabling revoked keys; clients refusing every new list | unit-tested (`TestCorruptedRegistryRefused`, `TestListSerialSurvivesStoreRestore`, `TestLostStoreKeepsRevocations`, `TestRevocationNotLostOnWriteFailure`) |
| Corrupted client trust store | Rebuilt from the last saved signed list (signature checked, never used to connect); status and app show a warning | silently resetting rollback protection | unit-tested (`TestDamagedTrustStoreRebuiltNotReset`) |

## P8 Reproducible builds

`tests/reproducible-build.sh` builds the five Go programs for Linux and the Windows service and
CLI with fixed settings (`CGO_ENABLED=0`, `-trimpath`, `-buildvcs=false`, `GOAMD64=v1`,
`-buildid=`, fixed version string) and writes `SHA256SUMS`. CI builds it on **ubuntu-24.04
and ubuntu-22.04**, from different checkout paths, without a build cache, and compares the
sums; the Windows job builds `halyardd.exe` and `halyard.exe` the same way on Windows and
they are compared with the Linux rebuild. Result: identical.

**Limits.** Same Go toolchain version and the same hosting provider; not yet rebuilt by an
unrelated party. The Electron app, the NSIS installer and `wireguard.dll` (downloaded, pinned
by SHA-256) are **not** reproducible. Nothing is Authenticode-signed (a certificate costs
money): Windows shows the publisher as unknown, and users must verify downloads with the
release manifest instead (`halyard verify-release`).

## P9 Home network check

`deploy/check-home-network.sh` sorts every result into **confirmed**, **possible**,
**unavailable** (could not be determined; never guessed) and **for you to check**. It reads
only: public IPv4 and IPv6 (two public "what is my IP" services), the machine's addresses and
default route, CGNAT (100.64.0.0/10 on the machine or the router, router address different
from the public one), UPnP status and the router's current port forwards (non-Halyard
forwards flagged), the router's admin page on the LAN (with a reminder to turn off remote
administration), IPv6 exposure without NAT and IPv6 listeners, listening services, the local
firewall's input policy, and the dynamic-DNS name's A and AAAA records. The router is only
ever asked for status and lists (`upnpc -s`, `upnpc -l`); the test asserts that.

`tests/home-network-check.sh` runs it against nine simulated networks (34 checks). **Not
tested on real routers or ISPs.**

## F1 to F26 notes

- **F1** The control plane's resolved addresses are saved (`control-addrs.json`) and used by
  the first block after a start; servers of a genuine but expired list stay reachable through
  the block (never used to connect).
- **F4** Lists may claim at most 30 days, checked against their own times; clients refuse a
  list dated more than a day ahead and treat one from the future as stale; serials are at
  least the Unix time in ms; a list whose serial could not be saved is not signed.
- **F5** Entries in the Windows state folder not owned by SYSTEM or Administrators, and every
  link, are removed at start; the key store folder refuses a junction and is taken over by
  Administrators.
- **F6 to F9** Low severity, not fixed in this round. F9 needs per-process rules (Linux
  `skuid`, Windows service SIDs in the block rules); the kill switch would otherwise block
  the service's own control-plane requests.
- **F12** A 16-byte answer to a 16-byte probe, at most 50/s per address and 2000/s in total.
- **F18 to F26** came from the second review of the round-3 changes and from the
  persistence VM. F18 was a real deployment bug: every node provisioned with the previous
  unit file on a kernel-WireGuard host would have failed to start its agent.
- **Upgrade compatibility (not a weakness, a deployment note):** node agents older than
  this round get "nonce required" from the control plane and keep their last peers; new
  agents refuse to start without `leaseKeys`. Upgrade the control plane and every node
  together.
- **F14** The chain detects edits by anyone who does not recompute it. Keying it with the
  pepper only helps against someone who can write the store but not read the pepper; on the
  supported setups both live on the same machine under the same account, so it was not done.
  Ship the audit log off the machine if it must survive a compromised host.

## Round 2 items still open

| Item | Final status |
| --- | --- |
| R2-04 key store wiped by an administrator | Cannot realistically be eliminated (an administrator owns the machine) |
| R2-05 Windows before BFE starts | Cannot realistically be eliminated by Halyard (see P6) |
| R2-25/R2-29 servers not RAM-only or diskless | Partially mitigated (reduced persistence; keys on disk) |
| R2-26 permanent tunnel addresses | Fixed and tested (P3) |
| R2-27 diagnostics contents | Fixed and tested (F10) |
| R2-28 node keeps peers while cut off | Fixed and tested (P4) |
| R2-30 no Authenticode signature | Unresolved (needs a paid certificate) |
| Independent audit | Unresolved (none has taken place) |

## Final status table

| Status | Items |
| --- | --- |
| Fixed and tested | P2, P3, P4, P7 (store, trust store, admin), P8 (Go binaries), P9 (logic), F1, F2, F3, F4, F10, F11, F13, F15, F16, F17, F18, F20, F22, F23, F25, F26, R2-26, R2-27, R2-28 |
| Fixed but not fully tested | P5 (no reboot or power loss), F5 and F21 (Windows planted files), F19 (not run as a standard user) |
| Partially mitigated | P1 (Halyard clean of high/critical; build-time moderates accepted; default-branch alerts are other projects'), P6 (reboot procedure written, not run), F12, F24, R2-25/R2-29 |
| Unresolved | F6, F7, F8, F9, F14, R2-30 (Authenticode), independent audit |
| Cannot realistically be eliminated | Traffic before BFE starts on Windows (by Halyard); an administrator/root on the client or server; immediate revocation on a node cut off from the control plane (bounded to one lease instead); the operator linking an account's keys across rotations |
