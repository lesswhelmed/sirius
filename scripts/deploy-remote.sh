#!/usr/bin/env bash
# Local deploy orchestration for sirius-2-simple.
#   1. Load deploy config from .env.production
#   2. Push the deploy branch to origin
#   3. SSH into the shared server and run ./deploy.sh in the app checkout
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
SSH_OPTS=(-i "$DEPLOY_SSH_KEY" -o IdentitiesOnly=yes -o ConnectTimeout=15)

echo "==> deploying $DEPLOY_APP_NAME"
echo "==> push origin $DEPLOY_BRANCH"
git push origin "$DEPLOY_BRANCH"

echo "==> remote deploy ($SSH_TARGET:$DEPLOY_APP_DIR)"
ssh "${SSH_OPTS[@]}" "$SSH_TARGET" "cd '$DEPLOY_APP_DIR' && ./deploy.sh"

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
