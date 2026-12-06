# Locations

Halyard ships **no** servers. This page covers which countries make sense, how to check a
country before deploying, and the specific question of Russia.

## Rules for any location

1. A location exists in the app only if a real server is registered, enabled and healthy.
2. `country` is where the exit IP is registered; `physicalCountry` is where the hardware is.
   If they differ, the app labels it "virtual, hosted in X". No unlabelled virtual locations.
3. Confirm the physical location from the provider's data centre list and by latency
   from a nearby city. IP geolocation databases are often wrong in both directions.
4. Prefer fewer real servers in good jurisdictions to many questionable ones.

## Checklist before adding a country

- [ ] VPN operation legal for a foreign operator? Any registration or blocking-list duty?
- [ ] Mandatory data retention for VPN or hosting providers?
- [ ] Sanctions (EU, UK, US) affecting payments to or hosting in the country?
- [ ] Provider with a real data centre there; accepts VPN use in its terms; abuse handling
      that does not require logs you do not keep.
- [ ] At least 1 Gbit/s port and enough included traffic (see [costs](costs.md)).
- [ ] IPv6 available.

## Requested countries

Assessment for planning, not legal advice. "Straightforward" means: EU/EEA or similar rule of
law, no VPN-specific registration duty known, and mainstream providers with local data
centres. Verify with local counsel before launch.

| Country | Assessment | Notes |
| --- | --- | --- |
| Lithuania, Latvia, Estonia, Finland, Sweden, Norway, Denmark | straightforward | Baltic and Nordic data centres widely available; good for users near Russia/Belarus |
| Germany, Netherlands, France, Belgium, Austria, Ireland, Switzerland | straightforward | dense provider choice; Germany/Netherlands cheapest |
| Poland, Czech Republic, Slovakia, Romania, Bulgaria, Greece, Portugal, Spain, Italy | straightforward | fewer budget providers in some; check included traffic |
| United Kingdom | straightforward | Investigatory Powers Act allows retention notices to providers; publish this risk |
| United States, Canada | straightforward | many providers; US has no general retention mandate but broad legal process |
| Japan, South Korea, Singapore, Australia, New Zealand | workable | bandwidth costs higher (Singapore/Australia especially); Australia's assistance and access law should be disclosed |
| Ukraine | workable with care | wartime conditions; power and connectivity risk; providers exist in Kyiv/Lviv |
| Turkey | caution | VPN services are frequently blocked; host-side legal risk; consider a labelled virtual location hosted in Bulgaria or Greece |
| Brazil, Mexico, South Africa | workable | fewer budget providers; check bandwidth pricing |
| India | caution | 2022 CERT-In directions require VPN providers to keep customer records for five years; several VPN providers removed Indian servers. A real server conflicts with Halyard's no-logs design; use a labelled virtual location hosted elsewhere, or skip |
| Russia | not recommended | see below |

Further candidates worth proposing: Iceland, Luxembourg, Hong Kong (caution), Taiwan,
Israel, Chile, Argentina, Moldova, Georgia, Serbia, Croatia, Hungary, Slovenia, Malaysia,
Thailand (caution), UAE (caution: VPN misuse laws).

## Russia

Asked: can Halyard offer real servers in Russia?

**Short answer: not responsibly.** Findings (December 2026; sources are mostly secondary and
change quickly, verify before acting):

- **Federal Law 276-FZ (2017)** requires VPN services available in Russia to connect to
  Roskomnadzor's registry of banned resources and filter it. Services that refuse are
  blocked; by early 2026 Roskomnadzor reported restricting access to 469 VPN services.
  Halyard does not and will not filter on a government's instruction.
- **Hosting.** An amendment adopted in 2026 bars Russian hosting providers from serving VPN
  services that bypass Russian blocks; reported dates for it to take effect differ (mid-2026
  to 1 March 2027). A further bill would create a registry of people running VPNs or proxies on
  Russian hosting. A Russian server would therefore be taken down, or would require
  registration and filtering.
- **Data retention.** The "Yarovaya" laws (374-FZ, 2016) require communications operators and
  "organisers of information distribution" to store metadata and content and give the FSB
  access. Russian traffic routes are also subject to SORM interception equipment at providers.
  A server inside Russia should be assumed to be monitored.
- **Sanctions and payments.** EU, UK and US sanctions restrict many payments to Russian
  companies; major Western providers do not operate there; paying a Russian host from the EU
  is legally and practically difficult.
- **Users in Russia.** Using a VPN is not itself illegal for individuals as of late 2026, but
  advertising VPNs is, and Roskomnadzor actively blocks WireGuard and OpenVPN by protocol
  fingerprint. Halyard has no obfuscation, so it would mostly not work for users inside Russia
  anyway.

**What to do instead**

- For users *outside* Russia who want a Russian exit IP (Russian streaming, banking): a
  **virtual location** with a Russian-registered IP hosted outside Russia is technically
  possible only if a provider sells such IPs legally, and it must be labelled virtual. Most
  sanctions-compliant providers do not. Default recommendation: do not offer it.
- For users *inside* Russia: nearby servers in Finland, Estonia, Latvia and Lithuania give low
  latency. Real usefulness there needs an obfuscated transport (for example WireGuard over
  a TLS-looking or QUIC-looking wrapper), which Halyard does not have yet and which should be
  designed carefully rather than improvised.

Sources consulted:
[Meduza on VPN hosting proposals](https://meduza.io/en/slides/russia-says-it-s-fighting-scammers-its-latest-proposals-would-push-vpn-services-off-russian-servers-tie-esims-to-devices-and-expand-telecom-data-retention),
[Meduza on filtering spending](https://meduza.io/en/feature/2026/10/08/russia-has-spent-a-decade-trying-to-stop-people-from-bypassing-internet-censorship-now-it-plans-to-spend-nearly-60-billion-rubles-over-three-years-on-traffic-filtering),
[Liberum: is a VPN legal in Russia](https://liberum-vps.com/en/blog/is-vpn-legal-in-russia),
[FreeVPNPlanet: Russian VPN laws 2026](https://freevpnplanet.com/blog/are-vpns-legal-in-russia/).

## Adding a country

See the [README](../README.md#add-a-country).
