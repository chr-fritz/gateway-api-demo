# shellcheck shell=bash
# Minimal assertion helpers for the acceptance tests; each test file sources this and calls `finish`.

FAILURES=0

pass() { printf '  ok    %s\n' "$1"; }

# fail <description> [output]: the last lines of the command's output name the cause of a red test.
fail() {
  printf '  FAIL  %s\n' "$1"
  [ -n "${2:-}" ] && tail -n 5 <<<"$2" | sed 's/^/        | /'
  FAILURES=$((FAILURES + 1))
}

# expect <description> <command...>
expect() {
  local description=$1 output
  shift
  if output=$("$@" 2>&1); then
    pass "$description"
    return
  fi
  fail "$description" "$output"
}

# expect_fail <description> <command...>
expect_fail() {
  local description=$1 output
  shift
  if output=$("$@" 2>&1); then
    fail "$description" "$output"
    return
  fi
  pass "$description"
}

finish() {
  if [ "$FAILURES" -gt 0 ]; then
    printf '%d check(s) failed\n' "$FAILURES"
    exit 1
  fi
  printf 'all checks passed\n'
}
