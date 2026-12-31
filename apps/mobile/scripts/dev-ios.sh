#!/usr/bin/env bash
# Keep Expo in charge of the native build, but use simctl for destination
# selection and launch. Expo can classify simulators as hardware on Xcode 27.
set -euo pipefail
cd "$(dirname "$0")/.."

simulator=$(xcrun simctl list devices available -j | bun -e '
  const { devices } = JSON.parse(await Bun.stdin.text());
  const ios = Object.entries(devices).filter(([runtime]) => runtime.includes(".SimRuntime.iOS-")).flatMap(([, list]) => list);
  const target = ios.find((d) => d.state === "Booted")
    ?? ios.find((d) => d.deviceTypeIdentifier?.includes(".iPhone-")) ?? ios[0];
  if (!target) throw new Error("No iOS Simulator found. Install an iOS runtime in Xcode first.");
  console.log(target.udid);
')
xcrun simctl bootstatus "$simulator" -b >&2
if [ "${1:-}" = --boot ]; then
  printf '%s\n' "$simulator"
  exit 0
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/sirius-ios.XXXXXX")
metro_pid=
cleanup() {
  if [ -n "$metro_pid" ]; then
    kill "$metro_pid" 2>/dev/null || true
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

sdk=$(xcrun --sdk iphonesimulator --show-sdk-version)
if [ "${sdk%%.*}" -ge 27 ] && [ -z "${XCODE_XCCONFIG_FILE:-}" ]; then
  # This SDK rejects legacy deployment targets in pod resource bundles. Match
  # Expo's iOS minimum for local simulator builds without editing generated Pods.
  printf 'IPHONEOS_DEPLOYMENT_TARGET[sdk=iphonesimulator*] = 16.4\n' > "$tmp/simulator.xcconfig"
  export XCODE_XCCONFIG_FILE="$tmp/simulator.xcconfig"
fi
bun expo run:ios --device generic --no-bundler --output "$tmp/build"
apps=("$tmp/build/"*.app)
xcrun simctl install "$simulator" "${apps[0]}"

# Reuse Metro only if it serves this checkout. Don't kill another project's
# server or silently start on a different port than the dev client expects.
metro=http://127.0.0.1:8081
metro_root() {
  curl --noproxy '*' -fsS -I --max-time 1 "$metro/status" 2>/dev/null | tr -d '\r' |
    awk 'tolower($1) == "x-react-native-project-root:" { sub(/^[^:]*:[[:space:]]*/, ""); print }'
}
project=$(pwd -P)
existing=$(metro_root || true)
if [ "$existing" != "$project" ]; then
  if nc -z -w 1 127.0.0.1 8081 || nc -z -w 1 ::1 8081; then
    echo 'error: port 8081 is already in use by another dev server.' >&2
    exit 1
  fi
  # Use IPv4 loopback for the URL handed to the simulator. Keep watch mode on.
  NODE_OPTIONS="${NODE_OPTIONS:+$NODE_OPTIONS }--dns-result-order=ipv4first" \
    bun run start --dev-client --localhost --port 8081 </dev/null &
  metro_pid=$!
  for attempt in $(seq 1 60); do
    [ "$(metro_root || true)" = "$project" ] && break
    kill -0 "$metro_pid" 2>/dev/null || break
    sleep 1
  done
  if [ "$(metro_root || true)" != "$project" ]; then
    echo 'error: Metro did not start on port 8081.' >&2
    exit 1
  fi
else
  echo '==> Reusing Metro on port 8081 for this checkout.'
fi

slug=$(bun -p 'require("./app.json").expo.slug')
xcrun simctl openurl "$simulator" "exp+$slug://expo-development-client/?url=http%3A%2F%2F127.0.0.1%3A8081"
if [ -n "$metro_pid" ]; then
  wait "$metro_pid"
fi
