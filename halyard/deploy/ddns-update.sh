#!/usr/bin/env bash
# Keeps a free dynamic DNS name pointing at this home's public address.
# Use it only if your router cannot do this itself (most can: look for
# "DDNS" or "Dynamic DNS" in its settings).
#
#   sudo ./ddns-update.sh install      # asks for provider, name and token
#   ./ddns-update.sh run               # one update (the timer runs this)
#
# Providers (both free of charge; read their current terms before signing
# up, and see COSTS.md):
#   desec    deSEC (deSEC e.V., non-profit, Berlin): names under dedyn.io
#   duckdns  DuckDNS: names under duckdns.org
#
# Tokens go to curl on standard input, never on its command line, so other
# users cannot read them from the process list.
# The token is stored in /etc/halyard-ddns.conf (root only, 0600) and sent
# only to the provider's own update address over HTTPS. The provider sees
# your home's IP address; that is unavoidable for any DNS name pointing at it.
set -euo pipefail
CONF=/etc/halyard-ddns.conf

case ${1:-} in
install)
  [ "$(id -u)" = 0 ] || { echo "run as root"; exit 1; }
  read -rp "Provider (desec or duckdns): " P
  case $P in desec|duckdns) ;; *) echo "unknown provider"; exit 1;; esac
  read -rp "Full name (e.g. myhome.dedyn.io or myhome.duckdns.org): " N
  [[ $N =~ ^[A-Za-z0-9.-]+$ ]] || { echo "bad name"; exit 1; }
  read -rsp "Token: " T; echo
  [[ $T =~ ^[A-Za-z0-9._~-]+$ ]] || { echo "unexpected characters in token"; exit 1; }
  ( umask 077; printf 'PROVIDER=%s\nNAME=%s\nTOKEN=%s\n' "$P" "$N" "$T" > $CONF )
  install -m 0755 "$0" /usr/local/sbin/halyard-ddns
  cat > /etc/systemd/system/halyard-ddns.service <<'UNIT'
[Unit]
Description=Update the Halyard dynamic DNS name
After=network-online.target
Wants=network-online.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/halyard-ddns run
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
UNIT
  cat > /etc/systemd/system/halyard-ddns.timer <<'UNIT'
[Unit]
Description=Update the Halyard dynamic DNS name every 5 minutes
[Timer]
OnBootSec=1min
OnUnitActiveSec=5min
[Install]
WantedBy=timers.target
UNIT
  systemctl daemon-reload
  systemctl enable --now halyard-ddns.timer
  /usr/local/sbin/halyard-ddns run ;;
run)
  # shellcheck source=/dev/null
  . $CONF
  case $PROVIDER in
    desec)
      # deSEC uses the address the request comes from.
      out=$(printf 'user = "%s:%s"\n' "$NAME" "$TOKEN" | curl -4 -fsS --max-time 20 -K - "https://update.dedyn.io/?hostname=$NAME") ;;
    duckdns)
      sub=${NAME%.duckdns.org}
      out=$(printf 'url = "https://www.duckdns.org/update?domains=%s&token=%s&ip="\n' "$sub" "$TOKEN" | curl -4 -fsS --max-time 20 -K -) ;;
    *) echo "unknown provider in $CONF"; exit 1 ;;
  esac
  case $out in good*|nochg*|OK*) echo "ddns: $NAME updated" ;; *) echo "ddns: update failed: $out"; exit 1 ;; esac ;;
*) sed -n 2,18p "$0"; exit 2 ;;
esac
