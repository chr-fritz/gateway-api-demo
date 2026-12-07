#!/usr/bin/env bash
# Brings the cluster back to the start of act 1 after a run, then proves it with the preflight.
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

info "Entferne SecurityPolicy, setze Route b auf 100 % v1"
restore_act1_start
exec "$(dirname "$0")/check.sh"
