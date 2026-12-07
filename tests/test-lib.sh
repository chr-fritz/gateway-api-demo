#!/usr/bin/env bash
# Tests of the helpers in scripts/lib.sh that need no cluster: kubectl, colima and the probes are stubbed.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. tests/assert.sh

# wait_effective must abort within WAIT_SECONDS in total, even when Accepted arrives late and the probe never passes.
aborts_within_one_deadline() {
  local started=$SECONDS
  (
    . scripts/lib.sh
    WAIT_SECONDS=3
    accepted_at=$((SECONDS + 2))
    # shellcheck disable=SC2329 # called by wait_effective
    accepted() { [ "$SECONDS" -ge "$accepted_at" ]; }
    # shellcheck disable=SC2329 # passed to wait_effective by name
    never() { return 1; }
    wait_effective securitypolicy a-jwt never
  ) 2>/dev/null && return 1
  [ $((SECONDS - started)) -le 4 ]
}

# A stopped Colima profile must stop a script that needs the gateway address, not let it run on with ":30080".
stops_when_colima_is_down() {
  local stub output
  stub=$(mktemp -d)
  printf '#!/bin/sh\necho "{}"\n' >"$stub/colima"
  chmod +x "$stub/colima"
  output=$(PATH="$stub:$PATH" bash -c 'set -euo pipefail; . scripts/lib.sh; GW=$(gateway_endpoint); echo "continued with $GW"' 2>&1)
  local status=$?
  rm -rf "$stub"
  [ "$status" -ne 0 ] && ! grep -q continued <<<"$output"
}

# Profile, node port and client secret live in scripts/lib.sh only; the manifests carry what YAML needs,
# and the stage command in demo.sh shows its token request in full on purpose.
settings_have_one_source() {
  ! git grep -nE 'gateway-api-demo|30080|demo-cli-secret' -- Makefile tests scripts \
    ':!scripts/lib.sh' ':!scripts/demo.sh' ':!tests/test-lib.sh'
}

# Every image the manifests run must be pre-pulled, or the stage pulls it.
manifest_images_are_preloaded() {
  (
    . scripts/lib.sh
    grep -rho 'image: .*' manifests/base | cut -d' ' -f2 | sort -u | while read -r image; do
      grep -qx "$image" <<<"$(printf '%s\n' "${IMAGES[@]}")" || { echo "nicht vorgeladen: $image"; exit 1; }
    done
  )
}

node_port_matches_manifest() {
  ( . scripts/lib.sh; grep -q "nodePort: $NODE_PORT\$" manifests/base/gateway/nodeport-envoyproxy.yaml )
}

# A visible stage call must not stall the talk longer than the hidden probes would.
stage_calls_are_time_bounded() {
  grep -q '^OPTS=".*-max-time [0-9]' scripts/demo.sh && grep -q "run 'TOKEN=\$(curl -s --max-time [0-9]" scripts/demo.sh
}

# A FAIL line must carry the reason the command printed, or a red test says nothing about its cause.
fail_line_shows_reason() {
  local output
  output=$(bash -c '. tests/assert.sh; expect "x" sh -c "echo the-reason >&2; exit 1"')
  grep -q the-reason <<<"$output"
}

# make up must not build on a running profile that lacks the flags it depends on (docker runtime, address).
up_rejects_foreign_profile() {
  local stub status
  stub=$(mktemp -d)
  cat >"$stub/colima" <<'STUB'
#!/bin/sh
case "$1" in
  status) exit 0 ;;
  ls) echo '{"runtime":"containerd+k3s","address":""}' ;;
esac
STUB
  printf '#!/bin/sh\nexit 0\n' >"$stub/kubectl"
  printf '#!/bin/sh\ntouch "%s/docker-called"\n' "$stub" >"$stub/docker"
  chmod +x "$stub"/*
  PATH="$stub:$PATH" bash scripts/up.sh >/dev/null 2>&1
  status=$?
  [ "$status" -ne 0 ] && [ ! -e "$stub/docker-called" ]
  status=$?
  rm -rf "$stub"
  return "$status"
}

# One resource per file, named <metadata.name>-<kind>.yaml, in a directory per component (LOG-REQUIREMENT-01).
manifests_one_resource_per_named_file() {
  local file expected
  [ -d manifests/base/namespaces ] || { echo "manifests/base/namespaces fehlt"; return 1; }
  while read -r file; do
    [ "$(yq ea '[.] | length' "$file")" -eq 1 ] || { echo "mehr als eine Ressource: $file"; return 1; }
    expected="$(yq '.metadata.name + "-" + (.kind | downcase) + ".yaml"' "$file")"
    [ "$(basename "$file")" = "$expected" ] || { echo "$file sollte $expected heißen"; return 1; }
  done < <(find manifests -name '*.yaml')
}

echo "lib.sh · without cluster"
expect "wait_effective aborts within one 30 s deadline per apply" aborts_within_one_deadline
expect "a stopped Colima profile stops the caller" stops_when_colima_is_down
expect "settings have one source in scripts/lib.sh" settings_have_one_source
expect "every image of the manifests is pre-pulled" manifest_images_are_preloaded
expect "NODE_PORT matches the EnvoyProxy nodePort" node_port_matches_manifest
expect "visible stage calls are time-bounded" stage_calls_are_time_bounded
expect "a FAIL line shows the reason of the command" fail_line_shows_reason
expect "make up rejects a running profile without docker runtime and address" up_rejects_foreign_profile
expect "manifests: one resource per file named <name>-<kind>.yaml" manifests_one_resource_per_named_file
finish
