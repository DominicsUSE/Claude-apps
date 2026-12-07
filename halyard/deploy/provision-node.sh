#!/usr/bin/env bash
# Turns a fresh Debian 12 / Ubuntu 24.04 server into a Halyard VPN node.
#
#   sudo ./provision-node.sh --id lt-vno-001 --control https://api.example.net \
#        --token-file ./lt-vno-001.token --binary ./halyard-node \
#        --lease-key <control plane list-signing public key> [--ca ca.pem]
#        [--home-hostname myhome.dedyn.io --control-port 8443] [--reduce-persistence]
#
# --reduce-persistence turns off swap and core dumps and mounts /tmp and
# /var/tmp as tmpfs, so less can reach the disk. It does not make the server
# diskless: the OS, the node key and token stay on disk. Check the result
# with halyard-persistence-report.
#
# --home-hostname is for a server on a home connection (see home-server.sh):
# the node reports the address that dynamic DNS name points to, and the
# firewall is added as its own table instead of replacing the machine's
# whole ruleset. --control-port opens the control plane's port on the same
# machine and lets tunnel clients reach it without NAT loopback on the router.
#
# --lease-key is the control plane's list-signing public key (printed by
# setup-control.sh). The node serves clients only while it holds a peer
# lease signed with it, renewed every 10 s and valid for 10 minutes: cut off
# from the control plane, the node stops serving within that time.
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
#     the node key and token are on disk. See PRIVACY.md.
set -euo pipefail

ID="" CONTROL="" TOKEN="" BIN="" CA="" PUBIF="" HOMEHOST="" CTLPORT="" REDUCE="" LEASEKEY=""
while [ $# -gt 0 ]; do
  case $1 in
    --id) ID=$2; shift 2;; --control) CONTROL=$2; shift 2;;
    --token-file) TOKEN=$2; shift 2;; --binary) BIN=$2; shift 2;;
    --ca) CA=$2; shift 2;; --public-if) PUBIF=$2; shift 2;;
    --home-hostname) HOMEHOST=$2; shift 2;; --control-port) CTLPORT=$2; shift 2;;
    --reduce-persistence) REDUCE=1; shift;;
    --lease-key) LEASEKEY=$2; shift 2;;
    *) echo "unknown option $1"; exit 2;;
  esac
done
[ -n "$ID" ] && [ -n "$CONTROL" ] && [ -f "$TOKEN" ] && [ -x "$BIN" ] && [ -n "$LEASEKEY" ] || { sed -n 2,9p "$0"; exit 2; }
case $LEASEKEY in *[!A-Za-z0-9+/=]*) echo "bad --lease-key"; exit 1;; esac
[ ${#LEASEKEY} = 44 ] || { echo "bad --lease-key"; exit 1; }
[ "$(id -u)" = 0 ] || { echo "run as root"; exit 1; }
case $CONTROL in https://*) ;; *) echo "--control must be https://"; exit 1;; esac
case $CTLPORT in ""|[0-9]|[0-9][0-9]|[0-9][0-9][0-9]|[0-9][0-9][0-9][0-9]|[0-9][0-9][0-9][0-9][0-9]) ;; *) echo "bad --control-port"; exit 1;; esac
case $HOMEHOST in ""|*[!A-Za-z0-9.-]*) [ -z "$HOMEHOST" ] || { echo "bad --home-hostname"; exit 1; };; esac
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
HOSTJSON=""
[ -z "$HOMEHOST" ] || HOSTJSON=",\"publicHostname\":\"$HOMEHOST\""
install -d -m 0755 /var/lib/halyard-node
for l in trackers malware; do [ -f /var/lib/halyard-node/$l.txt ] || : > /var/lib/halyard-node/$l.txt; done
cat > /etc/halyard-node/config.json <<JSON
{"controlURL":"$CONTROL","nodeTokenFile":"/etc/halyard-node/token",
 "privateKeyFile":"/etc/halyard-node/wg.key","interface":"wg0","listenPort":51820,
 "pingPort":51821,"upstreamDNS":"127.0.0.1:5335",
 "trackerList":"/var/lib/halyard-node/trackers.txt","malwareList":"/var/lib/halyard-node/malware.txt",
 "maxPeers":500,"capacityMbps":1000,"leaseKeys":["$LEASEKEY"]$CAJSON$HOSTJSON}
JSON
chmod 0600 /etc/halyard-node/config.json

# --- kernel -------------------------------------------------------------
cat > /etc/sysctl.d/90-halyard.conf <<'SYS'
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
net.ipv4.conf.all.rp_filter = 1
net.ipv4.tcp_syncookies = 1
# The connection-tracking table maps each client's tunnel address to the
# sites it talks to, for as long as an entry lives. The default keeps an idle
# established TCP entry for 5 days; keep it for 1 hour (an idle connection
# longer than that must reconnect).
net.netfilter.nf_conntrack_tcp_timeout_established = 3600
net.netfilter.nf_conntrack_udp_timeout_stream = 60
net.ipv4.conf.all.accept_redirects = 0
net.ipv6.conf.all.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
kernel.kptr_restrict = 2
kernel.dmesg_restrict = 1
SYS
modprobe nf_conntrack 2>/dev/null || true
sysctl -q --system

# --- firewall -----------------------------------------------------------
# Host: SSH, WireGuard, the latency probe and multihop ports only.
# Clients: internet only; never each other, the host's other services,
# private networks or the cloud metadata service.
# On a home machine the rules go in their own table and leave the rest of the
# ruleset alone (a packet must pass every table, so nothing else is weakened).
NFTFILE=/etc/nftables.conf HEAD="flush ruleset" CTLRULE="" HOMENAT="" HOMESETS="" HOMEFWD=""
# multihop entry ports; a home server is never a multihop entry
MHRULE="udp dport 52000-52999 accept"
[ -z "$HOMEHOST" ] || MHRULE=""
if [ -n "$HOMEHOST" ] || [ -n "$CTLPORT" ]; then
  # @wan4 holds the address the dynamic DNS name points to: the home
  # router's public address. @home6 holds the home's IPv6 prefix (the /56
  # around each of this host's global addresses; halyard-node keeps it up to
  # date). Tunnel clients reach neither: the router would take them for a
  # device on the home network (its admin page, the home's other networks).
  HOMESETS="set wan4 { type ipv4_addr; }
  set home6 { type ipv6_addr; flags interval; auto-merge; }"
  HOMEFWD="iifname \"wg0\" ip daddr @wan4 drop
    iifname \"wg0\" ip6 daddr @home6 drop"
fi
if [ -n "$HOMEHOST" ]; then
  NFTFILE=/etc/halyard-node/firewall.nft
  HEAD="table inet halyard_node
delete table inet halyard_node"
fi
if [ -n "$CTLPORT" ]; then
  # From outside: open. From the tunnel: only connections the prerouting
  # redirect below delivered (to the home's public address), never the
  # host's own services directly. (After the redirect the packet still
  # arrives on wg0.)
  CTLRULE="iifname != \"wg0\" tcp dport $CTLPORT accept
    iifname \"wg0\" tcp dport $CTLPORT ct status dnat accept"
  # Clients in the tunnel reach the control plane at this home's public
  # address; deliver that here instead of relying on NAT loopback in the
  # router. The control plane then sees the gateway address, not which
  # device is asking.
  HOMENAT="chain prerouting {
    type nat hook prerouting priority -100;
    iifname \"wg0\" ip daddr @wan4 tcp dport $CTLPORT redirect to :$CTLPORT
  }
  chain input_nat {
    type nat hook input priority 100;
    iifname \"wg0\" tcp dport $CTLPORT ct status dnat snat ip to 10.64.0.1
  }"
fi
cat > $NFTFILE <<NFT
#!/usr/sbin/nft -f
$HEAD
table inet halyard_node {
  $HOMESETS
  $HOMENAT
  # Per-source rate limits (an IPv6 /64 or, for the probe, an IPv4 /24
  # counts as one source), so one sender cannot use up everyone's share.
  set ssh4 { type ipv4_addr; size 65535; flags dynamic,timeout; timeout 1m; }
  set ssh6 { type ipv6_addr; size 65535; flags dynamic,timeout; timeout 1m; }
  set probe4 { type ipv4_addr; size 65535; flags dynamic,timeout; timeout 10s; }
  set probe6 { type ipv6_addr; size 65535; flags dynamic,timeout; timeout 10s; }
  set private4 { type ipv4_addr; flags interval; elements = {
    10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12,
    192.168.0.0/16, 224.0.0.0/4, 240.0.0.0/4 } }
  # Networks directly attached to this host (a home LAN's global IPv6
  # prefix, a provider's shared subnet). halyard-node keeps these sets up to
  # date from the routing table, so clients cannot reach the operator's
  # other devices, or the provider's other customers, without going through
  # a router.
  set onlink4 { type ipv4_addr; flags interval; auto-merge; }
  set onlink6 { type ipv6_addr; flags interval; auto-merge; }
  chain input {
    type filter hook input priority 0; policy drop;
    ct state established,related accept
    iif lo accept
    ip protocol icmp accept
    meta l4proto ipv6-icmp accept
    # SSH only from outside the tunnel: VPN clients must not reach the host.
    # (A full set lets new sources through rather than lock the operator out.)
    iifname != "wg0" tcp dport 22 ct state new update @ssh4 { ip saddr limit rate over 10/minute burst 5 packets } drop
    iifname != "wg0" tcp dport 22 ct state new update @ssh6 { ip6 saddr and ffff:ffff:ffff:ffff:: limit rate over 10/minute burst 5 packets } drop
    iifname != "wg0" tcp dport 22 ct state new accept
    $CTLRULE
    udp dport 51820 accept
    # latency probe: rate limited so it cannot be used to reflect traffic
    # (the same limits as halyard-node's own: 50/s per source, 2000/s in all)
    udp dport 51821 update @probe4 { ip saddr and 255.255.255.0 limit rate over 50/second burst 50 packets } drop
    udp dport 51821 update @probe6 { ip6 saddr and ffff:ffff:ffff:ffff:: limit rate over 50/second burst 50 packets } drop
    udp dport 51821 limit rate 2000/second burst 200 packets accept
    $MHRULE
    iifname "wg0" udp dport { 53, 7 } accept
    iifname "wg0" tcp dport { 53, 8080 } accept
  }
  chain forward {
    type filter hook forward priority 0; policy drop;
    ct state established,related accept
    iifname "wg0" oifname "wg0" drop
    iifname "wg0" ip daddr @private4 drop
    iifname "wg0" ip6 daddr { fc00::/7, fe80::/10, ::1/128, ff00::/8 } drop
    iifname "wg0" ip daddr @onlink4 drop
    iifname "wg0" ip6 daddr @onlink6 drop
    $HOMEFWD
    iifname "wg0" fib daddr type local drop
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
if [ -z "$HOMEHOST" ]; then
  systemctl enable --now nftables
  nft -f /etc/nftables.conf
else
  # Keep @wan4 in step with the dynamic DNS name, on every home server: the
  # forward chain drops tunnel traffic to it (and --control-port redirects
  # it). A lookup without an answer keeps the last address. The firewall
  # unit refills it whenever it reloads the table ("-": not fatal while the
  # name does not resolve; the timer catches up).
  cat > /usr/local/sbin/halyard-wan4 <<SH
#!/bin/sh
set -e
ips=\$(getent ahostsv4 "$HOMEHOST" | awk '{print \$1}' | sort -u | tr '\\n' ',' | sed 's/,\$//')
[ -n "\$ips" ] || { echo "could not resolve $HOMEHOST; keeping the last address" >&2; exit 1; }
printf 'flush set inet halyard_node wan4\nadd element inet halyard_node wan4 { %s }\n' "\$ips" | nft -f -
SH
  chmod 0755 /usr/local/sbin/halyard-wan4
  cat > /etc/systemd/system/halyard-firewall.service <<UNIT
[Unit]
Description=Halyard VPN node firewall table
Before=halyard-node.service
After=nftables.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/sbin/nft -f $NFTFILE
ExecStartPost=-/usr/local/sbin/halyard-wan4

[Install]
WantedBy=multi-user.target
UNIT
  cat > /etc/systemd/system/halyard-wan4.service <<UNIT
[Unit]
Description=Update the Halyard home address set
After=halyard-firewall.service network-online.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/halyard-wan4
UNIT
  cat > /etc/systemd/system/halyard-wan4.timer <<UNIT
[Unit]
Description=Update the Halyard home address set every 5 minutes
[Timer]
OnBootSec=30s
OnUnitActiveSec=5min
[Install]
WantedBy=timers.target
UNIT
  systemctl daemon-reload
  systemctl enable --now halyard-firewall
  systemctl restart halyard-firewall
  systemctl enable --now halyard-wan4.timer
  systemctl start halyard-wan4.service || echo "warning: could not resolve $HOMEHOST yet"
fi

# --- DNS resolver: no query log, no persistent cache --------------------
# Debian and Ubuntu's package already declares the root trust anchor
# (root-auto-trust-anchor-file.conf); declaring it a second time makes
# unbound refuse to start. Add it only where nothing else does.
ANCHOR='  auto-trust-anchor-file: "/var/lib/unbound/root.key"'
if grep -rqsE '^[[:space:]]*auto-trust-anchor-file:' /etc/unbound/unbound.conf /etc/unbound/unbound.conf.d --exclude=halyard.conf; then ANCHOR=""; fi
cat > /etc/unbound/unbound.conf.d/halyard.conf <<UNB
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
  # The cache holds the names everyone looked up; cap how long it can.
  cache-max-ttl: 3600
  cache-max-negative-ttl: 300
  harden-glue: yes
  harden-dnssec-stripped: yes
  # Tunnel clients can make Unbound look up names in zones they control:
  # never send queries into private, link-local or metadata ranges (a
  # delegation there would probe the node's own networks), and drop answers
  # pointing into them (DNS rebinding). Unbound only resolves public names;
  # the tunnel's own addresses are answered by halyard-node, not by it.
  do-not-query-localhost: yes
  do-not-query-address: 10.0.0.0/8
  do-not-query-address: 172.16.0.0/12
  do-not-query-address: 192.168.0.0/16
  do-not-query-address: 169.254.0.0/16
  do-not-query-address: 100.64.0.0/10
  do-not-query-address: 127.0.0.0/8
  do-not-query-address: 0.0.0.0/8
  do-not-query-address: fc00::/7
  do-not-query-address: fe80::/10
  do-not-query-address: ::1/128
  private-address: 10.0.0.0/8
  private-address: 172.16.0.0/12
  private-address: 192.168.0.0/16
  private-address: 169.254.0.0/16
  private-address: 100.64.0.0/10
  private-address: 127.0.0.0/8
  private-address: 0.0.0.0/8
  private-address: fc00::/7
  private-address: fe80::/10
  private-address: ::1/128
$ANCHOR
UNB
unbound-checkconf >/dev/null || { unbound-checkconf; echo "unbound configuration rejected"; exit 1; }
systemctl restart unbound || { journalctl -u unbound -n 20 --no-pager; exit 1; }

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

# --- what reaches the disk ------------------------------------------------
install -m 0755 "$(dirname "$0")/halyard-persistence-report" /usr/local/sbin/halyard-persistence-report
if [ -n "$REDUCE" ]; then
  # Swap: memory (keys, client addresses) must not be paged to disk.
  swapoff -a
  [ -f /etc/fstab.halyard-backup ] || cp /etc/fstab /etc/fstab.halyard-backup
  sed -i -E 's|^([^#].*[[:space:]]swap[[:space:]].*)$|# disabled by Halyard: \1|' /etc/fstab
  systemctl mask --now swap.target dev-zram0.swap 2>/dev/null || true
  # Core dumps: nowhere, for any process.
  printf 'kernel.core_pattern=|/bin/false\nfs.suid_dumpable=0\n' > /etc/sysctl.d/91-halyard-nocore.conf
  sysctl -q -p /etc/sysctl.d/91-halyard-nocore.conf
  install -d /etc/systemd/coredump.conf.d /etc/systemd/system.conf.d /etc/security/limits.d
  printf '[Coredump]\nStorage=none\nProcessSizeMax=0\n' > /etc/systemd/coredump.conf.d/halyard.conf
  printf '[Manager]\nDefaultLimitCORE=0\n' > /etc/systemd/system.conf.d/halyard-nocore.conf
  printf '* hard core 0\n' > /etc/security/limits.d/halyard-nocore.conf
  # Temporary files in RAM (from the next boot; /tmp also now if possible).
  grep -qE '^[^#]+[[:space:]]/tmp[[:space:]]' /etc/fstab || echo 'tmpfs /tmp tmpfs defaults,nosuid,nodev,mode=1777,size=256M 0 0' >> /etc/fstab
  grep -qE '^[^#]+[[:space:]]/var/tmp[[:space:]]' /etc/fstab || echo 'tmpfs /var/tmp tmpfs defaults,nosuid,nodev,mode=1777,size=128M 0 0' >> /etc/fstab
  systemctl daemon-reload
fi
/usr/local/sbin/halyard-persistence-report || true

# --- integrity check ----------------------------------------------------
# Records hashes of the agent, its unit, config and firewall now, and checks
# them every 15 minutes, logging a warning on any change. It catches careless
# or automated tampering; an attacker with root can also change the checker,
# so it is a tripwire, not a guarantee.
install -d -m 0700 /var/lib/halyard-integrity
cat > /usr/local/sbin/halyard-integrity <<'SH'
#!/bin/sh
# usage: halyard-integrity baseline|check
set -eu
B=/var/lib/halyard-integrity/baseline
FILES="/usr/local/bin/halyard-node /etc/systemd/system/halyard-node.service /etc/halyard-node/config.json /etc/nftables.conf /etc/halyard-node/firewall.nft /etc/unbound/unbound.conf.d/halyard.conf /etc/sysctl.d/90-halyard.conf /usr/local/sbin/halyard-integrity /usr/local/sbin/halyard-persistence-report"
hashes() { for f in $FILES; do [ -e "$f" ] && sha256sum "$f"; done; }
case ${1:-check} in
  baseline) hashes > "$B"; chmod 0600 "$B"; echo "integrity baseline recorded" ;;
  check)
    if ! hashes | cmp -s - "$B"; then
      logger -p auth.warning -t halyard-integrity "WARNING: Halyard node files changed since the baseline:"
      hashes | diff "$B" - | logger -p auth.warning -t halyard-integrity
      exit 1
    fi ;;
esac
SH
chmod 0755 /usr/local/sbin/halyard-integrity
cat > /etc/systemd/system/halyard-integrity.service <<'UNIT'
[Unit]
Description=Check Halyard node files against their recorded hashes
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/halyard-integrity check
UNIT
cat > /etc/systemd/system/halyard-integrity.timer <<'UNIT'
[Unit]
Description=Check Halyard node files every 15 minutes
[Timer]
OnBootSec=2min
OnUnitActiveSec=15min
[Install]
WantedBy=timers.target
UNIT

# --- service ------------------------------------------------------------
install -m 0644 "$(dirname "$0")/halyard-node.service" /etc/systemd/system/halyard-node.service
systemctl daemon-reload
systemctl enable --now halyard-node
/usr/local/sbin/halyard-integrity baseline
systemctl enable --now halyard-integrity.timer
sleep 2
systemctl --no-pager status halyard-node | head -5
echo
echo "Node $ID is running. WireGuard public key:"
/usr/local/bin/halyard-node -config /etc/halyard-node/config.json -pubkey
[ -n "$HOMEHOST" ] || echo "Enable it on the control plane once it reports healthy (halyard-admin node-enable $ID)."
