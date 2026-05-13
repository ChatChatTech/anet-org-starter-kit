#!/usr/bin/env bash
# tests/unit/test-rotate-key.sh — exercises operator/03-rotate-key.sh.
#
# Asserts that after one rotation:
#   - Script exits 0.
#   - Reported "Before" and "After" versions differ (rotation actually
#     bumped the version, not a no-op).
#   - `anet org keychain <org>` reports the new version when re-fetched.

. "$(dirname "$0")/../lib/common.sh"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fixture_init

header "Start operator + bootstrap org"
daemon_start op >/dev/null
ORG_NAME="rotatetest"
bootstrap_org op "$ORG_NAME" >/dev/null
green "operator ready, org $ORG_NAME bootstrapped"

# Fetch the keychain once so a v1 is materialised. Some CLI paths
# lazy-init on first read; the rotate path can only bump after init.
run_with op org keychain "$ORG_NAME" >/dev/null 2>&1 || true

BEFORE=$(run_with op org keychain "$ORG_NAME" 2>/dev/null \
         | grep -E '^[[:space:]]*Version:' | awk '{print $2}' | head -1)
green "starting version=$BEFORE"

header "Run operator/03-rotate-key.sh"
HOME="$FIXTURE_ROOT/op" AGENTNETWORK_DATA_DIR="$FIXTURE_ROOT/op" \
  bash "$ROOT/operator/03-rotate-key.sh" "$ORG_NAME" \
  > "$FIXTURE_ROOT/op/rotate.out" 2>&1 || {
    red "rotate script exited non-zero"; cat "$FIXTURE_ROOT/op/rotate.out" >&2; exit 1;
  }
cat "$FIXTURE_ROOT/op/rotate.out"

REPORT_BEFORE=$(grep -oE 'Before rotation: version [0-9?]+' "$FIXTURE_ROOT/op/rotate.out" \
               | awk '{print $4}')
REPORT_AFTER=$(grep -oE 'After rotation: +version [0-9?]+' "$FIXTURE_ROOT/op/rotate.out" \
               | awk '{print $4}')
if [[ -z "$REPORT_AFTER" || "$REPORT_BEFORE" == "$REPORT_AFTER" ]]; then
  red "rotation did not bump version (before=$REPORT_BEFORE after=$REPORT_AFTER)"
  exit 1
fi
green "version bumped: $REPORT_BEFORE → $REPORT_AFTER"

header "Independent verification via anet org keychain"
NEW=$(run_with op org keychain "$ORG_NAME" 2>/dev/null \
      | grep -E '^[[:space:]]*Version:' | awk '{print $2}' | head -1)
if [[ "$NEW" != "$REPORT_AFTER" ]]; then
  red "rotate script reported v$REPORT_AFTER but keychain says v$NEW"
  exit 1
fi
green "keychain confirms v$NEW"

header "PASSED — rotate-key bumps the keychain version"
