#!/usr/bin/env bash
# A complete personal Halyard network on ONE Linux machine you already own
# (an old PC or laptop, a Raspberry Pi 4/5, or a Linux VM on your Windows PC
# with bridged networking). Cost: nothing beyond the electricity.
#
#   sudo ./home-server.sh --hostname myhome.dedyn.io \
#        --country LT --country-name Lithuania --city Vilnius \
#        --bin-dir ./bin [--port 8443] [--id lt-vno-001]
#
# Before running:
#   1. ./check-home-network.sh --hostname <name>  (CGNAT means this cannot work)
#   2. A free dynamic DNS name pointing at your home (deSEC, DuckDNS, or the
#      router's own DDNS), kept up to date by the router or ddns-update.sh.
#   3. On the router, forward to this machine's LAN address:
#        UDP 51820  WireGuard (required)
#        UDP 51821  latency check (optional)
#        TCP 8443   control plane (or your --port)
#      Use manual port forwarding. Do not turn on UPnP for this.
#   4. bin/ holds halyard-control and halyard-node built for this machine:
#        GOOS=linux GOARCH=amd64 go build -o bin/ ./cmd/halyard-control ./cmd/halyard-node
#
# What it does:
#   - control plane on --port with a private certificate authority made here
#     (no domain purchase, no public CA). Clients pin that CA and the
#     list-signing key, so nobody else can impersonate the server.
#   - closed registration: only accounts you create exist
#   - the VPN node on the same machine, marked "home" and allowed to update
#     its address when the dynamic DNS name changes
#   - one account for you, and a client bundle for the Windows app
#
# Administration is never exposed: the admin API listens on 127.0.0.1:8444
# only (use SSH to reach it). An offline root key certifies the VPN server's
# identity, location and key; clients reject servers it has not certified.
#
# Secrets are printed once, at the end, and are not written to any log:
# the admin token, the TOTP secret and the account number. Put them in a
# password manager. The CA private key stays in /root/halyard-home (0600) for
# renewing the certificate; back it up offline or delete it (then renewing
# means new client bundles).
#
# This machine's own firewall rules are added as separate tables; nothing
# existing is removed. The node does turn journald into RAM-only logging and
# turns off rsyslog for the whole machine: use a machine or VM dedicated to
# this if that matters to you.
set -euo pipefail

HOST="" PORT=8443 CC="" CNAME="" CITY="" BINDIR="" ID="" FORCE=0
while [ $# -gt 0 ]; do
  case $1 in
    --hostname) HOST=$2; shift 2;; --port) PORT=$2; shift 2;;
    --country) CC=$2; shift 2;; --country-name) CNAME=$2; shift 2;;
    --city) CITY=$2; shift 2;; --bin-dir) BINDIR=$2; shift 2;;
    --id) ID=$2; shift 2;; --force) FORCE=1; shift;;
    *) echo "unknown option $1"; exit 2;;
  esac
done
HERE=$(cd "$(dirname "$0")" && pwd)
[ -n "$HOST" ] && [ -n "$CC" ] && [ -n "$CNAME" ] && [ -n "$CITY" ] && [ -n "$BINDIR" ] || { sed -n 2,8p "$0"; exit 2; }
[ "$(id -u)" = 0 ] || { echo "run as root"; exit 1; }
[[ $HOST =~ ^[A-Za-z0-9.-]+$ ]] || { echo "bad --hostname"; exit 1; }
[[ $CC =~ ^[A-Z]{2}$ ]] || { echo "--country is a two-letter code, e.g. LT"; exit 1; }
[[ $PORT =~ ^[0-9]+$ ]] && [ "$PORT" -ge 1024 ] && [ "$PORT" -le 65535 ] || { echo "--port must be 1024-65535"; exit 1; }
[[ $CNAME$CITY =~ ^[[:alnum:][:space:].\'-]+$ ]] || { echo "country name and city: letters, spaces, . ' - only"; exit 1; }
for b in halyard-control halyard-node; do [ -x "$BINDIR/$b" ] || { echo "missing $BINDIR/$b"; exit 1; }; done
if [ -z "$ID" ]; then
  c3=$(printf '%s' "$CITY" | tr -cd '[:alpha:]' | tr '[:upper:]' '[:lower:]' | cut -c1-3)
  ID="$(printf '%s' "$CC" | tr '[:upper:]' '[:lower:]')-$c3-001"
fi
[[ $ID =~ ^[a-z]{2}-[a-z]{3}-[0-9]{3}$ ]] || { echo "could not make an id from the city; pass --id like lt-vno-001"; exit 1; }

echo "== Checking the home connection"
if ! "$HERE/check-home-network.sh" --hostname "$HOST"; then
  [ $FORCE = 1 ] || { echo "Stopping. Fix the problems above, or pass --force if you know they do not apply."; exit 1; }
fi
WAN=$(getent ahostsv4 "$HOST" | awk '{print $1; exit}')
[ -n "$WAN" ] || { echo "$HOST does not resolve"; exit 1; }

export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -yq curl openssl python3 wireguard-tools nftables

echo "== Private certificate authority"
H=/root/halyard-home
install -d -m 0700 $H $H/client
if [ ! -f $H/ca.key ]; then
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 3650 \
    -subj "/CN=Halyard home CA ($HOST)" -keyout $H/ca.key -out $H/ca.pem 2>/dev/null
fi
# The node reaches the control plane on 127.0.0.1, clients by name.
openssl req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -subj "/CN=$HOST" \
  -keyout $H/tls.key -out $H/tls.csr 2>/dev/null
printf 'subjectAltName=DNS:%s,IP:127.0.0.1\nextendedKeyUsage=serverAuth\n' "$HOST" > $H/san.ext
openssl x509 -req -in $H/tls.csr -CA $H/ca.pem -CAkey $H/ca.key -CAcreateserial -days 825 \
  -extfile $H/san.ext -out $H/tls.pem 2>/dev/null
chmod 0600 $H/*.key

echo "== Control plane"
install -m 0755 "$BINDIR/halyard-control" /usr/local/bin/halyard-control
id halyard-control >/dev/null 2>&1 || useradd --system --home /var/lib/halyard-control --shell /usr/sbin/nologin halyard-control
install -d -m 0700 -o halyard-control -g halyard-control /var/lib/halyard-control
install -d -m 0750 -g halyard-control /etc/halyard-control
install -m 0644 $H/tls.pem /etc/halyard-control/tls.pem
install -m 0640 -g halyard-control $H/tls.key /etc/halyard-control/tls.key
D=/var/lib/halyard-control
NEWADMIN=""
if [ ! -f $D/signing.key ]; then
  runuser -u halyard-control -- /usr/local/bin/halyard-control init -dir $D >/dev/null
  NEWADMIN=$(runuser -u halyard-control -- /usr/local/bin/halyard-control admin-add -dir $D -name owner -role owner)
fi
PUB=$(runuser -u halyard-control -- /usr/local/bin/halyard-control pubkey -dir $D)
echo "HALYARD_HOSTNAME=$HOST" > /etc/default/halyard-control
install -m 0644 "$HERE/halyard-control.service" /etc/systemd/system/
install -d /etc/systemd/system/halyard-control.service.d
cat > /etc/systemd/system/halyard-control.service.d/home.conf <<UNIT
[Service]
ExecStart=
ExecStart=/usr/local/bin/halyard-control serve -dir $D -listen :$PORT -admin-listen 127.0.0.1:8444 -cert /etc/halyard-control/tls.pem -key /etc/halyard-control/tls.key
AmbientCapabilities=
CapabilityBoundingSet=
UNIT
systemctl daemon-reload
systemctl enable halyard-control
systemctl restart halyard-control
API="https://$HOST:$PORT"
LOCAL=(curl -sS --max-time 10 --noproxy '*' --cacert $H/ca.pem --resolve "$HOST:$PORT:127.0.0.1")
for _ in $(seq 20); do "${LOCAL[@]}" "$API/healthz" >/dev/null 2>&1 && break; sleep 0.5; done
"${LOCAL[@]}" "$API/healthz" >/dev/null || { journalctl -u halyard-control -n 20 --no-pager; exit 1; }
# The admin API exists only on this machine's loopback address.
ADM="http://127.0.0.1:8444"
ADMC=(curl -sS --max-time 10 --noproxy '*')

if [ -z "$NEWADMIN" ]; then
  echo "The control plane was already set up. Log in with your existing owner token:"
  read -rsp "Admin token: " ATOK; echo
  read -rp "Code from your authenticator app: " CODE
else
  ATOK=$(sed -n 's/^Admin token (shown once): //p' <<<"$NEWADMIN")
  ASEC=$(sed -n 's/^TOTP secret.*: //p' <<<"$NEWADMIN")
  CODE=$(python3 - "$ASEC" <<'PY'
import base64, hashlib, hmac, struct, sys, time
k = base64.b32decode(sys.argv[1] + "=" * (-len(sys.argv[1]) % 8))
h = hmac.new(k, struct.pack(">Q", int(time.time()) // 30), hashlib.sha1).digest()
o = h[-1] & 15
print("%06d" % ((struct.unpack(">I", h[o:o + 4])[0] & 0x7fffffff) % 1000000))
PY
)
fi
jget() { python3 -c 'import json,sys; print(json.load(sys.stdin)[sys.argv[1]])' "$1"; }
SESSION=$(printf '{"Name":"owner","Token":"%s","TOTP":"%s"}' "$ATOK" "$CODE" \
  | "${ADMC[@]}" -X POST "$ADM/v1/admin/session" --data-binary @- | jget session)
AUTH="Authorization: Bearer $SESSION"

echo "== VPN node $ID"
install -d -m 0700 /etc/halyard-node
[ -s /etc/halyard-node/wg.key ] || ( umask 077; wg genkey > /etc/halyard-node/wg.key )
NODEPUB=$(wg pubkey < /etc/halyard-node/wg.key)
TOKFILE=$(mktemp); chmod 0600 "$TOKFILE"
if "${ADMC[@]}" -H "$AUTH" "$ADM/v1/admin/nodes" | grep -q "\"id\":\"$ID\""; then
  "${ADMC[@]}" -X POST -H "$AUTH" "$ADM/v1/admin/nodes/$ID/token" -d '{}' | jget nodeToken > "$TOKFILE"
else
  python3 - "$ID" "$CC" "$CNAME" "$CITY" "$WAN" "$NODEPUB" <<'PY' > "$H/node.json"
import json, sys
i, cc, name, city, ip, pub = sys.argv[1:]
print(json.dumps({"id": i, "country": cc, "physicalCountry": cc, "countryName": name, "city": city,
  "ipv4": ip, "port": 51820, "pingPort": 51821, "publicKey": pub,
  "provider": "Home internet connection", "ownership": "home", "protocols": ["wireguard"]}))
PY
  "${ADMC[@]}" -X POST -H "$AUTH" "$ADM/v1/admin/nodes" --data-binary @"$H/node.json" | jget nodeToken > "$TOKFILE"
fi
"${ADMC[@]}" -X PATCH -H "$AUTH" "$ADM/v1/admin/nodes/$ID" -d '{"enabled":true,"dynamicAddress":true}' >/dev/null

echo "== Certifying the node with an offline root key"
# Clients accept only servers certified by this key, so even someone who
# takes over the control plane cannot add a server or swap its key.
if [ ! -f $H/root.key ]; then
  /usr/local/bin/halyard-control root-init -out $H/root.key | tail -1 > $H/root.pub
fi
ROOTPUB=$(cat $H/root.pub)
"${ADMC[@]}" -H "$AUTH" "$ADM/v1/admin/nodes" | python3 -c 'import json,sys; print(json.dumps([n for n in json.load(sys.stdin) if n["id"]==sys.argv[1]][0]))' "$ID" > $H/node-current.json
/usr/local/bin/halyard-control node-cert -root $H/root.key -node $H/node-current.json -days 365 > $H/node-cert.json
"${ADMC[@]}" -X PATCH -H "$AUTH" "$ADM/v1/admin/nodes/$ID" --data-binary @$H/node-cert.json >/dev/null
"$HERE/provision-node.sh" --id "$ID" --control "https://127.0.0.1:$PORT" --token-file "$TOKFILE" \
  --binary "$BINDIR/halyard-node" --ca $H/ca.pem --home-hostname "$HOST" --control-port "$PORT"
shred -u "$TOKFILE" 2>/dev/null || rm -f "$TOKFILE"

echo "== Waiting for the node to report in"
online=0
for _ in $(seq 30); do
  if "${ADMC[@]}" -H "$AUTH" "$ADM/v1/admin/nodes" | python3 -c 'import json,sys; sys.exit(0 if any(n["online"] for n in json.load(sys.stdin)) else 1)'; then online=1; break; fi
  sleep 2
done
[ $online = 1 ] && echo "node $ID is online" || echo "WARNING: node not online yet: journalctl -u halyard-node"

ACCT=""
if [ -n "$NEWADMIN" ]; then
  ACCT=$("${ADMC[@]}" -X POST -H "$AUTH" "$ADM/v1/admin/accounts" -d '{}' | jget account)
fi

echo "== Client bundle"
cp $H/ca.pem $H/client/ca.pem
python3 - "$API" "$PUB" "$ROOTPUB" <<'PY' > $H/client/halyard.json
import json, sys
print(json.dumps({"controlURL": sys.argv[1], "pinnedKeys": [sys.argv[2]], "rootKeys": [sys.argv[3]],
                  "caFile": "C:\\ProgramData\\Halyard\\ca.pem"}, indent=2))
PY
cp "$HERE/home-client-setup.ps1" $H/client/ 2>/dev/null || true

cat <<TXT

Done. Your personal Halyard network:
  Control plane   $API  (private CA, closed registration)
  VPN server      $ID, $CITY, $CNAME, at $WAN (home connection)
  Client bundle   $H/client  (halyard.json, ca.pem, home-client-setup.ps1)
  CA fingerprint  $(openssl x509 -in $H/ca.pem -noout -fingerprint -sha256 | cut -d= -f2)

On the Windows PC: install Halyard, copy the client folder over (USB stick
or your LAN), then in an administrator PowerShell in that folder:
  powershell -ExecutionPolicy Bypass -File .\\home-client-setup.ps1
Then log in in the app with the account number below.

Test from outside your home (phone hotspot): connect, then run the app's
privacy check. It should show $WAN as your address.

Administration is only reachable on this machine (127.0.0.1:8444). From your
computer: ssh -N -L 8444:127.0.0.1:8444 <you>@<this machine>, then halyard-admin.

Move $H/root.key to offline storage (a USB stick kept elsewhere) and delete it
here. You need it only to certify a new or re-keyed server, once a year.
TXT
if [ -n "$NEWADMIN" ]; then
  cat <<TXT

==== SHOWN ONCE - store in a password manager, then clear the terminal ====
  Account number (log in to the app):   $ACCT
  Admin name:                           owner
  Admin token:                          $ATOK
  TOTP secret (add to an authenticator app): $ASEC
  List-signing public key (in halyard.json): $PUB
  Root public key (in halyard.json):         $ROOTPUB
============================================================================
TXT
fi
unset ATOK ASEC SESSION ACCT
