#!/usr/bin/env bash
# Local deploy orchestration for sirius-2-simple.
#   1. Load deploy config from .env.production
#   2. Push the deploy branch to origin
#   3. Start ./deploy.sh DETACHED on the server (setsid + nohup, output to
#      ~/logs/sirius-deploy-<run>.log), then stream that log back over SSH.
#      A dropped or stalled connection can't kill a half-finished deploy or
#      hang this script: keepalives detect a dead link, we reconnect and resume
#      the log, and the deploy's real exit code is read from a status file.
#   4. Verify the public URL returns HTTP 200
#
# Run from the repo root: `bun run deploy`.
set -euo pipefail

cd "$(dirname "$0")/.."

ENV_FILE=".env.production"
if [[ ! -f "$ENV_FILE" ]]; then
  echo "✗ $ENV_FILE not found. Run: bun run env:production" >&2
  exit 1
fi

# Load only the deploy-orchestration vars we need (don't export app secrets).
# shellcheck disable=SC1090
set -a
source "$ENV_FILE"
set +a

DEPLOY_APP_NAME="${DEPLOY_APP_NAME:-sirius}"
DEPLOY_BRANCH="${DEPLOY_BRANCH:-main}"
DEPLOY_HOST="${DEPLOY_HOST:-${DEPLOY_SERVER:-}}"
# SSH login user. `deploy` is the conventional account on the shared server
# (it also appears in every /home/deploy path), so it stays the default.
DEPLOY_USER="${DEPLOY_USER:-deploy}"
# No default: the server address and key path live only in the gitignored
# .env.production, never in the (public) repo.
DEPLOY_SSH_KEY="${DEPLOY_SSH_KEY:-}"
DEPLOY_APP_DIR="${DEPLOY_APP_DIR:-/home/deploy/apps/sirius}"
DEPLOY_VERIFY_URL="${DEPLOY_VERIFY_URL:-https://lesswhelmed.com}"
DEPLOY_MCP_VERIFY_URL="${DEPLOY_MCP_VERIFY_URL:-https://mcp.lesswhelmed.com/health}"

if [[ -z "$DEPLOY_HOST" ]]; then
  echo "✗ DEPLOY_HOST (or DEPLOY_SERVER) is not set in $ENV_FILE" >&2
  echo "  Add DEPLOY_HOST=<server IP or hostname> to $ENV_FILE." >&2
  exit 1
fi
if [[ -z "$DEPLOY_SSH_KEY" ]]; then
  echo "✗ DEPLOY_SSH_KEY is not set in $ENV_FILE" >&2
  echo "  Add DEPLOY_SSH_KEY=<path to the server's SSH private key> to $ENV_FILE." >&2
  exit 1
fi

# Expand a leading ~ in the key path so ssh -i resolves it.
DEPLOY_SSH_KEY="${DEPLOY_SSH_KEY/#\~/$HOME}"
SSH_TARGET="${DEPLOY_USER}@${DEPLOY_HOST}"
# Use only the configured key (an agent full of keys can trip MaxAuthTries).
# Keepalives: a dead link fails within ~60s instead of hanging forever.
SSH_OPTS=(-i "$DEPLOY_SSH_KEY" -o IdentitiesOnly=yes -o ConnectTimeout=15
  -o ServerAliveInterval=15 -o ServerAliveCountMax=4)

echo "==> deploying $DEPLOY_APP_NAME"
echo "==> push origin $DEPLOY_BRANCH"
git push origin "$DEPLOY_BRANCH"

RUN_ID="$(date -u +%Y%m%d-%H%M%S)"
echo "==> remote deploy ($SSH_TARGET:$DEPLOY_APP_DIR, run $RUN_ID)"

# Start: refuse if a deploy is already running; detach the run from this SSH
# session (all fds redirected, so the session closes right away).
ssh "${SSH_OPTS[@]}" "$SSH_TARGET" bash -s -- "$DEPLOY_APP_DIR" "$RUN_ID" <<'REMOTE'
set -euo pipefail
app_dir="$1"; run_id="$2"; logs="$HOME/logs"
mkdir -p "$logs"
pidf="$logs/sirius-deploy.pid"
if [[ -f "$pidf" ]] && kill -0 "$(cat "$pidf")" 2>/dev/null; then
  echo "✗ another deploy is already running (pid $(cat "$pidf")); see $logs" >&2
  exit 1
fi
# Keep the last 20 run logs.
ls -1t "$logs"/sirius-deploy-*.log 2>/dev/null | tail -n +21 | xargs -r rm -f || true
ls -1t "$logs"/sirius-deploy-*.exit 2>/dev/null | tail -n +21 | xargs -r rm -f || true
cd "$app_dir"
setsid nohup bash -c 'echo $$ > "$0/sirius-deploy.pid"; ./deploy.sh; s=$?; echo "$s" > "$0/sirius-deploy-$1.exit"; rm -f "$0/sirius-deploy.pid"' \
  "$logs" "$run_id" > "$logs/sirius-deploy-$run_id.log" 2>&1 < /dev/null &
for _ in $(seq 1 50); do
  [[ -f "$pidf" || -f "$logs/sirius-deploy-$run_id.exit" ]] && exit 0
  sleep 0.2
done
echo "✗ remote deploy did not start" >&2
exit 1
REMOTE

# Follow: stream the log, reconnecting (and resuming at the next line) until
# the run writes its exit code.
LOCAL_LOG="$(mktemp)"
trap 'rm -f "$LOCAL_LOG"' EXIT
REMOTE_LOG="logs/sirius-deploy-$RUN_ID.log"
REMOTE_EXIT="logs/sirius-deploy-$RUN_ID.exit"
EXIT_CODE=""
for attempt in $(seq 1 40); do
  lines="$(wc -l < "$LOCAL_LOG" | tr -d ' ')"
  ssh "${SSH_OPTS[@]}" "$SSH_TARGET" \
    "p=\$(cat logs/sirius-deploy.pid 2>/dev/null || true); if [ -n \"\$p\" ] && kill -0 \"\$p\" 2>/dev/null; then tail -n +$((lines + 1)) -f --pid=\"\$p\" $REMOTE_LOG; else tail -n +$((lines + 1)) $REMOTE_LOG; fi" \
    | tee -a "$LOCAL_LOG" || true
  EXIT_CODE="$(ssh "${SSH_OPTS[@]}" "$SSH_TARGET" "cat $REMOTE_EXIT 2>/dev/null" || true)"
  [[ -n "$EXIT_CODE" ]] && break
  echo "    (log stream dropped; reconnecting, attempt $attempt)" >&2
  sleep 5
done
if [[ -z "$EXIT_CODE" ]]; then
  echo "✗ lost track of the remote deploy; it may still be running. Check ~/$REMOTE_LOG on the server." >&2
  exit 1
fi
if [[ "$EXIT_CODE" != "0" ]]; then
  echo "✗ remote deploy failed (exit $EXIT_CODE); full log: ~/$REMOTE_LOG on the server" >&2
  exit "$EXIT_CODE"
fi

# Retries briefly: on a first deploy (or a new domain) Caddy needs a few seconds
# to obtain the TLS certificate after the site file is installed.
verify() {
  local url="$1" status="000" attempt
  echo "==> verify $url"
  for attempt in 1 2 3 4 5 6; do
    status="$(curl -s -o /dev/null -w '%{http_code}' --max-time 30 "$url" || true)"
    [[ "$status" == "200" ]] && break
    echo "    attempt $attempt: $status, retrying in 5s"
    sleep 5
  done
  if [[ "$status" == "200" ]]; then
    echo "✓ $url returned $status"
  else
    echo "✗ $url returned $status (expected 200)" >&2
    return 1
  fi
}
verify "$DEPLOY_VERIFY_URL"
verify "$DEPLOY_MCP_VERIFY_URL"

echo "==> done"
