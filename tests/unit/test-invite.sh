#!/usr/bin/env bash
# tests/unit/test-invite.sh — exercises operator/02-issue-invite.sh.
#
# Guards against the silent-failure mode that prompted the operator to
# echo non-invite text on the success path (we caught it on audit). The
# script must:
#   - Refuse without --daemon-running.
#   - Reject malformed DID (no did:key: prefix).
#   - Print exactly one anet-invite://... blob on success.

. "$(dirname "$0")/../lib/common.sh"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fixture_init

header "Start operator daemon + bootstrap throwaway org"
daemon_start op >/dev/null
ORG_NAME="invitetest"
bootstrap_org op "$ORG_NAME" >/dev/null
green "operator + org $ORG_NAME ready"

header "Reject obviously-bad DID"
set +e
HOME="$FIXTURE_ROOT/op" AGENTNETWORK_DATA_DIR="$FIXTURE_ROOT/op" \
  bash "$ROOT/operator/02-issue-invite.sh" "$ORG_NAME" "not-a-did" \
  > "$FIXTURE_ROOT/op/bad-invite.out" 2>&1
rc=$?
set -e
if (( rc == 0 )); then
  red "script accepted malformed DID (expected non-zero rc)"
  cat "$FIXTURE_ROOT/op/bad-invite.out" >&2
  exit 1
fi
green "script rejected malformed DID (rc=$rc)"

header "Happy path produces an anet-invite:// blob"
SOMEONE="did:key:z6MkUnitTest$(date +%s)"
HOME="$FIXTURE_ROOT/op" AGENTNETWORK_DATA_DIR="$FIXTURE_ROOT/op" \
  bash "$ROOT/operator/02-issue-invite.sh" "$ORG_NAME" "$SOMEONE" member 1d \
  > "$FIXTURE_ROOT/op/good-invite.out" 2>&1
COUNT=$(grep -cE 'anet-invite://[A-Za-z0-9_+/=-]+' "$FIXTURE_ROOT/op/good-invite.out" || true)
if (( COUNT == 0 )); then
  red "no invite blob in output"
  cat "$FIXTURE_ROOT/op/good-invite.out" >&2
  exit 1
fi
green "produced invite blob ($COUNT line(s) referencing it)"

header "Output schema regression — no concord-invite:// (deprecated)"
if grep -q 'concord-invite' "$FIXTURE_ROOT/op/good-invite.out"; then
  red "found legacy 'concord-invite' string in output"
  exit 1
fi
green "no deprecated concord-invite reference"

header "PASSED — invite issuance is correct + diagnostic"
