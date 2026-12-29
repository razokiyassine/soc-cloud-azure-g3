#!/usr/bin/env bash
# Read-only diagnosis of the already deployed app; never reads or prints Secret values.
set -uo pipefail
if [[ $EUID -ne 0 || $(hostname -s) != soc-app ]]; then echo 'Run on soc-app as root only.' >&2; exit 1; fi
printf '\n--- Workloads, services, PVC ---\n'
k3s kubectl -n soc-lab get pods,deploy,svc,pvc -o wide
printf '\n--- Recent pod events ---\n'
k3s kubectl -n soc-lab get events --field-selector involvedObject.kind=Pod --sort-by=.lastTimestamp | tail -n 6
printf '\n--- DB service backends and DNS labels ---\n'
k3s kubectl -n soc-lab get endpointslices -l kubernetes.io/service-name=postgres
k3s kubectl -n kube-system get pods -l k8s-app=kube-dns -o wide
printf '\n--- App log tail ---\n'
k3s kubectl -n soc-lab logs deploy/soc-web --tail=4 --limit-bytes=450 || true
printf '\n--- App container network and SQL checks (no credentials printed) ---\n'
timeout 35 k3s kubectl -n soc-lab exec -i deploy/soc-web -- python - <<'PY'
import os,socket,urllib.request
import psycopg
host=os.environ['DB_HOST']
try:
    print('App health HTTP:',urllib.request.urlopen('http://127.0.0.1:8080/healthz',timeout=4).status)
except Exception as exc:
    print('App health failed:',type(exc).__name__)
try:
    print('DB DNS:',socket.gethostbyname(host))
except OSError as exc:
    print('DB DNS failed:',type(exc).__name__); raise SystemExit(2)
try:
    with socket.create_connection((host,5432),timeout=4): print('DB TCP/5432: connected')
except OSError as exc:
    print('DB TCP failed:',type(exc).__name__); raise SystemExit(3)
try:
    with psycopg.connect(host=host,dbname='soclab',user='socapp',password=os.environ['DB_PASSWORD'],connect_timeout=4) as conn:
        conn.execute('SELECT 1 FROM login_audit LIMIT 1')
        print('DB login and SQL query: OK')
except psycopg.Error as exc:
    print('DB SQL failed:',type(exc).__name__,'SQLSTATE:',exc.sqlstate or 'none')
    raise SystemExit(4)
PY
