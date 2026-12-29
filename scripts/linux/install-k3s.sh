#!/usr/bin/env bash
# Run on soc-app only, after the approved Azure VM deployment.
set -euo pipefail
if [[ $EUID -ne 0 ]]; then echo 'Run with sudo bash install-k3s.sh' >&2; exit 1; fi
if [[ $(hostname -s) != soc-app ]]; then echo 'Refusing: this script belongs only on soc-app.' >&2; exit 1; fi
if [[ -e /etc/rancher/k3s/config.yaml ]] || command -v k3s >/dev/null 2>&1; then
  echo 'K3s/config already exists. Inspect before changing an existing cluster.' >&2; exit 1
fi
# Small, audited cluster, no public ingress/load balancer. API stays behind Azure NSG.
install -d -m 0700 /etc/rancher/k3s /var/lib/rancher/k3s/server/logs
cat > /etc/rancher/k3s/audit.yaml <<'YAML'
apiVersion: audit.k8s.io/v1
kind: Policy
omitStages:
  - RequestReceived
rules:
  - level: None
    nonResourceURLs: ["/healthz*", "/livez*", "/readyz*", "/metrics"]
  - level: Metadata
YAML
chmod 0600 /etc/rancher/k3s/audit.yaml
cat > /etc/rancher/k3s/config.yaml <<'YAML'
write-kubeconfig-mode: "0600"
disable:
  - traefik
  - servicelb
secrets-encryption: true
kube-apiserver-arg:
  - audit-policy-file=/etc/rancher/k3s/audit.yaml
  - audit-log-path=/var/lib/rancher/k3s/server/logs/audit.log
  - audit-log-maxage=3
  - audit-log-maxbackup=3
  - audit-log-maxsize=25
YAML
chmod 0600 /etc/rancher/k3s/config.yaml
installer=$(mktemp)
trap 'rm -f -- "$installer"' EXIT
curl --proto '=https' --tlsv1.2 --fail --silent --show-error --location https://get.k3s.io -o "$installer"
# Pin a published non-RC version; K3s installer checks the binary download checksum.
INSTALL_K3S_VERSION='v1.37.3+k3s1' INSTALL_K3S_EXEC='server' sh "$installer"
systemctl is-active k3s
# K3s starts asynchronously; kubectl wait fails immediately if no Node exists yet.
for ((i=0; i<24; i++)); do
  if [[ -n $(k3s kubectl --request-timeout=5s get nodes -o name 2>/dev/null || true) ]]; then break; fi
  sleep 5
done
if [[ -z $(k3s kubectl --request-timeout=5s get nodes -o name 2>/dev/null || true) ]]; then
  echo 'Node registration not detected. Run verify-k3s.sh before any reinstall.' >&2
  exit 1
fi
k3s kubectl wait --for=condition=Ready node --all --timeout=240s
k3s kubectl get nodes -o wide
k3s kubectl get pods -A
printf '\nK3s installation finished; verify API audit and workload traffic separately.\n'
