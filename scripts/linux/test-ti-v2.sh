#!/usr/bin/env bash
# One benign request to the isolated lab app. No scanning or external traffic.
set -euo pipefail
[[ $(hostname -s) == soc-test ]] || { echo 'Run on soc-test only.' >&2; exit 1; }
python3 - <<'PY'
import datetime, urllib.request, urllib.error
print('TI probe start UTC:', datetime.datetime.now(datetime.timezone.utc).isoformat())
try:
    with urllib.request.urlopen('http://10.42.10.4:30080/socg3-v2-ti-probe-not-found', timeout=8) as r:
        raise SystemExit(f'Unexpected HTTP {r.status}')
except urllib.error.HTTPError as e:
    if e.code != 404:
        raise SystemExit(f'Unexpected HTTP {e.code}')
print('TI probe HTTP 404 PASS. Confirm real source IP in workspace; no indicator or alert assumed.')
PY
