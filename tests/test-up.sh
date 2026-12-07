#!/usr/bin/env bash
# Acceptance test of slice S1: after `make up` the cluster is in the starting state of act 1.
# Covers AC-10 and AC-12 statically; AC-13 itself needs a fresh profile and runs by hand (see README).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. tests/assert.sh
. scripts/lib.sh

EG_VERSION_PATTERN='v1\.10\.[0-9]+'

served_by() { [ "$(service_of "$1")" = "$2" ]; }

no_hardcoded_ip() { ! grep -rEn '([0-9]{1,3}\.){3}[0-9]{1,3}' Makefile scripts/; }
asks_colima_for_address() { grep -rEq 'colima (ls|status|list)' Makefile scripts/; }
pins_envoy_gateway() { grep -Eq "$EG_VERSION_PATTERN" Makefile scripts/*; }

installed_version_matches() {
  local pinned installed
  pinned=$(grep -Eoh "$EG_VERSION_PATTERN" Makefile scripts/* | head -1)
  installed=$(helm --kube-context "$KUBE_CONTEXT" list -n envoy-gateway-system -o json | jq -r '.[0].app_version')
  [ -n "$pinned" ] && [ "$pinned" = "$installed" ]
}

gateway_programmed() {
  k wait gateway/demo -n demo --for=condition=Programmed --timeout=5s
}

token_obtainable() { [ -n "$(fetch_token)" ]; }

echo "S1 · make up"
expect "AC-10 no IP address in Makefile or scripts" no_hardcoded_ip
expect "AC-10 scripts ask Colima for the address" asks_colima_for_address
expect "AC-12 Envoy Gateway pinned to v1.10.x" pins_envoy_gateway
expect "AC-12 installed Helm release has the pinned version" installed_version_matches
expect "pods in namespace envoy-gateway-system Ready" pods_ready envoy-gateway-system
expect "pods in namespace demo Ready" pods_ready demo
expect "pods in namespace keycloak Ready" pods_ready keycloak
expect "Gateway demo Programmed" gateway_programmed
expect "no SecurityPolicy in the starting state" no_security_policy
expect "call on a.demo.local answered by a" served_by a.demo.local a
expect "call on b.demo.local answered by b-v1" served_by b.demo.local b-v1
expect "token from keycloak.demo.local via the gateway" token_obtainable
expect "make check green on the running cluster" make check
finish
