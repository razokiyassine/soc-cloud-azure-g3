#!/usr/bin/env bash
# Real HTTP authentication, SQL persistence and authorization checks, no secret output.
set -euo pipefail
[[ $EUID -eq 0 && $(hostname -s) == soc-app ]] || { echo 'Run on soc-app as root only.' >&2; exit 1; }
k3s kubectl -n soc-lab rollout status deployment/soc-web --timeout=60s
k3s kubectl -n soc-lab exec -i deploy/soc-web -- python - <<'PY'
import json, os, secrets, urllib.request, urllib.error
import psycopg

cfg=dict(host=os.environ['DB_HOST'],dbname='soclab',user='socapp',password=os.environ['DB_PASSWORD'],connect_timeout=5)
def count(username,outcome):
    with psycopg.connect(**cfg) as conn:
        return conn.execute('SELECT count(*) FROM login_audit WHERE username=%s AND outcome=%s',(username,outcome)).fetchone()[0]
def login(user,password):
    req=urllib.request.Request('http://127.0.0.1:8080/login',data=json.dumps({'username':user,'password':password}).encode(),headers={'Content-Type':'application/json'},method='POST')
    try:
        with urllib.request.urlopen(req,timeout=8) as resp: return resp.status
    except urllib.error.HTTPError as exc: return exc.code

failed_user='verify-'+secrets.token_hex(5)
before=count('lab-user','success')
ok=login('lab-user',os.environ['LAB_LOGIN_TOKEN'])
bad=login(failed_user,'invalid-'+secrets.token_hex(10))
success_rows=count('lab-user','success')-before
failed_rows=count(failed_user,'failure')
print(f'Valid test authentication: HTTP {ok} (expected 200)')
print(f'Invalid test authentication: HTTP {bad} (expected 401)')
print(f'New persisted successful authentication rows: {success_rows}')
print(f'New persisted failed authentication rows: {failed_rows}')
with psycopg.connect(**cfg) as conn:
    privileges=conn.execute("SELECT has_table_privilege(current_user,'login_audit','SELECT'),has_table_privilege(current_user,'login_audit','INSERT'),has_table_privilege(current_user,'login_audit','DELETE'),has_table_privilege(current_user,'login_audit','UPDATE')").fetchone()
print(f'Application SQL privileges: SELECT={privileges[0]}, INSERT={privileges[1]}, DELETE={privileges[2]}, UPDATE={privileges[3]}')
assert (ok,bad,success_rows,failed_rows)==(200,401,1,1)
assert privileges==(True,True,False,False)
print('Authentication, persistence and least-privilege tests: PASS')
PY

# A short-lived non-root pod without the web label must be unable to reach the DB.
db_service=$(k3s kubectl -n soc-lab get svc postgres -o jsonpath='{.spec.clusterIP}')
db_pod=$(k3s kubectl -n soc-lab get pods -l app=postgres -o jsonpath='{.items[0].status.podIP}')
[[ $db_service =~ ^[0-9.]+$ && $db_pod =~ ^[0-9.]+$ ]]
probe=$(k3s kubectl -n soc-lab create -f - -o name <<YAML
apiVersion: v1
kind: Pod
metadata:
  generateName: db-isolation-check-
  labels: {app: db-isolation-check}
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  terminationGracePeriodSeconds: 0
  securityContext:
    runAsNonRoot: true
    runAsUser: 10001
    runAsGroup: 10001
    seccompProfile: {type: RuntimeDefault}
  containers:
    - name: probe
      image: localhost/soc-web:1.0.1
      imagePullPolicy: Never
      command: [python, -c]
      args:
        - |
          import socket,time,sys
          time.sleep(3)
          outcomes=[]
          for name,host in [('DB service','$db_service'),('DB pod','$db_pod')]:
              try:
                  with socket.create_connection((host,5432),timeout=4): reachable=True
              except OSError: reachable=False
              print(name+': '+('unexpected access - FAIL' if reachable else 'blocked - PASS'),flush=True)
              outcomes.append(not reachable)
          sys.exit(0 if all(outcomes) else 1)
      securityContext:
        readOnlyRootFilesystem: true
        allowPrivilegeEscalation: false
        capabilities: {drop: [ALL]}
      resources:
        requests: {cpu: 10m, memory: 32Mi}
        limits: {cpu: 200m, memory: 128Mi}
YAML
)
trap 'k3s kubectl -n soc-lab delete "$probe" --ignore-not-found --wait=false >/dev/null 2>&1 || true' EXIT
for ((i=0;i<30;i++)); do
  phase=$(k3s kubectl -n soc-lab get "$probe" -o jsonpath='{.status.phase}')
  if [[ $phase == Succeeded || $phase == Failed ]]; then break; fi
  sleep 2
done
k3s kubectl -n soc-lab logs "$probe"
[[ $phase == Succeeded ]]
echo 'NetworkPolicy isolation test: PASS (temporary probe cleaned up)'
