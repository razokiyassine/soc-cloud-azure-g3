#!/usr/bin/env bash
# Logical backup of the lab DB + restore to a unique disposable DB; no secrets printed.
set -Eeuo pipefail
[[ $EUID -eq 0 && $(hostname -s) == soc-app ]] || { echo 'Run as root on soc-app only.' >&2; exit 1; }
umask 077
k3s kubectl -n soc-lab rollout status deployment/postgres --timeout=90s
pg_cmd() {
  k3s kubectl -n soc-lab exec deploy/postgres -- sh -c 'export PGPASSWORD="$POSTGRES_PASSWORD"; exec "$@"' sh "$@"
}
pg_input() {
  k3s kubectl -n soc-lab exec -i deploy/postgres -- sh -c 'export PGPASSWORD="$POSTGRES_PASSWORD"; exec "$@"' sh "$@"
}
read_count() {
  pg_cmd psql -X -qAt --no-password -v ON_ERROR_STOP=1 -U socadmin -d "$1" -c 'SELECT count(*) FROM public.login_audit;'
}
restore_db="soclab_v2_restore_$(date -u +%Y%m%d%H%M%S)_$(openssl rand -hex 4)"
[[ $restore_db =~ ^soclab_v2_restore_[0-9]{14}_[a-f0-9]{8}$ ]]
created=0
cleanup() {
  local rc=$?
  trap - EXIT
  if [[ $created == 1 ]]; then
    if pg_cmd dropdb --no-password -U socadmin --if-exists "$restore_db"; then
      echo 'Temporary restore database removed.'
    else
      echo "Cleanup FAILED: disposable db $restore_db. Do not drop any other database." >&2
      rc=1
    fi
  fi
  exit "$rc"
}
trap cleanup EXIT
install -d -m 0700 /var/backups/soccloud-v2
backup_dir=$(mktemp -d "/var/backups/soccloud-v2/backup-$(date -u +%Y%m%d-%H%M%S)-XXXXXX")
dump="$backup_dir/soclab.dump"
before=$(read_count soclab)
[[ $before =~ ^[0-9]+$ ]]
pg_cmd pg_dump --no-password -U socadmin -d soclab --format=custom > "$dump.partial"
[[ -s "$dump.partial" ]]
mv -- "$dump.partial" "$dump"
chmod 0600 "$dump"
pg_input pg_restore --list < "$dump" >/dev/null
echo 'Custom PostgreSQL backup created and archive readable: PASS'
# The production DB remains untouched; this creates ONLY a unique temporary test DB.
pg_cmd createdb --no-password -U socadmin --template=template0 "$restore_db"
created=1
pg_input pg_restore --no-password --exit-on-error -U socadmin -d "$restore_db" < "$dump"
restored=$(read_count "$restore_db")
after=$(read_count soclab)
[[ $restored =~ ^[0-9]+$ && $after =~ ^[0-9]+$ ]]
privileges=$(pg_cmd psql -X -qAt --no-password -v ON_ERROR_STOP=1 -U socadmin -d "$restore_db" -c "SELECT has_table_privilege('socapp','public.login_audit','SELECT') AND has_table_privilege('socapp','public.login_audit','INSERT') AND NOT has_table_privilege('socapp','public.login_audit','UPDATE') AND NOT has_table_privilege('socapp','public.login_audit','DELETE');")
echo "Source rows before: $before | Restored rows: $restored | Source rows after: $after"
echo "Backup size (bytes): $(stat -c %s "$dump")"
echo "SHA256: $(sha256sum "$dump" | cut -d ' ' -f 1)"
echo "Private backup path: $dump"
if [[ $before != "$after" || $before != "$restored" ]]; then
  echo 'Row count changed or differs: restore comparison not validated; retain archive and review.' >&2
  exit 1
fi
[[ $privileges == t ]] || { echo 'Restored access privileges differ: FAIL' >&2; exit 1; }
echo 'Restore verification: row counts equal; SELECT/INSERT allowed, UPDATE/DELETE denied: PASS'
# Cleanup is only the randomly named database above, not soclab.
pg_cmd dropdb --no-password -U socadmin "$restore_db"
created=0
echo 'Temporary restore database removed; original soclab preserved.'
echo 'Backup currently exists on VM only. Transfer and verify SHA256 before claiming independent backup.'
