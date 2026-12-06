#!/usr/bin/env bash
# Turns a fresh Debian 12 / Ubuntu 24.04 server into a Halyard VPN node.
#
#   sudo ./provision-node.sh --id lt-vno-001 --control https://api.example.net \
#        --token-file ./lt-vno-001.token --binary ./halyard-node [--ca ca.pem]
#
# The node token comes from the control plane when an operator adds the node
# (POST /v1/admin/nodes). It is copied to /etc/halyard-node/token (0600) and
# should then be deleted from wherever you copied it from.
#
# What this sets up, and what it deliberately does not:
#   - WireGuard (kernel module), nftables NAT and a forward policy that stops
#     clients reaching each other, the host, or private/metadata ranges.
#   - Unbound as the recursive resolver on 127.0.0.1:5335 with query logging
#     off; Halyard's DNS filter sits in front of it on the tunnel addresses.
#   - journald in volatile mode (logs in RAM, capped) and no persistent
#     connection logging. This is NOT a diskless/RAM-only server: the OS,
#     the node key and token are on disk. See docs/privacy.md.
set -euo pipefail

ID="" CONTROL="" TOKEN="" BIN="" CA="" PUBIF=""
while [ $# -gt 0 ]; do
  case $1 in
    --id) ID=$2; shift 2;; --control) CONTROL=$2; shift 2;;
    --token-file) TOKEN=$2; shift 2;; --binary) BIN=$2; shift 2;;
    --ca) CA=$2; shift 2;; --public-if) PUBIF=$2; shift 2;;
    *) echo "unknown option $1"; exit 2;;
  esac
done
[ -n "$ID" ] && [ -n "$CONTROL" ] && [ -f "$TOKEN" ] && [ -x "$BIN" ] || { sed -n 2,8p "$0"; exit 2; }
[ "$(id -u)" = 0 ] || { echo "run as root"; exit 1; }
case $CONTROL in https://*) ;; *) echo "--control must be https://"; exit 1;; esac
PUBIF=${PUBIF:-$(ip -4 route show default | awk '{print $5; exit}')}

export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -yq wireguard-tools nftables unbound ca-certificates

# --- binary, key, token -------------------------------------------------
install -m 0755 "$BIN" /usr/local/bin/halyard-node
install -d -m 0700 /etc/halyard-node
install -m 0600 "$TOKEN" /etc/halyard-node/token
CAJSON=""
if [ -n "$CA" ]; then install -m 0644 "$CA" /etc/halyard-node/ca.pem; CAJSON=',"caCertFile":"/etc/halyard-node/ca.pem"'; fi
install -d -m 0755 /var/lib/halyard-node
for l in trackers malware; do [ -f /var/lib/halyard-node/$l.txt ] || : > /var/lib/halyard-node/$l.txt; done
cat > /etc/halyard-node/config.json <<JSON
{"controlURL":"$CONTROL","nodeTokenFile":"/etc/halyard-node/token",
 "privateKeyFile":"/etc/halyard-node/wg.key","interface":"wg0","listenPort":51820,
 "pingPort":51821,"upstreamDNS":"127.0.0.1:5335",
 "trackerList":"/var/lib/halyard-node/trackers.txt","malwareList":"/var/lib/halyard-node/malware.txt",
 "maxPeers":500,"capacityMbps":1000$CAJSON}
JSON
chmod 0600 /etc/halyard-node/config.json

# --- kernel -------------------------------------------------------------
cat > /etc/sysctl.d/90-halyard.conf <<'SYS'
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
net.ipv4.conf.all.rp_filter = 1
net.ipv4.tcp_syncookies = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
kernel.kptr_restrict = 2
kernel.dmesg_restrict = 1
SYS
sysctl -q --system

# --- firewall -----------------------------------------------------------
# Host: SSH, WireGuard, the latency probe and multihop ports only.
# Clients: internet only; never each other, the host's other services,
# private networks or the cloud metadata service.
cat > /etc/nftables.conf <<NFT
#!/usr/sbin/nft -f
flush ruleset
table inet halyard_node {
  set private4 { type ipv4_addr; flags interval; elements = {
    10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12,
    192.168.0.0/16, 224.0.0.0/4, 240.0.0.0/4 } }
  chain input {
    type filter hook input priority 0; policy drop;
    ct state established,related accept
    iif lo accept
    ip protocol icmp accept
    meta l4proto ipv6-icmp accept
    tcp dport 22 ct state new limit rate 10/minute accept
    udp dport { 51820, 51821, 52000-52999 } accept
    iifname "wg0" udp dport { 53, 7 } accept
    iifname "wg0" tcp dport { 53, 8080 } accept
  }
  chain forward {
    type filter hook forward priority 0; policy drop;
    ct state established,related accept
    iifname "wg0" oifname "wg0" drop
    iifname "wg0" ip daddr @private4 drop
    iifname "wg0" ip6 daddr { fc00::/7, fe80::/10, ::1/128 } drop
    iifname "wg0" oifname "$PUBIF" accept
    # multihop: entry forwards encrypted UDP to exit servers
    oifname "$PUBIF" udp dport 51820 ct status dnat accept
  }
  chain postrouting {
    type nat hook postrouting priority 100;
    ip saddr 10.64.0.0/10 oifname "$PUBIF" masquerade
    ip6 saddr fd68:616c::/64 oifname "$PUBIF" masquerade
  }
}
NFT
systemctl enable --now nftables
nft -f /etc/nftables.conf

# --- DNS resolver: no query log, no persistent cache --------------------
cat > /etc/unbound/unbound.conf.d/halyard.conf <<'UNB'
server:
  interface: 127.0.0.1@5335
  access-control: 127.0.0.0/8 allow
  do-ip6: yes
  verbosity: 0
  log-queries: no
  log-replies: no
  log-servfail: no
  use-syslog: no
  logfile: ""
  hide-identity: yes
  hide-version: yes
  qname-minimisation: yes
  harden-glue: yes
  harden-dnssec-stripped: yes
  auto-trust-anchor-file: "/var/lib/unbound/root.key"
UNB
systemctl restart unbound

# --- logs: RAM only, small ----------------------------------------------
install -d /etc/systemd/journald.conf.d
cat > /etc/systemd/journald.conf.d/halyard.conf <<'JRN'
[Journal]
Storage=volatile
RuntimeMaxUse=32M
MaxRetentionSec=1day
ForwardToSyslog=no
JRN
systemctl restart systemd-journald
# rsyslog would write /var/log/syslog to disk.
systemctl disable --now rsyslog 2>/dev/null || true
rm -rf /var/log/journal

# --- service ------------------------------------------------------------
install -m 0644 "$(dirname "$0")/halyard-node.service" /etc/systemd/system/halyard-node.service
systemctl daemon-reload
systemctl enable --now halyard-node
sleep 2
systemctl --no-pager status halyard-node | head -5
echo
echo "Node $ID is running. WireGuard public key:"
/usr/local/bin/halyard-node -config /etc/halyard-node/config.json -pubkey
echo "Enable it on the control plane once it reports healthy (PATCH /v1/admin/nodes/$ID {\"enabled\":true})."
