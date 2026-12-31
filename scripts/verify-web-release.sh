#!/usr/bin/env bash
# Verify the served HTML, not just PM2's status or the current symlink.
set -euo pipefail

url="${1:?pass the web URL}"
expected="${2:?pass the expected deployment ID}"
attempts="${3:-15}"
marker='<html[^>]*[[:space:]]data-dpl-id="([A-Za-z0-9_-]+)"'
last="no deployment ID received"

for ((i = 1; i <= attempts; i++)); do
  if html="$(curl --noproxy '*' --fail --silent --max-time 2 "$url")"; then
    if [[ "$html" =~ $marker ]]; then
      last="${BASH_REMATCH[1]}"
      if [[ "$last" == "$expected" ]]; then
        printf '    serving deployment %s\n' "$expected"
        exit 0
      fi
    else
      last="response had no deployment ID"
    fi
  else
    last="web request failed"
  fi
  if ((i < attempts)); then sleep 1; fi
done

printf 'ERROR: expected deployment %s from %s; last check: %s\n' "$expected" "$url" "$last" >&2
exit 1
