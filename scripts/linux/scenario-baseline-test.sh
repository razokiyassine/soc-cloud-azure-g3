#!/usr/bin/env bash
# Normal private access and a single known-invalid lab login, below alert thresholds.
set -euo pipefail
[[ $(hostname -s) == soc-test ]] || { echo 'TEST VM only.' >&2; exit 1; }
echo "Baseline TEST UTC start: $(date -u +%FT%TZ)"
python3 - <<'PY'
import json,urllib.request,urllib.error
base='http://10.42.10.4:30080'
for path in ('/healthz','/readyz'):
    with urllib.request.urlopen(base+path,timeout=8) as resp: assert resp.status==200
req=urllib.request.Request(base+'/login',data=json.dumps({'username':'lab-user','password':'known-invalid-baseline-value'}).encode(),headers={'Content-Type':'application/json'},method='POST')
try:
    urllib.request.urlopen(req,timeout=8)
except urllib.error.HTTPError as exc:
    assert exc.code==401
else: raise SystemExit('Unexpected login success')
print('Baseline: healthy HTTP/DB and one known-invalid login (below thresholds).')
PY
ssh-keyscan -T 5 -t ed25519 10.42.10.4 2>/dev/null | ssh-keygen -lf -
getent passwd root >/dev/null
echo "Baseline TEST UTC end: $(date -u +%FT%TZ)"
