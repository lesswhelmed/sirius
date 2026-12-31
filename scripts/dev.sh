#!/usr/bin/env bash
#
# bun run dev — bring up the whole local stack in one shot.
#
# turbo's `dev` runs every app's dev task in PARALLEL with no ordering, and it
# can't boot the iOS Simulator or trust a CA before the apps start. The mobile
# app's HTTPS calls to https://sirius.local fail until the portless CA is trusted
# INSIDE the booted simulator, and the proxy must already own :443 before turbo
# launches. So this wrapper does the ordered prep turbo can't, then hands off:
#
#   1. boot the iOS Simulator (a target for the CA trust + the app launch)
#   2. ensure the portless proxy is up in LAN mode (only if nothing holds :443)
#   3. trust the portless CA inside the booted simulator
#   4. exec `turbo run dev` — web + worker + mobile. Mobile conditionally
#      prebuilds, verifies the native AI module, then builds and installs the
#      simulator app via dev-ios.sh before starting or reusing Metro.
#
# The heavy path — forcing a proxy mode-switch, re-trusting in the macOS store,
# the one-time iPhone CA-trust runbook — still lives in `bun run dev:proxy`
# (scripts/setup-dev-proxy.sh). This script is the lightweight everyday path and
# deliberately does NOT stop/restart a proxy that's already running.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CA_PEM="${PORTLESS_STATE_DIR:-$HOME/.portless}/ca.pem"

# --- 1. iOS Simulator: boot the same target the mobile task will use ---
simulator=$(bash apps/mobile/scripts/dev-ios.sh --boot)

# --- 2. portless proxy: start in LAN mode only if nothing already holds :443 ---
# A sudo-owned listener can be invisible to lsof run as the dev user.
if ! nc -z -w 1 127.0.0.1 443 2>/dev/null; then
  echo "==> Starting portless proxy (LAN mode; may prompt for sudo to bind :443)…"
  portless proxy start --lan --port 443
  if ! nc -z -w 1 127.0.0.1 443 2>/dev/null; then
    echo 'error: portless did not bind port 443. Run `bun run dev:proxy` in a terminal and accept the sudo prompt, then retry.' >&2
    exit 1
  fi
  portless trust >/dev/null 2>&1 || true
fi

# --- 3. Trust the portless CA inside the booted simulator (idempotent) ---
if [ -f "$CA_PEM" ]; then
  echo "==> Trusting portless CA in the booted simulator…"
  xcrun simctl keychain "$simulator" add-root-cert "$CA_PEM" >/dev/null 2>&1 \
    || echo "    warn: could not add CA to the simulator (continuing)." >&2
else
  echo "    warn: portless CA not found at $CA_PEM — run \`bun run dev:proxy\` once." >&2
fi

# --- 4. Start the stack (web at https://sirius.local; mobile opens in the sim) ---
echo "==> Starting web + worker + mobile…"
exec turbo run dev
