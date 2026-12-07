#!/usr/bin/env bash
# Installs the Halyard control plane on a Debian/Ubuntu server.
#   sudo ./setup-control.sh --hostname api.example.net --binary ./halyard-control
# DNS for the hostname must point at this server (Let's Encrypt, port 443).
# Prints the list-signing public key (pin it in client builds) and the first
# owner admin's token and TOTP secret. Store those in a password manager:
# they are shown once and never written to a log.
set -euo pipefail
HOST="" BIN=""
while [ $# -gt 0 ]; do case $1 in --hostname) HOST=$2; shift 2;; --binary) BIN=$2; shift 2;; *) exit 2;; esac; done
[ -n "$HOST" ] && [ -x "$BIN" ] || { sed -n 2,7p "$0"; exit 2; }
[ "$(id -u)" = 0 ] || { echo "run as root"; exit 1; }
install -m 0755 "$BIN" /usr/local/bin/halyard-control
id halyard-control >/dev/null 2>&1 || useradd --system --home /var/lib/halyard-control --shell /usr/sbin/nologin halyard-control
install -d -m 0700 -o halyard-control -g halyard-control /var/lib/halyard-control
echo "HALYARD_HOSTNAME=$HOST" > /etc/default/halyard-control
D=/var/lib/halyard-control
if [ ! -f $D/signing.key ]; then
  sudo -u halyard-control /usr/local/bin/halyard-control init -dir $D
  sudo -u halyard-control /usr/local/bin/halyard-control admin-add -dir $D -name owner -role owner
fi
install -m 0644 "$(dirname "$0")/halyard-control.service" /etc/systemd/system/
# journald volatile: the control plane writes no access log, keep it that way.
install -d /etc/systemd/journald.conf.d
# Same retention as the nodes: logs in RAM for at most a day.
printf '[Journal]\nStorage=volatile\nRuntimeMaxUse=64M\nMaxRetentionSec=1day\n' > /etc/systemd/journald.conf.d/halyard.conf
systemctl restart systemd-journald
# rsyslog would copy the journal (SSH logins included) to /var/log on disk.
systemctl disable --now rsyslog 2>/dev/null || true
systemctl daemon-reload
systemctl enable --now halyard-control
echo "Control plane running at https://$HOST"
echo "The admin API listens only on 127.0.0.1:8444 on this server. Reach it with"
echo "  ssh -N -L 8444:127.0.0.1:8444 <you>@$HOST   and then deploy/halyard-admin."
echo "Recommended: certify nodes with an offline root key. Run halyard-root init/sign"
echo "  on a machine that is not part of the network; see README, Server certificates."
echo "Back up $D/signing.key and $D/pepper offline. Losing the pepper invalidates every account."
