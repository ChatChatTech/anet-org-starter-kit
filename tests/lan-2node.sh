#!/usr/bin/env bash
# tests/lan-2node.sh — end-to-end smoke test on a single host.
#
# Starts two isolated anet daemons (operator + member), runs the full
# bootstrap → invite → join → keychain → publish-task → board flow,
# and asserts that the events table shows the right sequence.
#
# Exit 0 = pass.

. "$(dirname "$0")/lib/common.sh"
fixture_init

ORG_NAME="lan2node"

header "Start operator + member daemons"
daemon_start op  >/dev/null
daemon_start mem 0 0 "$(boot_for op)" >/dev/null
OP_DID=$(get_did op)
MEM_DID=$(get_did mem)
[[ "$MEM_DID" != "$OP_DID" ]] || { red "operator and member share DID — identity isolation broken"; exit 1; }
green "operator did=$OP_DID member did=$MEM_DID"

header "Operator: bootstrap org $ORG_NAME"
ORG_DID=$(bootstrap_org op "$ORG_NAME")
[[ "$ORG_DID" == did:key:* ]] || { red "org create failed"; exit 1; }
green "org DID=$ORG_DID"

header "Operator: issue invite for member"
INVITE_BLOB=$(issue_invite op "$MEM_DID" "$ORG_NAME")
[[ -n "$INVITE_BLOB" ]] || { red "could not extract invite blob"; exit 1; }
green "invite blob: ${INVITE_BLOB:0:64}..."

header "Member: join"
run_with mem org join "$INVITE_BLOB" > "$FIXTURE_ROOT/mem/join.out" 2>&1 || {
  red "join failed"; cat "$FIXTURE_ROOT/mem/join.out" >&2; exit 1;
}
sleep 2
run_with mem --json org list \
  | python3 -c "
import json, sys
rows = json.load(sys.stdin)
sys.exit(0 if any(o.get('name')=='$ORG_NAME' for o in rows) else 1)" || {
    red "member doesn't see org after join"; exit 1;
}
green "member joined org"

header "Member: keychain fetch (lazy v1 init)"
run_with mem org keychain "$ORG_NAME" > "$FIXTURE_ROOT/mem/keychain.out" 2>&1 || {
  red "keychain fetch failed"; cat "$FIXTURE_ROOT/mem/keychain.out" >&2; exit 1;
}
grep -q "Version:" "$FIXTURE_ROOT/mem/keychain.out" || {
  red "keychain output missing version"; cat "$FIXTURE_ROOT/mem/keychain.out" >&2; exit 1;
}
green "keychain v$(grep Version "$FIXTURE_ROOT/mem/keychain.out" | awk '{print $2}')"

header "Member: publish org-scoped task"
TASK_OUT=$(run_with mem task publish "test from lan-2node" 0 --scope="org:$ORG_DID" 2>&1 || true)
TASK_ID=$(echo "$TASK_OUT" | grep -oE '[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}' | head -1 || true)
[[ -n "$TASK_ID" ]] || { red "task publish failed"; echo "$TASK_OUT" >&2; exit 1; }
green "task id=$TASK_ID"

header "Member: read org board (should see task)"
sleep 1
BOARD=$(run_with mem --json org board "$ORG_NAME" 2>&1)
echo "$BOARD" | has_id "$TASK_ID" || { red "task not on board"; echo "$BOARD" >&2; exit 1; }
green "task visible on board"

header "Operator: events (should have task.published)"
sleep 1
run_with op --json org events "$ORG_NAME" \
  | python3 -c '
import json, sys
rows = json.load(sys.stdin)
types = sorted({r["type"] for r in rows})
print("event types:", types)
if "task.published" not in types:
    print("missing: task.published"); sys.exit(1)
' || { red "events missing task.published"; exit 1; }
green "events look right"

header "PASSED — lan-2node org-domain smoke test"
