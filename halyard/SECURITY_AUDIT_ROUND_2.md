# Security review, round 2

This is an **internal** review by the developers (with an AI-assisted second reader). It is
**not** an independent audit, and no independent audit of Halyard has taken place. Every
status below is backed by code in this repository and, where it says so, by a test that
runs in CI or locally. Where something is not done, it says so.

Status words:

- **implemented**: the code exists.
- **automated-tested**: a unit, end-to-end or CI test exercises it and passes.
- **manually-tested**: a person ran it and looked; named where it applies.
- **independently-audited**: nothing is. This column stays empty until a third party
  reviews it.
- **not implemented**, **known limitation**: as written.

## Summary

| # | Severity | Component | Finding | Status |
| --- | --- | --- | --- | --- |
| R2-01 | Critical | home setup, trust | Root signing key generated and kept on the internet-facing home server | implemented, automated-tested |
| R2-02 | High | trust chain | Certificate did not cover every claim shown to users (country name, provider, coordinates) | implemented, automated-tested |
| R2-03 | High | trust chain | No certificate expiry, serials, revocation or root rotation; old certificates replayable | implemented, automated-tested |
| R2-04 | High | client, rollback | Older signed list accepted after a restart or a deleted cache | implemented, automated-tested; known limitation (key store wiped) |
| R2-05 | High | Windows kill switch | Block removed when the service stopped, crashed or the machine rebooted | implemented, automated-tested (CI Windows); known limitation (before BFE starts) |
| R2-06 | High | node firewall | Clients could reach the home LAN over IPv6 (on-link global prefixes) | implemented, automated-tested (ruleset) |
| R2-07 | Medium-High | Linux client firewall | Input chain accepted everything from the tunnel interface | implemented, automated-tested |
| R2-08 | Medium-High | client IPC | Any local user in the `halyard` group could weaken protection | implemented (opt-in lock), automated-tested |
| R2-09 | Medium | Linux kill switch | Forwarded traffic (containers, VMs) not blocked | implemented, automated-tested (ruleset) |
| R2-10 | Medium | control plane | Disabled node kept receiving peers | implemented, automated-tested |
| R2-11 | Medium | control plane | Stolen node token could change a node's WireGuard key (move the server) | implemented, automated-tested (unit and e2e) |
| R2-12 | Medium | client | Expired list kept in use forever when refresh failed (freeze attack) | implemented, automated-tested |
| R2-13 | Medium | control plane | Rate limiter keyed per full IPv6 address, unbounded table, O(n) sweep | implemented, automated-tested |
| R2-14 | Medium | client restart | Protection removed before re-blocking on service start; "always" unblocked on shutdown | implemented, automated-tested |
| R2-15 | Medium-Low | Windows IPC | Named-pipe squatting while the service is stopped | implemented for the CLI; known limitation (desktop app) |
| R2-16 | Low-Medium | client settings | Excluded ranges accepted `/0` and tunnel ranges | implemented, automated-tested |
| R2-17 | Low | admin tools | Secrets on command lines (visible in `ps`) | implemented |
| R2-18 | Low | node firewall | Clients could reach the node's SSH port through the tunnel | implemented |
| R2-19 | Low | CI supply chain | Actions pinned by tag, tools by `@latest`, gitleaks unverified | implemented |
| R2-20 | Low | admin login | Shared per-address bucket; no per-name lockout | implemented, automated-tested |
| R2-21 | Low | Windows state folder | Folder pre-created by a user (owner, junction) | implemented, automated-tested (CI Windows, as administrator) |
| R2-22 | Low | client | Custom CA allowed a plain `http://` control plane URL | implemented, automated-tested |
| R2-23 | Low | node | Tentative IPv6 tunnel address made the node resolver fail at start (CI flake) | implemented, automated-tested (e2e) |
| R2-24 | Info | releases | No release signature or downgrade protection | implemented, automated-tested |
| R2-25 | Info | servers | Core dumps and swap could write keys or addresses to disk | implemented (opt-in profile); known limitation |
| R2-26 | Info | peer feed | Permanent tunnel addresses link a device's keys across rotation and nodes | known limitation |
| R2-27 | Info | diagnostics | Diagnostics bundle contains server addresses | known limitation (by design, user-initiated) |
| R2-28 | Info | node | Node keeps its last peer set while the control plane is unreachable | known limitation |
| R2-29 | Info | servers | Not RAM-only; persistence only reduced | known limitation |
| R2-30 | Info | windows | Installer and binaries not Authenticode-signed | not implemented (costs money) |
| R2-31 | Medium | Windows recovery | `halyardd recover` removed the persistent filters but a running service set to "Always" kept its own block: the user stayed offline (found by the CI smoke test, which hung the runner) | implemented, automated-tested (CI Windows) |

## Findings

Each entry: root cause, what an attacker needs, exposure, the change, how it is verified.

### R2-01 Root key on the home server (Critical)

- **Root cause:** `home-server.sh` created the certificate root key on the server it
  certified, so the key was exactly as exposed as the control plane.
- **Attacker capability:** remote code execution or root on the home server.
- **Exposure:** every client pinning that root would trust servers the attacker invents.
- **Solution:** new `halyard-root` tool for an offline machine. It refuses to run where
  Halyard server files exist and never uses the network. Requests and certificates move as
  files. `home-server.sh` now revokes an existing on-server root (`revoke-root`, a signed
  self-revocation clients honour permanently), shreds it and requires `--root-pub` from an
  offline root.
- **Verification:** `tests/offline-tools.sh` (refuses on a server, signs, revokes,
  self-revokes a root); e2e "the root private key is on no online machine";
  `internal/serverlist` tests for a revoked root.

### R2-02 Claims outside the certificate (High)

- **Root cause:** certificate v1 covered ID, key, country and hosting type, not the
  country name, city, provider or coordinates the app displays.
- **Attacker capability:** control of the control plane (list signing key).
- **Exposure:** a server shown as somewhere it is not, under a valid certificate.
- **Solution:** certificate v2: a signed JSON blob with domain separation
  (`halyard-node-cert-v2`) covering every displayed claim plus `locationBasis`
  (operator, provider, independent, unknown) and the diskless claim. A list entry that
  differs from its certificate is dropped.
- **Verification:** `internal/serverlist` tests; e2e "a server relabelled by the control
  plane ... is refused"; desktop test "no unverified claim is presented as verified".

### R2-03 No revocation, rotation or replay protection (High)

- **Solution:** certificates have a serial (unique, increasing per root) and an expiry
  (365 days default). A signed revocation list per root (monotonic number, 90-day expiry)
  revokes serials, sets `nodeMinSerial` per server (re-certifying a server supersedes all
  its older certificates) or revokes the root. Clients store the highest list serial,
  revocation number and per-server certificate serial in the protected key store. Several
  roots can be pinned for a rotation.
- **Verification:** `internal/serverlist/trust_test.go`, `internal/daemon/list_test.go`;
  e2e "a revoked server certificate is refused", "re-certified with a new serial, the
  server is accepted again", "replaying the revoked certificate does not bring it back".

### R2-04 List rollback (High)

- **Root cause:** the "never older" check compared only with the list in memory.
- **Solution:** high-water marks in the key store (DPAPI on Windows, a `0600` file on
  Linux); a refused list leaves them unchanged.
- **Verification:** `TestListRollbackScenarios` (replay, lower serial with newer time,
  restart, deleted cache, restored cache backup, expired list on a fresh install).
- **Known limitation:** an administrator who wipes the key store too can make the client
  accept a list that is still unexpired (at most 6 hours old). This is tested as documented
  behaviour.

### R2-05 Windows kill switch did not survive the service (High)

- **Root cause:** WFP filters were in a dynamic session tied to the service process.
- **Solution:** with "Always", `internal/wfpguard` (adapted from wireguard-windows, MIT)
  installs a persistent provider, sublayer and filters: block everything except loopback,
  DHCP, neighbour discovery and the two Halyard services (by service SID). The tunnel
  adapter is permitted while connected. Filters stay through stop, crash and reboot and are
  restored by Windows when the Base Filtering Engine starts. Recovery without lockout:
  change the setting, `halyardd.exe recover` (administrator, works offline and with the
  service stopped), or uninstall (removes the filters). The service depends on BFE.
- **Verification:** CI Windows job on a GitHub-hosted runner: filters present
  (`netsh wfp show filters`), `pktmon` capture shows no packet to 1.1.1.1 while blocked
  (with a control capture while unblocked), block holds after `Stop-Service` and after
  killing the process, `recover` restores connectivity, restart re-applies, turning the
  setting off and uninstalling remove every filter. Unit test of the service-SID
  derivation. `desktop/resources/RECOVERY.txt` tells users the steps.
- **Known limitation:** nothing is filtered between power-on and BFE start (WFP boot-time
  filters are not used: they cannot exempt the services and would risk a permanent lockout
  on a failed update). A reboot is not exercised in CI. Default route and DNS changes made
  by other software while blocked are irrelevant to the block but are not tested.

### R2-06 Home LAN reachable over IPv6 (High)

- **Solution:** node keeps `onlink4`/`onlink6` sets from the routing table; the forward
  chain drops client traffic to them.
- **Verification:** ruleset reviewed in `deploy/provision-node.sh`; e2e has no second LAN,
  so this is checked by rule shape, not by traffic.

### R2-07 Linux client accepted all tunnel input (Medium-High)

- **Solution:** only established/related packets from `halyard0`; a counter-and-drop rule
  tagged `halyard-tunnel-inbound`.
- **Verification:** `TestRulesetShape`, `TestRulesetSyntax` (`nft -c` as root).

### R2-08 Local users could weaken protection (Medium-High)

- **Solution:** opt-in "Lock protection". Weakening changes need an administrator,
  decided from the peer's credentials (`SO_PEERCRED` uid 0; on Windows the pipe client's
  token is elevated or SYSTEM), never from request content. Error 403.
- **Verification:** `TestProtectionLock`.

### R2-09 Forwarded traffic escaped the Linux kill switch (Medium)

- **Solution:** a forward chain in both the protection and block tables.
- **Verification:** `TestRulesetShape`.

### R2-10, R2-11 Node API after disable; key change by token (Medium)

- **Solution:** a disabled node gets 403 on its peer feed and its agent drops all peers
  on 401/403. A heartbeat with a key other than the enrolled one disables the node
  (audit `node.key_changed_disabled`) and invalidates the cached list.
- **Verification:** `TestHeartbeatKeyChangeDisablesNode`, `TestSyncDropsPeersWhenCutOff`;
  e2e "a heartbeat with a different key disables the node", "a disabled node gets no
  peers", "a server invented by the control plane ... is refused".

### R2-12 Expired list used forever (Medium)

- **Solution:** a cached list is used for at most 72 hours past its expiry when the control
  plane cannot be reached; after that connecting fails with an explicit error.
- **Verification:** `TestExpiredListNotUsedForever`.

### R2-13 Rate limiter (Medium)

- **Solution:** IPv6 grouped by /64; bounded table (new buckets refused when full of
  active clients); sweep at most once a minute; node request bodies read before the store
  lock.
- **Verification:** `TestLimitKey`, `TestLimiterBounded`,
  `TestNodeRequestDoesNotHoldLockWhileReading`.

### R2-14 Restart gap (Medium)

- **Solution:** on start, block (cached addresses only), then clear crash state, then
  block again; on shutdown with "always" keep the block. `halyardd recover` removes it.
- **Verification:** `TestStartBlocksBeforeClearingCrashState`,
  `TestShutdownKeepsBlockWithAlways`; e2e "after the daemon is killed (-9), traffic stays
  blocked".

### R2-15 Pipe squatting (Medium-Low)

- **Root cause:** while the service is stopped, any user can create `\\.\pipe\halyard`.
- **Solution:** `halyard.exe` checks that the pipe's server process is SYSTEM or an
  elevated administrator. The service fails to start rather than share the name.
- **Known limitation:** the desktop app (Node) cannot query the pipe's server process and
  does not check. A squatter could show it a fake status while the service is stopped.

### R2-16 to R2-23

- R2-16: exclude ranges must be at least /8 (IPv4) or /16 (IPv6) and not overlap tunnel
  ranges (`TestExcludeLimits`).
- R2-17: `halyard-admin` passes values to Python on stdin and the session header from a
  file (`-H @file`); `home-server.sh` likewise.
- R2-18: node input allows SSH only from outside `wg0`.
- R2-19: actions pinned by commit SHA, Go tools by version, gitleaks by SHA-256; Windows
  job read-only; attestation in a separate job that runs no build code; CycloneDX SBOM.
- R2-20: per-name login lockout (burst 3, then one try per 3 minutes); unknown and locked
  names answer the same; TOTP is checked only after the token matches so a wrong attempt
  cannot burn a valid code (`TestAdminLoginLockoutPerName`).
- R2-21: state folder refused if it is a junction; owner set to Administrators with the
  protected ACL (`TestSecureStateDirTakesOwnership`, Windows CI as administrator).
- R2-22: control plane URL must be https whatever the CA (`TestControlURLNeedsTLS`).
- R2-23: IPv6 tunnel addresses added with `IFA_F_NODAD` (e2e "node 1 brought up
  WireGuard").

### R2-31 Recovery left the service's own block in place (Medium)

- **Root cause:** with "Always", two blocks exist: the persistent filters and the running
  service's dynamic session. `recover` removed only the first.
- **Attacker capability:** none; a lockout risk for the user (no permanent lockout:
  stopping the service or uninstalling also worked).
- **Solution:** `recover` stops the service (and its tunnel service) before removing the
  filters; the CI recovery paths do the same.
- **Verification:** CI smoke test runs `recover` with the service running and checks the
  service is stopped and the network is back.

### R2-24 Releases (Info)

- **Solution:** `halyard-root release-init` makes a separate offline release key;
  `release-sign` signs a manifest of SHA-256 hashes (domain `halyard-release-v1`) and
  refuses a version not newer than the last it signed. `halyard verify-release` checks
  key, product, version order and every file hash. The Windows installer refuses a
  downgrade unless `HALYARD_ALLOW_DOWNGRADE=1`. There are no automatic updates.
- **What each check proves:** a checksum proves the file matches a list, nothing about who
  made the list. The Sigstore provenance attestation proves this repository's workflow
  built it from a given commit. The offline release signature proves the operator approved
  this exact build. Authenticode (not available, costs money) would make Windows itself
  recognise the publisher. Reproducible builds would let anyone rebuild and compare; not
  verified.
- **Verification:** `internal/release` tests, `tests/offline-tools.sh`.

### R2-25 to R2-30 Limitations

- R2-25, R2-29: `LimitCORE=0` on the services; `provision-node.sh --reduce-persistence`
  turns off swap and core dumps and puts `/tmp`, `/var/tmp` on tmpfs; journald is in RAM.
  `halyard-persistence-report` shows what remains. The OS, the node's WireGuard key and
  token are on disk. **No Halyard server is RAM-only** and the app says so: a "diskless"
  claim is shown as "declared by the operator (not verified)".
- R2-26: tunnel addresses are derived per device and stay across key rotations, so a node
  operator can link a device's old and new keys. Not changed: renumbering on rotation would
  break active sessions.
- R2-27: the diagnostics view the user can copy contains the status (current server and
  its address), the settings (including any excluded ranges) and, only if the user turned
  diagnostics on, the last 200 log lines kept in memory. No keys, account number or device
  public key. Halyard never sends it anywhere.
- R2-28: a node that cannot reach the control plane keeps its last peers (so users stay
  connected during an outage); revocations reach it when it syncs again or when its agent
  stops.
- R2-30: unsigned Windows binaries trigger SmartScreen; verify with the release signature
  and `SHA256SUMS.txt`.

## Logging inventory

| Component | What is logged | Never logged | How checked |
| --- | --- | --- | --- |
| Client service | state changes, errors, server IDs | private keys, account number, DNS queries, destinations | e2e "client logs contain no private key", "no queried domain name in any ... log" |
| Control plane | start-up, admin audit log (hash-chained) | client IPs (no access log; Go error log discarded), DNS | e2e "control plane log has no client IP address (even after a TLS error)" |
| Node agent | sync errors, peer counts | client IPs, destinations, DNS queries | e2e "VPN server logs contain no client IP address", domain-name check |
| Unbound on nodes | nothing (`verbosity: 0`, `log-queries: no`, `log-replies: no`, no logfile) | queries, replies | config in `deploy/provision-node.sh` |
| journald on nodes | RAM only, capped | | `halyard-persistence-report` |

## Recorded test results

CI run 47721066367 (GitHub Actions, commit 4fc5ff4, 7 December 2026):

- Linux: unit tests with the race detector, vet, staticcheck, gosec, govulncheck,
  gitleaks, npm audit: pass. End-to-end: 76 passed, 0 failed, IPv6 included.
  `tests/offline-tools.sh`: 21 passed (the check that `halyard-root` refuses to run on a
  server needs root and is skipped there; it passes locally as root, 22 of 22).
- Windows (GitHub-hosted runner): unit tests including the WFP guard; smoke test:
  state folder ACL; "Always" blocks traffic with 24 persistent WFP filter entries; a
  `pktmon` capture saw 14 packet lines to 1.1.1.1 while online and none while blocked;
  the block holds after `Stop-Service` and after killing the process; `halyardd recover`
  with the service running lifts the block and removes the filters; the block is
  re-applied at service start; turning "Always" off removes the filters; uninstalling with
  "Always" on removes the service, the block and the filters. Not tested: a reboot.

Local end-to-end run (development VM, no IPv6 kernel): 74 passed, 0 failed.

## Status table

| Area | implemented | automated-tested | manually-tested | independently-audited |
| --- | --- | --- | --- | --- |
| Offline root, cert v2, revocation, root rotation, migration | yes | yes | no | no |
| Honest verification labels | yes | yes (desktop static test) | no | no |
| Windows persistent kill switch | yes | yes (CI runner, no reboot) | no | no |
| Windows coverage before BFE starts | not implemented | | | |
| Rollback protection | yes | yes | no | no |
| Logging surface | yes | yes (e2e log greps) | no | no |
| Reduced persistence on servers | yes (opt-in) | report script runs; profile not run in CI | no | no |
| RAM-only servers | not implemented | | | |
| Compromise boundaries (control plane, node token, root) | yes | yes (unit and e2e) | no | no |
| Release signing and downgrade refusal | yes | yes | no | no |
| Authenticode signing | not implemented | | | |
| Reproducible builds | not implemented | | | |
| Desktop app pipe-server check | not implemented | | | |
| Home network exposure check | yes (`deploy/check-home-network.sh`) | no | ran in a VM | no |
| Multihop | yes | yes (e2e: exit sees entry only, no leaks) | no | no |
