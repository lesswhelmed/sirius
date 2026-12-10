#!/usr/bin/env bash
# sirius-backup — nightly on-box backup of the Lesswhelmed (sirius) database + user media.
#
# Installed as /usr/local/sbin/sirius-backup (root:root 0755) and run by
# sirius-backup.service / sirius-backup.timer (see infra/backup/README.md).
#
# Writes to $DEST (default /var/backups/sirius), group-readable by `deploy` so the
# operator can pull copies off-box with scripts/ops/pull-prod-backups.sh.
#   db/sirius-<UTC>.dump            pg_dump custom format (verified with pg_restore --list)
#   files/sirius-files-<UTC>.tar.zst  originals + sight + social (verified with zstd -t)
#   *.sha256                          checksum next to each artifact
#   weekly/                          Sunday copies (hardlinks)
# Retention: 7 daily copies, 4 weekly.
#
# Scope: ONLY the sirius DB and sirius data dirs. Never touches other tenants' data.
# Excluded on purpose: ingest-staging (transient), archives (regenerable export zips),
# quarantine (flagged harmful material; must not be copied off-box).
set -euo pipefail
umask 027

DB_NAME="${SIRIUS_BACKUP_DB:-sirius}"
DATA_ROOT="${SIRIUS_DATA_ROOT:-/home/deploy/data/sirius}"
DEST="${SIRIUS_BACKUP_DEST:-/var/backups/sirius}"
READ_GROUP="${SIRIUS_BACKUP_GROUP:-deploy}"
DAILY_KEEP_DAYS=6    # find -mtime +6 deletes files 7+ days old → 7 dailies kept
WEEKLY_KEEP_DAYS=27  # → 4 weeklies kept
FILE_DIRS=(originals sight social)

log() { echo "sirius-backup: $*"; }

# Checksum (written atomically), then set group-readable perms. Called right after each
# artifact lands so a later failure can never leave an unsealed, unpullable file.
seal() {
  local f="$1" dir base
  dir="$(dirname "$f")"; base="$(basename "$f")"
  (cd "$dir" && sha256sum "$base" > "$base.sha256.partial" && mv "$base.sha256.partial" "$base.sha256")
  touch -r "$f" "$f.sha256"   # same mtime as the artifact, so retention deletes them together
  chown root:"$READ_GROUP" "$f" "$f.sha256"
  chmod 0640 "$f" "$f.sha256"
}

[ "$(id -u)" -eq 0 ] || { log "must run as root"; exit 1; }

install -d -m 0750 -o root -g "$READ_GROUP" "$DEST" "$DEST/db" "$DEST/files" "$DEST/weekly"

exec 9>"$DEST/.lock"
flock -n 9 || { log "another backup is running"; exit 1; }

TS="$(date -u +%Y%m%dT%H%M%SZ)"
DB_OUT="$DEST/db/${DB_NAME}-${TS}.dump"
FILES_OUT="$DEST/files/${DB_NAME}-files-${TS}.tar.zst"

cleanup() { rm -f "$DB_OUT.partial" "$FILES_OUT.partial" "$DEST"/db/*.sha256.partial "$DEST"/files/*.sha256.partial; }
trap cleanup EXIT

# --- database ------------------------------------------------------------------
log "pg_dump $DB_NAME -> $DB_OUT"
runuser -u postgres -- pg_dump --format=custom --compress=6 --lock-wait-timeout=60s --dbname="$DB_NAME" > "$DB_OUT.partial"
# Verify the archive is readable before it replaces anything.
pg_restore --list "$DB_OUT.partial" > /dev/null
mv "$DB_OUT.partial" "$DB_OUT"
seal "$DB_OUT"

# --- user media ----------------------------------------------------------------
present=()
for d in "${FILE_DIRS[@]}"; do
  if [ -d "$DATA_ROOT/$d" ]; then present+=("$d"); fi
done
if [ "${#present[@]}" -gt 0 ]; then
  # Free-space guard: the root fs is shared with live Postgres and another tenant.
  need_kb=$(cd "$DATA_ROOT" && du -sk -- "${present[@]}" | awk '{s+=$1} END {print s*2 + 1048576}')
  avail_kb=$(df -Pk "$DEST" | awk 'NR==2 {print $4}')
  if [ "$avail_kb" -le "$need_kb" ]; then
    log "insufficient space for media archive (need ${need_kb}K incl. 1G headroom, have ${avail_kb}K)"; exit 1
  fi
  log "tar ${present[*]} -> $FILES_OUT"
  # GNU tar exits 1 when a file changes/vanishes mid-read (live worker writes); that's a
  # usable archive. Anything >1 is a real failure.
  rc=0
  tar --warning=no-file-changed --warning=no-file-removed \
    --create --zstd --file="$FILES_OUT.partial" --directory="$DATA_ROOT" -- "${present[@]}" || rc=$?
  [ "$rc" -le 1 ] || { log "tar failed rc=$rc"; exit "$rc"; }
  zstd -q -t "$FILES_OUT.partial"
  mv "$FILES_OUT.partial" "$FILES_OUT"
  seal "$FILES_OUT"
else
  log "no media dirs under $DATA_ROOT; skipping files archive"
  FILES_OUT=""
fi

# --- weekly copy (Sunday, UTC) ---------------------------------------------------
if [ "$(date -u +%u)" = "7" ]; then
  for f in "$DB_OUT" ${FILES_OUT:+"$FILES_OUT"}; do
    ln -f "$f" "$DEST/weekly/"
    ln -f "$f.sha256" "$DEST/weekly/"
  done
  log "weekly copy linked"
fi

# --- retention -----------------------------------------------------------------
find "$DEST/db" "$DEST/files" -maxdepth 1 -type f -mtime +"$DAILY_KEEP_DAYS" -print -delete
find "$DEST/weekly" -maxdepth 1 -type f -mtime +"$WEEKLY_KEEP_DAYS" -print -delete

log "done: $(du -sh "$DEST" | cut -f1) in $DEST"
