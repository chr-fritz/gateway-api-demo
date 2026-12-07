#!/usr/bin/env bash
# Preflight right before the talk: exits 0 only in the starting state of act 1 with a working auth path,
# else play the recording. Act 2 is not probed here; tests/test-demo.sh covers it.
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

step() { printf '  %-55s' "$1"; }
ok() { printf '\033[32mOK\033[0m\n'; }
red() { printf '\033[31mROT\033[0m\n'; die "$1"; }


check_cluster() {
  local namespace
  for namespace in envoy-gateway-system demo keycloak; do
    step "Pods in $namespace Ready"
    pods_ready "$namespace" >/dev/null 2>&1 || red "Pods in $namespace nicht Ready"
    ok
  done
  step "Gateway demo Programmed"
  k wait gateway/demo -n demo --for=condition=Programmed --timeout=10s >/dev/null 2>&1 || red "Gateway nicht Programmed"
  ok
  step "Routen a und b Accepted"
  { accepted grpcroute a && accepted grpcroute b; } >/dev/null 2>&1 || red "Routen nicht Accepted"
  ok
}

check_gateway_reachable() {
  local address
  address=$(colima_address) || exit 1
  step "Gateway unter $address:$NODE_PORT erreichbar"
  nc -z -G 3 "$address" "$NODE_PORT" || red "Gateway unter $address:$NODE_PORT nicht erreichbar (VPN aus? Colima neu gestartet?)"
  ok
}

check_starting_state() {
  step "Ausgangszustand von Akt 1"
  at_act1_start >/dev/null 2>&1 || red "$LEFTOVER_MESSAGE"
  ok
}

check_auth_path() {
  step "Call a ohne Policy OK"
  a_answers || red "Call auf a ohne Policy schlägt fehl"
  ok
  step "Policy angewendet, Call a ohne Token Unauthenticated"
  # A red check must not leave the policy behind, or the next check fails at "Call a ohne Policy";
  # its own error output stays visible, so a failed cleanup is not mistaken for a clean one.
  trap 'restore_act1_start >/dev/null' EXIT
  apply_and_wait "$REPO_ROOT/manifests/demo/a-jwt-securitypolicy.yaml" securitypolicy a-jwt a_rejects_without_token
  ok
  step "Token von Keycloak, Call a mit Token OK"
  local token
  token=$(fetch_token) || red "kein Token von Keycloak (HTTPRoute keycloak? Realm demo?)"
  a_answers_with_token "$token" || red "Call auf a mit Token schlägt fehl (Issuer? JWKS?)"
  ok
}

reset_to_act1_start() {
  step "Reset auf den Start von Akt 1"
  trap - EXIT
  restore_act1_start
  ok
}

check_route_b() {
  step "Call b landet auf b-v1"
  b_answers_v1 || red "Call auf b landet nicht auf b-v1"
  ok
}

echo "Preflight für $PROFILE"
check_gateway_reachable
check_cluster
check_starting_state
check_auth_path
check_route_b
reset_to_act1_start
printf '\033[1;32mGRÜN\033[0m – live demonstrieren erlaubt\n'
