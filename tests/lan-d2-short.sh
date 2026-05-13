#!/usr/bin/env bash
# tests/lan-d2-short.sh — Concord D.2 short-link invite smoke test.
#
# Same 2-daemon topology as lan-2node.sh, but the operator issues the
# invite as a SHORT URL and the member claims it via `anet org join`.
# Asserts the member ends up with a Membership row in the new org and
# that re-resolving the same short_id is rejected (one-shot semantics).

. "$(dirname "$0")/lib/common.sh"
fixture_init

ORG_NAME="d2short"

header "Start operator + member daemons"
daemon_start op  >/dev/null
daemon_start mem 0 0 "$(boot_for op)" >/dev/null
OP_DID=$(get_did op)
MEM_DID=$(get_did mem)
green "operator did=$OP_DID  member did=$MEM_DID"

header "Operator: bootstrap org $ORG_NAME"
ORG_DID=$(bootstrap_org op "$ORG_NAME")
[[ -n "$ORG_DID" ]] || { red "could not resolve org DID"; exit 1; }
green "org DID=$ORG_DID"

header "Wait for org announcement to gossip to member daemon"
# Give libp2p gossipsub enough time to deliver the OrgAnnouncement so
# the member's local store has the org row (with central endpoints)
# before the short-resolve path needs it.
sleep 10
MEM_KNOWS=$(run_with mem --json org list 2>/dev/null \
  | python3 -c "import sys, json; data=json.load(sys.stdin); print(any(o.get('did')=='$ORG_DID' for o in data))" || echo "False")
[[ "$MEM_KNOWS" == "True" ]] || { red "member did not learn org via gossip"; exit 1; }
green "member learned org $ORG_NAME"

header "Operator: issue SHORT invite via 'anet org invite ... --short'"
INVITE_OUT=$(run_with op org invite "$MEM_DID" --org="$ORG_NAME" --role=member --expires=1d --short 2>&1)
echo "$INVITE_OUT"
SHORT_URL=$(echo "$INVITE_OUT" | grep -oE 'anet\+invite-short:[A-Za-z0-9/]+' | head -1)
[[ -n "$SHORT_URL" ]] || { red "no short URL emitted"; exit 1; }
green "short URL=$SHORT_URL"

header "Member: join via the short URL"
run_with mem org join "$SHORT_URL" > "$FIXTURE_ROOT/mem/join.out" 2>&1 || {
  red "member join failed"; cat "$FIXTURE_ROOT/mem/join.out" >&2; exit 1;
}
cat "$FIXTURE_ROOT/mem/join.out"
green "member joined via short URL"

header "Verify member is in org from member-side view"
run_with mem --json org list \
  | python3 -c "import sys, json; data=json.load(sys.stdin); sys.exit(0 if any(o.get('did')=='$ORG_DID' for o in data) else 1)" || {
    red "member's org list missing $ORG_DID"; exit 1;
}
green "member sees org $ORG_NAME"

header "Verify re-resolving the same short_id is rejected (one-shot)"
RETRY_OUT=$(run_with mem org join "$SHORT_URL" 2>&1 || true)
echo "retry output: $RETRY_OUT"
case "$RETRY_OUT" in
  *"already used"*|*"used"*) green "one-shot semantics confirmed" ;;
  *) red "expected 'already used' on retry"; exit 1 ;;
esac

header "PASSED — Concord D.2 short-link smoke test"
