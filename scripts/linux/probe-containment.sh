#!/usr/bin/env bash
# Only the known private laboratory web endpoint, from the TEST VM.
set -euo pipefail
[[ $(hostname -s) == soc-test ]] || { echo 'TEST VM only.' >&2; exit 1; }
mode=${1:-}
url=http://10.42.10.4:30080/healthz
status=0
http=$(curl --silent --connect-timeout 5 --max-time 8 --output /dev/null --write-out '%{http_code}' "$url") || status=$?
case "$mode" in
  allowed) [[ $status == 0 && $http == 200 ]] || { echo "Expected HTTP 200, got $http (curl $status)"; exit 1; }; echo 'HTTP allowed: 200 PASS' ;;
  blocked) [[ $status != 0 && $http == 000 ]] || { echo "Expected connection failure, got $http (curl $status)"; exit 1; }; echo 'HTTP blocked: connection failed PASS' ;;
  *) echo 'Expected allowed or blocked.' >&2; exit 1 ;;
esac
