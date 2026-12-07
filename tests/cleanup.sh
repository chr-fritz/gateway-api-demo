# shellcheck shell=bash
# The tests change the cluster used on stage. Every change registers its undo before it is made, and the
# undo runs on EXIT, INT and TERM, so an interrupted run leaves the stage cluster as it found it.

CLEANUPS=()

on_cleanup() {
  CLEANUPS+=("$1")
  trap undo_all EXIT
  trap 'undo_all; exit 130' INT TERM
}

# undo_all: runs the registered undos newest first.
undo_all() {
  local i
  for ((i = ${#CLEANUPS[@]} - 1; i >= 0; i--)); do
    eval "${CLEANUPS[i]}"
  done
  CLEANUPS=()
}

scale_down() {
  on_cleanup "k scale $1 -n $2 --replicas=1 >/dev/null && k rollout status $1 -n $2 --timeout=180s >/dev/null"
  k scale "$1" -n "$2" --replicas=0 >/dev/null
}
