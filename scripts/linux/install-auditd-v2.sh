#!/usr/bin/env bash
set -euo pipefail
[[ $EUID == 0 && $(hostname -s) == soc-test ]] || exit 1
base=/opt/socg3-audit-v2
rules=/etc/audit/rules.d/65-socg3-v2.rules
unit=/etc/systemd/system/socg3-audit-v2.service
forward=/usr/local/lib/socg3-audit-v2.py
for p in "$base" "$rules" "$unit" "$forward"; do
  [[ ! -e "$p" ]] || { echo 'Existing V2 configuration; stop without overwrite'; exit 1; }
done
systemctl is-active --quiet rsyslog
systemctl is-active --quiet azuremonitoragent
if ! command -v auditctl >/dev/null; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq --no-install-recommends auditd
fi
systemctl is-active --quiet auditd
auditctl -s | grep -Eq '^enabled[[:space:]]+1$' || { echo 'Audit kernel not enabled/mutable'; exit 1; }
[[ -f /var/log/audit/audit.log ]]
install -d -m 0700 "$base"
install -m 0700 /usr/bin/true "$base/probe"
printf '%s\n' 'Synthetic lab configuration' > "$base/protected.conf"
chmod 0600 "$base/protected.conf"
install -d -m 0755 /usr/local/lib
cat > "$forward" <<'PY'
import json
import re
import subprocess
import syslog

syslog.openlog("socg3-audit-v2", syslog.LOG_PID, syslog.LOG_LOCAL0)
p = subprocess.Popen(["/usr/bin/tail", "-n", "0", "-F", "/var/log/audit/audit.log"],
                     stdout=subprocess.PIPE, text=True, encoding="utf-8", errors="replace")
for line in p.stdout:
    if not line.startswith("type=SYSCALL "):
        continue
    event = re.search(r"msg=audit\((\d+\.\d+):(\d+)\)", line)
    key = re.search(r'(?:^|\s)key="?([A-Za-z0-9_]+)"?(?:\s|$)', line)
    success = re.search(r"(?:^|\s)success=(yes|no)(?:\s|$)", line)
    if not event or not key or key.group(1) not in {"socg3_v2_exec", "socg3_v2_file"} or not success:
        continue
    payload = {"event_source":"linux-audit-v2", "key":key.group(1),
               "audit_time":event.group(1), "audit_serial":event.group(2), "success":success.group(1)}
    syslog.syslog(syslog.LOG_NOTICE, json.dumps(payload, separators=(",", ":")))
raise SystemExit(p.wait() or 1)
PY
chmod 0644 "$forward"
cat > "$unit" <<'UNIT'
[Unit]
Description=SOC G3 filtered Linux audit metadata forwarder
After=auditd.service rsyslog.service
Requires=auditd.service
[Service]
Type=simple
ExecStart=/usr/bin/python3 /usr/local/lib/socg3-audit-v2.py
Restart=on-failure
RestartSec=3
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
RestrictAddressFamilies=AF_UNIX
[Install]
WantedBy=multi-user.target
UNIT
auditctl -w "$base/probe" -p x -k socg3_v2_exec
auditctl -w "$base/protected.conf" -p wa -k socg3_v2_file
printf '%s\n' "-w $base/probe -p x -k socg3_v2_exec" "-w $base/protected.conf -p wa -k socg3_v2_file" > "$rules"
chmod 0640 "$rules"
systemctl daemon-reload
systemctl enable --now socg3-audit-v2.service
sleep 2
systemctl is-active --quiet socg3-audit-v2.service
auditctl -l | grep -E 'socg3_v2_(exec|file)'
echo 'Auditd and filtered forwarder active; two persistent synthetic-object rules installed.'
echo 'Run separate test; central ingestion not yet validated.'