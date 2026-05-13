#!/usr/bin/env bash
# tests/unit/test-send-im.sh — exercises member/05-send-im.sh.
#
# Asserts:
#   - Refuses bad DID format.
#   - Happy path: alice → bob via central, bob's inbox has the message.
#   - Non-member recipient: HTTP 403 / code=denied.

. "$(dirname "$0")/../lib/common.sh"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fixture_init

ORG="imhelper"

header "Start op + alice + bob, both members join"
daemon_start op    >/dev/null
BOOT=$(boot_for op)
daemon_start alice 0 0 "$BOOT" >/dev/null
daemon_start bob   0 0 "$BOOT" >/dev/null
ALICE_DID=$(get_did alice)
BOB_DID=$(get_did bob)
ORG_DID=$(bootstrap_org op "$ORG")

for who in alice bob; do
  did=$(get_did "$who")
  INV=$(issue_invite op "$did" "$ORG")
  run_with "$who" org join "$INV" > "$FIXTURE_ROOT/$who/join.out" 2>&1
done
sleep 2
green "alice + bob joined"

header "Refuse malformed to-did"
set +e
HOME="$FIXTURE_ROOT/alice" AGENTNETWORK_DATA_DIR="$FIXTURE_ROOT/alice" \
  bash "$ROOT/member/05-send-im.sh" "$ORG" "not-a-did" "msg" \
  > "$FIXTURE_ROOT/alice/bad-did.out" 2>&1
rc=$?
set -e
(( rc != 0 )) || { red "accepted bad DID"; cat "$FIXTURE_ROOT/alice/bad-did.out" >&2; exit 1; }
green "rejected bad DID (rc=$rc)"

header "Happy path: alice → bob via central"
MSG="hi-bob-from-unit-test-$$"
HOME="$FIXTURE_ROOT/alice" AGENTNETWORK_DATA_DIR="$FIXTURE_ROOT/alice" \
  bash "$ROOT/member/05-send-im.sh" "$ORG" "$BOB_DID" "$MSG" --nonce="unit-$$" \
  > "$FIXTURE_ROOT/alice/send.out" 2>&1 || {
    red "send failed"; cat "$FIXTURE_ROOT/alice/send.out" >&2; exit 1;
  }
grep -q "msg_id=" "$FIXTURE_ROOT/alice/send.out" || {
  red "no msg_id in send output"; cat "$FIXTURE_ROOT/alice/send.out" >&2; exit 1;
}
green "send.sh reported delivered"

header "Bob: inbox contains the message"
sleep 2
BOB_API=$(get_api bob)
BOB_TOKEN=$(cat "$FIXTURE_ROOT/bob/api_token")
INBOX=$(curl -fsS -H "Authorization: Bearer $BOB_TOKEN" \
  "http://127.0.0.1:$BOB_API/api/dm/inbox?did=$BOB_DID")
echo "$INBOX" | python3 -c "
import json, sys
rows = json.load(sys.stdin) or []
sys.exit(0 if any(r.get('ciphertext','') == '$MSG' for r in rows) else 1)" || {
    red "message not in bob's inbox"; echo "$INBOX" >&2; exit 1;
}
green "bob received the message"

header "Non-member recipient rejected (HTTP 403)"
STRANGER="did:key:zNotInOrg$$"
set +e
HOME="$FIXTURE_ROOT/alice" AGENTNETWORK_DATA_DIR="$FIXTURE_ROOT/alice" \
  bash "$ROOT/member/05-send-im.sh" "$ORG" "$STRANGER" "leak" \
  > "$FIXTURE_ROOT/alice/denied.out" 2>&1
rc=$?
set -e
(( rc != 0 )) || { red "stranger accepted (expected non-zero)"; cat "$FIXTURE_ROOT/alice/denied.out" >&2; exit 1; }
grep -qE 'denied|not.*member' "$FIXTURE_ROOT/alice/denied.out" || {
  red "wrong error message"; cat "$FIXTURE_ROOT/alice/denied.out" >&2; exit 1;
}
green "central rejected non-member (rc=$rc)"

header "PASSED — send-im delivers + enforces membership"
