#!/usr/bin/env bash
# examples/03-org-card-flow/run.sh — end-to-end K163 card-flow demo.
#
# Two daemons on one host (operator + member). Demonstrates that every
# card mutation by the member routes through the operator (the org
# central) and that both daemons converge on identical card state
# without relying on GossipSub.
#
# Exit 0 = pass.

. "$(dirname "$0")/../../tests/lib/common.sh"

ORG_NAME="cardflow"
BOARD_ID="team-bugs"

fixture_init

header "Start operator + member daemons"
daemon_start op >/dev/null
daemon_start mem 0 0 "$(boot_for op)" >/dev/null
OP_DID=$(get_did op)
MEM_DID=$(get_did mem)
[[ "$MEM_DID" != "$OP_DID" ]] || { red "operator and member share DID"; exit 1; }
green "operator=$OP_DID member=$MEM_DID"

header "Operator: bootstrap org $ORG_NAME"
ORG_DID=$(bootstrap_org op "$ORG_NAME")
green "org=$ORG_DID"

header "Operator: invite member + member joins"
INV=$(issue_invite op "$MEM_DID" "$ORG_NAME")
[[ -n "$INV" ]] || { red "could not extract invite blob"; exit 1; }
run_with mem org join "$INV" > "$FIXTURE_ROOT/mem/join.out" 2>&1 || {
  red "join failed"; cat "$FIXTURE_ROOT/mem/join.out" >&2; exit 1;
}
sleep 2
green "member joined"

header "Operator: create org-scoped board $BOARD_ID"
run_with op board create "$BOARD_ID" --name="Team Bugs" --scope="org:$ORG_DID" --description="K163 demo board" \
  > "$FIXTURE_ROOT/op/board.out" 2>&1 || {
    red "board create failed"; cat "$FIXTURE_ROOT/op/board.out" >&2; exit 1;
  }
green "board $BOARD_ID created (scope=org:$ORG_DID)"

# The first card is published by the operator (who IS the central).
# This carries BoardScope on the K160 fan-out and bootstraps the board
# row in the member's local store via ApplyRemoteCardEvent. Subsequent
# member-initiated mutations then have a local board row to look up and
# the K163 routing helper engages.
header "Operator: publish first card (bootstraps board on member)"
CARD_OUT=$(run_with op board card new "$BOARD_ID" --title="fix flaky test" --reward=0 2>&1) || {
  red "operator card create failed"; echo "$CARD_OUT" >&2; exit 1;
}
echo "$CARD_OUT" | head -5
CARD_ID=$(echo "$CARD_OUT" | grep -oE 't_[a-f0-9]{12}' | head -1 || true)
[[ -n "$CARD_ID" ]] || { red "could not extract card id"; exit 1; }
green "card id=$CARD_ID"

sleep 3

header "Both daemons should see the new card"
MEM_COL=$(run_with mem --json board card show "$CARD_ID" | python3 -c "import json,sys; print(json.load(sys.stdin)['column_key'])")
OP_COL=$(run_with op  --json board card show "$CARD_ID" | python3 -c "import json,sys; print(json.load(sys.stdin)['column_key'])")
[[ "$MEM_COL" == "$OP_COL" ]] || { red "column disagreement member=$MEM_COL operator=$OP_COL"; exit 1; }
green "both agree column=$MEM_COL"

# Move ready (in case it was created in backlog and DependencyReconciler
# hasn't promoted it yet, drive it explicitly).
if [[ "$MEM_COL" != "ready" ]]; then
  header "Operator: promote backlog → ready (system-only move)"
  run_with op board card move "$CARD_ID" --to=ready --reason="manual promote" > /dev/null
  sleep 1
fi

header "Member: claim (ready → in_progress, F-18 auto-claim)"
run_with mem board card move "$CARD_ID" --to=in_progress --reason="claiming" > /dev/null
sleep 1
MEM_CLAIM=$(run_with mem --json board card show "$CARD_ID" | python3 -c "import json,sys; c=json.load(sys.stdin); print(c.get('claimant',''))")
OP_CLAIM=$(run_with op  --json board card show "$CARD_ID" | python3 -c "import json,sys; c=json.load(sys.stdin); print(c.get('claimant',''))")
[[ "$MEM_CLAIM" == "$MEM_DID" ]] || { red "F-18 broken: claimant=$MEM_CLAIM expected=$MEM_DID"; exit 1; }
[[ "$OP_CLAIM"  == "$MEM_DID" ]] || { red "operator-side claimant disagreement: op=$OP_CLAIM mem=$MEM_DID"; exit 1; }
green "claimant=$MEM_CLAIM (F-18 worked through central)"

header "Member: submit"
run_with mem board card submit "$CARD_ID" --result="patch in PR-1234" > /dev/null
sleep 1
MEM_COL=$(run_with mem --json board card show "$CARD_ID" | python3 -c "import json,sys; print(json.load(sys.stdin)['column_key'])")
OP_COL=$(run_with op  --json board card show "$CARD_ID" | python3 -c "import json,sys; print(json.load(sys.stdin)['column_key'])")
[[ "$MEM_COL" == "$OP_COL" ]] || { red "post-submit column divergence: mem=$MEM_COL op=$OP_COL"; exit 1; }
case "$MEM_COL" in
  in_review)
    green "both agree column=in_review"
    header "Operator: review --verdict=accept"
    run_with op board card review "$CARD_ID" --verdict=accept --rationale="LGTM" > /dev/null
    sleep 1
    MEM_COL=$(run_with mem --json board card show "$CARD_ID" | python3 -c "import json,sys; print(json.load(sys.stdin)['column_key'])")
    OP_COL=$(run_with op  --json board card show "$CARD_ID" | python3 -c "import json,sys; print(json.load(sys.stdin)['column_key'])")
    [[ "$MEM_COL" == "done" && "$OP_COL" == "done" ]] || { red "review didn't land: mem=$MEM_COL op=$OP_COL"; exit 1; }
    green "both agree column=done"
    ;;
  done)
    green "auto-acceptance: column=done (acceptance_mode=auto)"
    ;;
  *)
    red "unexpected post-submit column=$MEM_COL"; exit 1
    ;;
esac

header "Cross-daemon consistency check"
DIFF=$(diff <(run_with mem --json board card show "$CARD_ID" | python3 -m json.tool) \
            <(run_with op  --json board card show "$CARD_ID" | python3 -m json.tool) || true)
if [[ -n "$DIFF" ]]; then
  red "card snapshots diverge:"
  echo "$DIFF" >&2
  exit 1
fi
green "member and operator agree on every card field"

header "PASSED — org-card-flow via K163 central routing"
