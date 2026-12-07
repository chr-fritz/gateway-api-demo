#!/usr/bin/env bash
# Builds the demo cluster the evening before the talk, so that nothing is pulled or installed on stage.
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

start_cluster() {
  if colima status -p "$PROFILE" >/dev/null 2>&1; then
    verify_running_profile
    info "Colima-Profil $PROFILE läuft bereits"
    return
  fi
  info "Starte Colima-Profil $PROFILE mit k3s"
  # Traefik ships Gateway API CRDs of its own that clash with Envoy Gateway's, and the NodePort needs no ServiceLB.
  # k3s v1.35 crash-loops on Colima's random API port: its controller-manager still dials 6444, i.e. 6443 + 1.
  colima start -p "$PROFILE" --runtime docker --kubernetes --network-address --k3s-listen-port 6443 \
    --k3s-arg=--disable=traefik --k3s-arg=--disable=servicelb --cpu 4 --memory 6 --disk 30
}

# A profile started by hand may lack what the pre-pull and the NodePort rely on; the k3s flags of
# start_cluster are not visible from outside, so those two serve as the sign of a profile built here.
verify_running_profile() {
  colima ls -p "$PROFILE" -j | jq -e '.runtime == "docker+k3s" and (.address // "") != ""' >/dev/null \
    || die "Profil $PROFILE läuft ohne Docker-Runtime, k3s oder Netzwerkadresse – colima delete -p $PROFILE, dann make up"
}

# colima start returns while k3s still restarts a few times; a single /readyz answer is not yet stable.
wait_for_api() {
  info "Warte auf den Kubernetes-API-Server"
  WAIT_SECONDS=180 until_true "Kubernetes-API-Server bereit" api_ready_for_ten_seconds
  k wait node --all --for=condition=Ready --timeout=120s >/dev/null
}

api_ready_for_ten_seconds() {
  for _ in 1 2 3 4 5; do
    k get --raw /readyz || return 1
    sleep 2
  done
}

# k3s on the docker runtime sees the images of the profile's docker daemon.
preload_images() {
  local image
  for image in "${IMAGES[@]}"; do
    info "Lade Image $image vor"
    docker --context "colima-$PROFILE" pull -q "$image" >/dev/null
  done
}

install_envoy_gateway() {
  info "Installiere Envoy Gateway $ENVOY_GATEWAY_VERSION"
  helm --kube-context "$KUBE_CONTEXT" upgrade --install eg "$ENVOY_GATEWAY_CHART" \
    --version "$ENVOY_GATEWAY_VERSION" -n envoy-gateway-system --create-namespace --wait
}

deploy_demo() {
  info "Wende Namespaces, Gateway, Services, Keycloak und Grundrouten an"
  # A namespaced resource fails to apply before its namespace exists, and -R walks the directories alphabetically.
  k apply -f "$REPO_ROOT/manifests/base/namespaces/"
  k apply -R -f "$REPO_ROOT/manifests/base/"
  k wait gateway/demo -n demo --for=condition=Programmed --timeout=180s
  k rollout status deploy -n demo --timeout=180s
  k rollout status deploy/keycloak -n keycloak --timeout=300s
  # Programmed comes before Envoy listens, so make check right after make up would find the port closed.
  k rollout status deploy -n envoy-gateway-system -l gateway.envoyproxy.io/owning-gateway-name=demo --timeout=180s
  WAIT_SECONDS=60 until_true "Gateway unter $(gateway_endpoint) erreichbar" nc -z -G 3 "$(colima_address)" "$NODE_PORT"
}

start_cluster
wait_for_api
preload_images
install_envoy_gateway
deploy_demo
info "Fertig. Weiter mit: make check"
