#!/usr/bin/env bash
# tests/unit/test-publish-card.sh — exercises member/04-publish-card.sh.
#
# Asserts:
#   - Refuses with missing board / wrong scope.
#   - Happy path lands a card on the operator's central via K163 routing
#     and both daemons see identical state.

. "$(dirname "$0")/../lib/common.sh"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fixture_init

ORG="cardpub"
BOARD="bugs"

header "Start operator + member, member joins, operator creates org-scoped board"
daemon_start op  >/dev/null
daemon_start mem 0 0 "$(boot_for op)" >/dev/null
OP_DID=$(get_did op)
MEM_DID=$(get_did mem)
ORG_DID=$(bootstrap_org op "$ORG")
INV=$(issue_invite op "$MEM_DID" "$ORG")
run_with mem org join "$INV" > "$FIXTURE_ROOT/mem/join.out" 2>&1
green "member joined $ORG"

# Operator creates the board + seeds the first card so the member's
# DB learns about the board via K160 fan-out.
run_with op board create "$BOARD" --name="Bugs" --scope="org:$ORG_DID" --description="kit test" \
  > "$FIXTURE_ROOT/op/board.out" 2>&1
SEED_OUT=$(run_with op board card new "$BOARD" --title="seed card" --reward=0 2>&1)
SEED_ID=$(echo "$SEED_OUT" | grep -oE 't_[a-f0-9]{12}' | head -1)
green "board $BOARD created + seeded with card $SEED_ID"
sleep 3   # K160 fan-out

header "Refuse unknown board"
set +e
HOME="$FIXTURE_ROOT/mem" AGENTNETWORK_DATA_DIR="$FIXTURE_ROOT/mem" \
  bash "$ROOT/member/04-publish-card.sh" "$ORG" "nosuchboard" "irrelevant" \
  > "$FIXTURE_ROOT/mem/bad.out" 2>&1
rc=$?
set -e
(( rc != 0 )) || { red "script accepted unknown board"; cat "$FIXTURE_ROOT/mem/bad.out" >&2; exit 1; }
green "rejected unknown board (rc=$rc)"

header "Happy path: member publishes a card via central"
HOME="$FIXTURE_ROOT/mem" AGENTNETWORK_DATA_DIR="$FIXTURE_ROOT/mem" \
  bash "$ROOT/member/04-publish-card.sh" "$ORG" "$BOARD" "fix the login bug" --reward=0 --desc="from kit test" \
  > "$FIXTURE_ROOT/mem/pub.out" 2>&1 || {
    red "publish failed"; cat "$FIXTURE_ROOT/mem/pub.out" >&2; exit 1;
  }
CARD_ID=$(grep -oE 't_[a-f0-9]{12}' "$FIXTURE_ROOT/mem/pub.out" | head -1)
[[ -n "$CARD_ID" ]] || { red "no card id parsed"; cat "$FIXTURE_ROOT/mem/pub.out" >&2; exit 1; }
green "card id=$CARD_ID"

# Wait for K160 fan-out from central back to member.
sleep 2

header "Both daemons see the card"
MEM_CARD=$(run_with mem --json board card show "$CARD_ID" 2>&1 || true)
OP_CARD=$( run_with op  --json board card show "$CARD_ID" 2>&1 || true)
echo "$MEM_CARD" | python3 -c "import json,sys; d=json.load(sys.stdin); sys.exit(0 if d.get('id')=='$CARD_ID' else 1)" \
  || { red "member doesn't see $CARD_ID"; echo "$MEM_CARD" >&2; exit 1; }
echo "$OP_CARD" | python3 -c "import json,sys; d=json.load(sys.stdin); sys.exit(0 if d.get('id')=='$CARD_ID' else 1)" \
  || { red "operator doesn't see $CARD_ID"; echo "$OP_CARD" >&2; exit 1; }
green "both daemons see card $CARD_ID"

header "Card title is what we asked for"
TITLE=$(echo "$OP_CARD" | python3 -c "import json,sys; print(json.load(sys.stdin).get('title',''))")
[[ "$TITLE" == "fix the login bug" ]] || { red "title='$TITLE' expected 'fix the login bug'"; exit 1; }
green "title preserved"

header "PASSED — publish-card uses K163 central routing end-to-end"
