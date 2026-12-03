#!/usr/bin/env bash
set -euo pipefail

task=assembleRelease
if [ "${FORMAT:-apk}" = "aab" ]; then task=bundleRelease; fi
log=$(mktemp)
trap 'rm -f "$log"' EXIT
for attempt in 1 2 3; do
  refresh=()
  if [ "$attempt" -gt 1 ]; then refresh=(--refresh-dependencies); fi
  if gradle "$task" --no-daemon "${refresh[@]}" >"$log" 2>&1; then
    cat "$log"
    exit 0
  fi
  cat "$log"
  # Retry only repository/network failures, never Java or resource errors.
  if [ "$attempt" -eq 3 ] || ! grep -Eq 'Could not (resolve|find|GET|HEAD)|Connection timed out|Read timed out|HTTP.*(429|50[0-9])' "$log"; then
    exit 1
  fi
  echo "Dependency download interrupted; retrying ($attempt/3)."
  sleep "${ANDROID_RETRY_DELAY:-15}"
done