# Halyard VPN

A privacy-focused VPN built on WireGuard. Windows first; the same service runs on Linux, and
the code is laid out so macOS can follow.

Halyard is software for running your own VPN network: a desktop app, a privileged service
that owns the tunnel and the firewall, a control plane, and an agent for each VPN server.
**No servers are included or running.** Every location in the app is a server someone
deployed and registered; the app never shows a country, speed or statistic it did not
measure or receive from a real server.

- **[Zero-cost personal VPN](#zero-cost-personal-vpn)**: your own server at home, €0 a month ([COSTS.md](COSTS.md))
- [What works today](#what-works-today) and [what does not](#known-limitations)
- [How a VPN works](#how-a-vpn-works-and-how-halyard-does-it)
- [Run it](#run-it) · [Build it](#build-it) · [Deploy a server](#deploy-a-vpn-server) · [Add a country](#add-a-country)
- [WireGuard configuration](#configure-wireguard) · [Key management](#key-management)
- [Privacy protections](#privacy-protections) · [Security tests](#security-tests)
- [Infrastructure cost](#infrastructure-cost)

More detail: [architecture](ARCHITECTURE.md), [privacy and data inventory](PRIVACY.md),
[security](SECURITY.md), [threat model](THREAT_MODEL.md), [locations and Russia](docs/locations.md),
[costs](docs/costs.md), [testing](docs/testing.md), [transparency report](docs/transparency-report.md),
[dependency licenses](docs/licenses.md).

## Zero-cost personal VPN

The cheapest real Halyard network is one Linux machine you already own, at home, serving
your Windows PC when you are elsewhere (a café, a hotel, a phone hotspot). No cloud account,
domain, certificate or subscription. Every external service involved, and its risks, is in
[COSTS.md](COSTS.md).

What it gives you: an encrypted tunnel from untrusted networks to your home connection, with
the kill switch, DNS and IPv6 leak protection, auto-reconnect and the full app. What it does
not: your traffic leaves from **your own home IP address**, so sites see your home's
location, and your ISP sees the traffic leaving home. It hides your activity from the network
you are on, not from your ISP or the sites you visit. It adds one location (your home's
country), not many.

Put plainly: a home server is **network security**, not anonymity. Your ISP sees the
encrypted connection arrive at home and everything leaving home afterwards; sites see your
home IP; your dynamic DNS name points at your home; and there is no independent exit
between you and the sites you visit. Privacy from your ISP and from sites needs a server
run somewhere else, by someone else ([COSTS.md](COSTS.md#privacy-what-0-can-and-cannot-buy)).

**What you need**

- A Linux machine that can stay on: an old PC or laptop, a Raspberry Pi 4/5, or a Linux VM
  on your Windows PC (Hyper-V or VirtualBox with a **bridged** network adapter, so it gets
  its own LAN address; the PC must then stay on). Debian 12 or Ubuntu 24.04. A machine or VM
  used only for this is best: the setup makes system logs RAM-only.
- A router with port forwarding and a **public IPv4 address**. Carrier-grade NAT (common on
  mobile and some fibre/cable ISPs) makes incoming connections impossible; the check script
  detects it.
- A free dynamic DNS name (deSEC, DuckDNS, or the router's built-in DDNS), because home
  addresses change.

**Steps**

1. On the Linux machine, check the connection (read-only):
   ```bash
   deploy/check-home-network.sh --hostname myhome.dedyn.io
   ```
2. Get a dynamic DNS name and keep it updated by the router, or with
   `sudo deploy/ddns-update.sh install`.
3. On the router, forward to the Linux machine's LAN address: **UDP 51820** (VPN), **UDP
   51821** (latency check, optional), **TCP 8443** (control plane). Manual forwarding only;
   leave UPnP off. Do not forward anything else.
4. Build the server binaries (on any machine with Go; use `GOARCH=arm64` for a Raspberry Pi):
   ```bash
   GOOS=linux GOARCH=amd64 go build -o bin/ ./cmd/halyard-control ./cmd/halyard-node
   ```
5. Run the setup on the Linux machine:
   ```bash
   sudo deploy/home-server.sh --hostname myhome.dedyn.io --country LT --country-name Lithuania --city Vilnius --bin-dir ./bin
   ```
   It makes a private certificate authority, starts the control plane with registration
   closed, registers the VPN server as "home" (allowed to follow address changes), creates
   your account, and writes a client bundle to `/root/halyard-home/client`. It prints the
   account number, the admin token and TOTP secret **once**: put them in a password manager.
6. On Windows: install Halyard (the installer from CI), copy the client bundle over, and in an
   administrator PowerShell in that folder run
   `powershell -ExecutionPolicy Bypass -File .\home-client-setup.ps1`. It checks the CA
   fingerprint against the one the server printed, installs `halyard.json` and `ca.pem`
   where only administrators can change them, and restarts the service.
7. Log in with the account number and connect. Test from **outside** your home (phone
   hotspot): the privacy check should show your home address and the tunnel's resolver.

**Good to know**

- Connecting from inside your own home network needs "NAT loopback" (hairpin NAT) on the
  router; many routers have it, some do not. It is pointless at home anyway.
- Your upload speed at home is your VPN download speed elsewhere.
- Exposed to the internet: WireGuard (silent to anyone without a key) and the control plane
  over TLS with rate limiting and no open registration. The admin API is not exposed: run
  `halyard-admin` on the server or through `ssh -N -L 8444:127.0.0.1:8444`. Keep the machine updated
  (`unattended-upgrades`).
- Day-to-day administration: [`deploy/halyard-admin`](deploy/halyard-admin) (`login`,
  `health`, `account-add`, `revoke`, `node-token`, `planned-set`, `audit`, ...).
- More countries at €0 only come from machines in other countries that you, or someone who
  explicitly agrees, already run: the same script, with the node marked `community`. Until
  then the app can list a country as **planned**, clearly marked as having no server. See
  [COSTS.md](COSTS.md#countries-at-0).

## What works today

| Feature | State |
| --- | --- |
| WireGuard tunnel | Windows: WireGuardNT driver via the official embeddable tunnel service. Linux: wireguard-go (userspace). **Windows connections have not been verified end to end:** the December 2026 red-team review found that every Windows connection failed while saving the tunnel configuration (fixed, see RED_TEAM_FINDINGS.md C2-3); CI installs the app and tests the kill switch on Windows but does not connect. Linux connections are tested end to end in network namespaces. |
| Kill switch | **On** (blocks while connected, reconnecting or switching) and **Always** (also while disconnected and while the app is closed). Windows: Windows Filtering Platform; "Always" also holds from boot (persistent filters). Linux: nftables; "Always" does **not** survive a reboot until the Halyard service has started again (no early-boot unit is shipped). With the kill switch **off**, traffic that leaves outside the tunnel while connected is still dropped (route-injection protection), but nothing is blocked while disconnected. |
| DNS leak protection | DNS can only reach the resolver inside the tunnel. Verified by packet counters at a simulated ISP. |
| IPv6 leak protection | IPv6 goes through the tunnel, or is blocked if the server has none. |
| Auto-reconnect and failover | Dead tunnels are detected by handshake age and an in-tunnel probe; Halyard reconnects, then tries other servers. Traffic stays blocked meanwhile. Measured failover: 19 to 20 seconds. |
| Server choice | Latency (measured from your computer over UDP), server load, packet loss and recent failures. No geolocation lookup. |
| Locations | Search, flags, cities, load, latency, favorites, recents, recommended, map. Only real, registered servers. Each shows who hosts it (home server, community-hosted, free cloud tier, rented, owned). Planned and offline locations are listed apart, marked as such, and cannot be selected. |
| Multihop | Optional, off by default. Entry and exit are in different countries. |
| DNS filtering | Optional: ads and trackers, or also malware. Runs on the VPN server; no query logs. |
| Auto-connect | On start, on Wi-Fi networks you have not marked as trusted, after a dropped connection. |
| Speed test | Real download, upload, latency, jitter and loss: through the VPN server or to Cloudflare. Before/after comparison. |
| Privacy check | Shows your public IPv4/IPv6 and which DNS resolver answers for you, run only when you ask. |
| Accounts | Optional, anonymous 16-digit account numbers. No email, no name, no payment data. Or import your own WireGuard config. |
| Per-device keys | Generated on the device, rotated on a schedule, revocable. The private key never leaves the device. |
| Control plane | Signed server list, node registry with health and load, key distribution, revocation, admin roles with TOTP, tamper-evident audit log. Admin API only on a loopback listener, reached through SSH. |
| Server certificates | Each server's country, hosting type, diskless claim and key are signed by an offline root key; the app drops servers whose certificate does not match, and refuses an older server list than the one it has. |
| Short server memory | VPN servers forget an idle client's IP address after 5 minutes, NAT entries after 1 hour, DNS answers after 1 hour; logs in RAM. Checked by the end-to-end test. |
| Server agent | Syncs device keys, reports load, DNS filtering resolver, latency and speed endpoints, multihop forwarding, integrity tripwire. |
| Windows installer | NSIS installer built by CI, installs the service; uninstalling removes service and firewall rules. Published with SHA-256 checksums and a signed build provenance attestation ([verify](SECURITY.md#verifying-a-windows-build)). |
| Light and dark themes | Yes. |

## Known limitations

Stated plainly, because a VPN that overstates itself is worse than none.

- **No servers are deployed.** You run the control plane and the nodes ([Deploy](#deploy-a-vpn-server)).
- The home-server setup was tested in Linux network namespaces with systemd stubbed out,
  not yet on a real home connection and router.
- **Not independently audited.** No third party has reviewed this code or infrastructure.
  Three internal review rounds are documented ([round 3](SECURITY_AUDIT_ROUND_3.md) is the
  latest, with what is fixed, tested, partly mitigated and still open); they are not an
  audit, and Halyard must not be called "security-audited".
- **Windows was not tested by hand.** Development happened on Linux. Windows code is
  compiled, vetted and exercised by a CI smoke test on a GitHub-hosted Windows runner:
  install, state folder permissions, the persistent kill switch (packet capture, service
  stop and crash, recovery, uninstall); details in [docs/testing.md](docs/testing.md). No
  real VPN connection is made on Windows in CI. The full end-to-end suite runs on Linux only.
- **Windows kill switch before the firewall engine starts.** With "On", the rules live in a
  Windows Filtering Platform *dynamic session* owned by the service and vanish if it stops
  or crashes, until it restarts (seconds). With "Always", Halyard also installs persistent
  filters that survive a service stop, a crash and a reboot; Windows restores them when its
  Base Filtering Engine starts, early in boot. Before that moment nothing is filtered. A
  reboot is not exercised in CI; a reboot test (`tests/windows-reboot-test.ps1`) is
  written but has not been run. To get the network back without the app, see
  `RECOVERY.txt` in the install folder (`halyardd.exe recover`, as administrator). The Linux
  kill switch persists across a crash of the service.
- **No per-app split tunneling.** Doing it safely needs a WFP callout driver on Windows,
  which must be signed by Microsoft. Halyard offers "allow local network" (Linux) and
  route exclusions (Linux) instead. On Windows, neither is offered yet.
- **No OpenVPN.** WireGuard only.
- **No obfuscation.** WireGuard traffic is recognisable; networks that block VPNs (and
  countries like Russia, China and Iran) will block Halyard.
- **No Authenticode signature, no auto-updater.** Windows will warn about the installer.
  Releases can carry an offline signature (`halyard-root release-sign`), checked with
  `halyard verify-release`, plus SHA-256 sums and a CI provenance attestation; the installer
  refuses to install an older version over a newer one. Install only builds you produced
  or verified. The Go programs build reproducibly (CI compares builds from two Ubuntu
  images and Windows); the Electron app and installer do not.
- **IPv6 end-to-end checks** could not run on the development machine (no IPv6 kernel
  stack). They pass in CI.
- **Sleep/wake** is handled by the same dead-tunnel detection as any outage, but was not
  tested on real hardware.
- **Servers are not diskless.** The provisioning script keeps logs in RAM and writes no
  connection logs, but the operating system, keys and token are on disk. See
  [privacy](PRIVACY.md#ram-only-servers). `--reduce-persistence` is checked on a disposable
  CI VM; not across a reboot or power loss.
- **Revocation on servers is bounded, not immediate.** A node cut off from the control plane
  keeps serving its current devices until its signed lease runs out (10 minutes by
  default), then serves nobody.

## How a VPN works, and how Halyard does it

Without a VPN, every site you visit sees your IP address, and your internet provider (and
anyone on your Wi-Fi) sees which sites you visit through DNS and connection metadata.

With Halyard connected:

1. Your device and a VPN server share a WireGuard tunnel: every packet is encrypted with
   ChaCha20-Poly1305 and authenticated with keys only your device and that server know.
2. All your traffic, IPv4, IPv6 and DNS, goes into the tunnel. Your provider sees encrypted
   UDP packets to one server, nothing else.
3. The server decrypts and forwards your traffic to the internet. Sites see the server's
   address, not yours.
4. The kill switch is a firewall rule set: anything that would leave outside the tunnel is
   dropped, so a crash or a dead server does not quietly expose you.

What a VPN does **not** do: it does not make you anonymous. The VPN server sees where your
traffic goes (that is why Halyard keeps no traffic logs and why choosing an operator you trust
matters), sites can still identify you by logins, cookies and browser fingerprinting, and an
observer who can watch both ends can correlate timing. See
[traffic analysis](PRIVACY.md#what-a-vpn-cannot-hide).

```
 desktop app ──named pipe / unix socket──▶ halyardd (service, privileged)
 (unprivileged)                              │  WireGuard tunnel + firewall
                                             ├──▶ VPN node ──▶ internet
                                             └─HTTPS─▶ control plane (server list, device keys)
 control plane ◀──HTTPS── halyard-node (on each VPN server: keys, load, health)
```

## Run it

### Windows (installer)

1. Get `Halyard-VPN-Setup-<version>.exe` from the **Halyard VPN** workflow's artifacts
   (Actions tab), or build it yourself.
2. Run it. It installs the app and the `Halyard VPN` service (runs as SYSTEM, starts with
   Windows).
3. Open Halyard. Either log in to a Halyard network (Settings > Account) or import a
   WireGuard config file (Settings > Your own server).

Which network the app talks to is baked into the build (`HALYARD_CONTROL_URL` and
`HALYARD_PINNED_KEYS` repository variables) or set in `%ProgramData%\Halyard\halyard.json`:

```json
{ "controlURL": "https://api.example.net", "pinnedKeys": ["<list-signing public key>"] }
```

If you lose internet access, see `resources\daemon\RECOVERY.txt` or Help in the app. Short
version: set the kill switch to On or Off; or stop the "Halyard VPN" service; or uninstall.

### Linux (service and CLI)

```bash
cd halyard && go build -o bin/ ./cmd/...
```

```bash
sudo bin/halyardd -control https://api.example.net -pinned <list-signing public key>
```

```bash
sudo bin/halyard create-account      # or: halyard login (then type the number)
```

```bash
sudo bin/halyard connect             # quick connect; or: connect LT, connect lt-vno-001
```

Other commands: `status`, `servers`, `probe`, `disconnect`, `devices`, `revoke`,
`rotate-key`, `import <file.conf>`, `connect --custom`, `settings`, `set <name> <value>`,
`speedtest [vpn|cloudflare]`, `diagnostics`. To let a normal user run the CLI and the
desktop app, add them to the `halyard` group.

### Desktop app in development

```bash
cd halyard/desktop && npm ci && npm start
```

It talks to a running `halyardd`; it never touches the network itself except for the privacy
check you start by hand.

## Build it

Requirements: Go 1.26.11 or newer (earlier 1.26 releases have standard-library vulnerabilities), Node 22. Windows builds need `wireguard.dll` from
[WireGuardNT](https://download.wireguard.com/wireguard-nt/) (signed by WireGuard LLC; CI
checks the signature).

```bash
cd halyard
go test ./...
GOOS=windows go build -trimpath -ldflags "-s -w -X main.defaultControlURL=https://api.example.net -X main.defaultPinnedKeys=<key>" -o desktop/resources/halyardd.exe ./cmd/halyardd
GOOS=windows go build -trimpath -ldflags "-s -w" -o desktop/resources/halyard.exe ./cmd/halyard
```

Then, on Windows, with `wireguard.dll` copied into `desktop/resources/`:

```bash
cd desktop && npm ci && node build.js
```

The installer lands in `desktop/dist/`. CI (`.github/workflows/halyard.yml`) does all of this
on every push and uploads the installer.

## Deploy a VPN server

Two pieces: one control plane, and any number of nodes. Full walkthrough with costs:
[docs/costs.md](docs/costs.md); privacy settings: [PRIVACY.md](PRIVACY.md).

### 1. Control plane (once)

On a small Debian 12 / Ubuntu 24.04 server with a DNS name:

```bash
GOOS=linux go build -trimpath -o halyard-control ./cmd/halyard-control
```

```bash
sudo deploy/setup-control.sh --hostname api.example.net --binary ./halyard-control
```

It prints three secrets **once**: the list-signing public key (put it in client builds as
`HALYARD_PINNED_KEYS`), and the owner admin's token and TOTP secret (add the `otpauth://`
link to an authenticator app). Store them in a password manager. Back up
`/var/lib/halyard-control/signing.key` and `pepper` offline.

Create the offline root key on your own computer, not on the server, and keep it there
(a USB stick you store away is better). Clients pin its public key; it signs each server's
identity, so even someone who takes over the control plane cannot relabel or invent servers:

```bash
halyard-root init -dir /media/usb/halyard-root
```

`halyard-root` refuses to run on a machine with Halyard server files. It never uses the
network.

The admin API listens only on the server's `127.0.0.1:8444`. From your computer:

```bash
ssh -N -L 8444:127.0.0.1:8444 you@api.example.net
```

Account registration is closed by default. `-open-registration` lets anyone create an
anonymous account (pair it with rate limiting; there is no payment system yet).

### 2. A node

With the SSH tunnel open, log in and add the node (`node.json` holds `{"id":"lt-vno-001",
"country":"LT","countryName":"Lithuania","city":"Vilnius","physicalCountry":"LT","lat":54.69,
"lon":25.28,"ipv4":"203.0.113.10","ipv6":"2001:db8::10","port":51820,"pingPort":51821,
"multihopPort":52001,"provider":"Example Hosting","ownership":"rented"}`); it prints the node
token once:

```bash
deploy/halyard-admin login owner
```

```bash
deploy/halyard-admin node-add node.json
```

On the new server:

```bash
sudo deploy/provision-node.sh --id lt-vno-001 --control https://api.example.net --token-file ./lt-vno-001.token --binary ./halyard-node
```

The script installs WireGuard, nftables (NAT, and a forward policy that stops clients from
reaching each other, the host or private and metadata addresses), Unbound with query
logging off, journald in RAM-only mode, and the `halyard-node` systemd service. When the
node reports healthy (its public key is then known), certify it with the offline root key
and enable it:

On the node, make a certificate request (ID and WireGuard public key, nothing secret):

```bash
sudo halyard-node -config /etc/halyard-node/config.json -cert-request lt-vno-001 > lt-req.json
```

Copy it to the offline machine, write what you certify in `lt-claims.json` (see
`halyard-root` without arguments for the fields; `locationBasis` says who vouches for the
location: `operator` for your own statement), and sign:

```bash
halyard-root sign -dir /media/usb/halyard-root -request lt-req.json -claims lt-claims.json > lt-cert.json
```

Back on your computer, upload the certificate and the new revocation list, then enable:

```bash
deploy/halyard-admin node-patch lt-vno-001 lt-cert.json
```

```bash
deploy/halyard-admin revocations /media/usb/halyard-root/revocations.json
```

```bash
deploy/halyard-admin node-enable lt-vno-001
```

`halyard-root sign` prints what it signs; check the country and hosting type before you
trust it. Renew certificates before they expire (365 days by default) and re-sign the
revocation list before it expires (`halyard-root crl`, 90 days). If a node's WireGuard key
changes, the control plane disables the node; certify the new key and enable it again. To
withdraw a server, `halyard-root revoke -serial N` and upload the revocation list.

A node appears in the app only while it is **enabled and sends a healthy heartbeat** (every
20 seconds; listed while the last one is under 90 seconds old). A node that dies drops out
of the list on its own.

`deploy/cloud-init-node.yaml` is a template for providers that take user-data.

## Add a country

1. Pick a provider with a data centre in that country; check the country's VPN and data
   retention law first ([docs/locations.md](docs/locations.md) has the checklist and notes on
   the requested countries, including why Russia is not recommended).
2. Rent a server. Confirm it is physically there: check the provider's data centre list
   and measure latency from a nearby city. Do not trust IP geolocation databases alone.
3. Add the node (step 2 above) with the right `country`, `city`, `lat`/`lon`, and
   `physicalCountry` equal to `country`.
4. If you deliberately use a **virtual location** (an IP registered in one country, server in
   another), set `physicalCountry` to where the hardware actually is. The app then labels it
   "virtual, hosted in X" everywhere and ranks it slightly lower.
5. Provision, wait for a healthy heartbeat, enable. Run `halyard probe` and connect to
   check the exit IP and DNS from a client.

## Configure WireGuard

Managed connections need no configuration: the service generates the device key, registers
the public key, and builds the tunnel from the signed server list:

| Setting | Value |
| --- | --- |
| Address | one IPv4 in 10.64.0.0/10 and one IPv6 in fd68:616c::/64 per device |
| DNS | the in-tunnel resolver: 10.127.255.1 (standard), .2 (ads and trackers), .3 (also malware), and IPv6 equivalents |
| AllowedIPs | 0.0.0.0/0, ::/0 (full tunnel) |
| MTU | 1380, or 1340 with multihop |
| PersistentKeepalive | 25 s |

To use your own WireGuard server, import a standard `.conf` file. For safety Halyard only
imports a config with one peer and a full tunnel (`AllowedIPs = 0.0.0.0/0, ::/0`) and rejects
`PreUp`/`PostUp`/`PreDown`/`PostDown` scripts: a config file must not be able to run commands
as SYSTEM.

Server side, `halyard-node` creates `wg0` (kernel WireGuard, or wireguard-go if the module is
missing) listening on UDP 51820, and keeps its peer list equal to the control plane's list of
active device keys (checked every 10 seconds; revoked keys are removed within that time).

## Key management

| Key | Where it is created | Where it is stored | Who sees it |
| --- | --- | --- | --- |
| Device WireGuard private key | on the device, by the service | Windows: DPAPI-encrypted for the LocalSystem account, in a SYSTEM-only folder. Linux: file mode 0600 in a 0700 directory | nobody else, never sent anywhere, never logged; the desktop app cannot read it |
| Device public key | derived | control plane, every node | the network operator |
| Account number | on the control plane | client: in the OS key store; server: only as HMAC-SHA256 with a secret pepper | the user |
| Node WireGuard private key | on the node | `/etc/halyard-node/wg.key`, 0600 | that node only |
| Node token | control plane, shown once | node: 0600 file; control plane: HMAC only | that node |
| List-signing key (Ed25519) | `halyard-control init` | control plane, 0600; back up offline | public key pinned in every client |
| Admin token + TOTP secret | `halyard-control admin-add`, shown once | control plane: HMAC of the token, TOTP secret | that admin |

- **Rotation.** Devices rotate their key every 7 days by default (Settings, 1 to 90 days),
  or on demand (Security > Rotate key). The new key is registered first; the old one is
  removed only after the new one works. Node tokens rotate with
  `POST /v1/admin/nodes/{id}/token`.
- **Revocation.** Users remove a device in Settings > Account; admins with
  `POST /v1/admin/devices/revoke`. Nodes drop the key at their next sync (10 s).
- **No secrets in source.** There are no keys, tokens or passwords in this repository. CI
  runs gitleaks on every push.

## Privacy protections

Summary; the full per-component data inventory is in [PRIVACY.md](PRIVACY.md).

- **No traffic, DNS or browsing logs** anywhere. The node agent and the resolver are
  configured not to log queries; journald on nodes is RAM-only and capped.
- **No IP addresses stored** by the control plane: it writes no access log, and the rate
  limiter keys requests by an HMAC of the IP with a salt that changes daily, held only in
  memory. The end-to-end test checks that the client's address never appears in the store.
- **Short memory on VPN servers:** an idle client's IP address is wiped from WireGuard
  after 5 minutes (normally it stays until the interface goes down), NAT entries after 1
  hour idle instead of 5 days, DNS cache entries after at most 1 hour. The end-to-end test
  checks that the client's address disappears from both servers.
- **Minimal account data:** a random number (stored hashed), devices (public key, tunnel
  address, creation date). No email, name, payment, or connection times.
- **Separation:** the control plane never carries VPN traffic, and VPN nodes never receive
  account data: a node gets a list of public keys, not who they belong to.
- **Optional local history:** "Don't keep a list of recently used servers" deletes the
  Recent list on your computer and stops recording it.
- **No telemetry, analytics or crash reporting** in the app or service. The end-to-end test
  checks that the client sends nothing to any address but the network's own servers. The optional
  diagnostic log stays in memory on your computer; you copy it out yourself.
- **Every external service the app contacts**, and when, is listed in
  [PRIVACY.md](PRIVACY.md#external-services) and on the About page.

Halyard never claims to make you anonymous, untraceable or unhackable. What a VPN server,
its hosting provider and the ISPs on each side can still see, and what multihop does and
does not change, is in [THREAT_MODEL.md](THREAT_MODEL.md).

## Security tests

```bash
cd halyard && go test -race ./...
```

```bash
sudo tests/e2e.sh                   # needs root, iproute2, nftables, curl, dig, openssl
```

```bash
cd desktop && npm test
```

The end-to-end test builds a small internet in Linux network namespaces: a client, a fake
ISP router that counts every packet by type, two VPN nodes, the control plane and a web/DNS
host. It runs real WireGuard and then tries to break things: kills servers, kills the
service with `kill -9`, changes the client's IP, rotates keys, turns on multihop, feeds it a
tampered server list and malicious configs, relabels a server from the control plane, and
tries the admin API from places it should not work. The ISP's counters must show **zero**
plaintext or DNS packets leaving the client at every step, and no destination other than the
network's own servers. It also checks that the servers forget the client's IP address.
Latest local run: **83 of 83 passed** (IPv6 checks skipped: no IPv6 kernel on the dev
machine; CI runs them). What each test proves and does not prove:
[docs/testing.md](docs/testing.md#what-the-privacy-and-security-tests-prove). Report:
[tests/e2e-report.md](tests/e2e-report.md).

CI also runs govulncheck, staticcheck, gosec, `npm audit`, gitleaks, a Windows smoke test
of the installer and the kill switch, a reproducible-build comparison, the
`--reduce-persistence` check on a disposable VM, and the home-network check against simulated
networks. Dependencies: [DEPENDENCY_SECURITY_REVIEW.md](DEPENDENCY_SECURITY_REVIEW.md). What was not or could not be tested is listed in
[docs/testing.md](docs/testing.md).

## Infrastructure cost

The personal setup above costs nothing new ([COSTS.md](COSTS.md)). For a future network
serving others, rough monthly costs, prices as published in late 2026 (they moved a lot this year; check
before you buy). Details and provider comparison: [docs/costs.md](docs/costs.md).

| Users (active monthly) | Setup | Approx. cost / month |
| --- | --- | --- |
| up to 100 | control plane + 3 nodes (EU) | €30 to €60 |
| 1,000 | control plane + 6 to 8 nodes in 6 countries | €150 to €350 |
| 10,000 | 2 control planes + 30 to 40 nodes, 15 to 20 countries, some dedicated | €2,000 to €5,000 |
| 100,000 | dedicated 10 Gbit/s servers in ~30 countries, ops staff | €25,000 to €60,000 + people |

Bandwidth dominates. A user averages roughly 50 to 150 GB a month; providers that include
20 TB a month (Hetzner, many dedicated hosts) cost a fraction of those charging per GB
(AWS, Google Cloud, Azure at €0.05 to €0.09/GB).

## Layout

```
cmd/halyardd          service (Windows service / Linux daemon)
cmd/halyard           command-line client
cmd/halyard-control   control plane
cmd/halyard-node      VPN server agent
internal/             tunnel backends, daemon, control plane, node, key store, probes
desktop/              Electron app and Windows installer
deploy/               home server, node and control plane setup, admin CLI, DDNS, systemd units
tests/                end-to-end test and its report
docs/                 architecture, privacy, threat model, locations, costs, testing
```
