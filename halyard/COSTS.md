# Costs

Target: **€0 a month in new spending.** This file lists every external service Halyard's
code, build or setup touches, what it costs, its free-tier limits and the ways it could
start costing money. Nothing here has been signed up for, and nothing should be without a
decision by the owner of this project. Prices and free tiers change: each entry says when it
was checked. Check again before relying on it.

Rule for anyone working on this project: before installing, registering, deploying to or
connecting to an external service, find out whether it can charge money. Never start a
paid subscription, a trial that needs payment details, paid cloud resources, a domain or
certificate purchase, a plan upgrade or paid API use without the owner's explicit approval.

## What the zero-cost setup uses

| Service | Used for | Cost | Free-tier limits | Financial risk |
| --- | --- | --- | --- | --- |
| Your existing Linux machine or VM | control plane and VPN server ([home-server.sh](deploy/home-server.sh)) | electricity only | your hardware | Electricity is a real cost, though not a new bill: watts × 0.72 = kWh a month. A 10 W Raspberry Pi is about 7 kWh (≈ €2 at €0.25/kWh); a 60 W old PC about 43 kWh (≈ €11). A VM on a PC that is on anyway costs little extra |
| Your home internet connection | carries all VPN traffic | included in your plan | your upload speed limits VPN download speed; some plans have data caps | Check your contract for data caps and for clauses forbidding servers. Exceeding a cap can cost money on some plans |
| Your router | port forwarding (UDP 51820, 51821; TCP 8443) | €0 | must offer port forwarding and have a public IPv4 address (no CGNAT) | none. Some ISPs charge for a public IPv4 address: that is a purchase, needs approval |
| GitHub (repository, Actions CI, releases) | source code, tests, Windows installer builds | €0 | Actions on standard runners are free for **public** repositories (checked December 2026). This repository is public | If the repository is made private, the account's free Actions minutes apply (Windows minutes count double); without a payment method on file GitHub blocks further runs rather than charging. Do not add a payment method or raise the spending limit above $0 |
| download.wireguard.com | WireGuardNT driver DLL, fetched in CI and verified by hash and signature | €0 | none | none |
| Go module proxy, npm registry | build dependencies | €0 | none | none |
| Electron download (GitHub releases) | desktop app runtime at build time | €0 | none | none |
| A second computer or a live USB system you already have | the offline root key and the release-signing key (`halyard-root`) | €0 | none | none. A USB stick you own is enough; no hardware security module is needed or bought |
| GitHub artifact attestations (Sigstore) | build provenance for CI artifacts | €0 | free for public repositories | none; no payment method is involved |
| Let's Encrypt | **not used** by the home setup | €0 | needs a domain name you control | A domain costs money. The home setup uses a private certificate authority instead, which clients pin |

## Optional free services

| Service | Used for | Cost | Limits and terms (checked December 2026) | Financial risk |
| --- | --- | --- | --- | --- |
| deSEC (deSEC e.V., non-profit, Berlin) | dynamic DNS name under dedyn.io ([ddns-update.sh](deploy/ddns-update.sh)) | €0, donation-funded | a small number of names per account; read the current terms at sign-up | none known; no payment details needed to sign up |
| DuckDNS | dynamic DNS under duckdns.org | €0 | 5 subdomains per account | none known |
| Your router's built-in DDNS | same | €0 | depends on the router; some offer only paid providers | do not pick a paid provider in the router menu |
| api.ipify.org, icanhazip.com, api64.ipify.org | `check-home-network.sh` asks them for your public IPv4 and IPv6 address | €0, no account | none | none. They learn your IP address |
| Cloudflare trace and speed test, Google DNS, Quad9 | the app's privacy check and optional speed test, only when you run them | €0, no account | none | none. See [PRIVACY.md](PRIVACY.md) for what they learn |

## Privacy: what €0 can and cannot buy

The surveillance-resistance work added no costs. Every protection below runs on the
software and machines already listed:

| Protection | Cost |
| --- | --- |
| Admin API on loopback only, reached through SSH | €0 (OpenSSH, already on every server) |
| Offline root key and server certificates | €0 (Ed25519 in the Go standard library; a USB stick you own) |
| Server-list replay protection, `caFile` ownership check | €0 |
| VPN servers forgetting client addresses; shorter NAT and DNS cache lifetimes | €0 (kernel and Unbound settings) |
| Integrity tripwire | €0 (systemd timer, `sha256sum`) |
| Build checksums and provenance attestations | €0: GitHub's artifact attestations (Sigstore) are free for public repositories (checked December 2026). If the repository becomes private they need a paid GitHub plan; the CI step would then fail rather than charge, and can be removed |

What €0 can buy, and what it cannot:

| You get at €0 | Needs infrastructure someone else operates (usually paid) |
| --- | --- |
| Protection on untrusted networks (cafés, hotels, airports): they cannot read or change your traffic, see your DNS queries or the sites you visit | Hiding your home IP from the sites you visit |
| Kill switch, DNS and IPv6 leak protection, signed and certified server list | Hiding your browsing destinations from your home ISP |
| A personal server whose logs and retention you control yourself | Multihop through two **independently operated** servers (different operators, providers and ideally countries); two machines you run at home and at a friend's are only partly independent |
| | More than one exit country |
| | Any resistance to traffic correlation (partial at best, even with paid multihop) |

A friend's or relative's machine in another country (`community`) moves your exit there at
€0, with their explicit agreement: sites and your ISP then see their connection instead of
yours. It is not anonymous either: your friend's ISP sees the traffic, and your friend could.

Halyard will not use free public proxies, free VPN servers or anyone else's machine without
consent to add exits: their operators are unknown, so they would make privacy worse.

## Investigated and not used

These could add countries, but each needs payment details or does not fit a VPN. Using any
of them needs the owner's explicit approval first.

| Service | What is free (checked December 2026) | Why not used |
| --- | --- | --- |
| Oracle Cloud Always Free | 2 AMD micro VMs or up to 4 Arm cores / 24 GB, 10 TB outbound traffic a month, in your home region only | **Sign-up needs a credit or debit card** (verification with a temporary authorisation hold). Free resources stay free only on the Always Free tier; upgrading the account to pay-as-you-go makes overuse billable. Idle free VMs may be reclaimed. Region is fixed at sign-up, so one account gives one country |
| AWS Free plan | credits for new accounts, limited months | needs a payment card; the free period ends; traffic is billed per GB after the credits |
| Google Cloud free tier | one e2-micro VM in some US regions | about 1 GB of free outbound traffic a month: useless for a VPN; needs a payment card |
| Microsoft Azure free account | credit for the first month, some services for 12 months | needs a payment card; time-limited |
| Paid VPS (Hetzner, OVHcloud, others) | nothing | costs money; see [docs/costs.md](docs/costs.md) for a future paid network |
| Random free proxies or free VPN servers | n/a | never: unknown operators, no consent, no security |

## Countries at €0

A location exists only where a server really runs. At zero cost that means:

- **Where you have hardware:** your home connection's country (one location).
- **Where someone you know runs it, with their explicit permission:** a friend's or
  relative's machine in another country, set up with the same script and marked
  "community-hosted" in the app.
- **Oracle Always Free:** possibly one more country, only after an approved decision about
  the card requirement.

Lithuania, Germany, the US, the UK, Poland, France and others are therefore **not** available
at €0 unless one of the above applies there. The app can show them as "planned" (`halyard-admin
planned-set ...`), clearly marked as having no server, and never as connectable.

## Not free, needed before any public or commercial service

Listed so they are not mistaken for free: a domain name, a Windows code-signing certificate
(SignPath offers free signing to qualifying open-source projects, by application; not
applied for), an independent security audit, paid servers in each advertised country. See
[docs/costs.md](docs/costs.md).

## Current monthly spend

| Item | Amount |
| --- | --- |
| New subscriptions, services, domains, certificates | €0 |
| Electricity for a home server | already-paid household electricity; see above |
| **Total new spending** | **€0** |

## Round 3 (security fixes): spending

Nothing was bought for round 3. The new checks run on GitHub's free hosted runners
(public repository): a disposable Ubuntu VM for `--reduce-persistence`, two Ubuntu images
and the Windows runner for the reproducible-build comparison. Not bought, and therefore not
done: an Authenticode certificate (Windows shows "unknown publisher"), a Windows machine
that can be rebooted for the reboot test, real routers for the home-network check, and an
independent audit.
