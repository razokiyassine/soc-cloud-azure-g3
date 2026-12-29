#!/usr/bin/env bash
# Rebuild only the web workload; keep existing PostgreSQL, PVC and Secret.
set -euo pipefail
if [[ $EUID -ne 0 || $(hostname -s) != soc-app ]]; then echo 'Run on soc-app as root only.' >&2; exit 1; fi
root=/opt/soccloud-lab
tag=localhost/soc-web:1.0.1
grep -q 'RUN chmod 0444 /app/server.py' "$root/app/Dockerfile"
grep -q 'image: localhost/soc-web:1.0.1' "$root/kubernetes/web.yaml"
k3s kubectl -n soc-lab get secret lab-secrets -o name
k3s kubectl -n soc-lab rollout status deployment/postgres --timeout=60s
podman build --tag "$tag" "$root/app"
# Test file readability directly as the image's non-root user; no credentials needed.
podman run --rm --network none --entrypoint python "$tag" -c 'import os; assert os.getuid()==10001; assert os.access("/app/server.py",os.R_OK); print("Non-root UID and source readability: OK")'
archive=$(mktemp --suffix=.tar)
trap 'rm -f -- "$archive"' EXIT
podman save --format docker-archive --output "$archive" "$tag"
k3s ctr images import "$archive"
k3s kubectl apply -f "$root/kubernetes/web.yaml"
k3s kubectl -n soc-lab rollout status deployment/soc-web --timeout=180s
k3s kubectl -n soc-lab get pods,svc,pvc,networkpolicy
