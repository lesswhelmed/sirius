#!/usr/bin/env bash
# pull-prod-backups.sh — copy the server's on-box sirius backups to this computer.
#
#   bash scripts/ops/pull-prod-backups.sh            # pull into ~/Backups/lesswhelmed-prod
#   SIRIUS_BACKUP_LOCAL=/Volumes/X/lw bash scripts/ops/pull-prod-backups.sh
#
# Reads DEPLOY_HOST / DEPLOY_USER / DEPLOY_SSH_KEY from the gitignored .env.production
# (never printed). Pulls /var/backups/sirius/ with rsync. It never deletes local files, so
# your local copy keeps history beyond the server's 7-day/4-week retention. Then it
# verifies every pulled artifact against its .sha256. The key is passphrase-protected;
# run `ssh-add <key>` first if the pull asks for it.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ENV_FILE="$ROOT/.env.production"
[ -f "$ENV_FILE" ] || { echo "✗ $ENV_FILE not found" >&2; exit 1; }
set -a; . "$ENV_FILE"; set +a

: "${DEPLOY_HOST:?DEPLOY_HOST missing in .env.production}"
: "${DEPLOY_SSH_KEY:?DEPLOY_SSH_KEY missing in .env.production}"
DEPLOY_USER="${DEPLOY_USER:-deploy}"
DEPLOY_SSH_KEY="${DEPLOY_SSH_KEY/#\~/$HOME}"
REMOTE_DIR="/var/backups/sirius/"
LOCAL_DIR="${SIRIUS_BACKUP_LOCAL:-$HOME/Backups/lesswhelmed-prod}"

mkdir -p "$LOCAL_DIR"

echo "==> pulling server backups into $LOCAL_DIR"
rsync -aH --stats --exclude='.lock' --exclude='*.partial' \
  -e "ssh -o BatchMode=yes -o IdentitiesOnly=yes -i '$DEPLOY_SSH_KEY'" \
  "$DEPLOY_USER@$DEPLOY_HOST:$REMOTE_DIR" "$LOCAL_DIR/" 2>&1 \
  | sed -e "s/${DEPLOY_HOST//./\\.}/<server>/g"

chmod 700 "$LOCAL_DIR"   # after rsync: -a copies the server dir mode (0750) onto it

echo "==> verifying checksums"
bad=0; n=0
while IFS= read -r -d '' sum; do
  n=$((n + 1))
  if ! (cd "$(dirname "$sum")" && shasum -a 256 -c -s "$(basename "$sum")"); then
    echo "✗ checksum mismatch: ${sum#"$LOCAL_DIR"/}" >&2; bad=1
  fi
done < <(find "$LOCAL_DIR" -name '*.sha256' -print0)

[ "$bad" -eq 0 ] || exit 1
if [ -z "$(find "$LOCAL_DIR/db" -name '*.dump' -mmin -2880 2>/dev/null)" ]; then
  echo "⚠ newest database dump is older than 48h — check the server: journalctl -u sirius-backup" >&2
fi
echo "✓ $n artifacts verified. Newest:"
ls -1t "$LOCAL_DIR"/db/*.dump 2>/dev/null | head -1 || true
ls -1t "$LOCAL_DIR"/files/*.tar.zst 2>/dev/null | head -1 || true
