#!/usr/bin/env bash
# Confirm actual internal API listener and prohibited APP-initiated connection to TEST.
set -euo pipefail
[[ $(hostname -s) == soc-app ]] || { echo 'Run on soc-app only.' >&2; exit 1; }
python3 - <<'PY'
import socket

def reachable(host,port):
    try:
        with socket.create_connection((host,port),timeout=4): return True
    except OSError: return False

api=reachable('127.0.0.1',6443)
test=reachable('10.42.20.4',22)
print(f'APP local Kubernetes API TCP/6443: {"listening" if api else "unreachable"} — {"PASS" if api else "FAIL"}')
print(f'APP -> TEST TCP/22: {"reachable" if test else "not reachable"} — {"FAIL" if test else "PASS"}')
raise SystemExit(0 if api and not test else 1)
PY
