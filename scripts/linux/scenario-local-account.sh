#!/usr/bin/env bash
# No login rights, no home and no persistent account. Real useradd audit event.
set -euo pipefail
[[ $EUID -eq 0 && $(hostname -s) == soc-app ]] || { echo 'APP VM only.' >&2; exit 1; }
name=soc-check-$(openssl rand -hex 4)
if getent passwd "$name" >/dev/null; then exit 1; fi
echo "R06 UTC start: $(date -u +%FT%TZ)"
useradd --no-create-home --shell /usr/sbin/nologin "$name"
trap 'userdel "$name"' EXIT
passwd -S "$name"
echo "Temporary locked no-login account created: $name; removal follows."
