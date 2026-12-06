#!/usr/bin/env bash
# Can this home connection host a VPN server? Read-only: changes nothing on
# this machine or the router.
#
#   ./check-home-network.sh [--hostname myhome.dedyn.io]
#
# What it checks:
#   - the address the internet sees (asks one public "what is my IP" service:
#     api.ipify.org, or icanhazip.com if that fails; they learn this
#     connection's address, nothing else)
#   - the address the router's internet side has, if the router answers
#     UPnP/NAT-PMP discovery on the LAN (read-only queries, never a port
#     mapping) - otherwise compare by hand with the router's status page
#   - carrier-grade NAT (CGNAT): an address in 100.64.0.0/10, or a router WAN
#     address different from the public one. With CGNAT, port forwarding on
#     your router cannot work and the ISP must give you a public address
#   - a global IPv6 address on this machine
#   - that a dynamic DNS name, if given, points at the public address
#   - services on this machine that listen on all addresses: once ports are
#     forwarded, anything beyond the VPN ports should not be reachable
#   - whether the router has UPnP on (any LAN device can then open ports)
#
# What it cannot check: whether a forwarded port is reachable from outside.
# Test that from a phone on mobile data once the server runs (see README).
set -uo pipefail
HOST=""
while [ $# -gt 0 ]; do case $1 in --hostname) HOST=$2; shift 2;; *) sed -n 2,21p "$0"; exit 2;; esac; done

ok()   { printf '  ok    %s\n' "$*"; }
warn() { printf '  WARN  %s\n' "$*"; WARNED=1; }
bad()  { printf '  FAIL  %s\n' "$*"; FAILED=1; }
info() { printf '        %s\n' "$*"; }
WARNED=0 FAILED=0

in_cgnat() { # 100.64.0.0/10
  local a b; IFS=. read -r a b _ _ <<<"$1"
  [ "$a" = 100 ] && [ "$b" -ge 64 ] && [ "$b" -le 127 ]
}
is_private4() {
  case $1 in 10.*|192.168.*|127.*|169.254.*) return 0;; 172.*)
    local b; b=$(cut -d. -f2 <<<"$1"); [ "$b" -ge 16 ] && [ "$b" -le 31 ];; *) return 1;; esac
}

echo "Public address"
PUB=$(curl -4 -fsS --max-time 8 https://api.ipify.org 2>/dev/null || curl -4 -fsS --max-time 8 https://icanhazip.com 2>/dev/null | tr -d '[:space:]')
if [[ $PUB =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  ok "the internet sees this connection as $PUB"
else
  warn "could not learn the public IPv4 address (no internet, a blocking proxy, or IPv6-only)"; PUB=""
fi

echo "This machine"
LAN=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}')
GW=$(ip -4 route show default 2>/dev/null | awk '{print $3; exit}')
info "LAN address ${LAN:-unknown}, router ${GW:-unknown}"
if [ -n "$LAN" ] && [ "$LAN" = "$PUB" ]; then
  ok "this machine has the public address itself (no router NAT)"
elif [ -n "$LAN" ] && in_cgnat "$LAN"; then
  bad "this machine's own address $LAN is in 100.64.0.0/10: it sits behind carrier-grade NAT"
fi

echo "Router"
WAN=""
if command -v upnpc >/dev/null; then
  WAN=$(upnpc -s 2>/dev/null | sed -n 's/^ExternalIPAddress = //p' | head -1)
fi
if [ -z "$WAN" ] && command -v natpmpc >/dev/null && [ -n "$GW" ]; then
  WAN=$(natpmpc -g "$GW" 2>/dev/null | sed -n 's/.*Public IP address : //p' | head -1)
fi
if [ -n "$WAN" ]; then
  info "the router reports its internet-side address as $WAN"
  if in_cgnat "$WAN" || is_private4 "$WAN"; then
    bad "the router's own internet address $WAN is not public: carrier-grade NAT (or a second router in front)"
  elif [ -n "$PUB" ] && [ "$WAN" != "$PUB" ]; then
    bad "router address $WAN differs from public address $PUB: the ISP translates again (CGNAT)"
  else
    ok "router address matches the public address: port forwarding can work"
  fi
  if [ -n "$(upnpc -s 2>/dev/null | sed -n 's/^ExternalIPAddress = //p')" ]; then
    warn "the router has UPnP on: any device or program on the LAN can open ports to the internet"
    info "Halyard never uses UPnP. Consider turning it off in the router and forwarding ports by hand."
  fi
else
  warn "the router did not answer UPnP/NAT-PMP (or upnpc/natpmpc are not installed)"
  info "Open the router's status page and compare its WAN/Internet IP with ${PUB:-the public address}."
  info "If they differ, or the WAN IP starts with 100.64-100.127, 10., 172.16-31. or 192.168.,"
  info "you are behind carrier-grade NAT (or a second router)."
fi

echo "IPv6"
V6=$(ip -6 addr show scope global 2>/dev/null | awk '/inet6/ && !/temporary/ && !/deprecated/ {sub(/\/.*/,"",$2); print $2; exit}')
if [ -n "$V6" ]; then
  ok "global IPv6 address $V6"
  info "Clients on IPv6 networks could reach the server directly, if the router's IPv6"
  info "firewall allows UDP 51820 in to this machine. Halyard's server list needs IPv4 today."
else
  info "no global IPv6 address"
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
if [ -n "$EXTRA" ]; then
  warn "these listen on non-loopback addresses (only forward the VPN ports; check these are meant to run):"
  printf '%s\n' "$EXTRA" | sed 's/^/          /'
else
  ok "nothing listens on the network besides the expected VPN, SSH and control plane ports"
fi

if [ -n "$HOST" ]; then
  echo "Dynamic DNS"
  info "Anyone who learns $HOST learns your home address and can see when it changes."
  info "Pick a name that does not contain your name or street; it is public in DNS."
  DNS4=$(getent ahostsv4 "$HOST" 2>/dev/null | awk '{print $1; exit}')
  if [ -z "$DNS4" ]; then
    bad "$HOST does not resolve"
  elif [ -n "$PUB" ] && [ "$DNS4" != "$PUB" ]; then
    warn "$HOST points at $DNS4, not $PUB (still updating, or the updater is not running)"
  else
    ok "$HOST points at $DNS4"
  fi
fi

echo
if [ $FAILED = 1 ]; then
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
echo "If nothing above failed, hosting looks possible. Next: forward UDP 51820 (VPN), UDP 51821"
echo "(latency check, optional) and TCP 8443 (control plane) on the router to"
echo "${LAN:-this machine}, then run home-server.sh. Do not enable UPnP for this."
[ $WARNED = 1 ] && echo "Check the warnings above first."
exit 0
