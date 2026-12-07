#!/usr/bin/env bash
# Can this home connection host a VPN server, and what does it expose?
# Read-only: changes nothing on this machine or the router.
#
#   ./check-home-network.sh [--hostname myhome.dedyn.io]
#
# Every finding is reported in one of four categories:
#   CONFIRMED    seen directly (this machine's state, or the router's own answer)
#   POSSIBLE     likely, but not proven from inside the network
#   UNAVAILABLE  could not be checked (tool missing, no answer)
#   ACTION       only you can check or change this (usually in the router)
#
# What it looks at:
#   - the address the internet sees (asks one public "what is my IP" service:
#     api.ipify.org, or icanhazip.com if that fails; they learn this
#     connection's address, nothing else) and the same for IPv6
#   - the router's internet-side address and existing port forwards, if the
#     router answers UPnP/NAT-PMP on the LAN (read-only queries; it never
#     adds or removes a mapping) - CGNAT, UPnP, ports already forwarded
#   - global IPv6 addresses on this machine (reachable without any port
#     forwarding if the router's IPv6 firewall lets traffic in)
#   - services listening on non-loopback addresses, IPv4 and IPv6
#   - this machine's own firewall (nftables / iptables / ufw)
#   - whether the router's admin page answers on the LAN, and what to check
#     about remote administration
#   - that a dynamic DNS name, if given, points at the public addresses
#
# It has not been tested against real routers by its authors: it uses only
# standard UPnP-IGD and NAT-PMP queries, which routers answer differently or
# not at all. What it cannot check: whether a forwarded port is reachable
# from outside. Test that from a phone on mobile data (see README).
set -uo pipefail
HOST=""
while [ $# -gt 0 ]; do case $1 in --hostname) HOST=$2; shift 2;; *) sed -n 2,32p "$0"; exit 2;; esac; done

C=() P=() U=() A=() BLOCKER=0
confirmed()   { printf '  CONFIRMED    %s\n' "$*"; C+=("$*"); }
possible()    { printf '  POSSIBLE     %s\n' "$*"; P+=("$*"); }
unavailable() { printf '  UNAVAILABLE  %s\n' "$*"; U+=("$*"); }
action()      { printf '  ACTION       %s\n' "$*"; A+=("$*"); }
info()        { printf '               %s\n' "$*"; }

in_cgnat() { # 100.64.0.0/10
  local a b; IFS=. read -r a b _ _ <<<"$1"
  [ "$a" = 100 ] && [ "$b" -ge 64 ] && [ "$b" -le 127 ]
}
is_private4() {
  case $1 in 10.*|192.168.*|127.*|169.254.*) return 0;; 172.*)
    local b; b=$(cut -d. -f2 <<<"$1"); [ "$b" -ge 16 ] && [ "$b" -le 31 ];; *) return 1;; esac
}

echo "Public address"
PUB=$(curl -4 -fsS --max-time 8 https://api.ipify.org 2>/dev/null || curl -4 -fsS --max-time 8 https://icanhazip.com 2>/dev/null)
PUB=$(tr -d '[:space:]' <<<"$PUB")
if [[ $PUB =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  confirmed "the internet sees this connection's IPv4 address as $PUB"
else
  unavailable "public IPv4 address (no internet, a blocking proxy, or IPv6-only)"; PUB=""
fi
PUB6=$(curl -6 -fsS --max-time 8 https://api64.ipify.org 2>/dev/null | tr -d '[:space:]')
[[ $PUB6 == *:* ]] && confirmed "the internet sees this connection's IPv6 address as $PUB6" || PUB6=""

echo "This machine"
LAN=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}')
GW=$(ip -4 route show default 2>/dev/null | awk '{print $3; exit}')
info "LAN address ${LAN:-unknown}, router ${GW:-unknown}"
if [ -n "$LAN" ] && [ "$LAN" = "$PUB" ]; then
  confirmed "this machine has the public IPv4 address itself (no router NAT): every listening service below is exposed unless the firewall stops it"
elif [ -n "$LAN" ] && in_cgnat "$LAN"; then
  confirmed "this machine's own address $LAN is in 100.64.0.0/10: carrier-grade NAT, incoming connections cannot reach it"
  BLOCKER=1
fi

echo "Router"
UPNP_S="" WAN=""
if command -v upnpc >/dev/null; then
  UPNP_S=$(upnpc -s 2>/dev/null)
  WAN=$(sed -n 's/^ExternalIPAddress = //p' <<<"$UPNP_S" | head -1)
fi
VIA=UPnP
if [ -z "$WAN" ] && command -v natpmpc >/dev/null && [ -n "$GW" ]; then
  WAN=$(natpmpc -g "$GW" 2>/dev/null | sed -n 's/.*Public IP address : //p' | head -1); VIA=NAT-PMP
fi
if [ -n "$WAN" ]; then
  info "the router reports its internet-side address as $WAN ($VIA)"
  if in_cgnat "$WAN" || is_private4 "$WAN"; then
    confirmed "the router's own internet address $WAN is not public: carrier-grade NAT or a second router in front; port forwarding cannot work"
    BLOCKER=1
  elif [ -n "$PUB" ] && [ "$WAN" != "$PUB" ]; then
    confirmed "router address $WAN differs from public address $PUB: the ISP translates again (CGNAT); port forwarding cannot work"
    BLOCKER=1
  else
    confirmed "router address matches the public address: port forwarding can work"
  fi
else
  if command -v upnpc >/dev/null || command -v natpmpc >/dev/null; then
    unavailable "the router did not answer UPnP/NAT-PMP, so its internet address and port forwards are unknown"
  else
    unavailable "router queries (install miniupnpc and natpmpc for them: apt install miniupnpc natpmpc)"
  fi
  action "open the router's status page and compare its WAN/Internet IP with ${PUB:-the public address}: if they differ, or it starts with 100.64-100.127, 10., 172.16-31. or 192.168., you are behind CGNAT or a second router"
fi
if [ -n "$UPNP_S" ] && [ -n "$WAN" ]; then
  confirmed "UPnP is on: any device or program on the LAN can open ports to the internet without asking"
  action "turn UPnP off in the router and forward the VPN ports by hand (Halyard never uses UPnP)"
  MAPS=$(upnpc -l 2>/dev/null | awk '/^ *[0-9]+ (TCP|UDP) /{print $2, $3}')
  if [ -n "$MAPS" ]; then
    confirmed "ports the router forwards right now (from UPnP):"
    printf '%s\n' "$MAPS" | sed 's/^/                 /'
    while read -r proto map; do
      ext=${map%%->*}; dest=${map#*->}; dport=${dest##*:}
      case "$proto $dport" in "UDP 51820"|"UDP 51821"|"TCP 8443"|"UDP 5183"[0-9]) ;;
        *) possible "forwarded $proto $ext -> $dest is not a Halyard port: something else on the LAN is reachable from the internet";; esac
    done <<<"$MAPS"
  else
    info "UPnP lists no current port forwards (forwards set by hand in the router are not always listed)"
  fi
fi
if [ -n "$GW" ]; then
  if curl -s -o /dev/null --max-time 4 "http://$GW/" 2>/dev/null || curl -sk -o /dev/null --max-time 4 "https://$GW/" 2>/dev/null; then
    info "the router's admin page answers on the LAN at $GW"
  fi
  action "in the router's admin page, check that remote administration (admin access from the internet/WAN) is off and the admin password is not the default"
fi

echo "IPv6"
V6=$(ip -6 addr show scope global 2>/dev/null | awk '/inet6/ && !/temporary/ && !/deprecated/ {sub(/\/.*/,"",$2); print $2}')
if [ -n "$V6" ]; then
  confirmed "global IPv6 address(es) on this machine: $(tr '\n' ' ' <<<"$V6")"
  possible "with IPv6 there is no NAT: services listening on IPv6 can be reached from the internet if the router's IPv6 firewall lets them in"
  action "check that the router's IPv6 firewall blocks incoming connections except UDP 51820 to this machine"
else
  info "no global IPv6 address on this machine"
fi

echo "Listening services"
# Expected: SSH (22), WireGuard (51820), latency (51821), control plane (8443),
# multihop relay (51830-51839), local DNS (53 on loopback/tunnel only).
EXTRA=$(ss -Hlntu 2>/dev/null | awk '{print $1, $5}' | while read -r proto addr; do
  port=${addr##*:}; host=${addr%:*}
  case $host in 127.*|\[::1\]|::1|10.64.*|\[fd68:*) continue;; esac
  case $port in 22|51820|51821|8443|5183[0-9]) continue;; esac
  echo "$proto $addr"
done | sort -u)
if ! command -v ss >/dev/null; then
  unavailable "listening services (ss is not installed)"
elif [ -n "$EXTRA" ]; then
  confirmed "these listen on non-loopback addresses:"
  printf '%s\n' "$EXTRA" | sed 's/^/                 /'
  if grep -qE '(\[::\]|\*|::):' <<<"$EXTRA" && [ -n "$V6" ]; then
    possible "some of them listen on IPv6 too, where the router does no NAT"
  fi
  action "forward only the VPN ports, and stop or firewall the services above if they are not meant for the LAN"
else
  confirmed "nothing listens on the network besides the expected VPN, SSH and control plane ports"
fi

echo "Firewall on this machine"
FW="" RULES=""
# Read every firewall front end that may be in use: nftables and iptables
# can both be active (iptables-legacy next to nft), and firewalld or ufw
# filter with a final reject rule rather than a drop policy.
if command -v nft >/dev/null && NFT=$(nft list ruleset 2>/dev/null); then
  if grep -qE 'hook input .*policy drop' <<<"$NFT"; then FW="nftables input policy drop"
  elif grep -qE 'hook input' <<<"$NFT"; then RULES="nftables has input chains"; fi
fi
if [ -z "$FW" ] && command -v iptables >/dev/null && IPT=$(iptables -S INPUT 2>/dev/null); then
  if grep -q '^-P INPUT DROP' <<<"$IPT"; then FW="iptables INPUT policy DROP"
  elif grep -q '^-A INPUT' <<<"$IPT"; then RULES="${RULES:+$RULES; }iptables has INPUT rules"; fi
fi
if [ -z "$FW" ] && command -v ufw >/dev/null; then ufw status 2>/dev/null | grep -q 'Status: active' && FW="ufw active"; fi
if [ -z "$FW" ] && command -v firewall-cmd >/dev/null; then [ "$(firewall-cmd --state 2>/dev/null)" = running ] && FW="firewalld running"; fi
if [ -n "$FW" ]; then
  confirmed "incoming connections are filtered ($FW)"
elif [ "$(id -u)" != 0 ]; then
  unavailable "firewall rules (run as root to read them)"
elif [ -n "$RULES" ]; then
  possible "input rules exist but no drop policy was found ($RULES); this check cannot tell what they let through"
  action "review them: nft list ruleset / iptables -S"
else
  confirmed "no input firewall policy found: every listening service is reachable from the LAN, and from the internet if forwarded or over IPv6"
  info "home-server.sh adds a firewall table for the VPN; it does not firewall other services you run"
fi

if [ -n "$HOST" ]; then
  echo "Dynamic DNS"
  info "anyone who learns $HOST learns your home address and can see when it changes;"
  info "pick a name without your name or street: it is public in DNS"
  DNS4=$(getent ahostsv4 "$HOST" 2>/dev/null | awk '{print $1; exit}')
  DNS6=$(getent ahostsv6 "$HOST" 2>/dev/null | awk '$1 ~ /:/ && $1 !~ /^::ffff:/ {print $1; exit}')
  if [ -z "$DNS4" ] && [ -z "$DNS6" ]; then
    confirmed "$HOST does not resolve"
    action "check the dynamic DNS updater (ddns-update.sh) and the name"
  else
    if [ -n "$DNS4" ] && [ -n "$PUB" ] && [ "$DNS4" != "$PUB" ]; then
      confirmed "$HOST points at $DNS4, not $PUB"
      possible "the update has not reached DNS yet, or the updater is not running"
    elif [ -n "$DNS4" ]; then confirmed "$HOST points at $DNS4"; fi
    if [ -n "$DNS6" ]; then
      confirmed "$HOST also has an IPv6 address ($DNS6): this machine is published over IPv6 too"
      [ -n "$V6" ] && ! grep -qxF "$DNS6" <<<"$V6" && possible "that IPv6 address is not one of this machine's"
    fi
  fi
fi

echo
echo "Summary: ${#C[@]} confirmed, ${#P[@]} possible, ${#U[@]} unavailable, ${#A[@]} for you to check"
if [ $BLOCKER = 1 ]; then
  cat <<'TXT'
Result: this connection cannot accept incoming VPN connections as it is.
Options that cost nothing:
  - Ask the ISP for a public IPv4 address (some do this free on request;
    some charge - do not accept a charge without deciding to).
  - A machine of a friend or relative with a public address, with their
    explicit permission, set up with home-server.sh.
  - Free cloud tiers exist but usually need a payment card for verification;
    see COSTS.md before signing up for anything.
TXT
  exit 1
fi
[ -n "$PUB" ] || echo "Result: inconclusive without the public address."
echo "If nothing above rules it out, hosting looks possible. Next: forward UDP 51820 (VPN), UDP 51821"
echo "(latency check, optional) and TCP 8443 (control plane) on the router to"
echo "${LAN:-this machine}, then run home-server.sh. Do not enable UPnP for this."
[ ${#A[@]} -gt 0 ] && echo "Go through the ACTION items above first."
exit 0
