#!/usr/bin/env bash
set -euo pipefail
case "$(hostname -s)" in soc-app|soc-test) ;; *) exit 1;; esac
echo "Host: $(hostname -s)"
echo '--- Effective OpenSSH settings (no keys printed) ---'
if command -v sshd >/dev/null; then
  sshd -T | awk '$1 ~ /^(passwordauthentication|kbdinteractiveauthentication|pubkeyauthentication|permitrootlogin|permitemptypasswords)$/ {print}'
else
  echo 'sshd unavailable'
fi
echo '--- Update timers (no installation) ---'
for svc in apt-daily.timer apt-daily-upgrade.timer; do
  echo "$svc enabled=$(systemctl is-enabled "$svc" 2>/dev/null || true) active=$(systemctl is-active "$svc" 2>/dev/null || true)"
done
echo '--- Packages already known to be upgradable (cached index only) ---'
apt list --upgradable 2>/dev/null | awk 'NR>1 {n++} END {print "Cached upgradable count: "n+0}'
echo '--- Kernel / UEFI ---'
uname -r
if [[ -d /sys/firmware/efi ]]; then echo 'UEFI: yes'; else echo 'UEFI: no/unknown'; fi
if command -v mokutil >/dev/null; then mokutil --sb-state || true; else echo 'Secure Boot status tool unavailable'; fi
echo 'Read-only posture checks; no updates, reboots or policy changes.'