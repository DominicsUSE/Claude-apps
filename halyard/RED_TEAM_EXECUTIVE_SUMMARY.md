# Red team summary (December 2026)

## What was done

We attacked Halyard as hostile, skeptical researchers would. "We" are the developers working
with AI-assisted review teams. **This was not an independent audit.** Nobody outside the
project took part, so the same blind spots may run through all of it.

We attacked from seven positions:

- someone on the internet;
- another user on your computer;
- a hacked control plane;
- a hacked VPN server;
- a rogue administrator;
- a poisoned build or dependency;
- your ISP or the server's hosting provider.

All tests ran on our own code, local test networks and GitHub's build machines. No real
users' data and no production systems were involved.

## What we found

73 issues (2 serious, 18 moderate, 35 minor, 18 informational), plus 12 more found by a
team that attacked the fixes themselves.

**Two were serious:**

- A single signed server list could stop every app from ever accepting a new one. An
  attacker would have needed the list-signing key, for example from a hacked control plane.
- On Windows, connecting could never have worked: a folder the tunnel needs was never
  created. This "failed closed", so nothing leaked, but the main feature was broken. Nobody
  had noticed, because the automated tests never make a real Windows connection.

**18 were moderate.** Examples:

- A hacked control plane could tell a VPN server to send one user's replies to another
  device.
- Another user on the same Windows PC could change which control plane the VPN trusts.
- A rogue Wi-Fi network could pull traffic out of the tunnel when the kill switch was off.
- The app checked the speed of every server from your real IP before connecting, which
  showed your ISP that you use Halyard and listed all its servers.
- The rate limiter could lock out every new user, and it kept a recoverable record of
  visitors' IP addresses for a day.

**The rest were minor** or needed unusual conditions.

**Our privacy page was wrong in several places.** It said things were not recorded that
were in fact recorded, or visible while happening. We have corrected it.

## What was fixed

Every serious and moderate problem that could be fixed in code is fixed, each with an
automated test that fails if the fix is undone.

A separate team then tried to get around the fixes. It found two real ways around them and
six smaller gaps. Those are fixed too.

## What is still exposed

- **Rerouting through a server of the operator's choice.** Server addresses are not part of
  the offline-signed certificates. A hacked control plane can route you through a machine it
  picks. That machine cannot read your traffic, but it learns your IP address.
- **Linking your old and new keys.** A VPN server operator can tell that your device's old
  key and new key belong to the same device.
- **When you connect.** The control plane sees when, and from which IP, you connect.
- **Name lookups.** The control plane's name is visible to your network when the app looks
  it up.
- **Kill switch after a reboot on Linux.** On Linux, "Always" does not block traffic before
  the service starts after a reboot.
- **Windows is unverified.** No real Windows connection has been tested end to end, and the
  Windows build is not code-signed.
- **Limits of any VPN.** Halyard cannot protect you from someone who can watch both ends of
  the connection, from legal orders to server operators or hosting companies, or from malware
  on your computer. It does not make you anonymous, and it is not unhackable.

## What we recommend

1. Before relying on Halyard on Windows, test it on a real Windows PC.
2. Before wider use, have an independent security firm or reviewer check the trust chain,
   the Windows client and the server setup.

The full details are in [SECURITY_AUDIT_FINAL.md](SECURITY_AUDIT_FINAL.md) and
[RED_TEAM_FINDINGS.md](RED_TEAM_FINDINGS.md).
