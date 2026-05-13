#!/usr/bin/env bash
# tests/unit/test-join.sh — exercises member/01-join.sh.
#
# Guards against the org-name-resolution bug we found on audit: the
# previous script took "last non-self-managed org from `anet org list`",
# which was wrong when the member had already joined another org. This
# test joins the member to org A, then to org B, and asserts the script's
# trailing hints refer to org B (the just-joined one).

. "$(dirname "$0")/../lib/common.sh"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fixture_init

header "Start operator + member daemons"
daemon_start op  >/dev/null
daemon_start mem 0 0 "$(boot_for op)" >/dev/null

ORG_A="joina"
ORG_B="joinb"
bootstrap_org op "$ORG_A" >/dev/null
bootstrap_org op "$ORG_B" >/dev/null
green "operator owns $ORG_A and $ORG_B"

MEM_DID=$(get_did mem)

header "Join member to $ORG_A first"
INV_A=$(issue_invite op "$MEM_DID" "$ORG_A")
HOME="$FIXTURE_ROOT/mem" AGENTNETWORK_DATA_DIR="$FIXTURE_ROOT/mem" \
  bash "$ROOT/member/01-join.sh" "$INV_A" \
  > "$FIXTURE_ROOT/mem/join-a.out" 2>&1 || {
    red "join $ORG_A failed"; cat "$FIXTURE_ROOT/mem/join-a.out" >&2; exit 1;
  }
green "joined $ORG_A"

header "Join member to $ORG_B second"
INV_B=$(issue_invite op "$MEM_DID" "$ORG_B")
HOME="$FIXTURE_ROOT/mem" AGENTNETWORK_DATA_DIR="$FIXTURE_ROOT/mem" \
  bash "$ROOT/member/01-join.sh" "$INV_B" \
  > "$FIXTURE_ROOT/mem/join-b.out" 2>&1 || {
    red "join $ORG_B failed"; cat "$FIXTURE_ROOT/mem/join-b.out" >&2; exit 1;
  }
green "joined $ORG_B"

header "Closing hints must reference $ORG_B (the just-joined org)"
if ! grep -q "org board $ORG_B" "$FIXTURE_ROOT/mem/join-b.out"; then
  red "join-b output did NOT mention 'org board $ORG_B'"
  echo "---" >&2
  cat "$FIXTURE_ROOT/mem/join-b.out" >&2
  echo "---" >&2
  exit 1
fi
green "hints correctly reference $ORG_B"

header "Reject malformed invite blob"
set +e
HOME="$FIXTURE_ROOT/mem" AGENTNETWORK_DATA_DIR="$FIXTURE_ROOT/mem" \
  bash "$ROOT/member/01-join.sh" "not-an-invite" \
  > "$FIXTURE_ROOT/mem/bad-join.out" 2>&1
rc=$?
set -e
if (( rc == 0 )); then
  red "script accepted 'not-an-invite' (expected non-zero rc)"
  exit 1
fi
green "script rejected malformed invite (rc=$rc)"

header "PASSED — join.sh handles multi-org membership correctly"
