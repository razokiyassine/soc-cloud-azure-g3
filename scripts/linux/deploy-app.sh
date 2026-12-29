#!/usr/bin/env bash
# Execute on soc-app with the uploaded project tree, after K3s Ready.
set -euo pipefail
if [[ $EUID -ne 0 ]] || [[ $(hostname -s) != soc-app ]]; then echo 'Run as root on soc-app only.' >&2; exit 1; fi
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$root"
k3s kubectl get nodes
# Podman is a daemonless OCI builder; K3s/containerd runs the deployed containers.
if ! command -v podman >/dev/null 2>&1; then
  apt-get update
  DEBIAN_FRONTEND=noninteractive apt-get install -y podman
fi
podman --version
podman build --tag localhost/soc-web:1.0.1 "$root/app"
archive=$(mktemp --suffix=.tar)
secret_dir=$(mktemp -d)
trap 'rm -f -- "$archive"; rm -f -- "$secret_dir/postgres-admin" "$secret_dir/app-db" "$secret_dir/lab-token"; rmdir -- "$secret_dir"' EXIT
podman save --format docker-archive --output "$archive" localhost/soc-web:1.0.1
k3s ctr images import "$archive"
k3s ctr images ls | grep 'localhost/soc-web:1.0.1'
k3s kubectl apply -f "$root/kubernetes/namespace.yaml"
if ! k3s kubectl -n soc-lab get secret lab-secrets >/dev/null 2>&1; then
  umask 077
  for item in postgres-admin app-db lab-token; do
    openssl rand -hex 24 | tr -d '\n' > "$secret_dir/$item"
  done
  k3s kubectl -n soc-lab create secret generic lab-secrets --from-file="$secret_dir"
fi
k3s kubectl apply -f "$root/kubernetes/network-policies.yaml"
k3s kubectl apply -f "$root/kubernetes/postgres.yaml"
k3s kubectl -n soc-lab rollout status deployment/postgres --timeout=240s
k3s kubectl apply -f "$root/kubernetes/web.yaml"
k3s kubectl -n soc-lab rollout status deployment/soc-web --timeout=180s
k3s kubectl -n soc-lab get pods,svc,pvc,networkpolicy
printf '\nDeployment finished. Test from TEST at http://10.42.10.4:30080/healthz and /readyz. No secret printed.\n'
