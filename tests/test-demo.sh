#!/usr/bin/env bash
# Acceptance test of slice S3: the stage script shows both acts and aborts instead of showing a stale state.
# Covers AC-6, AC-7 and AC-8. Stops the Envoy Gateway controller on purpose and starts it again.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. tests/assert.sh
. scripts/lib.sh
. tests/cleanup.sh

OUTPUT=$(mktemp)

run_demo() { DEMO_AUTO=1 make demo >"$OUTPUT" 2>&1; }

rejected_without_token() { grep -q 'Code: Unauthenticated' "$OUTPUT"; }
a_served_with_token() { grep -q '"serviceName": "a"' <<<"$(grep -A12 'Bearer' "$OUTPUT")"; }

tally_sums_to_twenty() {
  local line
  line=$(grep -E '^b-v1: [0-9]+  b-v2: [0-9]+$' "$OUTPUT") || return 1
  [ "$(awk '{print $2 + $4}' <<<"$line")" -eq 20 ]
}

three_header_calls_on_v2() { [ "$(grep -cx 'b-v2' "$OUTPUT")" -eq 3 ]; }

aborts_within_35s_without_controller() {
  local started=$SECONDS
  run_demo && return 1
  [ $((SECONDS - started)) -le 35 ] && grep -q 'Zeitüberschreitung' "$OUTPUT"
}

refuses_leftover_state() {
  k apply -f manifests/demo/a-jwt-securitypolicy.yaml >/dev/null || return 1
  run_demo && return 1
  grep -q 'erst make reset' "$OUTPUT" && ! grep -q 'Akt 1' "$OUTPUT"
}

echo "S3 · make demo"
expect "precondition: make reset green" make reset
expect "AC-6 DEMO_AUTO=1 make demo exits 0" run_demo
expect "AC-8 step 3 rejected with Unauthenticated" rejected_without_token
expect "AC-8 step 5 served by a with the token" a_served_with_token
expect "AC-7 tally line b-v1/b-v2 sums to 20" tally_sums_to_twenty
expect "AC-7 three calls with x-variant: b land on b-v2" three_header_calls_on_v2

expect "refuses to start from a leftover rehearsal" refuses_leftover_state
expect "precondition: make reset green" make reset
scale_down deploy/envoy-gateway envoy-gateway-system
k wait pods -n envoy-gateway-system -l control-plane=envoy-gateway --for=delete --timeout=60s >/dev/null 2>&1
expect "AC-6 aborts within 35 s when the controller does not accept" aborts_within_35s_without_controller
undo_all
expect "make reset green after repair" make reset
rm -f "$OUTPUT"
finish
