#!/usr/bin/env bash
# tests/run-all.sh — kit smoke test runner.
#
# Runs every unit test under tests/unit/ + the two end-to-end smoke tests
# (lan-2node, lan-d2-short). On failure prints which test broke and keeps
# its fixture dir for inspection.
#
# Usage:
#   bash tests/run-all.sh
#   ANET=/tmp/anet-k163 bash tests/run-all.sh    # custom binary
#   FIXTURE_VERBOSE=1 bash tests/run-all.sh      # keep all fixtures

set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TESTS_DIR="$ROOT/tests"

green()  { printf "\033[32m✓\033[0m %s\n" "$*"; }
red()    { printf "\033[31m✗\033[0m %s\n" "$*"; }
header() { printf "\n\033[1;33m▶\033[0m \033[1m%s\033[0m\n" "$*"; }

declare -a PASSED=() FAILED=()
START=$(date +%s)

run_test() {
  local script="$1"
  local label
  label=$(basename "$script")
  header "$label"
  local t0
  t0=$(date +%s)
  if bash "$script"; then
    local dt=$(( $(date +%s) - t0 ))
    green "$label (${dt}s)"
    PASSED+=("$label")
  else
    rc=$?
    red "$label (rc=$rc)"
    FAILED+=("$label")
  fi
}

# Unit tests first (cheap, single-daemon).
for t in "$TESTS_DIR/unit/"test-*.sh; do
  [[ -f "$t" ]] || continue
  run_test "$t"
done

# End-to-end smoke tests.
for t in "$TESTS_DIR"/lan-*.sh; do
  [[ -f "$t" ]] || continue
  run_test "$t"
done

# K163 examples — they're shipped as docs, but they ALSO exercise the
# org-central RPC plane end-to-end and double as integration tests.
for t in "$ROOT"/examples/*/run.sh; do
  [[ -f "$t" ]] || continue
  run_test "$t"
done

ELAPSED=$(( $(date +%s) - START ))
echo
printf "\033[1m═══════════════════════════════════════════════\033[0m\n"
printf "Total: %d  passed: %d  failed: %d  (%ds)\n" \
  $(( ${#PASSED[@]} + ${#FAILED[@]} )) "${#PASSED[@]}" "${#FAILED[@]}" "$ELAPSED"
if (( ${#FAILED[@]} > 0 )); then
  red "FAILED:"
  for f in "${FAILED[@]}"; do echo "    - $f"; done
  exit 1
fi
green "All green."
