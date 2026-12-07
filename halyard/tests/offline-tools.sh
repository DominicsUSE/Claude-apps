#!/usr/bin/env bash
# Tests the offline tools without root or a network: the root key tool
# (certificates, revocation, root self-revocation) and release signing.
set -euo pipefail
cd "$(dirname "$0")/.."
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
go build -o "$W/bin/" ./cmd/halyard-root ./cmd/halyard
R=$W/bin/halyard-root H=$W/bin/halyard
pass=0
ok() { echo "PASS  $1"; pass=$((pass+1)); }
fail() { echo "FAIL  $1"; exit 1; }

# Root key
ROOTPUB=$($R init -dir "$W/root" 2>/dev/null)
[ "${#ROOTPUB}" = 44 ] && ok "root init prints a public key" || fail "root init"
[ "$(stat -c %a "$W/root/root.key")" = 600 ] && ok "root key file is 0600" || fail "root key mode"
$R init -dir "$W/root" 2>/dev/null && fail "init over an existing root" || ok "init refuses an existing directory"

echo '{"id":"lt-vno-001","publicKey":"'"$(head -c32 /dev/urandom | base64)"'","host":"x"}' > "$W/req.json"
echo '{"country":"LT","countryName":"Lithuania","city":"Vilnius","physicalCountry":"LT","provider":"Home","ownership":"home","locationBasis":"operator"}' > "$W/claims.json"
$R sign -dir "$W/root" -request "$W/req.json" -claims "$W/claims.json" -days 30 > "$W/cert.json" 2>/dev/null
grep -q '"cert"' "$W/cert.json" && ok "sign issues a certificate" || fail "sign"
echo '{"country":"LT","countryName":"Lithuania","city":"Vilnius","physicalCountry":"LT","provider":"Home","ownership":"home","locationBasis":"independent"}' > "$W/bad.json"
$R sign -dir "$W/root" -request "$W/req.json" -claims "$W/bad.json" 2>/dev/null && fail "independent without evidence" || ok "'independent' location without evidence is refused"
echo '{"id":"other","country":"LT"}' > "$W/mismatch.json"
$R sign -dir "$W/root" -request "$W/req.json" -claims "$W/mismatch.json" 2>/dev/null && fail "claims for another server" || ok "claims naming another server are refused"
SERIAL=$(python3 -c 'import json,sys,base64; print(json.loads(base64.b64decode(json.load(open(sys.argv[1]))["cert"]["data"]))["serial"])' "$W/cert.json")
[ "$SERIAL" -ge "$(($(date +%s) - 600))" ] && ok "certificate serial follows the clock (survives a state restore)" || fail "serial $SERIAL"
$R revoke -dir "$W/root" -serial "$SERIAL" 2>/dev/null && ok "revoke the issued serial" || fail "revoke"
$R revoke -dir "$W/root" -serial 99 2>/dev/null && fail "revoke unknown" || ok "revoking a serial never issued is refused"
$R crl -dir "$W/root" -days 10 2>/dev/null && ok "revocation list re-signed" || fail "crl"
$R revoke-root -key "$W/root/root.key" -out "$W/rootrev.json" 2>/dev/null && grep -q '"sig"' "$W/rootrev.json" && ok "root self-revocation written" || fail "revoke-root"

# Refuses to run on a machine that looks like a Halyard server.
if [ "$(id -u)" = 0 ] && [ ! -e /etc/halyard ]; then
  mkdir /etc/halyard
  $R init -dir "$W/root2" 2>/dev/null && { rmdir /etc/halyard; fail "init on a server"; } || ok "root tool refuses to run on a Halyard server"
  rmdir /etc/halyard
fi

# Release signing
RELPUB=$($R release-init -dir "$W/root" 2>/dev/null)
[ "${#RELPUB}" = 44 ] && ok "release key created" || fail "release-init"
[ "$RELPUB" != "$ROOTPUB" ] && ok "release key differs from the root key" || fail "same key"
mkdir "$W/dl"; echo installer > "$W/dl/Halyard-VPN-Setup-0.2.0.exe"; echo daemon > "$W/dl/halyardd.exe"
(cd "$W/dl" && sha256sum Halyard-VPN-Setup-0.2.0.exe halyardd.exe > SHA256SUMS.txt)
$R release-sign -dir "$W/root" -product halyard-windows -version 0.2.0 -sums "$W/dl/SHA256SUMS.txt" > "$W/dl/release.json" 2>/dev/null && ok "release 0.2.0 signed" || fail "release-sign"
$R release-sign -dir "$W/root" -product halyard-windows -version 0.1.9 -sums "$W/dl/SHA256SUMS.txt" >/dev/null 2>&1 && fail "older version signed" || ok "signing an older version is refused"
$R release-sign -dir "$W/root" -product halyard-windows -version 0.2.0 -sums "$W/dl/SHA256SUMS.txt" >/dev/null 2>&1 && fail "same version re-signed" || ok "re-signing the same version is refused"

$H verify-release "$RELPUB" halyard-windows 0.1.0 "$W/dl/release.json" "$W/dl/Halyard-VPN-Setup-0.2.0.exe" "$W/dl/halyardd.exe" >/dev/null && ok "verify-release accepts the signed files" || fail "verify"
$H verify-release "$ROOTPUB" halyard-windows - "$W/dl/release.json" "$W/dl/halyardd.exe" 2>/dev/null && fail "wrong key" || ok "a manifest checked against another key is refused"
$H verify-release "$RELPUB" halyard-windows 0.3.0 "$W/dl/release.json" "$W/dl/halyardd.exe" 2>/dev/null && fail "downgrade" || ok "a downgrade is refused"
$H verify-release "$RELPUB" halyard-linux - "$W/dl/release.json" "$W/dl/halyardd.exe" 2>/dev/null && fail "product" || ok "a manifest for another product is refused"
echo trojan > "$W/dl/halyardd.exe"
$H verify-release "$RELPUB" halyard-windows - "$W/dl/release.json" "$W/dl/halyardd.exe" 2>/dev/null && fail "tampered" || ok "a replaced file is refused"
# A CI that holds no release key can only produce checksums: a manifest it
# signs with its own key is refused.
$R release-init -dir "$W/ci" >/dev/null 2>&1
$R release-sign -dir "$W/ci" -product halyard-windows -version 9.9.9 -sums "$W/dl/SHA256SUMS.txt" > "$W/forged.json" 2>/dev/null
$H verify-release "$RELPUB" halyard-windows - "$W/forged.json" "$W/dl/Halyard-VPN-Setup-0.2.0.exe" 2>/dev/null && fail "forged" || ok "a manifest signed by an unpinned key is refused"
echo "$pass passed, 0 failed"
