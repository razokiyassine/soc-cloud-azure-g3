#!/usr/bin/env bash
set -euo pipefail
if [[ $EUID -ne 0 ]] || [[ $(hostname -s) != soc-app ]]; then echo 'Run with sudo on soc-app.' >&2; exit 1; fi
root=$(cd "$(dirname "$0")" && pwd)
install -d -m 0755 /usr/local/lib/soccloud
install -m 0644 "$root/forward-logs.py" /usr/local/lib/soccloud/forward-logs.py
install -d -m 0700 /var/lib/soccloud-logs
cat > /etc/systemd/system/soccloud-log-forwarder.service <<'UNIT'
[Unit]
Description=SOC Cloud Lab log metadata forwarder
After=k3s.service rsyslog.service
[Service]
Type=simple
ExecStart=/usr/bin/python3 /usr/local/lib/soccloud/forward-logs.py
Restart=on-failure
RestartSec=5
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ReadWritePaths=/var/lib/soccloud-logs
RestrictAddressFamilies=AF_UNIX
UMask=0077
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable soccloud-log-forwarder.service
systemctl restart soccloud-log-forwarder.service
systemctl is-active soccloud-log-forwarder.service
