# Halyard end-to-end test report

Run: 2026-12-07 18:50 UTC on Linux 6.18.44-fc-v1300. Real WireGuard (wireguard-go) tunnels between Linux network namespaces; the ISP router counts every packet.

**83 passed, 0 failed, 2 skipped.**

IPv6 checks were skipped because the test machine's kernel has no IPv6 stack. The CI workflow runs them on a runner with IPv6.

| Result | Check |
| --- | --- |
| PASS | admin login needs token + TOTP and returns a session |
| PASS | node 1 brought up WireGuard and registered |
| PASS | node 2 brought up WireGuard and registered |
| PASS | client daemon starts and answers on its IPC socket |
| PASS | anonymous account created (16-digit number, no personal data) |
| PASS | account number is not stored in plaintext by the client |
| PASS | device private key is stored with 0600 permissions |
| PASS | server list is signed, verified and shows both real servers |
| PASS | a planned location is listed as planned, apart from real servers |
| PASS | admin API does not exist on the public listener |
| PASS | a node token cannot use the admin API |
| PASS | the service's IPC socket is not open to other users (mode 600) |
| PASS | the service publishes its IPC identity key, owned by root and not writable by others |
| PASS | the CLI refuses a fake service that answers on the socket but cannot sign |
| PASS | the CLI refuses an identity key that other users could have replaced |
| PASS | the desktop client accepts the genuine service (signatures, owner checks, protocol) |
| PASS | the desktop client refuses the fake service and shows no status |
| PASS | a server relabelled by the control plane (certificate no longer matches) is refused |
| PASS | restored to its certified identity, the server is accepted again |
| PASS | a server invented by the control plane (enabled, no certificate) is refused |
| PASS | a heartbeat with a different key disables the node (stolen token) |
| PASS | a disabled node gets no peers |
| PASS | a revoked server certificate is refused |
| PASS | re-certified with a new serial, the server is accepted again |
| PASS | replaying the revoked certificate does not bring it back |
| PASS | the root private key is on no online machine (control plane, servers) |
| PASS | latency is measured with real UDP probes |
| PASS | connects to Lithuania with a real WireGuard handshake |
| PASS | kill switch, DNS and IPv6 protection reported active (read back from nftables) |
| PASS | websites see the VPN server's IPv4 address, not the client's (172.30.2.2) |
| skipped | IPv6 goes through the tunnel; websites see the server's IPv6 () (this kernel has no IPv6 stack) |
| PASS | DNS resolves through the tunnel resolver |
| PASS | DNS queries reach the internet from the VPN server, not the client |
| PASS | resolv.conf points only at the tunnel resolver |
| PASS | ISP saw only encrypted VPN packets: zero IPv4 leaks |
| skipped | ISP saw zero IPv6 leaks (this kernel has no IPv6 stack) |
| PASS | ISP saw zero DNS packets from the client |
| PASS | ISP saw VPN traffic (sanity check of the counters) |
| PASS | speed test measures real download, upload, latency and loss over the tunnel |
| PASS | connection survives the client's IP changing (WireGuard roaming) |
| PASS | with the server down, traffic does not fall back to the open internet |
| PASS | no packets leaked while the server was down |
| PASS | dead server detected and failed over automatically |
| PASS | after failover websites see the new server's address |
| PASS | no leaks during failover |
| PASS | a chosen country with no working server stays blocked (no silent country switch) |
| PASS | ... and traffic does not leave unprotected meanwhile |
| PASS | the restarted server is used again once it is back |
| PASS | after the daemon is killed (-9), traffic stays blocked (fail closed) |
| PASS | no leaks after the crash |
| PASS | restarted daemon restores the connection by itself |
| PASS | connection works again after crash recovery |
| PASS | rotate-key generates a new device key |
| PASS | tunnel works with the rotated key |
| PASS | old key removed from the VPN servers |
| PASS | new key present on the VPN servers |
| PASS | the rotated key has a new tunnel address (10.64.0.2/32 -> 10.64.0.3/32); the old one is gone from the servers |
| PASS | tracker domain blocked (NXDOMAIN) when DNS blocking is on |
| PASS | subdomain of a tracker blocked too |
| PASS | normal domains still resolve with blocking on |
| PASS | multihop connects (entry in another country than the exit) |
| PASS | multihop: websites see the exit server (Germany) |
| PASS | multihop: the exit server sees the entry server, never the client |
| PASS | multihop: no leaks |
| PASS | kill switch 'on': after a deliberate disconnect the normal connection works |
| PASS | kill switch 'always': traffic stays blocked after disconnecting |
| PASS | kill switch 'always': status reports blocking |
| PASS | turning 'always' off restores the normal connection |
| PASS | VPN servers forget an idle client's IP address (WireGuard endpoint wiped after 56s idle) |
| PASS | VPN server logs contain no client IP address |
| PASS | no queried domain name in any server, control plane or client log |
| PASS | a node cut off from the control plane removes every peer when its lease runs out (41s; lease 40s) |
| PASS | the node says why it stopped serving |
| PASS | once the control plane is back, the node gets a new lease and serves again |
| PASS | with every server down, connect reports an error (never a fake success) |
| PASS | after a failed connect the kill switch blocks traffic (fail closed) |
| PASS | state is 'blocked' with an explanation |
| PASS | no leaks while blocked |
| PASS | imported configs with scripts are rejected |
| PASS | imported configs without a full tunnel are rejected |
| PASS | tampered server list is rejected |
| PASS | client logs contain no private key |
| PASS | control plane stores no client IP address |
| PASS | control plane log has no client IP address (even after a TLS error from the client) |
| PASS | the client contacted no address other than this network's control plane and servers |
