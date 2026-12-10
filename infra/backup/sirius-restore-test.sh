#!/usr/bin/env bash
# sirius-restore-test — prove the latest sirius backup actually restores.
#
# Installed as /usr/local/sbin/sirius-restore-test (root:root 0755); run monthly by
# sirius-restore-test.timer, or by hand. Restores the newest db/*.dump into a
# throwaway database, compares row counts of key tables with the live DB, then
# drops the throwaway DB. Exits non-zero on any failure (shows as a failed unit).
#
# Touches only the throwaway database it creates. No restart, no live-DB writes.
set -euo pipefail

DB_NAME="${SIRIUS_BACKUP_DB:-sirius}"
DEST="${SIRIUS_BACKUP_DEST:-/var/backups/sirius}"
TEST_DB="${DB_NAME}_restore_test"
TABLES=('"Post"' '"user"' '"IngestSubmission"')

log() { echo "sirius-restore-test: $*"; }
psql_pg() { runuser -u postgres -- psql -X -v ON_ERROR_STOP=1 -Atq "$@"; }

[ "$(id -u)" -eq 0 ] || { log "must run as root"; exit 1; }

latest="$(ls -1t "$DEST"/db/"$DB_NAME"-*.dump 2>/dev/null | head -1 || true)"
[ -n "$latest" ] || { log "no dump found in $DEST/db"; exit 1; }
log "testing $latest"
# A restore test against a stale dump would hide a backup job that stopped running.
[ -n "$(find "$latest" -mmin -2880)" ] || { log "FAILED: newest dump is older than 48h"; exit 1; }
(cd "$(dirname "$latest")" && sha256sum -c --quiet "$(basename "$latest").sha256")

cleanup() { psql_pg -d postgres -c "DROP DATABASE IF EXISTS \"$TEST_DB\"" || true; }
trap cleanup EXIT

cleanup
psql_pg -d postgres -c "CREATE DATABASE \"$TEST_DB\""
# postgres cannot read the 0640 root:deploy file directly, so stream it on stdin.
runuser -u postgres -- pg_restore --no-owner --no-acl --exit-on-error --dbname="$TEST_DB" < "$latest"

fail=0
for t in "${TABLES[@]}"; do
  restored="$(psql_pg -d "$TEST_DB" -c "SELECT count(*) FROM public.$t")"
  live="$(psql_pg -d "$DB_NAME" -c "SELECT count(*) FROM public.$t")"
  log "$t restored=$restored live=$live"
  # Live may have grown since the dump, so counts need not match exactly; an empty
  # restore of a table that is non-empty live is a failure.
  if [ "$live" -gt 0 ] && [ "$restored" -eq 0 ]; then fail=1; fi
done

[ "$fail" -eq 0 ] || { log "FAILED: a non-empty table restored empty"; exit 1; }
log "OK"
