#!/usr/bin/env bash
# Controlled audit events only in soc-lab; no real secret or privileged role created.
set -euo pipefail
[[ $EUID -eq 0 && $(hostname -s) == soc-app ]] || { echo 'APP VM only.' >&2; exit 1; }
mode=${1:-baseline}
[[ $mode == baseline || $mode == positive ]]
k=(k3s kubectl -n soc-lab)
echo "Kubernetes scenario $mode UTC start: $(date -u +%FT%TZ)"
if [[ $mode == baseline ]]; then
  "${k[@]}" get pods -o name
  "${k[@]}" get configmap postgres-init -o name
  name=baseline-$(openssl rand -hex 4)
  "${k[@]}" create configmap "$name" --from-literal=sample=non-secret
  trap '"${k[@]}" delete configmap "$name" --ignore-not-found --wait=false >/dev/null 2>&1 || true' EXIT
  "${k[@]}" get configmap "$name" -o name
  echo 'Baseline: ordinary authorized resource reads and a non-secret ConfigMap creation.'
  exit 0
fi
name=detcheck-$(openssl rand -hex 4)
trap 'for kind in pod rolebinding role serviceaccount secret configmap; do "${k[@]}" delete "$kind" "$name" --ignore-not-found --wait=false >/dev/null 2>&1 || true; done' EXIT
"${k[@]}" create configmap "$name" --from-literal=sample=non-secret
"${k[@]}" create serviceaccount "$name"
"${k[@]}" create role "$name" --verb=get --resource=configmaps --resource-name="$name"
"${k[@]}" create rolebinding "$name" --role="$name" --serviceaccount="soc-lab:$name"
echo 'R08: disposable rolebinding (only GET on its own ConfigMap).'
"${k[@]}" create secret generic "$name" --from-literal=demo=non-secret-test-marker
"${k[@]}" get secret "$name" -o name
echo 'R09: disposable non-secret marker read; no real credential accessed.'
"${k[@]}" --as="system:serviceaccount:soc-lab:$name" get configmap "$name" -o name
if "${k[@]}" --as="system:serviceaccount:soc-lab:$name" get pods >/dev/null 2>&1; then echo 'Unexpected pod permission.' >&2; exit 1; fi
echo 'R10: denied pod discovery by restricted service account.'
"${k[@]}" create -f - <<YAML
apiVersion: v1
kind: Pod
metadata:
  name: $name
  labels: {app: detection-test}
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  securityContext:
    runAsNonRoot: true
    runAsUser: 10001
    runAsGroup: 10001
    seccompProfile: {type: RuntimeDefault}
  containers:
    - name: check
      image: localhost/soc-web:1.0.1
      imagePullPolicy: Never
      command: [python,-c,"print('Controlled detection pod')"]
      securityContext:
        readOnlyRootFilesystem: true
        allowPrivilegeEscalation: false
        capabilities: {drop: [ALL]}
      resources:
        requests: {cpu: 10m, memory: 32Mi}
        limits: {cpu: 100m, memory: 128Mi}
YAML
echo 'R07: restricted disposable pod created.'
"${k[@]}" exec deploy/soc-web -- python -c 'import os; print("R11: benign exec UID",os.getuid())'
echo "Kubernetes scenario positive UTC end: $(date -u +%FT%TZ); cleanup follows."
