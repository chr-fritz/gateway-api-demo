#!/usr/bin/env bash
# Acceptance test of slice S2: make check is green only in the starting state of act 1 with a working
# auth path, make reset restores that state.
# Covers AC-9, AC-10a and AC-11. Breaks the cluster on purpose and repairs it afterwards.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. tests/assert.sh
. scripts/lib.sh
. tests/cleanup.sh

envoy_deployment() {
  k get deploy -n envoy-gateway-system -l gateway.envoyproxy.io/owning-gateway-name=demo -o name
}

dirty_the_demo_state() {
  k apply -f manifests/demo/a-jwt-securitypolicy.yaml -f manifests/demo/b-grpcroute.yaml
}

# check_red_with <pattern>: make check fails, and its output names the cause.
check_red_with() {
  local output
  output=$(make check 2>&1) && return 1
  grep -q "$1" <<<"$output"
}

# The replaced Keycloak pod lingers while it terminates and would turn the pod check red.
keycloak_rolled_out() {
  k rollout status deploy/keycloak -n keycloak --timeout=300s >/dev/null
  WAIT_SECONDS=120 until_true "alter Keycloak-Pod beendet" single_keycloak_pod
}

single_keycloak_pod() { [ "$(k get pods -n keycloak -l app=keycloak -o name | wc -l)" -eq 1 ]; }

echo "S2 · make check, make reset"
expect "AC-9 make check green in the starting state" make check

expect "test setup: policy and A/B route applied" dirty_the_demo_state
expect "make check red on a leftover rehearsal, asking for make reset" check_red_with "erst make reset"
expect "AC-11 make reset (1st)" make reset
expect "AC-11 make reset (2nd, idempotent)" make reset
expect "AC-11 make check green after reset" make check
expect "AC-11 no SecurityPolicy after reset" no_security_policy
expect "AC-11 route b back to 100 % v1" route_b_at_start

scale_down deploy/keycloak keycloak
k wait pods -n keycloak -l app=keycloak --for=delete --timeout=60s >/dev/null 2>&1
expect "AC-9 make check red without Keycloak, naming its pods" check_red_with "Pods in keycloak"
undo_all

# Pods ready but no token can be fetched: the check must name Keycloak, not the issuer.
on_cleanup "k apply -f manifests/base/routes/keycloak-httproute.yaml >/dev/null"
k delete httproute keycloak -n keycloak >/dev/null
expect "AC-9 make check red when no token can be fetched, naming Keycloak" check_red_with "kein Token von Keycloak"
undo_all

# FM-2, the failure D-13 exists for: a token is fetched but its issuer does not match the policy.
on_cleanup "k apply -f manifests/base/keycloak/keycloak-deployment.yaml >/dev/null && keycloak_rolled_out"
k set env deploy/keycloak -n keycloak KC_HOSTNAME=http://keycloak.demo.local >/dev/null
keycloak_rolled_out
expect "AC-9 make check red when the fetched token is rejected" check_red_with "Call auf a mit Token schlägt fehl"
undo_all

scale_down "$(envoy_deployment)" envoy-gateway-system
k wait pods -n envoy-gateway-system -l gateway.envoyproxy.io/owning-gateway-name=demo --for=delete --timeout=60s >/dev/null 2>&1
expect "AC-10a make check red, reporting the gateway unreachable" check_red_with "nicht erreichbar"
undo_all

expect "make check green again after repair" make check
finish
