#!/usr/bin/env bash
set -euo pipefail
PROGRESS_URL="${CALLBACK_URL%/build-callback}/build-progress"
if ! curl --silent --show-error --fail-with-body --retry 2 -X POST "$PROGRESS_URL" \
  -H "x-build-secret: $SECRET" -F "build_id=$BUILD_ID" -F "stage=$1"; then
  echo "Progress reporting unavailable; preserving Android assembly and artifact delivery." >&2
fi