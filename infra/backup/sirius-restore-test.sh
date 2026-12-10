#!/usr/bin/env bash
# sirius-restore-test: prove the latest sirius backup actually restores.
#
# Installed as /usr/local/sbin/sirius-restore-test (root:root 0755) and run monthly by
# sirius-restore-test.timer, or by hand. Exits non-zero on any failure, which shows up
# as a failed unit.
#
# Security model: dump content is UNTRUSTED. The `sirius` role owns every object in it,
# so a compromised app could plant functions (index expressions, view bodies, defaults)
# that would run with superuser rights if a superuser replayed or queried them. So this
# script never restores or queries as a superuser of the shared cluster. It:
#   1. starts a throwaway PostgreSQL instance owned by the unprivileged system user
#      $RESTORE_USER, listening only on a unix socket in a private temp dir (no TCP);
#   2. restores the dump into it (root opens the 0640 file and streams it on stdin);
#   3. counts key tables inside that sandbox;
#   4. reads the live DB only through pg_catalog statistics (n_live_tup), which runs no
#      user-defined code;
#   5. stops the instance and deletes its data dir.
# Bonus: restoring into an empty cluster is a realistic disaster-recovery test.
set -euo pipefail

DB_NAME="${SIRIUS_BACKUP_DB:-sirius}"
DEST="${SIRIUS_BACKUP_DEST:-/var/backups/sirius}"
RESTORE_USER="${SIRIUS_RESTORE_USER:-sirius-restore}"
PGBIN="${SIRIUS_PGBIN:-/usr/lib/postgresql/17/bin}"
TABLES=(Post user IngestSubmission)

log() { echo "sirius-restore-test: $*"; }
as_tester() { runuser -u "$RESTORE_USER" -- "$@"; }

[ "$(id -u)" -eq 0 ] || { log "must run as root"; exit 1; }
id "$RESTORE_USER" >/dev/null 2>&1 || { log "system user $RESTORE_USER missing (see infra/backup/README.md)"; exit 1; }

latest="$(ls -1t "$DEST"/db/"$DB_NAME"-*.dump 2>/dev/null | head -1 || true)"
[ -n "$latest" ] || { log "no dump found in $DEST/db"; exit 1; }
log "testing $latest"
# A restore test against a stale dump would hide a backup job that stopped running.
[ -n "$(find "$latest" -mmin -2880)" ] || { log "FAILED: newest dump is older than 48h"; exit 1; }
(cd "$(dirname "$latest")" && sha256sum -c --quiet "$(basename "$latest").sha256")

WORK="$(mktemp -d /tmp/sirius-restore-test.XXXXXX)"
chown "$RESTORE_USER": "$WORK"
chmod 0700 "$WORK"
PGDATA="$WORK/data"

cleanup() {
  if [ -f "$PGDATA/postmaster.pid" ]; then
    as_tester "$PGBIN/pg_ctl" -D "$PGDATA" -m immediate -w stop >/dev/null 2>&1 || true
  fi
  rm -rf -- "$WORK"
}
trap cleanup EXIT

# --- 1. throwaway instance (unix socket only, in $WORK) --------------------------
as_tester "$PGBIN/initdb" -D "$PGDATA" -U tester --auth=trust --no-instructions -E UTF8 >/dev/null
as_tester "$PGBIN/pg_ctl" -D "$PGDATA" -w -t 60 -l "$WORK/server.log" \
  -o "-c listen_addresses='' -c unix_socket_directories='$WORK' -c shared_buffers=32MB -c max_connections=10 -c fsync=off" \
  start >/dev/null
tpsql() { as_tester "$PGBIN/psql" -X -h "$WORK" -U tester -v ON_ERROR_STOP=1 -Atq "$@"; }

# --- 2. restore into it ----------------------------------------------------------
tpsql -d postgres -c 'CREATE DATABASE restore_test'
as_tester "$PGBIN/pg_restore" -h "$WORK" -U tester --no-owner --no-acl --exit-on-error \
  --dbname=restore_test < "$latest"

# --- 3 + 4. compare --------------------------------------------------------------
fail=0
for t in "${TABLES[@]}"; do
  restored="$(tpsql -d restore_test -c "SELECT count(*) FROM public.\"$t\"")"
  # Live side: catalog statistics only; no user-defined code runs. Fully qualified.
  live="$(runuser -u postgres -- psql -X -Atq -v ON_ERROR_STOP=1 -d "$DB_NAME" -c \
    "SELECT COALESCE(pg_catalog.sum(n_live_tup), 0) FROM pg_catalog.pg_stat_user_tables WHERE schemaname = 'public' AND relname = '$t'")"
  log "\"$t\" restored=$restored live~=$live (estimate)"
  # Live may have grown since the dump and the estimate is approximate, so counts need
  # not match; an empty restore of a table that is non-empty live is a failure.
  if [ "$live" -gt 0 ] && [ "$restored" -eq 0 ]; then fail=1; fi
done

[ "$fail" -eq 0 ] || { log "FAILED: a non-empty table restored empty"; exit 1; }
log "OK"
