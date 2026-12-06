# Infrastructure cost of a future paid network

**The current setup costs nothing new:** see [COSTS.md](../COSTS.md) for the zero-cost
personal network and every external service it touches. This page is only for later, if a
network for other people is ever built. Nothing here has been bought.

Estimates for running a Halyard network. Prices moved sharply in 2026 (Hetzner raised cloud
prices in April and again in June), so treat every number here as a starting point and check
the provider's own pricing page before buying. Figures exclude VAT.

## What drives cost

1. **Bandwidth.** Every byte a user downloads crosses the VPN server twice (in and out).
   Typical VPN users move 50 to 150 GB a month; heavy streamers 300 GB+. Plan on about
   **100 GB per active user per month**.
2. **Concurrency.** Usually 10 to 20% of monthly users are connected at the same time, and
   most of them are idle. A 1 Gbit/s server comfortably serves 150 to 300 connected users;
   a 10 Gbit/s server 1,500 to 3,000 (WireGuard is cheap on CPU: 2 to 4 modern cores per
   Gbit/s is plenty).
3. **Country spread.** Each extra country needs at least one server whether or not it is busy.
4. **The control plane** is tiny: one 2 vCPU / 4 GB server handles tens of thousands of users.

## Provider comparison

| Provider type | Example | Monthly | Included traffic | Extra traffic | Good for |
| --- | --- | --- | --- | --- | --- |
| Budget EU cloud | Hetzner (DE, FI) | about €5 to €20 for 2 to 4 vCPU, after the 2026 increases | 20 TB in the EU (much less in US/Singapore) | about €1 per TB | EU nodes, control plane |
| Budget cloud, wide coverage | Vultr, DigitalOcean, Linode | about $6 to $24 | 1 to 6 TB | about $10 per TB | countries Hetzner does not cover |
| Unmetered VPS / dedicated | OVHcloud, many regional hosts | €6 to €60 (VPS), €50 to €150 (dedicated 1 Gbit/s) | often unmetered at a fixed port speed | none | busy nodes |
| 10 Gbit/s dedicated | OVHcloud, Leaseweb, regional | €300 to €1,000 | unmetered or 100 TB+ | varies | large scale |
| Hyperscalers | AWS, Google Cloud, Azure | from $5 | ~100 GB | $0.05 to $0.09 per GB ($50 to $90 per TB) | avoid for traffic; control plane only if you must |

Traffic pricing decides everything: 100 TB a month costs about €80 at Hetzner, about $1,000
at Vultr/DigitalOcean overage rates, and $5,000 to $9,000 at a hyperscaler.

Ownership and jurisdiction also matter for privacy: the app shows each server's provider and
whether it is rented, owned or colocated. Colocating your own hardware costs more but removes
one party who could be compelled to image a server.

## Estimates by size

| Active users / month | Traffic / month | Setup | Approx. cost / month |
| --- | --- | --- | --- |
| 100 | ~10 TB | 1 control plane + 3 nodes (e.g. LT, DE, FI) on budget cloud | **€30 to €60** |
| 1,000 | ~100 TB | 1 control plane + 6 to 8 nodes in 6 countries; extra traffic on 20 TB plans | **€150 to €350** (EU-heavy). Using only $10/TB providers: ~$1,000+ |
| 10,000 | ~1 PB | 2 control planes (standby) + ~10 unmetered 1 Gbit/s dedicated servers in the busiest countries + 20 to 30 small nodes for coverage in 15 to 20 countries | **€2,000 to €5,000** |
| 100,000 | ~10 PB | ~40 to 60 dedicated 10 Gbit/s servers in ~30 countries, monitoring, on-call staff, audits | **€25,000 to €60,000** plus people (2 to 4 engineers) |

Not included: domain and certificates (free with Let's Encrypt), a code-signing certificate
for Windows (€200 to €600 a year), independent audits (typically €15,000 to €60,000 each),
legal advice, and support staff.

## A cheap start

For a first public test with about 100 users:

| Item | Where | Cost |
| --- | --- | --- |
| Control plane | Hetzner cloud, smallest plan | ~€5 |
| Node, Lithuania or Latvia | a Baltic VPS provider | ~€8 to €15 |
| Node, Germany | Hetzner cloud | ~€8 to €20 |
| Node, Finland | Hetzner cloud (Helsinki) | ~€8 to €20 |
| Total | | **~€30 to €60** |

Sources for 2026 price levels:
[Hetzner 2026 price increases (WZ-IT)](https://wz-it.com/en/blog/hetzner-price-increase-june-2026-cpx-ccx-alternatives/),
[Hetzner pricing overview (devshot)](https://devshot.co/blog/hetzner-cloud-pricing),
[Vultr vs DigitalOcean true cost (InfraTally)](https://infratally.com/articles/vultr-vs-digitalocean-vps-true-cost-2026/),
[Cloud VPS cost comparison 2026 (apicalculators)](https://apicalculators.com/blog/cloud-vps-cost-comparison-2026).
