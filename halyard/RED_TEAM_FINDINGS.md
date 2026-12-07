# Red team findings ("Black Ice", December 2026)

This is an **internal** assessment. It was done by AI agents working on the owner's behalf
on the code at commit `867e201` and the fixes that followed. It is **not** an independent
audit, and nothing here means Halyard cannot be attacked. The attack surface is described
in [RED_TEAM_ATTACK_SURFACE.md](RED_TEAM_ATTACK_SURFACE.md). The overall result is in
[SECURITY_AUDIT_FINAL.md](SECURITY_AUDIT_FINAL.md), and a plain-language summary is in
[RED_TEAM_EXECUTIVE_SUMMARY.md](RED_TEAM_EXECUTIVE_SUMMARY.md).

## How this was done

The assessment had three phases:

1. Seven review teams each took one area and worked from the code, not the documentation:
   - A: control plane
   - B: cryptography and trust
   - C and C2: Windows client and Electron
   - D: Linux client, node and network
   - E: admin roles (merged with A)
   - F: privacy and surveillance
   - G: supply chain and CI

   Each team wrote proof-of-concept tests in a scratch copy of the repository and ran them
   against the unmodified code.
2. Fixes were made in separate copies of the repository, then merged. Each fix has a
   regression test that asserts the secure behaviour. Where it was practical, the test was
   also run against the old code to confirm that it fails there.
3. Team H, a separate agent, then tried to break the fixes. Its results are under
   [Fix review (team H)](#fix-review-team-h).

### Evidence status

Every finding has one of these evidence statuses:

- **Confirmed and reproduced:** a PoC ran and showed the problem.
- **Confirmed by code inspection:** the code shows the problem, but nothing was run, for
  example because it is Windows-only and this lab runs Linux.
- **Strongly suspected**, **Theoretical**, **False positive** or **Unable to verify**.

### Where tests ran

- **namespace:** Linux network namespaces with real nftables, WireGuard and Unbound.
- **unit:** Go or Node unit tests.
- **Windows CI:** a GitHub-hosted Windows runner.
- **VM:** the CI virtual-machine job.
- **not run:** nothing executed.

No physical Windows PC, real router or real IPv6 network was available.

### Finding format

HIGH and MEDIUM findings use the full format. LOW and INFO findings are in compact tables
with the same information.

## Contents

- [Attack chains](#attack-chains)
- [HIGH](#high)
- [MEDIUM](#medium)
- [LOW](#low)
- [INFORMATIONAL](#informational)
- [False positives](#false-positives)
- [Fix review (team H)](#fix-review-team-h)
- [Results by attacker position](#results-by-attacker-position)

## Attack chains

**AC-1: compromised home node takes down the whole network** (A-5 + peer leases).

- **Steps:**
  1. The attacker steals one dynamic-address node's token, for example from a seized home
     server.
  2. They flood heartbeats that alternate between two addresses.
  3. Every heartbeat rewrote and fsync'ed the whole store under the global lock.
  4. Other nodes could not renew their 10-minute peer leases.
  5. After 10 minutes, every node dropped every peer.
- **Status:** Confirmed and reproduced, first stage (unit). The lease expiry that follows
  is designed behaviour.
- **Fixed:**
  - Node endpoints are rate-limited per token.
  - An address change is accepted at most once per 5 minutes.
  - Repeated audit events are collapsed.

**AC-2: compromised control plane intercepts a user's return traffic** (A-10 + A-11).

- **Steps:**
  1. The control plane lists its own key with the victim's tunnel /32 in a node's peer
     feed.
  2. WireGuard moves the /32 to the last peer configured.
  3. The honest node re-encrypts the victim's return traffic to the attacker.
- **Status:** Confirmed by code inspection, plus a PoC with the fake WireGuard client
  (unit). The kernel behaviour was inferred, not run.
- **Fixed:** nodes refuse the whole feed if it holds a foreign, wide or duplicate address,
  or a duplicate key.
- **Still open:** server endpoints are not in the root-signed certificate (A-11), so a
  compromised control plane can still point clients at a relay. A relay learns the user's
  IP address and traffic timing, but it cannot decrypt anything.

**AC-3: stolen root key that cannot be revoked** (B-1 + B-2 / A-2).

- **Steps:**
  1. The thief publishes an ordinary revocation list numbered MaxUint64. Clients kept the
     highest number, so the owner's self-revocation (number 2^62) was ignored.
  2. On the control plane, an unsigned blob with a huge number blocked every genuine list,
     and the self-revocation with them.
- **Status:** Confirmed and reproduced (unit).
- **Fixed:**
  - Clients honour a self-revocation whatever its number.
  - The control plane verifies uploads against `-roots` when they are configured, always
    stores a self-revocation, and never lets an ordinary list replace one.

**AC-4: one stolen list key freezes every client** (A-1 / B-4).

- **Steps:**
  1. The attacker signs one list with serial 2^64−1.
  2. Every client refused all later lists as rollbacks.
  3. This held even after recovery and rotation of the list key.
- **Status:** Confirmed and reproduced (unit).
- **Fixed:** a list whose serial is more than 24 hours ahead of its own date is refused.
- **Residual:** a list dated up to 24 hours in the future is still accepted and holds
  clients on it for at most 24 hours.

**AC-5: route injection on a hostile Wi-Fi with the kill switch off** (D-2 + D-12).

- **Steps:**
  1. A rogue DHCP server pushes 0.0.0.0/1 and 128.0.0.0/1 (option 121).
  2. These routes beat the tunnel's routing rule.
  3. With the kill switch off, all IPv4 left in cleartext.
- **Status:** Confirmed and reproduced (namespace).
- **Fixed:** while connected, IPv4 that leaves outside the tunnel is dropped even with the
  kill switch off. This was verified in a namespace: 5 of 5 packets leaked before, 0 of 5
  after.

**AC-6: unprivileged Windows user redirects every user's traffic** (C-1 + C-5, and C-2
fixed earlier).

- **Steps:**
  1. The user creates `C:\ProgramData\Halyard` before Halyard is installed.
  2. The elevated installer copies `halyard.json` into it.
  3. The copy is owned by Administrators but still writable by that user.
  4. The service trusted any file that Administrators own.
- **Status:** Confirmed by code inspection (Windows, not run here).
- **Fixed:**
  - The service writes the file (`install-config`) only after securing the folder.
  - Trust now requires that nobody else can write the file.
  - The Windows smoke test checks the resulting ACL.

## HIGH

### A-1: one signed list can permanently stop clients accepting new lists
- **Severity:** HIGH (availability; permanent and network-wide)
- **Evidence:** Confirmed and reproduced (unit)
- **Affected component:** `internal/serverlist/trust.go` `CheckFresh`; client daemon
- **Attacker position:** compromised control plane, or a leaked list key held for minutes
- **Required conditions:** one signed list with a huge serial reaches clients
- **Security property:** availability; recovery after compromise
- **Root cause:** the rollback floor had no upper bound and was never reset
- **Impact:**
  - Every client ran on the poisoned list until it expired, up to 30 days plus 72 hours.
  - After that, clients could not connect at all.
  - Each device needed its key store wiped by hand.
- **Evidence:** PoC `TestPoC_SerialPoisoningBricksClients` (team A); `TestTeamB_MaxSerialFreezesClient` (team B)
- **Other weaknesses required:** none
- **Fix:** refuse a list whose serial is more than 24 hours (in ms) ahead of its `GeneratedAt`
- **Regression test:** `TestImplausibleSerialRefused` (fails on the old code)
- **Remaining limitations:**
  - A list dated up to 24 hours ahead still holds clients on it for that long.
  - A client poisoned before this fix needs its key store cleared. No such client exists
    outside tests.

### C2-3: every connection on Windows failed (tunnel folder never created)
- **Severity:** HIGH as a functional defect. As a security matter it fails closed (INFO).
- **Evidence:** Confirmed by code inspection of the vendored wireguard-windows v1.1.1 library
- **Affected component:** `internal/tunnel/windows.go` `New`
- **Attacker position:** none
- **Required conditions:** any Windows connection attempt
- **Security property:** availability. The product's main function did not work on Windows.
- **Root cause:** `conf.PresetRootDirectory` skips the library's own folder creation, and
  `tunnelConfigurationsDirectory` only creates `<root>\Configurations` with `os.Mkdir`.
- **Impact:**
  - Saving the tunnel configuration failed, so no Windows connection could come up.
  - CI installs the app and tests the kill switch, but never connects, so it did not show
    the failure.
- **Evidence:** library source `conf/path_windows.go:23-37`
- **Other weaknesses required:** none
- **Fix:**
  - The service creates `<state>\tunnel` with a protected SYSTEM/Administrators-only ACL.
  - It deletes the tunnel log (`log.bin`) at start-up and after each disconnect, which also
    covers F-7.
- **Regression test:** `TestTunnelConfigSavesInFreshStateDir` (Windows CI)
- **Remaining limitations:**
  - A real Windows connection has still not been verified end to end, because CI does not
    connect.
  - The README now says so.

## MEDIUM

### A-2: unsigned "revocation list" blocks genuine ones
- **Severity:** MEDIUM
- **Evidence:** Confirmed and reproduced (unit)
- **Affected component:** `internal/control/api.go` `adminPutRevocations`
- **Attacker position:** malicious or careless operator; no key needed
- **Required conditions:** admin API access
- **Security property:** revocation integrity
- **Root cause:** lists were ordered by an unverified `Number`
- **Impact:**
  - Clients never received a new genuine list.
  - Revoked certificates stayed trusted until the cached list expired.
  - New installs dropped every certified server.
- **Evidence:** `TestPoC_ForgedRevocationBlocksGenuine`; `TestTeamB_UnsignedCRLWedgesRoot`
- **Other weaknesses required:** none
- **Fix:**
  - `halyard-control serve -roots` verifies uploads.
  - A self-revocation is always stored, and an ordinary list never replaces one.
  - Uploads are owner-only (A-9).
- **Regression test:** `TestRevocationsVerifiedWithRootKeys`, `TestSelfRevocationAlwaysStored`
- **Remaining limitations:** without `-roots`, an operator can still store an unverifiable
  blob. Clients ignore it, but it can hold back a genuine ordinary list until the owner
  replaces it.

### B-1: stolen root key blocks its own revocation
- **Severity:** MEDIUM
- **Evidence:** Confirmed and reproduced (unit)
- **Affected component:** `serverlist.ApplyTrust`
- **Attacker position:** thief of an offline root key
- **Required conditions:** the root key is stolen
- **Security property:** recovery after root compromise
- **Root cause:** the client kept the highest-numbered list, and that check ran before the
  self-revocation check
- **Impact:** the owner's revoke-root was ignored, and certificates issued with the stolen
  root stayed trusted
- **Evidence:** `TestTeamB_StolenRootBlocksSelfRevocation`
- **Other weaknesses required:** none
- **Fix:** `RootRevoked` is applied from any valid list, whatever its number
- **Regression test:** `TestRootSelfRevocationBeatsHigherNumber`
- **Remaining limitations:** clients must still receive the self-revocation through the
  control plane

### B-3: certificate serial floor kept per server, not per root
- **Severity:** MEDIUM (rated LOW–MEDIUM by team B)
- **Evidence:** Confirmed and reproduced (unit)
- **Affected component:** `TrustState.NodeSerial`
- **Attacker position:** a second pinned root that is later revoked; also routine root
  rotation
- **Required conditions:** more than one root, or a root rotation
- **Security property:** availability after root rotation or revocation
- **Root cause:** the floor was keyed by server ID, but serials restart under each root
- **Impact:**
  - After a documented root rotation, servers were refused.
  - A revoked root could poison the floor for good.
- **Evidence:** `TestTeamB_RootRotationRefusedAsReplay`, `TestTeamB_RevokedRootPoisonsNodeSerial`
- **Other weaknesses required:** none
- **Fix:** floors are keyed by `root|id`, and legacy keys are dropped
- **Regression test:** `TestNodeSerialIsPerRoot`, `TestRevokedRootCannotPoisonNodeSerial`
- **Remaining limitations:** none known

### A-3: key rotation used up the global tunnel address space
- **Severity:** MEDIUM
- **Evidence:** Confirmed and reproduced (unit)
- **Affected component:** control plane: device add and rotate
- **Attacker position:** any account holder with many source /64s
- **Required conditions:** one account, many IPv6 prefixes (free tunnel brokers provide
  them)
- **Security property:** availability
- **Root cause:**
  - Every add or rotation took a new index that was never reused.
  - The only limit was 2 per minute per IP address or /64.
- **Impact:** after an estimated 20 to 30 minutes, no user could add a device or rotate a
  key
- **Evidence:** `TestPoC_RotationExhaustsAddressSpace`
- **Other weaknesses required:** none
- **Fix:** at most 8 adds plus rotations per account per UTC day. The count is persisted.
- **Regression test:** `TestAllocationBudgetPerAccount`
- **Remaining limitations:**
  - Indices are still never reused. Many accounts, or account creation with open
    registration, could still use the space up over time. There is no alert near the
    limit.
  - Up to 16 allocations are possible across midnight.

### A-4 + F-2: rate limiter locked out new clients and kept a recoverable record of client IPs
- **Severity:** MEDIUM
- **Evidence:** Confirmed and reproduced (unit)
- **Affected component:** `internal/control/ratelimit.go`
- **Attacker position:**
  - A-4: external, with about 100,000 /64s.
  - F-2: anyone with a memory image of the control plane.
- **Required conditions:**
  - A-4: a full table.
  - F-2: a small network, where the table never fills.
- **Security property:** availability; privacy
- **Root cause:**
  - The table refused newcomers when full.
  - The sweep ran only when the table was full.
  - The salt changed only every 24 hours.
- **Impact:**
  - A-4: new installs, logins and list refreshes failed for everyone.
  - F-2: up to 24 hours of client IPv4 addresses and the endpoints they called could be
    recovered. Enumerating all of IPv4 takes about 11 core-hours.
- **Evidence:** `TestPoC_LimiterTableFullLocksOutNewClients`; `TestTeamF_LimiterRetentionAndRecovery`
- **Other weaknesses required:** none
- **Fix:**
  - Idle buckets are dropped after 10 minutes (or one full refill, whichever is longer),
    whatever the table size.
  - The salt is replaced every hour, and the table with it.
  - A full table evicts the longest-idle of 8 random buckets.
- **Regression test:** `TestLimiterForgetsIdleClients`, `TestLimiterFullTableAdmitsNewcomer`
- **Remaining limitations:**
  - Up to about an hour of recent client IPs remains recoverable from memory.
  - The TOTP lockout resets with the hourly salt, which allows about 3 extra code guesses
    per hour for someone who already holds a valid admin token.

### A-5: node endpoints had no rate limit (see AC-1)
- **Severity:** MEDIUM
- **Evidence:** Confirmed and reproduced (unit)
- **Affected component:** control plane `/v1/node/*`
- **Attacker position:** compromised node
- **Required conditions:** a dynamic-address node token
- **Security property:** availability
- **Root cause:** each address change rewrote and fsync'ed the store under the global lock,
  and the audit log was never trimmed
- **Impact:** a network-wide outage through peer-lease expiry
- **Evidence:** `TestPoC_HeartbeatAuditFlood`: 3,000 heartbeats took 19.7 s with the lock
  held, and the store grew from 2.5 KB to 891 KB
- **Other weaknesses required:** none
- **Fix:**
  - Per-token limits: heartbeat 12 per minute, peers 30 per minute.
  - At most one address change per node per 5 minutes.
  - Repeated identical audit events are collapsed.
- **Regression test:** `TestFlappingHeartbeatsBounded`
- **Remaining limitations:** the audit log is still part of `store.json`; it is not moved to
  an append-only file

### A-10: nodes applied any peer addresses in a leased feed (see AC-2)
- **Severity:** MEDIUM
- **Evidence:** Confirmed by code inspection, plus a PoC with the fake WireGuard client (unit)
- **Affected component:** `internal/node/node.go`
- **Attacker position:** compromised control plane
- **Required conditions:** the control plane is compromised
- **Security property:** the claim that the control plane never sees user traffic
- **Root cause:** no range, single-address or uniqueness checks on feed entries
- **Impact:** interception of another user's return traffic
- **Evidence:** `TestPoC_NodeAcceptsDuplicateAndWideAllowedIPs`
- **Other weaknesses required:** none
- **Fix:**
  - `checkFeed` refuses the whole feed if any entry is outside 10.64.0.0/10 or
    fd68:616c::/64, is not a /32 or /128, or uses the node's own addresses.
  - It also refuses duplicate addresses and duplicate keys.
- **Regression test:** `TestFeedWithForeignAddressRefused` (10 cases), `TestFeedOrdinaryAccepted`
- **Remaining limitations:** a compromised control plane can still drop users or add its
  own devices. It just cannot take over another device's address.

### A-11: server addresses and ports are not in the certificate
- **Severity:** MEDIUM
- **Evidence:** Confirmed by code inspection
- **Affected component:**
  - `serverlist.validFor`
  - client kill-switch allow rules
- **Attacker position:** compromised control plane (roots pinned)
- **Required conditions:** the control plane is compromised
- **Security property:** endpoint authenticity; the kill switch
- **Root cause:** the certificate binds the key and the claims, not the endpoint
- **Impact:**
  - A relay can see users' real IPs and traffic timing.
  - Previously, three TCP and UDP holes per listed server were open in the blocked state.
- **Evidence:** code at `trust.go` and `tunnel/linux.go`
- **Other weaknesses required:** none
- **Fix (partial):**
  - In the blocked state, server endpoints are allowed for UDP only, and the control plane
    for TCP only, resolved locally.
  - Windows already allowed only the service, by identity.
- **Regression test:** `TestBlockServerEndpointsUDPOnly`
- **Remaining limitations:**
  - **Not fixed:** endpoints are still not certified, so relaying is still possible. It
    cannot decrypt anything, but it can observe.
  - A UDP hole to an attacker-chosen IP and port still exists in the blocked state.

### C-1 + C-5: installer path let a user control `halyard.json` (see AC-6)
- **Severity:** MEDIUM
- **Evidence:** Confirmed by code inspection (Windows)
- **Affected component:**
  - `desktop/build/installer.nsh`
  - `cmd/halyardd/trust_windows.go`
- **Attacker position:** unprivileged local user, before installation
- **Required conditions:** the user creates the folder (or a junction) first
- **Security property:** local privilege boundary; configuration integrity
- **Root cause:**
  - The installer wrote into a folder that a user could have created.
  - Trust was based on ownership alone.
- **Impact:** that user chooses the control plane and pinned keys for every user of the
  machine
- **Evidence:** code
- **Other weaknesses required:** none
- **Fix:**
  - `halyardd install-config` secures the folder, then writes the file fresh.
  - `trustedFile` and the IPC key check require that nobody else can write.
  - `install` also secures the folder first (C2-2).
- **Regression test:**
  - `TestTrustedFileChecksWriteAccess` (Windows CI).
  - A smoke-test step checks the ACL of the installed `halyard.json`.
- **Remaining limitations:** the link check and the ACL change are separate steps by name,
  not one handle-based operation (C2-6, theoretical race)

### C2-1: PowerShell injection through a typographic quote in an imported file's name
- **Severity:** MEDIUM
- **Evidence:** Confirmed by code inspection. The generated command was shown in Node, but
  PowerShell itself was not run.
- **Affected component:** `desktop/import-config.js`
- **Attacker position:** hostile content: a config file whose name the attacker chose
- **Required conditions:** the user imports that file on Windows
- **Security property:** code execution as the user; phishing for elevation
- **Root cause:** `psQuote` doubled only the ASCII `'`, while PowerShell also treats
  U+2018 to U+201B as quotes
- **Impact:** arbitrary PowerShell as the user, just before a UAC prompt
- **Evidence:** `teamC2/poc_psquote.test.js`
- **Other weaknesses required:** none
- **Fix:**
  - The command is now fixed text, and the helper path and file name are passed in
    environment variables.
  - `psQuote` also doubles the typographic quotes.
- **Regression test:** `elevated import command keeps file names out of the script`
- **Remaining limitations:** not run against real PowerShell here

### C2-2: installer wrote through a junction before securing the folder
- **Severity:** MEDIUM
- **Evidence:** Confirmed by code inspection (Windows)
- **Affected component:** `cmd/halyardd/os_windows.go` `install`
- **Attacker position:** unprivileged local user, before the first install
- **Required conditions:** a planted folder or junction
- **Security property:** file integrity; availability
- **Root cause:** `installed-version` was read and written before the folder was secured
- **Impact:**
  - An elevated write of the version string through a junction.
  - A planted version of 99.0.0 blocked every install.
- **Evidence:** code
- **Other weaknesses required:** none
- **Fix:**
  - The folder is secured and cleaned first.
  - Only an `installed-version` that only admins can write is trusted.
- **Regression test:** covered by the existing `TestSecureStateDirTakesOwnership` and
  `TestRemoveUntrustedPlantedEntries` (Windows CI). There is no installer-level test.
- **Remaining limitations:** C2-6 race (theoretical)

### D-1: home-node clients could reach the home router and other home subnets
- **Severity:** MEDIUM (home deployments)
- **Evidence:** Confirmed and reproduced for IPv4 (namespace). IPv6 by code inspection only;
  no IPv6 in the lab.
- **Affected component:**
  - `deploy/provision-node.sh` forward chain
  - `internal/node/node.go`
- **Attacker position:** connected VPN client
- **Required conditions:** a home node
- **Security property:** isolation of the home network
- **Root cause:** a deny-list that left out the router's WAN address and sibling IPv6
  prefixes
- **Impact:** access to the router's admin interface, SSH, UPnP and port forwards, seen as
  coming from the trusted LAN host
- **Evidence:** `teamD/node.sh`: `dial 203.0.113.7:80 OK ... you are 192.168.1.10`
- **Other weaknesses required:** none
- **Fix:**
  - The `wan4` set is always filled on home nodes, and forwarded client traffic to it is
    dropped.
  - The /56 around each global IPv6 address is dropped.
  - `fib daddr type local` is dropped as a backstop.
- **Regression test:**
  - `TestHomePrefixes6`, `TestProvisionScriptRules`.
  - Namespace check 9/9; the old ruleset fails 4 of 9.
- **Remaining limitations:**
  - After a WAN address change, the new address is reachable for up to 5 minutes plus the
    DDNS delay.
  - IPv6 behaviour has not been run.

### D-2: kill switch "off": route injection pulled IPv4 out of the tunnel (see AC-5)
- **Severity:** MEDIUM
- **Evidence:** Confirmed and reproduced (namespace)
- **Affected component:** `internal/tunnel/linux.go`
- **Attacker position:** LAN attacker (rogue DHCP)
- **Required conditions:** the kill switch is off
- **Security property:** tunnel integrity
- **Root cause:** `suppress_prefixlength 0` defers to more specific main-table routes, and
  there was no IPv4 drop rule
- **Impact:** all IPv4 traffic sent in cleartext on the LAN
- **Evidence:** `teamD/tv.sh`; the fix agent's `tv.sh`
- **Other weaknesses required:** none
- **Fix:** while connected with a full IPv4 tunnel, `meta nfproto ipv4 drop` comes after the
  loopback, tunnel, WireGuard, DHCP, LAN and Exclude exceptions
- **Regression test:**
  - `TestNoKillSwitchStillDropsRouteLeaks`.
  - Namespace check: 0 of 5 packets leak; mDNS and LLMNR 0.
- **Remaining limitations:**
  - With AllowLAN on, routes pushed inside the LAN ranges still apply to those ranges.
  - Behaviour change: mDNS discovery on the LAN is blocked while connected.

### D-3: a neighbouring client could make idle clients drop their connection
- **Severity:** MEDIUM (availability)
- **Evidence:** Confirmed and reproduced (unit)
- **Affected component:** `internal/probe/probe.go`
- **Attacker position:** connected client
- **Required conditions:** the attacker is in the same tunnel /24 as the victim
- **Security property:** availability
- **Root cause:** one echo rate-limit bucket of 50 per second per /24 inside the tunnel
- **Impact:** forced reconnects and failover for up to 255 neighbours
- **Evidence:** `teamD/zz_neighbor_test.go`: the victim missed 3 of 3 checks in 3 of 4 runs
- **Other weaknesses required:** none
- **Fix:** the tunnel echo is limited per exact source address, since WireGuard
  authenticates the source
- **Regression test:** `TestTunnelEchoLimitPerAddress`
- **Remaining limitations:** none known

### D-4: the speed-test server had no timeouts and no connection cap
- **Severity:** MEDIUM (availability)
- **Evidence:** Confirmed by code inspection, partly reproduced: 5,000 slow uploads used
  132 MB
- **Affected component:** node speed-test server
- **Attacker position:** connected client
- **Required conditions:** none
- **Security property:** availability. The same process serves DNS, and if it is killed for
  lack of memory, wg0 is deleted.
- **Root cause:** only `ReadHeaderTimeout` was set
- **Impact:** a node-wide outage
- **Evidence:** `teamD/zz_idle_test.go`
- **Other weaknesses required:** none
- **Fix:**
  - Read and write timeouts of 30 s, idle timeout of 15 s.
  - At most 64 connections in total and 4 per source address.
- **Regression test:** `TestSpeedServerTimeouts`, `TestSpeedServerClosesStalledConnections`,
  `TestLimitListener`
- **Remaining limitations:** a few clients can still hold all 64 slots and block the speed
  test, but not DNS

### F-1: a node operator can link a device's key before and after rotation
- **Severity:** MEDIUM (privacy)
- **Evidence:** Confirmed and reproduced (unit)
- **Affected component:** control plane peer feed; key rotation
- **Attacker position:** node operator; anyone with a node token; a compromised node
- **Required conditions:** the attacker logs consecutive feeds
- **Security property:** unlinkability across rotations, as claimed in the old PRIVACY.md
- **Root cause:** a rotation is exactly one removal and one addition in a single revision,
  and new indices are sequential
- **Impact:** a continuous identity for the device across weekly rotations
- **Evidence:** `TestTeamF_RotationLinkableFromPeerFeed`
- **Other weaknesses required:** none
- **Fix:** **not fixed**. Batching or delaying rotations and randomising indices is a design
  change. PRIVACY.md no longer makes the claim.
- **Regression test:** none (not fixed)
- **Remaining limitations:** open

### F-4: every connection probed every server from the real IP, including the multihop exit
- **Severity:** MEDIUM (privacy)
- **Evidence:** Confirmed and reproduced (unit)
- **Affected component:** `internal/daemon` server selection
- **Attacker position:** node operators; on-path networks
- **Required conditions:** no measurement in the last 15 minutes
- **Security property:**
  - The multihop exit should not learn the user's IP address.
  - Halyard traffic should not be identifiable on the network.
- **Root cause:** `connectCandidates` probed all servers, whatever the user chose
- **Impact:**
  - The exit received the real IP about 1 s before the multihop handshake arrived, so the
    two can be linked.
  - Plaintext `HYLD` packets went to every node.
- **Evidence:** `TestTeamF_ConnectProbesEveryServer`
- **Other weaknesses required:** none
- **Fix:**
  - No probing for an explicitly chosen server, exit or entry.
  - Otherwise only the target's candidates are probed.
  - With multihop, exits are never probed.
- **Regression test:** `TestNoProbeForExplicitServer`, `TestProbeOnlyCandidates`
- **Remaining limitations:**
  - Quick connect and country targets still probe their candidates from the real IP, with
    the plaintext magic.
  - The user-started "measure latency" still probes everything.

### F-7: Windows tunnel log kept a persistent connection history
- **Severity:** MEDIUM (privacy, local forensics)
- **Evidence:** Confirmed by code inspection of the dependency; not run
- **Affected component:**
  - `internal/tunnel/windows.go`
  - wireguard-windows ringlogger
- **Attacker position:** local administrator; anyone holding the seized disk
- **Required conditions:** Windows
- **Security property:** the PRIVACY.md claims about no stored connection history
- **Root cause:** `tunnel.Run` writes `log.bin` (a 2,048-line memory-mapped file), and the
  Service Control Manager logs every tunnel service install, start and stop
- **Impact:** a timeline of tunnel start and stop times and server endpoints that survives
  reboots
- **Evidence:** library source
- **Other weaknesses required:** none
- **Fix (partial):**
  - `log.bin` is deleted after each disconnect and at start-up.
  - It now sits in a folder only SYSTEM and Administrators can open.
- **Regression test:** none on Windows. The deletion is a single `os.Remove`.
- **Remaining limitations:**
  - While connected, `log.bin` exists, and deleted file contents can be recovered from the
    disk.
  - Windows event log entries for the tunnel service are **not** removed, and are
    documented.

## LOW

| ID | Title | Evidence | Component / position | Root cause → impact | Fix / status | Test |
|---|---|---|---|---|---|---|
| A-6 | Anyone reaching the admin port could lock the owner out | Reproduced (unit) | admin API; local user, SSRF, or CSRF via an admin's browser | name lockout charged before the token check, predictable name "owner", no Content-Type check → incident response blocked | fixed: token checked first; a wrong token charges only the source address; JSON Content-Type required; loopback Host required | `TestAdminLoginWrongTokenDoesNotLockName`, `TestAdminRefusesCrossSiteRequests` |
| A-7 | Concurrent logins bypassed the lockout | Reproduced | admin API | check-then-charge race | fixed: atomic take and refund | `TestAdminLoginConcurrentAttemptsBounded` |
| A-8 | Login latency revealed admin names (80×) | Reproduced | admin API | only existing names were audited with an fsync | fixed: wrong-token failures are audited in memory without a save, for every name | covered by the A-6 tests; no timing test |
| A-9 | "owner" granted nothing beyond "operator" | Reproduced | admin roles; malicious operator | no route required owner → contradicted THREAT_MODEL and SECURITY | fixed: node token rotation, enabling nodes, key and address changes, revocation upload and account deletion are owner-only | `TestOwnerOnlyRoutes` |
| A-12 | Multihop forwards could point at LAN addresses | Code | control plane, node; operator | address checked for syntax only | fixed: node addresses must be public unicast (lab flag `-allow-private-node-addresses`) | `TestNodeAddressMustBePublic` |
| A-13 | Clients behind a node share one control-plane rate-limit bucket | Code | control plane | per-IP limits; node egress is NATed → one user can exhaust relays/accounts for the others on that node. F-10's SNAT makes all of a home node's devices share one bucket too | **open**, documented | — |
| B-2 | Control plane ordered revocation lists by unverified data | Reproduced | control plane | see A-2 | fixed with A-2 | as A-2 |
| B-5 | Root tool counters rolled back when its state was restored | Code | `halyard-root`; owner error | counters not tied to time → a reissued number is refused by clients | fixed: max(previous + 1, Unix time) | `TestCounterSurvivesRestore`, offline-tools check |
| B-6 | Multihop entry not authenticated; endpoints not certified | Code | design | see A-11 | **open**, documented | — |
| C-4 | WFP permit for the service has no address restriction | Code | Windows | by design; C2 found no route by which a user can choose an outbound destination | **false positive** as an exploitable issue; documented | — |
| C2-4 | A user could squat the IPC pipe name and keep the service down | Strongly suspected | Windows IPC; another interactive user | Listen failed and the process exited, dropping its block | fixed: the service keeps its block and retries with backoff | `TestListenIPCWaitsForSquattedPipe` (Windows CI) |
| C2-5 | Electron fuses not set | Code | desktop | defaults allow RunAsNode, NODE_OPTIONS and --inspect → any code can run under Halyard's executable (bypasses WDAC/AppLocker publisher rules); no service boundary crossed | fixed: fuses off; asar-only with integrity check; CI reads the built executable | `test/packaging.test.js`, `check-fuses.js` (Windows CI) |
| C2-6 | Folder securing checks for a link, then sets the ACL by name | Theoretical | Windows; pre-install user | time-of-check/time-of-use gap | **open**: needs a handle-based rewrite | — |
| D-5 | Unbound queried private and cloud-internal addresses | Reproduced (namespace) | node DNS; client who owns a domain | no private-address / do-not-query-address → blind DNS SSRF | fixed: both set for 10 ranges | `TestProvisionScriptRules`; `unbound-checkconf` |
| D-6 | Home `--control-port` redirect was dropped by the input chain | Reproduced (namespace) | node firewall | rule matched only `iifname != wg0` → feature broken | fixed: `ct status dnat` accept rule | namespace check |
| D-7 | Home on-link block sets refreshed only on peer changes | Code | node; ISP IPv6 prefix rotation | refresh only on the full-feed path → new home /64 reachable | fixed: refreshed on every sync | `TestOnLinkRefreshedOnRenewal` |
| D-8 | Unkeyed SSH and probe-port limits | Code | node firewall; external | global limits → anyone could starve SSH or the probe | fixed: per-source meters (per IP for SSH, per /24 and /64 for the probe) | namespace check; nft 1.0.9 only, not 1.0.2 or 1.0.6 |
| D-9 | Protection lock did not cover disconnect/logout | Code | Linux IPC | — | already fixed before this round (`222e57f`); confirmed | `TestProtectionLockCoversEveryRoute` |
| D-10 | Linux "Always" kill switch does not survive a reboot | Code | Linux client | no early-boot unit | **open**; README corrected | — |
| D-11 | Node agent runs as root with limited sandboxing | Code | node | hardening | partly fixed: address families, namespaces, kernel tunables/logs, UMask; still root | `systemd-analyze security` 4.2; VM job |
| F-3 | Live per-node load published without authentication | Reproduced | `/v1/relays` | 20 s resolution → a home user's traffic volume and timing | fixed: rounded to 25 %, 0 for home nodes | `TestPublishedLoadCoarse` |
| F-5 | The control plane alone can tell when and where an account connects | Code | client ↔ control plane | rotation at connect time from the real IP; peer count +1 | **open**, documented | — |
| F-6 | Diagnostic log could contain the device public key and IPs | Reproduced | client diagnostics | `*url.Error` quotes the URL | fixed: URLs, keys and IPs redacted; servers and connect time removed from the bundle | `TestDiagnosticLogRedactsControlPlaneErrors`, `TestRedactLogKeepsHarmlessText` |
| F-8 | Windows notifications kept a city and time history | Code | desktop | location in the text | fixed: generic text | `test/notifications.test.js` |
| F-9 | `store.json` recorded the time of the last list fetch to the millisecond | Code | control plane disk | rewritten on every list regeneration | fixed: saved only with other writes or hourly | `TestListRegenerationDoesNotRewriteStore` |
| F-10 | Home: the co-located control plane saw tunnel source addresses | Code | home node | redirect kept the source | fixed: SNAT to the gateway | namespace check |
| F-11 | Control-plane hostname sent in plaintext DNS and TLS SNI | Code | client | system resolver, TLS SNI | **open**, documented | — |
| G-1 | Pull-request and branch artifacts shared the release artifact's name | Code | CI | — | fixed: PR builds named `UNTRUSTED-pull-request-build`, with no stand-alone installer | workflow |
| G-2 | Attestation not gated on reproducibility; an empty hash compared as equal | Code | CI | — | fixed: `attest` needs `reproducible`; empty hashes fail | workflow |
| G-3 | Release manifests exist only as an offline tool; no `release.pub` committed | Code | release | — | **open**, documented | — |
| G-4 | Version frozen at 0.1.0, so the downgrade check does nothing | Code | CI | — | **open**, documented | — |
| G-5 | Sibling workflow `build-siteless-windows.yml` has contents:write and runs npm ci with tag-pinned actions | Code | repository (another project) | its token could push to `halyard/` | **open**: outside Halyard's scope; documented | — |
| G-6 | Verification command lacked `--signer-workflow` | Code | docs | — | fixed in SECURITY.md and the workflow | — |
| G-7 | Link-time values unvalidated; root keys never linked in | Code | CI | — | fixed: strict patterns; `HALYARD_ROOT_KEYS` → `defaultRootKeys` | rebuild script rejects bad values (run) |
| G-8 | `provision-node.sh` installs a binary it does not verify | Code | deploy | — | **open**, documented | — |

## INFORMATIONAL

| ID | Title | Evidence | Status |
|---|---|---|---|
| A-14 | Malformed `enabled` in a node PATCH was ignored (200) | Code | fixed: 400 (`TestOwnerOnlyRoutes`) |
| A-15 | Client used control-plane device addresses unchecked | Code | fixed: single address inside the tunnel ranges (`TestDeviceAddressChecked`) |
| A-16 / B-7 | Peer lease not bound to a node ID | Code | open; a replay needs a man-in-the-middle on the node's TLS connection |
| A-17 | Device-key status oracle (registered or revoked) | Code | open |
| B-extra | Release manifests never expire | Code | open |
| C2-7 | State folder readable by all users (salt, settings, history) | Code | fixed: only `ipc.pub` readable; smoke-test check |
| C2-8 | `netsh` launched by bare name as SYSTEM | Code | fixed: full path |
| C2-9 | `RECOVERY.txt` not packaged | Code | fixed (`test/packaging.test.js`) |
| C2-10 | CSP header does not apply to `file://` loads | Code | no action: the `<meta>` CSP applies |
| C2-11 | Custom configs with a hostname endpoint resolve it outside the tunnel | Code | open, documented |
| D-12 | Masquerade port-shadowing; IPC socket umask race; mDNS/LLMNR leak with the kill switch off | Theoretical | mDNS/LLMNR fixed by D-2; NAT randomisation skipped (breaks peer-to-peer); umask: open |
| F-12 | Node logged a timeline of client idle times | Code | fixed: line removed |
| F-13 | Audit log keeps a key prefix; revocations can be confirmed via an unsalted hash | Code | open, documented |
| F-14 | Other Windows users can read Recents, Favorites and the device list | Code | partly fixed: device list needs an administrator when the lock is on |
| F-15 | One device key across nodes and modes | Code | open, documented |
| F-16 | Control host kept rsyslog and had no journal retention limit | Code | fixed in `setup-control.sh` |
| G-9 | Stray `.exe` in the repository | Code | removed (`d8fd07c`) |
| G-11 | npm scripts run at install; gitleaks scans only the working tree | Code | open |

## False positives

Checked and rejected by the teams:

- An auditor can see node token hashes: the field is shadowed and omitted.
- Admin session forgery.
- Online account enumeration: infeasible at 53 bits and 5 attempts per minute.
- The `DNSv4`/`DNSv6` list fields: the client ignores them.
- `Trust` injection: the field is reset.
- A slow request body holding the store lock: already fixed.
- Unbound reachable via 127.0.0.1 from wg0: the packet is dropped as a martian.
- The DNS filter reachable from the LAN.
- Echo amplification.
- An unprivileged `SO_MARK` bypass.
- WFP permits matching a user-run `halyardd.exe`.
- The service usable as a proxy to bypass the kill switch.
- Status spoofing across users through the pipe.

## Fix review (team H)

Team H received the code after the fixes, not the reasoning behind them. It tried to break
each fix and reverted each fix to check that its regression test fails without it. Those
tests did fail on the reverted code: root self-revocation, the serial bound, the per-root
serial key, `checkFeed` and the IPv4 leak drop. Team H found two real bypasses (H-1, H-2) and
six smaller gaps. All eight are now fixed, each with a test.

| ID | Severity | Evidence | Bypass of | Finding | Status | Test |
|---|---|---|---|---|---|---|
| H-1 | MEDIUM | Confirmed and reproduced (fake WireGuard) | A-10 | `checkFeed` checked one feed only, and Sync never reapplied the addresses of a peer it already had. Feed 2 moved the victim to a new address and gave the old one to the attacker's key. Both peers then listed the address, and WireGuard gives it to the last one. | **fixed**: a known peer whose addresses changed is reconfigured | `TestFeedTwoStepAddressTakeover` (failed before the fix) |
| H-2 | MEDIUM | Confirmed by code inspection (no Windows host) | C-1 | `AdminOnly` skipped every ACE type except a plain allow, so it missed conditional and object allow entries. A pre-created folder could pass an inheritable conditional "full access for Users" entry to a file. This mainly affects `caFile`, which can be any path. | **fixed**: any allow entry other than a plain one makes the file untrusted | `TestTrustedFileChecksWriteAccess` (Windows CI) |
| H-3 | LOW-MEDIUM | Confirmed and reproduced | A-2/B-1 | Without `-roots` (the default in every deploy script), an owner session could upload an unsigned "root revoked" blob. It then refused every genuine list from that root, for good. | **fixed**: only a verified self-revocation locks the root; startup warns without `-roots`. Without `-roots` an owner can still store a forged list with a higher number: that is inherent in not verifying. | `TestUnsignedSelfRevocationDoesNotLockRoot`, `TestRevocationsVerifiedWithRootKeys` |
| H-4 | LOW-MEDIUM | Confirmed and reproduced (generated rules) | D-2 | With the kill switch off, the leak drop covered only this computer's own traffic. Forwarded traffic (containers, VMs) still followed DHCP option 121 routes. A config split into 0.0.0.0/1 + 128.0.0.0/1 got no drop at all. | **fixed** | `TestNoKillSwitchStillDropsRouteLeaks`, `TestFullV4Split` |
| H-5 | LOW | Confirmed and reproduced | C-3 | With the lock on and the kill switch off, a connect to a server that does not exist tore the tunnel down: a disconnect by another route. Turning auto-reconnect off was not counted as weakening. | **fixed**: replacing a live tunnel with the kill switch off needs an administrator; auto-reconnect added | `TestProtectionLockCoversEveryRoute` |
| H-6 | LOW | Confirmed and reproduced | F-6 | Redaction missed `word:address`, IPv6 ending in `::` and keys without padding, in base64url or in hex. | **fixed** | `TestRedactLogOtherSpellings` |
| H-7 | LOW | Confirmed and reproduced | A-6/A-7 | Every admin connects from 127.0.0.1, so the login route's per-address limit was shared. Three junk requests returned 429 to the real owner. | **fixed**: only a wrong token is charged | `TestJunkLoginsDoNotLockOutAdmins` |
| H-8 | LOW | Confirmed by code inspection | A-9 | An operator could delete a node and add it again. That issued a new node token, which is what the owner-only token rotation was meant to prevent. | **fixed**: deleting a node is owner-only | `TestOwnerOnlyRoutes` |
| H-9 | LOW/INFO | Code | A-3 | The daily allocation budget is per account. With open registration the per-address account limit still decides the rate; one IPv6 /48 could still use up the address space. Any local user can use up the account's 8 rotations a day. | **open**, documented | — |
| H-10 | LOW | Code | A-13 | A home node's control-port SNAT puts all its tunnel clients in one rate-limit bucket. | **open**, documented | — |
| H-11 | LOW | Strongly suspected | D-1/D-5 | The router's WAN-side global IPv6 address is not in the blocked sets. A new WAN IPv4 address is unprotected for up to 5 minutes. Unbound does not refuse `::ffff:0:0/96` answers. The SSH limit sets fail open when full. | **open**, documented | — |
| H-12 | INFO | Code | various | Coarse load rounds 88–94 % up to 100, so clients skip those nodes, and home nodes are never skipped. The CI comment claimed the installer was reproduced (**fixed**: comment corrected). Node tests call the host's real `nft`. A dead `connected` guard in `connectCandidates`. | partly fixed | — |

Windows CI found one more problem in the fixes: on a reinstall, `install-config` runs as an
administrator, not SYSTEM, and stopped at the key store's folder, which only SYSTEM can list.
Every upgrade over an existing installation would have failed. It now skips a trusted folder
it cannot list. The test is the "install-config" smoke step on the Windows runner.

Team H also checked these fixes and found they held: maxSerialAhead (a stolen list key can
stall clients for about 48 hours at most), the rate limiter's memory bound, the Host and
Content-Type checks, the public-only node addresses (only NAT64 `64:ff9b::/96` is not
refused, INFO), the speed server limits, probe-set selection, the kill-switch port holes,
custom import on Windows, Electron fuses, the CI link-time value checks and the Windows
tunnel folder.

Team H could not check on a real system: anything Windows-only, loaded nftables rules,
systemd hardening, Unbound's behaviour, or real WireGuard address stealing (H-1 relies on
WireGuard's documented behaviour).

## Results by attacker position

| Position | Most serious result before the fixes | After the fixes |
|---|---|---|
| External attacker | A-4 global lockout of new clients; A-3 address exhaustion (with an account) | Fixed. Open registration still lets anyone create accounts. |
| Unprivileged local user | C-1/C-5/C2-2: control `halyard.json` on Windows; C2-4 pipe squatting; C2-7 reading the network salt | Fixed. C2-6 race remains (theoretical). F-14 partly open. |
| Compromised control plane | A-1 freeze every client; A-10 intercept return traffic; A-11 relay; F-1 and F-5 linkability | A-1 and A-10 fixed (A-10 again after team H's two-step bypass, H-1). A-11 relay and F-5 timing remain. |
| Compromised node | A-5 network-wide outage; F-1 rotation linking; D-3/D-4 neighbour denial of service | A-5, D-3 and D-4 fixed. F-1 open. A node still sees everything that passes through it in cleartext at that point (by design). |
| Malicious administrator (no root key) | A-9 operator can do everything; A-2 block revocations; A-6 lock out the owner | Fixed for operators (including H-8 delete and re-add, H-7 login lockout). An owner without the root key still controls the server list and enrolment (by design). |
| Malicious dependency or CI | G-1 untrusted artifacts; G-2 attestation without reproducibility; G-7 linker flag injection | Fixed. G-5 (sibling workflow), G-3 and G-4 open. Builds are not code-signed. |
| Hosting provider / ISP | F-4 probes reveal Halyard and every server; F-11 control-plane hostname; D-2 route injection on hostile Wi-Fi | D-2 fixed. F-4 reduced. F-11 open. Traffic analysis is out of scope. |
