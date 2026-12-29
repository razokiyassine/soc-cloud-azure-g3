#!/usr/bin/env bash
# Bounded audit test: no password guesses, keys, or credential submission.
# Only the authorized private APP VM is targeted.
set -euo pipefail
[[ $(hostname -s) == soc-test ]] || { echo 'TEST VM only.' >&2; exit 1; }
fingerprint=${1:?Pass the verified APP ED25519 host-key fingerprint.}
[[ $fingerprint == SHA256:* ]] || exit 1
known=$(mktemp)
trap 'rm -f -- "$known"' EXIT
ssh-keyscan -T 5 -t ed25519 10.42.10.4 > "$known" 2>/dev/null
actual=$(ssh-keygen -lf "$known" | awk 'NR==1{print $2}')
[[ $actual == "$fingerprint" ]] || { echo 'APP fingerprint mismatch; stop.' >&2; exit 1; }
echo "R05 UTC start: $(date -u +%FT%TZ)"
fake=soc-invalid-$(openssl rand -hex 4)
for i in 1 2 3 4; do
  if ssh -F /dev/null -o HostKeyAlgorithms=ssh-ed25519 -o UserKnownHostsFile="$known" -o StrictHostKeyChecking=yes -o BatchMode=yes -o PubkeyAuthentication=no -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no -o GSSAPIAuthentication=no -o ConnectTimeout=5 "$fake@10.42.10.4" true >/dev/null 2>&1; then
    echo 'Unexpected successful access; stop.' >&2; exit 1
  fi
  echo "Invalid test identity refused ($i/4); no credential sent."
done
echo "R05 UTC end: $(date -u +%FT%TZ)"
