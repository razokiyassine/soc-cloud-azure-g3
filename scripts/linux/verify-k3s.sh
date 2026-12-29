#!/usr/bin/env bash
# Read-only readiness checks; run only on the APP VM as root.
set -euo pipefail
if [[ $EUID -ne 0 || $(hostname -s) != soc-app ]]; then echo 'Run as root on soc-app only.' >&2; exit 1; fi
systemctl is-active k3s
for ((i=0; i<24; i++)); do
  if [[ -n $(k3s kubectl --request-timeout=5s get nodes -o name 2>/dev/null || true) ]]; then break; fi
  sleep 5
done
if [[ -z $(k3s kubectl --request-timeout=5s get nodes -o name 2>/dev/null || true) ]]; then
  echo 'Node registration not detected. Do not reinstall yet.' >&2
  exit 1
fi
k3s kubectl wait --for=condition=Ready node --all --timeout=180s
k3s kubectl get nodes -o wide
k3s kubectl get pods -A
if [[ -s /var/lib/rancher/k3s/server/logs/audit.log ]]; then echo 'Kubernetes API audit log: present and nonempty'; else echo 'Kubernetes API audit log: not confirmed'; fi
k3s secrets-encrypt status
