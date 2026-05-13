#!/usr/bin/env bash
# tests/unit/test-bootstrap.sh — exercises operator/01-bootstrap.sh.
#
# Asserts that after bootstrap:
#   - The org appears in `anet org list` with is_self_managed=true.
#   - The local org-central handler is registered (visible via
#     `anet org-central status`).
#   - The operator can subsequently issue an invite for the new org.

. "$(dirname "$0")/../lib/common.sh"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fixture_init

header "Start operator daemon"
daemon_start op >/dev/null

ORG_NAME="bootstraptest"

header "Run operator/01-bootstrap.sh $ORG_NAME"
HOME="$FIXTURE_ROOT/op" AGENTNETWORK_DATA_DIR="$FIXTURE_ROOT/op" \
  bash "$ROOT/operator/01-bootstrap.sh" "$ORG_NAME" \
  > "$FIXTURE_ROOT/op/bootstrap.out" 2>&1 || {
    red "bootstrap script exited non-zero"
    tail -30 "$FIXTURE_ROOT/op/bootstrap.out" >&2
    exit 1
  }
green "bootstrap returned 0"

header "Assert org appears as self-managed"
SELF_MGD=$(run_with op --json org list 2>/dev/null \
  | python3 -c "
import json, sys
for o in json.load(sys.stdin):
    if o.get('name') == '$ORG_NAME':
        print(o.get('is_self_managed'))
        break
")
if [[ "$SELF_MGD" != "True" && "$SELF_MGD" != "true" ]]; then
  red "org $ORG_NAME not self-managed (got is_self_managed=$SELF_MGD)"
  run_with op --json org list >&2
  exit 1
fi
green "org $ORG_NAME is self-managed"

header "Assert org-central status shows handler registered"
STATUS=$(run_with op org-central status 2>&1 || true)
if ! echo "$STATUS" | grep -q "$ORG_NAME"; then
  red "org $ORG_NAME not in org-central status:"
  echo "$STATUS" >&2
  exit 1
fi
green "org-central status lists $ORG_NAME"

header "Operator can issue an invite for the new org"
SOME_DID="did:key:zNotRealJustForTest$(date +%s)"
INVITE=$(issue_invite op "$SOME_DID" "$ORG_NAME")
if [[ -z "$INVITE" ]]; then
  red "could not produce invite blob"
  exit 1
fi
green "invite blob produced (len=${#INVITE})"

header "PASSED — bootstrap creates a fully-functional org-central"
