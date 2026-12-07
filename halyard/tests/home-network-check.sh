#!/usr/bin/env bash
# Tests deploy/check-home-network.sh against simulated networks: every
# command it uses to look at the machine or the router (curl, ip, upnpc,
# ss, nft, getent, id) is replaced by a stub that answers for one
# scenario. This tests the script's logic and its read-only promise; it
# says nothing about how real routers answer (not tested on real routers).
set -uo pipefail
cd "$(dirname "$0")/.."
S=$(mktemp -d); trap 'rm -rf "$S"' EXIT
mkdir "$S/bin"
stub() { printf '#!/usr/bin/env bash\n%s\n' "$2" > "$S/bin/$1"; chmod +x "$S/bin/$1"; }
stub curl 'for a; do case $a in
  https://api.ipify.org|https://icanhazip.com) [ -n "${FAKE_PUB:-}" ] && { echo "$FAKE_PUB"; exit 0; } || exit 7;;
  https://api64.ipify.org) [ -n "${FAKE_PUB6:-}" ] && { echo "$FAKE_PUB6"; exit 0; } || exit 7;;
  http://*|https://*) exit ${FAKE_ADMIN:-7};; esac; done; exit 7'
stub ip 'case "$*" in
  "-4 route get 1.1.1.1") [ -n "${FAKE_LAN:-}" ] && echo "1.1.1.1 via ${FAKE_GW:-} dev eth0 src $FAKE_LAN uid 0";;
  "-4 route show default") [ -n "${FAKE_GW:-}" ] && echo "default via $FAKE_GW dev eth0";;
  "-6 addr show scope global") for a in ${FAKE_V6:-}; do echo "    inet6 $a/64 scope global dynamic"; done;;
esac'
stub upnpc 'echo "$*" >> '"$S"'/upnpc.calls
[ -n "${FAKE_UPNP_WAN:-}" ] || exit 1
case $1 in -s) echo "ExternalIPAddress = $FAKE_UPNP_WAN";;
  -l) i=0; IFS=";"; for m in ${FAKE_UPNP_MAPS:-}; do echo " $i $m '"'"'x'"'"' '"'"''"'"' 0"; i=$((i+1)); done;;
  *) exit 1;; esac'
stub ss 'IFS=";"; for l in ${FAKE_SS:-}; do set -- $l; IFS=" " read -r p a <<<"$l"; echo "$p UNCONN 0 0 $a 0.0.0.0:*"; done'
stub nft 'case ${FAKE_FW:-} in
  drop) echo "table inet f { chain input { type filter hook input priority 0; policy drop; } }";;
  rules) echo "table inet firewalld { chain filter_INPUT { type filter hook input priority 10; policy accept; reject with icmpx admin-prohibited } }";;
esac; exit 0'
stub iptables 'case ${FAKE_IPT:-} in drop) echo "-P INPUT DROP";; *) echo "-P INPUT ACCEPT";; esac'
stub getent 'case $1 in ahostsv4) [ -n "${FAKE_DNS4:-}" ] && echo "$FAKE_DNS4 STREAM $2";; ahostsv6) [ -n "${FAKE_DNS6:-}" ] && echo "$FAKE_DNS6 STREAM $2";; esac'
stub id 'echo ${FAKE_UID:-0}'

pass=0 failed=0
run() { # run NAME ARGS... with FAKE_* in the environment; output in $OUT, status in $RC
  OUT=$(env -i HOME="$S" PATH="$S/bin:/usr/bin:/bin" "${ENVV[@]}" bash deploy/check-home-network.sh "$@" 2>&1); RC=$?
}
expect() { # expect DESCRIPTION REGEX
  if grep -qE -- "$2" <<<"$OUT"; then pass=$((pass+1)); echo "PASS  $1"; else failed=$((failed+1)); echo "FAIL  $1 (no match for: $2)"; echo "$OUT" | sed 's/^/      | /'; fi
}
reject() { if grep -qE -- "$2" <<<"$OUT"; then failed=$((failed+1)); echo "FAIL  $1 (unexpected: $2)"; else pass=$((pass+1)); echo "PASS  $1"; fi; }
status() { if [ "$RC" = "$2" ]; then pass=$((pass+1)); echo "PASS  $1"; else failed=$((failed+1)); echo "FAIL  $1 (exit $RC, want $2)"; fi; }

base=(FAKE_PUB=203.0.113.7 FAKE_LAN=192.168.1.10 FAKE_GW=192.168.1.1 FAKE_FW=drop)

ENVV=("${base[@]}" FAKE_UPNP_WAN=203.0.113.7 "FAKE_UPNP_MAPS=UDP 51820->192.168.1.10:51820;TCP 8080->192.168.1.20:80" "FAKE_SS=udp 0.0.0.0:51820;tcp 0.0.0.0:3306;tcp 127.0.0.1:631" FAKE_ADMIN=0)
run
status "public address, router reachable: hosting possible (exit 0)" 0
expect "router WAN address confirmed against the public one" "CONFIRMED +router address matches the public address"
expect "UPnP on is reported as confirmed, with an action" "CONFIRMED +UPnP is on"
expect "existing port forwards are listed" "8080->192.168.1.20:80"
expect "a non-Halyard port forward is flagged" "POSSIBLE +forwarded TCP 8080 -> 192.168.1.20:80 is not a Halyard port"
reject "the VPN's own forward is not flagged" "POSSIBLE +forwarded UDP 51820"
expect "extra listeners are listed" "0.0.0.0:3306"
reject "loopback listeners are not" "127.0.0.1:631"
expect "remote administration is left to the user" "ACTION +in the router's admin page, check that remote administration"
expect "the local firewall is read" "CONFIRMED +incoming connections are filtered \(nftables"
expect "summary counts each category" "^Summary: [0-9]+ confirmed, [0-9]+ possible, [0-9]+ unavailable, [0-9]+ for you to check"

ENVV=("${base[@]}" FAKE_LAN=100.70.1.2)
run
status "CGNAT address on this machine: exit 1" 1
expect "CGNAT on this machine is confirmed" "CONFIRMED +this machine's own address 100.70.1.2 is in 100.64.0.0/10"

ENVV=("${base[@]}" FAKE_UPNP_WAN=100.64.5.5)
run
status "CGNAT address on the router: exit 1" 1
expect "router behind CGNAT is confirmed" "CONFIRMED +the router's own internet address 100.64.5.5 is not public"

ENVV=("${base[@]}" FAKE_UPNP_WAN=198.51.100.9)
run
status "router address differs from the public one: exit 1" 1
expect "double translation is confirmed" "CONFIRMED +router address 198.51.100.9 differs from public address 203.0.113.7"

ENVV=(FAKE_GW=192.168.1.1 FAKE_LAN=192.168.1.10 FAKE_FW=drop)
run
status "no internet, router silent: inconclusive, not a failure (exit 0)" 0
expect "public address is unavailable, not guessed" "UNAVAILABLE +public IPv4 address"
expect "router state is unavailable" "UNAVAILABLE +the router did not answer UPnP/NAT-PMP"
expect "the user is told how to check CGNAT by hand" "ACTION +open the router's status page"
expect "the result says inconclusive" "inconclusive without the public address"

ENVV=("${base[@]}" FAKE_V6=2001:db8::10 "FAKE_SS=tcp [::]:8080")
run
expect "global IPv6 address confirmed" "CONFIRMED +global IPv6 address\(es\) on this machine: 2001:db8::10"
expect "IPv6 exposure without NAT is reported as possible" "POSSIBLE +with IPv6 there is no NAT"
expect "IPv6 listeners are flagged" "POSSIBLE +some of them listen on IPv6 too"
expect "the router's IPv6 firewall is left to the user" "ACTION +check that the router's IPv6 firewall"

ENVV=(FAKE_PUB=203.0.113.7 FAKE_LAN=203.0.113.7 FAKE_GW=203.0.113.1 FAKE_FW=none "FAKE_SS=tcp 0.0.0.0:3306")
run
expect "a machine with the public address itself is flagged as fully exposed" "CONFIRMED +this machine has the public IPv4 address itself"
expect "no firewall (as root) is confirmed" "CONFIRMED +no input firewall policy found"
ENVV+=(FAKE_UID=1000)
run
expect "without root the firewall is unavailable, not assumed" "UNAVAILABLE +firewall rules \(run as root"
# nftables present but empty, filtering done by iptables(-legacy): still seen.
ENVV=("${base[@]}" FAKE_FW=none FAKE_IPT=drop)
run
expect "an iptables drop policy is found even when nft answers" "CONFIRMED +incoming connections are filtered \(iptables INPUT policy DROP"
# firewalld style: input chain with policy accept and a final reject.
ENVV=("${base[@]}" FAKE_FW=rules)
run
expect "input rules without a drop policy are possible, not 'no firewall'" "POSSIBLE +input rules exist but no drop policy"
reject "input rules are not reported as no firewall" "no input firewall policy found"

ENVV=("${base[@]}" FAKE_DNS4=198.51.100.20 FAKE_DNS6=2001:db8::99 FAKE_V6=2001:db8::10)
run --hostname home.example.net
expect "dynamic DNS pointing elsewhere is confirmed" "CONFIRMED +home.example.net points at 198.51.100.20, not 203.0.113.7"
expect "a published IPv6 address is reported" "CONFIRMED +home.example.net also has an IPv6 address"
expect "an IPv6 address that is not this machine's is flagged" "POSSIBLE +that IPv6 address is not one of this machine's"
ENVV=("${base[@]}")
run --hostname nowhere.example.net
expect "an unresolvable name is confirmed" "CONFIRMED +nowhere.example.net does not resolve"

# Read-only: the router was only ever asked questions.
if grep -qE '(^| )-(a|d|r|n|N|U|P|G)( |$)' "$S/upnpc.calls" 2>/dev/null; then
  failed=$((failed+1)); echo "FAIL  the script asked the router to change something: $(sort -u "$S/upnpc.calls" | tr '\n' ' ')"
else
  pass=$((pass+1)); echo "PASS  read-only: only status and list queries were sent to the router ($(sort -u "$S/upnpc.calls" | tr '\n' ' '))"
fi
echo "$pass passed, $failed failed"
[ $failed = 0 ]
