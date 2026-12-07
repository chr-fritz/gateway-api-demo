#!/usr/bin/env bash
# The stage script: every command is shown and runs on a key press, nothing is typed live.
# DEMO_AUTO=1 runs it without key presses, for tests and the recording; DEMO_DELAY=<seconds> then
# stands in for the key press, so the recording can be followed without pausing it.
# The visible commands are single-quoted on purpose: the audience sees the variables, eval expands them.
# shellcheck disable=SC2016,SC2034
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"
cd "$REPO_ROOT"

# The variables keep the visible commands short; the audience sees them unexpanded.
OPTS="-plaintext -max-time 5 -import-path proto -proto grpcecho.proto"
GW=$(gateway_endpoint)
ECHO=$ECHO_METHOD
TOKEN=""

# The visible commands say plain `kubectl`, but must not depend on the current context.
kubectl() { command kubectl --context "$KUBE_CONTEXT" "$@"; }

# tally: reads one service name per line and prints the split as one compact line.
tally() { awk '{ n[$1]++ } END { printf "b-v1: %d  b-v2: %d\n", n["b-v1"], n["b-v2"] }'; }

pause() {
  if [ "${DEMO_AUTO:-}" = 1 ]; then
    sleep "${DEMO_DELAY:-0}"
    return
  fi
  read -rsn1 </dev/tty
}

act() { printf '\n\033[1;35m### %s\033[0m\n' "$1"; pause; }

# run <command>: shows the command, waits for a key, runs it. A failing call is part of the story,
# so only a failed wait aborts the script.
run() {
  printf '\n\033[1;32m$\033[0m \033[1m%s\033[0m\n' "$1"
  pause
  eval "$1" || true
}

at_act1_start >/dev/null 2>&1 || die "$LEFTOVER_MESSAGE"

act "Akt 1 · Authentifizierung an der GRPCRoute"
run 'cat manifests/base/routes/a-grpcroute.yaml'
run 'grpcurl $OPTS -authority a.demo.local $GW $ECHO | jq .assertions.context'
run 'cat manifests/demo/a-jwt-securitypolicy.yaml'
run 'kubectl apply -f manifests/demo/a-jwt-securitypolicy.yaml'
wait_effective securitypolicy a-jwt a_rejects_without_token
run 'grpcurl $OPTS -authority a.demo.local $GW $ECHO'
run 'TOKEN=$(curl -s --max-time 5 -H "Host: keycloak.demo.local" -d grant_type=client_credentials -d client_id=demo-cli -d client_secret=demo-cli-secret http://$GW/realms/demo/protocol/openid-connect/token | jq -r .access_token); echo "${TOKEN:0:24}…"'
run 'grpcurl $OPTS -H "authorization: Bearer $TOKEN" -authority a.demo.local $GW $ECHO | jq .assertions.context'

act "Akt 2 · A/B-Routing für Service b"
run 'diff manifests/base/routes/b-grpcroute.yaml manifests/demo/b-grpcroute.yaml'
run 'kubectl apply -f manifests/demo/b-grpcroute.yaml'
wait_effective grpcroute b b_header_goes_to_v2
run 'for i in $(seq 20); do grpcurl $OPTS -authority b.demo.local $GW $ECHO | jq -r .assertions.context.serviceName; done | tally'
run 'for i in 1 2 3; do grpcurl $OPTS -H "x-variant: b" -authority b.demo.local $GW $ECHO | jq -r .assertions.context.serviceName; done'

printf '\n\033[1;35m### Ende – make reset stellt den Start von Akt 1 wieder her\033[0m\n'
