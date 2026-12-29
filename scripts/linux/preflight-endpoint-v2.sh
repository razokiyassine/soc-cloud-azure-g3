#!/usr/bin/env bash
set -euo pipefail
case "$(hostname -s)" in soc-app|soc-test) ;; *) echo 'Unexpected host'; exit 1;; esac
echo "Host: $(hostname -s)"
echo '--- Endpoint components ---'
for pkg in auditd audispd-plugins rsyslog; do
  if dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q 'install ok installed'; then
    echo "$pkg: installed"
  else
    echo "$pkg: not installed"
  fi
done
for svc in auditd rsyslog azuremonitoragent; do
  status=$(systemctl is-active "$svc" || true)
  echo "$svc: $status"
done
echo '--- Capacity ---'
free -m | awk '/^Mem:/ {print "RAM total MiB: "$2"; available MiB: "$7}'
df -Pm / | awk 'NR==2 {print "Disk free MiB: "$4}'
if command -v auditctl >/dev/null 2>&1; then
  echo '--- Kernel audit state (no rules or paths printed) ---'
  auditctl -s 2>/dev/null | awk '$1 ~ /^(enabled|failure|lost|backlog|backlog_limit)$/ {print}' || true
else
  echo 'auditctl not available'
fi
echo 'Read-only checks; no packages, rules, services or files modified.'