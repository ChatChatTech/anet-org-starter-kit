#!/usr/bin/env bash
# tests/unit/test-monitor-central.sh — exercises operator/04-monitor-central.sh.
#
# Asserts that after some org activity (a join + a card publish), the
# monitor output mentions the right sections + non-zero counts.

. "$(dirname "$0")/../lib/common.sh"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fixture_init

ORG="monitortest"
BOARD="mb"

header "Setup: op + member join + one card published"
daemon_start op  >/dev/null
daemon_start mem 0 0 "$(boot_for op)" >/dev/null
ORG_DID=$(bootstrap_org op "$ORG")
MEM_DID=$(get_did mem)
INV=$(issue_invite op "$MEM_DID" "$ORG")
run_with mem org join "$INV" > "$FIXTURE_ROOT/mem/join.out" 2>&1
sleep 2
run_with op board create "$BOARD" --name="MB" --scope="org:$ORG_DID" --description="kit" > /dev/null
run_with op board card new "$BOARD" --title="seed" --reward=0 > /dev/null
sleep 2
green "1 member, 1 board, 1 card"

header "Refuse unknown org"
set +e
HOME="$FIXTURE_ROOT/op" AGENTNETWORK_DATA_DIR="$FIXTURE_ROOT/op" \
  bash "$ROOT/operator/04-monitor-central.sh" "nosuchorg" \
  > "$FIXTURE_ROOT/op/bad.out" 2>&1
rc=$?
set -e
(( rc != 0 )) || { red "accepted unknown org"; cat "$FIXTURE_ROOT/op/bad.out" >&2; exit 1; }
green "rejected unknown org"

header "Happy path: run monitor for $ORG"
HOME="$FIXTURE_ROOT/op" AGENTNETWORK_DATA_DIR="$FIXTURE_ROOT/op" \
  bash "$ROOT/operator/04-monitor-central.sh" "$ORG" --limit=50 \
  > "$FIXTURE_ROOT/op/mon.out" 2>&1 || {
    red "monitor exited non-zero"; cat "$FIXTURE_ROOT/op/mon.out" >&2; exit 1;
  }
echo "--- monitor output (first 60 lines) ---"
head -60 "$FIXTURE_ROOT/op/mon.out"

header "Output mentions every section"
for needle in \
    "this daemon IS the org-central" \
    "Central handler registration" \
    "Membership" \
    "Recent org-events" \
    "Recent admin audit rows" \
    "K151 boards scoped to org:$ORG_DID" \
    "IM traffic"; do
  if ! grep -qF "$needle" "$FIXTURE_ROOT/op/mon.out"; then
    red "missing section: '$needle'"
    exit 1
  fi
done
green "all sections present"

header "Output reports the board we created"
grep -qF "$BOARD" "$FIXTURE_ROOT/op/mon.out" || {
  red "board $BOARD missing from monitor output"
  exit 1
}
green "board listed"

header "Output reports >= 1 active member"
if ! grep -qE "total=[1-9]" "$FIXTURE_ROOT/op/mon.out"; then
  red "membership total is 0"
  exit 1
fi
green "membership counted"

header "PASSED — monitor-central reports complete daily-ops snapshot"
