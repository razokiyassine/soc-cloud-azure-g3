#!/usr/bin/env bash
# Bounded, non-destructive exercises on the private lab app only.
set -euo pipefail
[[ $EUID -eq 0 && $(hostname -s) == soc-app ]] || { echo 'APP VM only.' >&2; exit 1; }
mode=${1:-baseline}
[[ $mode == baseline || $mode == positive ]]
echo "APP scenario $mode UTC start: $(date -u +%FT%TZ)"
k3s kubectl -n soc-lab exec -i deploy/soc-web -- python - "$mode" <<'PY'
import json,os,sys,urllib.request,urllib.error,secrets
import psycopg
mode=sys.argv[1]
base='http://127.0.0.1:8080'
def request(path, data=None):
    req=urllib.request.Request(base+path,data=json.dumps(data).encode() if data else None,headers={'Content-Type':'application/json'})
    try:
        with urllib.request.urlopen(req,timeout=8) as resp: return resp.status
    except urllib.error.HTTPError as exc: return exc.code
def login(password): return request('/login',{'username':'lab-user','password':password})
assert request('/healthz')==200
if mode=='baseline':
    assert login('known-invalid-test-value')==401
    assert login(os.environ['LAB_LOGIN_TOKEN'])==200
    with psycopg.connect(host=os.environ['DB_HOST'],dbname='soclab',user='socapp',password=os.environ['DB_PASSWORD'],connect_timeout=4) as conn: conn.execute('SELECT 1')
    print('Baseline: one refusal, one valid login, health and authorized SQL read OK. No burst or DB auth failure expected.')
else:
    for _ in range(4): assert login('known-invalid-test-value')==401
    assert login(os.environ['LAB_LOGIN_TOKEN'])==200
    print('R01/R02: four intentional refusals and one valid login; no credential guessing.')
    marker=secrets.token_hex(4)
    for i in range(5): assert request(f'/lab-check-{marker}/missing-{i}')==404
    print('R03: five intentional missing routes on private lab app.')
    try:
        with psycopg.connect(host=os.environ['DB_HOST'],dbname='soclab',user='socapp',password='known-invalid-test-value',connect_timeout=4): pass
    except psycopg.OperationalError:
        print('R04: database intentionally refused synthetic wrong password.')
    else: raise SystemExit('Unexpected DB authentication success.')
PY
echo "APP scenario $mode UTC end: $(date -u +%FT%TZ)"
