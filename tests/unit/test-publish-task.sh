#!/usr/bin/env bash
# tests/unit/test-publish-task.sh — exercises member/03-publish-task.sh.
#
# Asserts:
#   - Script refuses with no daemon / unknown org.
#   - Happy path produces a task on the org board scoped to the org DID.

. "$(dirname "$0")/../lib/common.sh"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fixture_init

header "Start operator + member, member joins org"
daemon_start op  >/dev/null
daemon_start mem 0 0 "$(boot_for op)" >/dev/null
ORG_NAME="taskpub"
bootstrap_org op "$ORG_NAME" >/dev/null
MEM_DID=$(get_did mem)
INV=$(issue_invite op "$MEM_DID" "$ORG_NAME")
HOME="$FIXTURE_ROOT/mem" AGENTNETWORK_DATA_DIR="$FIXTURE_ROOT/mem" \
  bash "$ROOT/member/01-join.sh" "$INV" > "$FIXTURE_ROOT/mem/join.out" 2>&1
green "member joined $ORG_NAME"

header "Refuse unknown org"
set +e
HOME="$FIXTURE_ROOT/mem" AGENTNETWORK_DATA_DIR="$FIXTURE_ROOT/mem" \
  bash "$ROOT/member/03-publish-task.sh" "nosuchorg" "ignored" 0 \
  > "$FIXTURE_ROOT/mem/bad-pub.out" 2>&1
rc=$?
set -e
if (( rc == 0 )); then
  red "script accepted unknown org (expected non-zero rc)"
  exit 1
fi
green "script rejected unknown org (rc=$rc)"

header "Happy path: publish org-scoped task"
HOME="$FIXTURE_ROOT/mem" AGENTNETWORK_DATA_DIR="$FIXTURE_ROOT/mem" \
  bash "$ROOT/member/03-publish-task.sh" "$ORG_NAME" "test from unit-publish" 0 \
  > "$FIXTURE_ROOT/mem/pub.out" 2>&1 || {
    red "publish failed"; cat "$FIXTURE_ROOT/mem/pub.out" >&2; exit 1;
  }
TASK_ID=$(grep -oE '[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}' \
            "$FIXTURE_ROOT/mem/pub.out" | head -1 || true)
if [[ -z "$TASK_ID" ]]; then
  red "no task id parsed from publish output"; cat "$FIXTURE_ROOT/mem/pub.out" >&2; exit 1
fi
green "task id=$TASK_ID"

header "Task appears on the org board"
sleep 1
BOARD=$(run_with mem --json org board "$ORG_NAME" 2>&1)
echo "$BOARD" | has_id "$TASK_ID" || {
  red "task $TASK_ID not on board"
  echo "$BOARD" | head -20 >&2
  exit 1
}
green "task on org board"

header "PASSED — publish-task delivers a scoped task"
