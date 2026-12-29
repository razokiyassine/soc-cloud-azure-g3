#!/usr/bin/env bash
# Functional checks only against the authorized APP private address.
set -euo pipefail
[[ $(hostname -s) == soc-test ]] || { echo 'Run on soc-test only.' >&2; exit 1; }
python3 - <<'PY'
import socket
import urllib.request
import json

host='10.42.10.4'
checks=[]
for path in ('/healthz','/readyz'):
    try:
        with urllib.request.urlopen(f'http://{host}:30080{path}',timeout=8) as response:
            result=json.loads(response.read())
            ok=response.status==200 and (result.get('status')=='ok' if path=='/healthz' else result.get('database')=='ready')
            print(f'APP {path}: HTTP {response.status} {result} — {"PASS" if ok else "FAIL"}')
    except Exception as exc:
        ok=False; print(f'APP {path}: {type(exc).__name__} — FAIL')
    checks.append(ok)
for port,expected in ((22,True),(6443,False),(5432,False)):
    try:
        with socket.create_connection((host,port),timeout=4): actual=True
    except OSError: actual=False
    ok=actual==expected
    print(f'TEST -> APP TCP/{port}: {"reachable" if actual else "not reachable"} — {"PASS" if ok else "FAIL"}')
    checks.append(ok)
raise SystemExit(0 if all(checks) else 1)
PY
