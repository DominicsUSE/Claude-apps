# Threat model

What each part of Halyard can see, who might attack it, what stops them, and where the
protection ends. Written against the code in this repository as of December 2026. Halyard
has **not** had an independent audit; everything here is the developers' own analysis plus
the automated tests listed in [docs/testing.md](docs/testing.md).

Halyard is a VPN. It moves the point where your traffic enters the internet from your
network to a server. It does not make you anonymous. Governments, large network operators
and well-resourced attackers have ways to identify VPN users (traffic correlation, legal
orders to hosting companies and ISPs, compromised devices) that no VPN can rule out.

## 1. Components and what each can access

| Component | Runs as | Can see | Stores | Cannot see |
| --- | --- | --- | --- | --- |
| Desktop app | your user account, sandboxed renderer | connection state, server list, settings, speed and privacy-check results | nothing of its own (memory only); on Windows, the notifications it shows (city, time) stay in the Action Center until cleared | private keys, account number, traffic |
| `halyardd` service | SYSTEM / root | everything on your computer's network path; device private key; account number | encrypted key and account number, settings (incl. favourites and, unless turned off, the last 5 servers used), last target, cached signed server list; on Windows, while connected, the tunnel service's log (deleted on disconnect and at start) and Service Control Manager events (each connect) in the System event log | nothing is sent anywhere except to your control plane and VPN servers |
| Control plane, public API (`:443` / `:8443`) | unprivileged user, systemd sandbox | IP address of each request (clients when disconnected, node addresses, VPN exit addresses when a connected client refreshes); account HMACs; device public keys | account HMAC + creation date; device public key + account HMAC + tunnel address index + creation date; node records; audit log | traffic, DNS, connection times, which server anyone uses; client IPs are not stored or logged |
| Control plane, admin API (`127.0.0.1:8444`) | same process | admin actions | hash-chained audit log | reachable only from the server itself (or over SSH) |
| VPN node | `halyard-node` with `CAP_NET_ADMIN` | live traffic of connected clients (destinations, timing, volume; content if not end-to-end encrypted, e.g. plain HTTP); each connected client's real IP and port; all device public keys and tunnel addresses (no accounts) | nothing on disk about clients. In memory: WireGuard endpoint of a client until it has been idle 5 min, conntrack entries (up to 1 h idle for TCP), Unbound DNS cache (at most 1 h per name) | account numbers, which account a key belongs to |
| Your ISP (client side) | | that you use WireGuard, which server IP, when, how much | depends on the ISP and local law | content, DNS, destinations |
| Hosting provider or ISP of a VPN node | | everything leaving the node to the internet, unencrypted DNS recursion from the node, client IPs connecting to it | depends on provider and law | which account; content of HTTPS |
| Your home ISP (home server) | | all traffic your VPN server sends to the internet: destinations and timing of **your own** browsing from wherever you are, plus your phone or laptop's IP connecting in | depends on ISP and law | content of HTTPS |
| Dynamic DNS provider (deSEC, DuckDNS, router vendor) | | your home's current IP; that a name points at it; update times | their logs | traffic |
| Websites | | the VPN server's IP address (for a home server: **your home IP**) | their logs | your device's real IP while the tunnel is up |
| GitHub (CI) | | source code, build | build logs, artefacts | users, keys, traffic |

## 2. Threats

"Added" lists what changed in the December 2026 hardening; "Limits" is what remains.

| Threat | What could be exposed | Existing protection | Added | Remaining limitations |
| --- | --- | --- | --- | --- |
| Hostile local network (café Wi-Fi) reads or alters traffic | sites visited, content, DNS | WireGuard; DNS and IPv6 forced into the tunnel; kill switch | | the network still sees that you use a VPN, the server's IP, volume and timing |
| DNS leak | names you look up | DNS only to the in-tunnel resolver; firewall blocks other DNS; packet-level test | test that the client sends nothing to any address other than the network's own servers | the VPN server's resolver and the authoritative servers it queries see the names (from the server's IP) |
| IPv4 / IPv6 leak | real IP to sites | full tunnel; IPv6 through tunnel or blocked; packet counters at a simulated ISP | | Windows: tested only by the smoke test, not the full suite |
| Tunnel drops, app crash, failed connect | traffic outside the tunnel | kill switch blocks before changes, through reconnects and failures; Linux rules survive a crash | | Windows: WFP dynamic session, so there is a gap at boot before the service starts and if the service process dies |
| Malicious config file | command execution as SYSTEM, silent split tunnel | scripts rejected, full tunnel and one peer required | | |
| Attacker between client and control plane | fake servers | TLS; Ed25519-signed list with pinned keys and 6 h expiry | **replay protection**: a signed list older than the one in use is refused | |
| **Control plane taken over** | ability to add a logging server, swap a server's key, relabel a server's country, revoke or add devices; live client IPs of requests | stores no client IPs, connection times or traffic | **offline root certificates**: with `rootKeys` pinned, clients ignore any server whose identity, country, physical country, city, hosting type, diskless claim and WireGuard key are not signed by a root key kept off the control plane. **Admin API removed from the public port** | an attacker can still deny service, register their own devices, watch request IPs while in control, and learn account HMACs and device keys. Without `rootKeys` (older configs) the old risk remains |
| **VPN node taken over** | live traffic and real IPs of users connected to it; all device public keys | node knows no accounts; nodes isolated from each other and from private ranges | **endpoint wiping**: idle clients' IPs are removed from WireGuard after 5 min; conntrack kept 1 h, DNS cache 1 h; speed-test server writes no error log; **integrity tripwire** on the node's files | the operator of a node can always see live traffic of users on it. A node can be made to keep logs from the moment it is compromised. Multihop (below) reduces this |
| Impostor on the service's IPC endpoint (pipe created while the service is stopped, fake socket) | a fake "Connected" while traffic leaves unprotected | Windows pipe ACL denies users pipe creation | **every IPC answer signed** by the service's identity key (published root/SYSTEM-only); app and CLI refuse anything else and show "Status unknown" | an attacker with SYSTEM/root can read the key store |
| Node cut off from the control plane (outage, or the node's operator blocking it) | revoked devices keep working on that node | | **signed peer leases** (default 10 min) measured on the node's monotonic clock; peers removed when the lease runs out and on restart | revocation is bounded by one lease, not immediate; a long control-plane outage stops every node |
| Control plane store restored from an old backup | revoked device keys and old serials come back | | append-only revoked-key file reconciled on start; list serials anchored to the clock | an operator who also rolls back or deletes the revoked-key file restores old revocations |
| Stolen node token | heartbeat as that node; peer list (device public keys and tunnel addresses) | token is HMAC-stored, rotatable; a key change is audited | with root certificates, a changed key makes clients drop the server | the peer list is still readable with the token |
| Stolen admin token | admin actions | TOTP second factor, 15-min sessions, roles (auditor, operator, owner; managing admins and root keys is owner-only since the red team), audit log | **admin API only on loopback**: also needs a shell or SSH on the server | someone with SSH access and both factors is an admin |
| Rogue administrator | add logging nodes, revoke users | roles (since the red team an operator can no longer create admins or change root keys), audit log | with root certificates, a new server also needs the offline root key | an owner who also holds the root key can do anything; the audit log makes it visible, not impossible |
| Source-IP history on servers | where users connected from, over time | no access logs; rate limiter uses an hourly-salted hash in memory, entries swept after an hour | Go server error logs discarded on control plane **and** node; WireGuard endpoints wiped when idle; conntrack shortened | while a client is connected the node must know its IP. The control plane sees request IPs live. Hosting providers and ISPs may log flows independently (NetFlow) |
| Exposed management services | takeover | | admin API loopback-only; home firewall table opens only WireGuard, the rate-limited probe port and the control plane's public port; multihop ports closed on home servers | SSH (port 22) is allowed by the node's firewall: protect it with keys, and do not forward it on a home router |
| UDP probe port used for reflection | traffic reflected at third parties | replies are the same size (no amplification) | rate limited per /24 or /64 (50/s) and in total (2000/s) | 16-byte reflection within those limits; someone with many prefixes (or spoofing) can use up the total and hide the node from latency ranking; it still reveals that a Halyard node is there |
| Configuration tampering on the client | point the service at another control plane or CA | `halyard.json` honoured only if owned by SYSTEM/Administrators (root on Linux) | the extra CA file it names must also be administrator-owned; Linux unit test. Since the red team (C-1) Windows also requires that no non-administrator can write the file (DACL check), and the installer secures the folder before writing it (`halyardd install-config`) | an administrator account on your computer can change anything |
| Tampered installer or binaries | malware as SYSTEM | CI build from public source; WireGuardNT hash and signature checked | **SHA-256 checksums and a Sigstore build-provenance attestation** for the installer and binaries (`gh attestation verify`) | binaries are not code-signed (SmartScreen warns); GitHub itself is trusted. CI rebuilds the Go binaries on two Linux runner images, compares them with the Windows build, and makes the attestation only when all match; the Electron app and the NSIS installer are not reproducible. Pull-request builds are labelled untrusted and carry no attestation |
| Local malware as your user | drive the VPN | keys readable only by SYSTEM/root; pipe/socket ACLs; account number never on a command line | | it can connect, disconnect and change settings as you can (unless "Lock protection" is on); malware with admin rights controls everything |
| Stolen laptop | reuse the account | revoke the device; keys protected by DPAPI / 0600 | | disk encryption is up to you |
| Legal order to an operator | user data | there is little stored (see [PRIVACY.md](PRIVACY.md)) | | an operator can be ordered to start logging from now on; hosting providers can be ordered directly |
| Traffic correlation (global or multi-network observer) | linking you to destinations | multihop (optional) | | WireGuard does not pad or delay; an observer of both sides can match timing and volume. Out of reach for any VPN |
| Dynamic DNS name | your home's IP and that it runs a server | | documented | anyone who learns the name can find your home IP |
| Home hosting | your browsing destinations visible to your home ISP; sites see your home IP | | documented, see section 5 | a home server protects you on other networks; it gives you no separate identity |

## 3. Blast radius: one component compromised

| Compromised | Attacker gains | Attacker does **not** gain (with root certificates pinned) |
| --- | --- | --- |
| Control plane (root on it) | account HMACs, device keys, node tokens' hashes, pepper, list-signing key; can deny service, revoke and add devices | a server clients will use; any traffic; past client IPs (none stored) |
| One VPN node | traffic and IPs of users connected to it from now on; all device public keys | other nodes, the control plane's admin API, accounts, the root key |
| Node token only | peer list; can report that node's load and (if enabled) address | traffic: without the node's WireGuard private key, clients cannot be impersonated. Reporting another key disables the node (tested end to end) |
| Admin credentials only | nothing without also getting onto the server (admin API is loopback-only) | |
| Root key (offline, `halyard-root`) | can certify servers, but they must also be listed by the control plane | anything else |
| Release key (offline) | can sign a release manifest users would accept with `halyard verify-release` | an installed client: there are no automatic updates |
| CI (GitHub Actions) | can build a malicious installer with a valid provenance attestation | the offline release signature |
| User's device | that user's VPN access and traffic | other users |

## 4. Recovery

- **Node compromised:** `halyard-admin node-remove <id>` (clients stop seeing it at the next
  list refresh, at most 15 minutes, and a list older than the one in use is refused). Wipe
  and rebuild the machine; register it under a new WireGuard key and certify the new key.
  Devices that used it need not change keys: the node never had their private keys.
- **Node token leaked:** `halyard-admin node-token <id>`, copy the new token to the node.
- **Admin credentials leaked:** stop the control plane, run `halyard-control admin-remove
  -name <admin>` (and `admin-add` for a replacement), start it again (sessions end with the
  restart), review `halyard-admin audit` (the hash chain is verified at start), rotate SSH keys.
- **Control plane compromised:** take it offline. Generate a new list-signing key
  (`halyard-control init` in a new directory), re-register nodes, distribute a new
  `halyard.json` with the new `pinnedKeys` (several keys may be pinned during a changeover).
  Root-certified servers stay trustworthy because the root key was never on the control plane.
  Accounts survive only if the store and pepper are known to be untampered; otherwise create
  new accounts.
- **Single certificate wrong or a server withdrawn:** `halyard-root revoke -serial N`,
  upload the revocation list. Clients refuse it at the next list refresh.
- **Root key lost or exposed:** make a new one with `halyard-root init`, certify all nodes
  again, ship `rootKeys` with both keys during the changeover. If the old key may be in
  someone else's hands, publish its self-revocation (`halyard-root revoke-root`, upload
  with `halyard-admin revocations`): clients stop trusting it permanently and remember that.
  Certificates expire (default one year), which limits an old key's reach either way.
- **Device lost:** revoke it from another device or with `halyard-admin revoke <public key>`.

## 5. Multihop

Halyard supports multihop: the client builds its WireGuard tunnel to the **exit** server, and
the encrypted packets travel through an **entry** server first, which forwards them without
decrypting.

| Who | Sees |
| --- | --- |
| Your local network / ISP | that you talk to the entry server's IP; volume and timing |
| Entry server and its hosting provider | your real IP; encrypted packets addressed to the exit; volume and timing. Not your destinations |
| Exit server and its hosting provider | your traffic's destinations and timing; the entry server's IP, not yours (the client does not send latency probes to a multihop exit; before the December 2026 red team it did, from your real IP) |
| Websites | the exit server's IP |
| The control plane | configures both; knows device keys, not which route a client takes. It sees the request IP and time when a client rotates its key or fetches the list, which is usually at connect |

Benefits: one compromised or legally compelled server is not enough to link your IP to your
destinations; servers at different providers in different jurisdictions make it harder still.

Limits:
- **Not independent today.** Entry and exit are registered on the same control plane and,
  in a personal network, run by the same person. Independence of operators is what makes
  multihop strong; Halyard's design allows it only partially (root certificates could come
  from different operators, but forwarding rules are pushed by one control plane).
  Supporting truly independent operators would need the client to obtain the exit from one
  operator and the entry from another, with separate accounts; not implemented.
- **The entry is not authenticated by the root certificate.** A server's certificate binds
  its WireGuard key, not its address or forwarding ports. A control plane that lies about the
  entry's address can send you through a machine of its choosing; that machine still cannot
  decrypt (the exit's key is checked), but it learns your IP.
- **Correlation still works** for anyone who can watch the entry's incoming and the exit's
  outgoing traffic (a provider hosting both, or a large network observer). Multihop raises
  the cost; it does not prevent it.
- **Cost:** every packet crosses two servers. Expect higher latency (the sum of both paths)
  and throughput limited by the slower of the two. Off by default.
- **At €0:** multihop needs two servers in different places. With only a home server it is
  not available. A second machine at a friend's home (with their permission) would make it
  possible, both run by people you know rather than independent operators.

## 6. Home hosting

The zero-cost personal setup runs the VPN server on your own home connection. It is useful:
on café, hotel, airport or other untrusted networks your traffic is encrypted to your home,
the local network cannot read or alter it, and you browse with your usual home connection.

It is **not anonymous**, and Halyard never presents it as such:

- **Your home ISP sees your traffic's metadata.** Every site you visit through the VPN is
  reached from your home connection; your ISP sees those destinations (IP addresses, and
  hostnames in unencrypted DNS or TLS SNI) and timing, as if you were at home.
- **Websites see your home public IP.** That IP is tied to your ISP contract, and
  geolocates to your area.
- **Dynamic DNS reveals the server.** The DDNS provider knows your home IP and its history;
  anyone who learns the name can look up your home IP and see that UDP 51820 is open.
- **It is not an independent exit location.** It does not hide who you are from sites or
  from your ISP. For that you need a server operated somewhere else, by someone else, and
  even then see the limits above.
- **Your router forwards three ports to the server**: UDP 51820 (WireGuard, which ignores
  anything without a valid key), UDP 51821 (latency probe, rate limited) and TCP 8443
  (control plane, TLS, closed registration, no admin endpoints).

What separately operated infrastructure would add, and what it costs, is in
[COSTS.md](COSTS.md#privacy-what-0-can-and-cannot-buy).

## Assumptions

- Your operating system, and the server's, are not compromised and are kept updated.
- WireGuard, Go's cryptography, Windows Filtering Platform and nftables work as documented.
- Servers are set up with the scripts in `deploy/` and not changed by hand afterwards
  (the integrity tripwire reports changes).
- The root key is kept offline.
