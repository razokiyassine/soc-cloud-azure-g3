#!/usr/bin/env bash
set -euo pipefail
[[ $EUID == 0 && $(hostname -s) == soc-test ]] || exit 1
systemctl is-active --quiet auditd
systemctl is-active --quiet socg3-audit-v2.service
log=/var/log/audit/audit.log
base=/opt/socg3-audit-v2
count_key() {
  python3 - "$log" "$1" <<'PY'
import re, sys
pattern = re.compile(r'(?:^|\s)key="?' + re.escape(sys.argv[2]) + r'"?(?=[^A-Za-z0-9_]|$)')
with open(sys.argv[1], encoding="utf-8", errors="replace") as f:
    print(sum(line.startswith("type=SYSCALL ") and bool(pattern.search(line)) for line in f))
PY
}
inode=$(stat -c '%i' "$log")
e0=$(count_key socg3_v2_exec); f0=$(count_key socg3_v2_file)
/usr/bin/true
scratch=$(mktemp)
printf 'normal\n' > "$scratch"
rm -- "$scratch"
sleep 2
[[ $(count_key socg3_v2_exec) == "$e0" && $(count_key socg3_v2_file) == "$f0" ]] || { echo 'Negative test not confirmed'; exit 1; }
echo 'Normal unmonitored operations: no matching tagged events - PASS'
start=$(date -u '+%Y-%m-%d %H:%M:%S UTC')
"$base/probe"
printf 'Synthetic change at %s\n' "$start" >> "$base/protected.conf"
for i in $(seq 1 40); do
  sleep 1
  e1=$(count_key socg3_v2_exec); f1=$(count_key socg3_v2_file)
  if (( e1 > e0 && f1 > f0 )); then break; fi
done
[[ "$(stat -c '%i' "$log")" == "$inode" ]] || { echo 'Log rotated; repeat test'; exit 1; }
(( e1 > e0 && f1 > f0 )) || { echo 'Expected audit events not observed'; exit 1; }
echo "Test UTC: $start"
echo "Kernel-tagged executable events: $((e1-e0)) - PASS"
echo "Kernel-tagged file modification events: $((f1-f0)) - PASS"
echo 'Local validation PASS; central ingestion and Sentinel incidents unverified.'