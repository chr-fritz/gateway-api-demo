# shellcheck shell=bash disable=SC2034
# Shared settings and helpers of the demo scripts. Every script sources this file, so settings unused
# here are read there.

PROFILE=gateway-api-demo
KUBE_CONTEXT=colima-$PROFILE
# Must match the nodePort of the EnvoyProxy in manifests/base/gateway/nodeport-envoyproxy.yaml; tests/test-lib.sh checks it.
NODE_PORT=30080
WAIT_SECONDS=${WAIT_SECONDS:-30}

ENVOY_GATEWAY_VERSION=v1.10.0
ENVOY_GATEWAY_CHART=oci://docker.io/envoyproxy/gateway-helm

# The Envoy image must match the default built into the controller, or the pre-pull misses it.
IMAGES=(
  "docker.io/envoyproxy/gateway:$ENVOY_GATEWAY_VERSION"
  "docker.io/envoyproxy/envoy:distroless-v1.40.2@sha256:09ca6f2140a61ad8df11779a4a30d52b48433d444466328494f9188c9c35eded"
  "registry.k8s.io/gateway-api/echo-basic:v1.6.0"
  "quay.io/keycloak/keycloak:26.8.2"
)

ECHO_METHOD=gateway_api_conformance.echo_basic.grpcecho.GrpcEcho/Echo

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

k() { kubectl --context "$KUBE_CONTEXT" "$@"; }

# pods_ready <namespace>: completed job pods never turn Ready, so they are left out.
pods_ready() {
  k wait pods --all -n "$1" --for=condition=Ready --timeout=10s --field-selector=status.phase!=Succeeded
}

no_security_policy() {
  local policies
  policies=$(k get securitypolicy -A -o name) && [ -z "$policies" ]
}

route_b_at_start() {
  k get grpcroute b -n demo -o json | jq -e '[.spec.rules[].backendRefs[].name] == ["echo-b-v1"]'
}

# A rehearsal without make reset leaves state behind that turns later steps red for no visible reason.
at_act1_start() { no_security_policy && route_b_at_start; }
LEFTOVER_MESSAGE="Restzustand eines Probelaufs (SecurityPolicy oder A/B-Route) – erst make reset"

info() { printf '\033[1;34m==>\033[0m %s\n' "$*" >&2; }
die() { printf '\033[1;31mFEHLER:\033[0m %s\n' "$*" >&2; exit 1; }

# The Colima address changes after a restart or wake-up, so it is asked for on every run.
colima_address() {
  local address
  address=$(colima ls -p "$PROFILE" -j 2>/dev/null | jq -r '.address // empty')
  [ -n "$address" ] || die "Colima-Profil $PROFILE läuft nicht oder hat keine Netzwerkadresse"
  printf '%s' "$address"
}

# A failure inside a command substitution used as an argument is lost even under set -e,
# so the address is resolved into a variable first and its failure ends the caller.
gateway_endpoint() {
  local address
  address=$(colima_address) || exit 1
  printf '%s:%s' "$address" "$NODE_PORT"
}

# grpc_echo <host> [grpcurl option]...: one unary Echo call through the gateway.
grpc_echo() {
  local host=$1 endpoint
  shift
  endpoint=$(gateway_endpoint) || return 1
  grpcurl -plaintext -max-time 5 -import-path "$REPO_ROOT/proto" -proto grpcecho.proto \
    -authority "$host" "$@" "$endpoint" "$ECHO_METHOD"
}

# service_of <host> [grpcurl option]...: the SERVICE_NAME of the backend that answered.
service_of() { grpc_echo "$@" 2>&1 | jq -r '.assertions.context.serviceName' 2>/dev/null; }

fetch_token() {
  local endpoint
  endpoint=$(gateway_endpoint) || return 1
  curl -sf --max-time 5 -H 'Host: keycloak.demo.local' \
    -d grant_type=client_credentials -d client_id=demo-cli -d client_secret=demo-cli-secret \
    "http://$endpoint/realms/demo/protocol/openid-connect/token" | jq -er '.access_token'
}

# until_true <description> <command...>: retries for WAIT_SECONDS, then aborts the script.
until_true() {
  local description=$1
  shift
  local deadline=$((SECONDS + WAIT_SECONDS))
  until "$@" >/dev/null 2>&1; do
    [ "$SECONDS" -lt "$deadline" ] || die "Zeitüberschreitung nach ${WAIT_SECONDS}s: $description"
    sleep 1
  done
}

# accepted <kind> <name>: the resource in namespace demo reports Accepted for its current generation.
# Routes report under status.parents, policies under status.ancestors.
accepted() {
  k get "$1" "$2" -n demo -o json | jq -e '
    .metadata.generation as $generation
    | (.status.parents // .status.ancestors // [])
    | any(.[].conditions[]; .type == "Accepted" and .status == "True" and .observedGeneration == $generation)'
}

# wait_effective <kind> <name> <probe>: Envoy picks up a change a few seconds after the API server
# stores it, so the next visible call only runs once the probe sees the new behaviour.
# Both conditions share one deadline, because the 30 s limit holds per apply, not per condition.
wait_effective() {
  until_true "$1/$2 meldet Accepted und wirkt im Gateway ($3)" accepted_and_effective "$@"
}

accepted_and_effective() { accepted "$1" "$2" && "$3"; }

apply_and_wait() {
  k apply -f "$1" >/dev/null
  wait_effective "$2" "$3" "$4"
}

a_answers() { [ "$(service_of a.demo.local)" = a ]; }
# grpcurl exits non-zero on the rejection itself, so its output is captured before matching (pipefail).
a_rejects_without_token() {
  local output
  output=$(grpc_echo a.demo.local 2>&1) || true
  grep -q 'Code: Unauthenticated' <<<"$output"
}
a_answers_with_token() { [ "$(service_of a.demo.local -H "authorization: Bearer $1")" = a ]; }
b_answers_v1() { [ "$(service_of b.demo.local)" = b-v1 ]; }
b_header_goes_to_v2() { [ "$(service_of b.demo.local -H 'x-variant: b')" = b-v2 ]; }
b_header_ignored() { [ "$(service_of b.demo.local -H 'x-variant: b')" = b-v1 ]; }

# restore_act1_start: no policy on a, route b back to 100 % v1; safe to run in any state.
restore_act1_start() {
  k delete securitypolicy --all -n demo --ignore-not-found >/dev/null
  until_true "Call auf a ohne Token geht wieder durch" a_answers
  apply_and_wait "$REPO_ROOT/manifests/base/routes/b-grpcroute.yaml" grpcroute b b_header_ignored
}
