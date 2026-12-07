#!/usr/bin/env bash
# Acceptance test of slice S4: the README explains the rebuild and the fallback recording holds a full run.
# Covers AC-16 and the file side of AC-14; offline playback with Wi-Fi off stays a manual check.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. tests/assert.sh

CAST=recording/demo.cast

readme_names() { grep -q "$1" README.md; }
readme_names_prerequisite() { grep -qi "$1" README.md; }
cast_is_asciicast() { head -1 "$CAST" | jq -e '.version >= 2'; }
cast_shows() { grep -q "$1" <<<"$(asciinema convert -f txt "$CAST" -)"; }

echo "S4 · README and recording"
for target in 'make up' 'make check' 'make demo' 'make reset'; do
  expect "AC-16 README names $target" readme_names "$target"
done
for tool in colima kubectl helm grpcurl jq; do
  expect "AC-16 README names prerequisite $tool" readme_names_prerequisite "$tool"
done
expect "AC-14 recording is an asciicast file" cast_is_asciicast
expect "AC-14 recording shows act 1 rejection" cast_shows 'Code: Unauthenticated'
expect "AC-14 recording shows the act 2 tally" cast_shows 'b-v1: [0-9]*  b-v2: [0-9]*'
expect "AC-14 recording reaches the end" cast_shows 'Ende'
finish
