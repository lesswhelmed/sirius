#!/usr/bin/env bash
# Production deploy script for sirius-2-simple. Idempotent; safe to re-run.
# Runs ON THE SERVER inside the app checkout (/home/deploy/apps/sirius).
# Assumes:
#   - bun (~/.bun) + pm2 (under nvm) installed for the deploy user. Non-interactive
#     SSH does not load ~/.bashrc, so this script loads both itself.
#   - this repo is the deploy checkout (run from its root)
#   - .env populated with DATABASE_URL, INGEST_TOKEN, GEMINI_API_KEY, etc.
#
# Build/rollback model (shared-server protocol):
#   apps/web/.next-builds/<deploy-id>/   timestamped builds
#   apps/web/.next-builds/current ->     symlink to the active build
#   PM2 sirius-web runs `next start` with BUILD_DIR=.next-builds/current.
set -euo pipefail

cd "$(dirname "$0")"

# Toolchain: nvm (node + pm2) and bun. nvm.sh can return non-zero, so relax -e around it.
export NVM_DIR="$HOME/.nvm"
set +e; [ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh" >/dev/null; set -e
export PATH="$HOME/.bun/bin:$PATH"
for bin in bun pm2 git; do
  command -v "$bin" >/dev/null 2>&1 || { echo "ERROR: $bin not found on PATH" >&2; exit 1; }
done

WEB_BUILDS_DIR="apps/web/.next-builds"
KEEP_BUILDS=3

# The worker extracts video poster frames via ffmpeg (apps/worker/src/pipeline/
# video-thumbnail.ts). It degrades gracefully when ffmpeg is absent, so a failed
# install here is a WARNING, not a hard stop — never let an optional dep break a
# deploy. Idempotent + safe: skips apt entirely when ffmpeg is already present,
# and uses `sudo -n` so a host without passwordless sudo warns instead of hanging.
echo "==> ensure system deps (ffmpeg)"
if command -v ffmpeg >/dev/null 2>&1; then
  echo "    ffmpeg present: $(ffmpeg -version 2>/dev/null | head -1)"
elif sudo -n true 2>/dev/null; then
  echo "    ffmpeg missing — installing via apt..."
  if sudo DEBIAN_FRONTEND=noninteractive apt-get update -qq \
     && sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ffmpeg; then
    echo "    installed: $(ffmpeg -version 2>/dev/null | head -1)"
  else
    echo "    WARNING: ffmpeg install failed; video thumbnails will be skipped" >&2
  fi
else
  echo "    WARNING: ffmpeg missing and no passwordless sudo — install manually:" >&2
  echo "             sudo apt-get install -y ffmpeg   (or set FFMPEG_PATH in .env)" >&2
fi

echo "==> git pull"
SELF_BEFORE="$(git hash-object deploy.sh)"
git pull --ff-only origin main

# Bash keeps executing the copy of this script it already opened, so without this
# a change to deploy.sh would only take effect on the NEXT deploy. If the pull
# changed it, re-run the new version once (the steps above are idempotent).
if [ -z "${SIRIUS_DEPLOY_REEXEC:-}" ] && [ "$(git hash-object deploy.sh)" != "$SELF_BEFORE" ]; then
  echo "==> deploy.sh changed in this pull; re-running the new version"
  SIRIUS_DEPLOY_REEXEC=1 exec ./deploy.sh "$@"
fi

# Compute DEPLOY_ID AFTER the pull so the .next-builds/<id> dir is labeled with the
# commit actually checked out + built (not the pre-pull HEAD). Mislabeling here was
# purely cosmetic but misleading during incident triage.
DEPLOY_ID="$(date +%Y%m%d-%H%M%S)-$(git rev-parse --short HEAD 2>/dev/null || echo nogit)"

# --- Preflight: per-app env wiring -------------------------------------------
# Every app loads the repo-root .env via a per-app symlink (apps/<app>/.env ->
# ../../.env) that Bun auto-loads from the process CWD. Those symlinks are tracked
# in git, but a missing/broken one silently strips the env: the app boots with no
# DATABASE_URL / BETTER_AUTH_SECRET and crash-loops (better-auth throws "default
# secret" in production) or runs misconfigured. That was a real outage (sirius-mcp,
# 2026-06-22: its symlink was never created on the host). Catch it HERE, before the
# build, instead of shipping a crash-loop. Self-heal a missing symlink, then assert
# the boot-critical vars are actually visible to a Bun process in each app's CWD.
echo "==> preflight: per-app env wiring"

ensure_env_symlink() {
	if [ ! -e "apps/$1/.env" ]; then
		echo "    apps/$1/.env missing/broken -> recreating symlink"
		ln -sfn ../../.env "apps/$1/.env"
	fi
}

# Asserts each required var is visible to a Bun process in apps/<app>'s CWD,
# exactly as the app loads env at boot. Self-aborts the deploy on failure with an
# explicit `exit 1` — do NOT rely on `set -e` here: macOS bash 3.2 (and some
# others) don't abort when a function's trailing command is a failing subshell.
require_app_env() {
	local app="$1"; shift
	if ! ( cd "apps/$app" && NEEDED="$*" APP="$app" bun -e '
		const need = (process.env.NEEDED || "").split(/\s+/).filter(Boolean);
		const missing = need.filter((k) => !process.env[k]);
		if (missing.length) {
			console.error(`    apps/${process.env.APP}: MISSING env [${missing.join(", ")}] — check apps/${process.env.APP}/.env -> root .env`);
			process.exit(1);
		}
		console.log(`    apps/${process.env.APP}: env OK (${need.length} required vars visible)`);
	' ); then
		echo "==> DEPLOY ABORTED: apps/$app env preflight failed (see above)" >&2
		exit 1
	fi
}

# Runtime-written files live under ~/data/sirius, never in the checkout (shared-server
# convention). Create every configured dir, owner-only: they hold user uploads,
# private originals, archives and quarantined material.
echo "==> preflight: runtime data dirs"
[ -f .env ] || { echo "ERROR: .env missing in $(pwd)" >&2; exit 1; }
[ "$(stat -c %a .env 2>/dev/null || echo 600)" = "600" ] || { echo "    chmod 600 .env"; chmod 600 .env; }
for var in INGEST_STAGING_DIR SIGHT_IMAGE_DIR SOCIAL_IMAGE_DIR ORIGINALS_DIR ARCHIVES_DIR QUARANTINE_DIR; do
  dir="$(grep -E "^${var}=" .env | tail -1 | cut -d= -f2- | tr -d "\"'" || true)"
  if [ -z "$dir" ]; then
    echo "ERROR: $var is not set in .env (must point under $HOME/data/sirius)" >&2
    exit 1
  fi
  mkdir -p "$dir" && chmod 700 "$dir"
  echo "    $var=$dir"
done

ensure_env_symlink web
ensure_env_symlink worker
ensure_env_symlink mcp
require_app_env web BETTER_AUTH_SECRET DATABASE_URL
require_app_env worker DATABASE_URL
require_app_env mcp BETTER_AUTH_SECRET DATABASE_URL

echo "==> bun install"
bun install --frozen-lockfile

echo "==> prisma generate"
bun run db:generate

echo "==> prisma migrate deploy"
bun run db:migrate:deploy

# Next.js encrypts Server Action closures with this key. It MUST be byte-identical
# at build time and at runtime, and stable across deploys — otherwise browser tabs
# loaded from a prior build hit "Failed to find Server Action" after every redeploy.
# We pull it from .env here so the build (this shell, passed through via turbo.json
# globalEnv) and the pm2 runtime (Bun auto-loads root .env via the apps/<app>/.env
# symlinks) use the same value.
# Generate once with: openssl rand -base64 32
echo "==> resolve Server Action encryption key"
NEXT_SERVER_ACTIONS_ENCRYPTION_KEY="$(grep -E '^NEXT_SERVER_ACTIONS_ENCRYPTION_KEY=' .env | cut -d= -f2- || true)"
if [ -z "${NEXT_SERVER_ACTIONS_ENCRYPTION_KEY:-}" ]; then
  echo "ERROR: NEXT_SERVER_ACTIONS_ENCRYPTION_KEY is missing/empty in .env" >&2
  echo "       Add a stable key to .env first: openssl rand -base64 32" >&2
  exit 1
fi
export NEXT_SERVER_ACTIONS_ENCRYPTION_KEY

echo "==> turbo build (BUILD_DIR=$WEB_BUILDS_DIR/$DEPLOY_ID)"
mkdir -p "$WEB_BUILDS_DIR"
# distDir in apps/web/next.config.js reads BUILD_DIR; relative to apps/web cwd.
# --cache=local:r: read the turbo cache but never write it. BUILD_DIR is a new
# path every deploy (and in turbo.json globalEnv), so web can never cache-hit,
# and writing would archive ~250 MB per deploy into .turbo with nothing pruning it.
BUILD_DIR=".next-builds/$DEPLOY_ID" bun run build --cache=local:r

echo "==> symlink current -> $DEPLOY_ID"
ln -sfn "$DEPLOY_ID" "$WEB_BUILDS_DIR/current"

echo "==> pm2 startOrReload"
pm2 startOrReload ecosystem.config.cjs --update-env

# Caddy: install our own site file into the shared /etc/caddy/sites/ (imported by
# the main Caddyfile that copt-dev's provisioning owns). Validate the WHOLE config
# with the new file in place; reload only if valid, otherwise restore the previous
# file and stop the deploy. Unchanged file = no reload.
echo "==> caddy site file"
CADDY_SRC="infra/caddy/sirius.caddy"
CADDY_DST="/etc/caddy/sites/sirius.caddy"
if ! sudo -n grep -qE '^import /etc/caddy/sites/\*\.caddy' /etc/caddy/Caddyfile 2>/dev/null; then
  echo "ERROR: /etc/caddy/Caddyfile does not import /etc/caddy/sites/*.caddy." >&2
  echo "       Apply copt-dev's deploy/Caddyfile first (copt-dev: bun run server:caddy)." >&2
  exit 1
fi
if sudo -n cmp -s "$CADDY_SRC" "$CADDY_DST"; then
  echo "    unchanged"
else
  had_old=0
  if sudo -n test -f "$CADDY_DST"; then sudo -n cp -p "$CADDY_DST" "$CADDY_DST.bak"; had_old=1; fi
  sudo -n install -m 644 -o root -g root "$CADDY_SRC" "$CADDY_DST"
  if sudo -n bash -c 'set -a; . /etc/caddy/acme.env; caddy validate --adapter caddyfile --config /etc/caddy/Caddyfile' >/tmp/sirius-caddy-validate.log 2>&1 \
     && sudo -n systemctl reload caddy; then
    echo "    installed + caddy reloaded"
    sudo -n rm -f "$CADDY_DST.bak"
  else
    cat /tmp/sirius-caddy-validate.log >&2
    if [ "$had_old" = 1 ]; then sudo -n mv "$CADDY_DST.bak" "$CADDY_DST"; else sudo -n rm -f "$CADDY_DST"; fi
    echo "==> DEPLOY ABORTED: Caddy config invalid with $CADDY_SRC; previous site file restored" >&2
    exit 1
  fi
fi

# Warm the embedding-scene reverse-lookup index (Observatory / mobile Tree):
# embed projects + posts, then smoke-check the scene. The taxonomy is grown
# entirely from user content (dynamic topics/* nodes) — no seed facets.
# Idempotent — every step skips already-embedded rows — so it's safe on re-run.
echo "==> scene backfill"
bun run scene:backfill

# Warm the PRECOMPUTED scene cache (kNN neighbors + force layout) for existing
# owners. The scene_precompute migration only creates the empty tables; this
# enqueues a (deduped) recompute per owner with embeddings, which the running
# worker drains — so existing users don't pay a cold live-compute on first view.
# Idempotent + non-fatal: a failure here must not abort the deploy.
echo "==> scene cache backfill (enqueue recomputes)"
bun run scene:backfill:cache || echo "WARN scene cache backfill failed (non-fatal; cold reads self-heal)"

echo "==> pm2 save"
pm2 save

echo "==> prune old builds (keep $KEEP_BUILDS)"
(
  cd "$WEB_BUILDS_DIR"
  # List build dirs newest-first, skip the symlink, drop the newest KEEP_BUILDS.
  ls -1dt -- */ 2>/dev/null | grep -v '^current/' | tail -n "+$((KEEP_BUILDS + 1))" | xargs -r rm -rf
)

echo "==> pm2 status"
pm2 status

echo "==> done"
