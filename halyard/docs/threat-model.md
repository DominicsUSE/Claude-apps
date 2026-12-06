# Threat model

What Halyard defends against, how, and where it stops.

| Adversary | Wants | Defence | Limits |
| --- | --- | --- | --- |
| Local network (café Wi-Fi, ISP) | read or tamper with traffic, see sites visited | WireGuard encryption; DNS and IPv6 forced into the tunnel; kill switch | sees that you use a VPN, which server, traffic volume and timing |
| Same, while the VPN drops | catch traffic in the gap | kill switch blocks before any change and through reconnects; tested with packet counters | Windows: brief gap at boot and if the service crashes (WFP dynamic session) |
| Websites | your real IP | traffic exits from the server | cookies, logins, fingerprinting are out of scope |
| Malicious config file | run commands as SYSTEM, split traffic silently | scripts rejected, full tunnel required, one peer | none known |
| Network attacker between client and control plane | feed fake servers | TLS plus Ed25519-signed list with pinned keys and expiry | a compromised signing key; keep it offline-backed and rotate by shipping a new pinned key |
| Local unprivileged malware | read keys, change settings | keys only readable by SYSTEM/root; pipe and socket ACLs | malware running as the user can drive the app like the user can (connect, disconnect, change settings); malware with admin rights wins |
| Stolen laptop | reuse the VPN account | revoke the device from another device; keys DPAPI/0600 protected | disk encryption is the user's responsibility |
| Compromised node | read traffic, log users | node sees no accounts; multihop splits knowledge; operator can revoke | a node always sees live traffic of users connected to it |
| Compromised control plane | map accounts to traffic, push fake servers | stores no IPs or connection data; list signing key can be kept off it (future: offline signing) | today the signing key lives on the control plane: an attacker with root there can sign a list. Mitigation: monitor the audit log, restrict access |
| Rogue admin | add a logging node, revoke users | RBAC, TOTP, hash-chained audit log of every action | an owner can do anything; audit makes it visible, not impossible |
| Legal compulsion | user data | data minimisation: there is little to hand over ([privacy](privacy.md)) | an operator can be compelled to start logging; a warrant canary and audits are the counter |
| Global passive observer | correlate users and destinations | none beyond multihop | out of scope for a VPN |

## Assumptions

- The user's OS is not compromised.
- WireGuard, Go's crypto libraries and the OS firewall work as documented.
- The operator configures nodes as `provision-node.sh` does.

## Design choices that follow

- Fail closed everywhere; a protection that cannot be applied is a visible error.
- The privileged service holds all secrets; the UI holds none.
- No feature that needs user identification (no email, no payment data) until it is needed.
- Failover never changes the country the user chose.
