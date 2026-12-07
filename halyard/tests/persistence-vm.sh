#!/usr/bin/env bash
# Runs on a DISPOSABLE Linux VM (a GitHub-hosted runner, thrown away after
# the job): provisions a Halyard node with --reduce-persistence and then
# inspects the real operating-system state, not Halyard's own config files.
# Never run this on a machine you care about: it replaces the firewall,
# turns off swap and changes system settings.
#
#   sudo tests/persistence-vm.sh BINDIR REPORT.md
#
# Not covered here (a CI VM cannot be rebooted or have its power cut
# mid-job): what survives a reboot is checked from the boot configuration
# (fstab, sysctl.d, systemd drop-ins), not by rebooting.
set -u
BIN=$1 REPORT=$2
PASS=0 FAIL=0 ROWS=()
ok()  { PASS=$((PASS+1)); echo "PASS  $1"; ROWS+=("| PASS | $1 |"); }
bad() { FAIL=$((FAIL+1)); echo "FAIL  $1 ${2:-}"; ROWS+=("| **FAIL** | $1 ${2:-} |"); }
check() { local d=$1; shift; if "$@"; then ok "$d"; else bad "$d"; return 1; fi; }
info() { echo "INFO  $1"; ROWS+=("| info | $1 |"); }
HERE=$(cd "$(dirname "$0")/.." && pwd)

[ "$(id -u)" = 0 ] || { echo "run as root on a disposable VM"; exit 1; }
info "VM: $(. /etc/os-release; echo "$PRETTY_NAME"), kernel $(uname -r)"
info "before: swap $(tail -n +2 /proc/swaps | wc -l) device(s); core_pattern $(cat /proc/sys/kernel/core_pattern)"
# Make sure there is something to turn off, as on a typical cloud server.
if [ -z "$(tail -n +2 /proc/swaps)" ]; then
  fallocate -l 256M /swapfile-test && chmod 600 /swapfile-test && mkswap -q /swapfile-test && swapon /swapfile-test
  echo '/swapfile-test none swap sw 0 0' >> /etc/fstab
  info "created a 256 MB swap file first (the VM had none)"
fi

# Not under /tmp: provisioning adds a tmpfs /tmp to fstab, and systemd may
# mount it at once, hiding what was there.
T=$(mktemp -d /root/halyard-persistence.XXXXXX)
echo dummy-node-token > $T/token
# The control plane is unreachable on purpose: this tests the host, not
# the VPN. Any valid Ed25519 public key works as the lease key.
"$HERE/deploy/provision-node.sh" --id test-node-001 --control https://127.0.0.1:9 --token-file $T/token \
  --binary "$BIN/halyard-node" --lease-key "$("$BIN/halyard-root" init -dir $T/root 2>/dev/null | tail -1)" \
  --reduce-persistence > $T/provision.log 2>&1
check "provision-node.sh --reduce-persistence completes" test $? = 0 || tail -30 $T/provision.log

# --- swap -------------------------------------------------------------
check "no active swap (/proc/swaps)" sh -c '[ -z "$(tail -n +2 /proc/swaps)" ]'
check "no swap at next boot (/etc/fstab)" sh -c '! grep -qE "^[^#].*[[:space:]]swap[[:space:]]" /etc/fstab'
# Memory pressure must not bring swap back.
python3 -c 'b=bytearray(256*1024*1024)' 2>/dev/null
check "still no swap after memory pressure" sh -c '[ -z "$(tail -n +2 /proc/swaps)" ]'

# --- core dumps -------------------------------------------------------
check "kernel core_pattern discards dumps" sh -c '[ "$(cat /proc/sys/kernel/core_pattern)" = "|/bin/false" ]'
check "setuid programs never dump (fs.suid_dumpable=0)" sh -c '[ "$(cat /proc/sys/fs/suid_dumpable)" = 0 ]'
check "core-dump settings survive a reboot (sysctl.d, systemd, limits)" sh -c 'grep -q "core_pattern=|/bin/false" /etc/sysctl.d/91-halyard-nocore.conf && grep -q "Storage=none" /etc/systemd/coredump.conf.d/halyard.conf && grep -q DefaultLimitCORE=0 /etc/systemd/system.conf.d/halyard-nocore.conf'
mkdir -p $T/crash && before=$(find / -xdev -name 'core*' -newer $T/token -type f 2>/dev/null | wc -l)
(cd $T/crash && ulimit -c unlimited && sh -c 'kill -SEGV $$') 2>/dev/null
sleep 1
after=$(find / -xdev -name 'core*' -newer $T/token -type f 2>/dev/null | wc -l)
check "a crashing process (core limit unlimited) leaves no core file anywhere on disk" test "$after" = "$before"
check "no crash dump stored by systemd-coredump" sh -c '[ -z "$(ls -A /var/lib/systemd/coredump 2>/dev/null)" ]'
check "the node service runs with LimitCORE=0" sh -c '[ "$(systemctl show -p LimitCORE --value halyard-node)" = 0 ]'

# --- logs -------------------------------------------------------------
check "journald keeps logs in RAM only (Storage=volatile)" sh -c 'grep -hsE "^Storage=volatile" /etc/systemd/journald.conf /etc/systemd/journald.conf.d/*.conf | grep -q .'
check "no persistent journal directory in use" sh -c '[ ! -d /var/log/journal ] || [ -z "$(find /var/log/journal -type f -newer '$T'/token)" ]'
journalctl -u halyard-node --no-pager > $T/node.journal 2>&1
check "the node's log has no private key or token" sh -c "! grep -qF \"\$(cat /etc/halyard-node/wg.key)\" $T/node.journal && ! grep -q dummy-node-token $T/node.journal"
if systemctl is-active -q rsyslog; then bad "rsyslog still writes /var/log/syslog"; else ok "rsyslog not writing logs to disk"; fi

# --- temporary files ----------------------------------------------------
check "/tmp and /var/tmp are tmpfs from the next boot (fstab)" sh -c 'grep -qE "^tmpfs[[:space:]]+/tmp[[:space:]]" /etc/fstab && grep -qE "^tmpfs[[:space:]]+/var/tmp[[:space:]]" /etc/fstab'
for d in /tmp /var/tmp; do info "$d is now $(findmnt -n -o FSTYPE --target $d) (tmpfs only after a reboot on this VM)"; done
# The node runs with PrivateTmp=yes: systemd gives it its own folders,
# /tmp/systemd-private-*-halyard-node.service-*/tmp (and the same under
# /var/tmp). Those folders are created by systemd, not by the node, so count
# what is inside them, plus any halyard file anywhere else in /tmp or /var/tmp.
tmpfiles=$( { find /tmp /var/tmp -path '*systemd-private-*halyard-node.service-*/tmp/*' -newer $T/token 2>/dev/null
  find /tmp /var/tmp -newer $T/token -user root -name '*halyard*' -not -path '*systemd-private-*' 2>/dev/null; } )
info "systemd's private temp folders for the node: $(find /tmp /var/tmp -maxdepth 1 -name 'systemd-private-*halyard-node*' 2>/dev/null | tr '\n' ' ')"
check "the node writes nothing under /tmp or /var/tmp (its private temp folders included)" test -z "$tmpfiles"
[ -n "$tmpfiles" ] && printf '      %s\n' $tmpfiles

# --- what stays on disk (by design) -------------------------------------
check "node private key on disk is readable by root only (0600)" sh -c '[ "$(stat -c %a /etc/halyard-node/wg.key)" = 600 ]'
check "node token on disk is readable by root only (0600)" sh -c '[ "$(stat -c %a /etc/halyard-node/token)" = 600 ]'
check "VPN configuration directory is root-only (0700)" sh -c '[ "$(stat -c %a /etc/halyard-node)" = 700 ]'
info "stays on disk by design: the OS, /etc/halyard-node/{wg.key,token,config.json}, the binary, nftables.conf"

# --- nothing broke ---------------------------------------------------------
check "the node service is running" systemctl is-active -q halyard-node
check "the WireGuard interface is up" sh -c 'ip link show wg0 >/dev/null 2>&1'
check "the firewall is loaded" sh -c 'nft list ruleset | grep -q "policy drop"'
check "the machine still reaches the internet (outbound HTTPS)" sh -c 'curl -fsS -m 15 -o /dev/null https://github.com'
check "the resolver works (Unbound on 127.0.0.1:5335)" sh -c 'dig +short +time=5 @127.0.0.1 -p 5335 github.com | grep -q .'

/usr/local/sbin/halyard-persistence-report > $T/report.txt 2>&1
{
  echo "# Reduced-persistence test on a disposable VM"
  echo
  echo "Generated $(date -u +%Y-%m-%dT%H:%MZ) by tests/persistence-vm.sh on a GitHub-hosted runner VM."
  echo "Reboot and power loss were not tested (not possible inside a CI job); boot-time settings were read instead."
  echo
  echo "| Result | Check |"
  echo "|---|---|"
  printf '%s\n' "${ROWS[@]}"
  echo
  echo "## halyard-persistence-report"
  echo '```'
  cat $T/report.txt
  echo '```'
} > "$REPORT"
echo "$PASS passed, $FAIL failed"
[ $FAIL = 0 ]
