#!/usr/bin/env bash
# examples/03-org-card-flow/run.sh — end-to-end K163 card-flow demo.
#
# Two daemons on one host (operator + member). Demonstrates that every
# card mutation by the member routes through the operator (the org
# central) and that both daemons converge on identical card state
# without relying on GossipSub.
#
# Exit 0 = pass.

set -euo pipefail

ANET="${ANET:-anet}"
OP_HOME="${OP_HOME:-/tmp/anet-org-cardflow-op}"
MEM_HOME="${MEM_HOME:-/tmp/anet-org-cardflow-mem}"
OP_API=14041
MEM_API=14042
OP_P2P=14141
MEM_P2P=14142
ORG_NAME="cardflow"
BOARD_ID="team-bugs"

green()  { printf "\033[32m✓\033[0m %s\n" "$*"; }
red()    { printf "\033[31m✗\033[0m %s\n" "$*"; }
header() { printf "\n\033[1;36m═══ %s ═══\033[0m\n" "$*"; }

DAEMON_PIDS=()
cleanup() {
  for pid in "${DAEMON_PIDS[@]}"; do
    [[ -n "$pid" ]] && kill "$pid" 2>/dev/null || true
  done
  for f in "$OP_HOME/daemon.pid" "$MEM_HOME/daemon.pid"; do
    [[ -f "$f" ]] || continue
    pid=$(cat "$f" 2>/dev/null || true)
    [[ -n "$pid" ]] && kill "$pid" 2>/dev/null || true
  done
  true
}
trap cleanup EXIT

cleanup
rm -rf "$OP_HOME" "$MEM_HOME"
mkdir -p "$OP_HOME" "$MEM_HOME"

write_cfg() {
  local dir="$1" api="$2" p2p="$3" boot_csv="$4"
  cat > "$dir/config.json" <<EOF
{
  "api_port": $api,
  "listen_addrs": ["/ip4/127.0.0.1/tcp/$p2p"],
  "bootstrap_peers": [$boot_csv],
  "relay_enabled": false
}
EOF
}

run_op()  { HOME="$OP_HOME" AGENTNETWORK_DATA_DIR="$OP_HOME" "$ANET" "$@"; }
run_mem() { HOME="$MEM_HOME" AGENTNETWORK_DATA_DIR="$MEM_HOME" "$ANET" "$@"; }

header "Start operator daemon"
write_cfg "$OP_HOME" $OP_API $OP_P2P '""'
HOME="$OP_HOME" AGENTNETWORK_DATA_DIR="$OP_HOME" "$ANET" daemon > "$OP_HOME/daemon.log" 2>&1 &
DAEMON_PIDS+=($!)
sleep 4
[[ -f "$OP_HOME/api_token" ]] || { red "operator daemon failed; tail:"; tail -30 "$OP_HOME/daemon.log"; exit 1; }
OP_PEER=$(grep -oE 'peer=12D3KooW[A-Za-z0-9]+' "$OP_HOME/daemon.log" | head -1 | sed 's/peer=//')
OP_DID=$(run_op whoami 2>/dev/null | grep -oE 'did:key:[A-Za-z0-9]+' | head -1)
green "operator peer=$OP_PEER did=$OP_DID"

header "Start member daemon (bootstrapped at operator)"
write_cfg "$MEM_HOME" $MEM_API $MEM_P2P "\"/ip4/127.0.0.1/tcp/$OP_P2P/p2p/$OP_PEER\""
HOME="$MEM_HOME" AGENTNETWORK_DATA_DIR="$MEM_HOME" "$ANET" daemon > "$MEM_HOME/daemon.log" 2>&1 &
DAEMON_PIDS+=($!)
sleep 4
[[ -f "$MEM_HOME/api_token" ]] || { red "member daemon failed; tail:"; tail -30 "$MEM_HOME/daemon.log"; exit 1; }
MEM_DID=$(run_mem whoami 2>/dev/null | grep -oE 'did:key:[A-Za-z0-9]+' | head -1)
[[ "$MEM_DID" != "$OP_DID" ]] || { red "operator and member share DID — identity isolation broken"; exit 1; }
green "member DID=$MEM_DID"

header "Operator: bootstrap org $ORG_NAME"
run_op org-central init "$ORG_NAME" </dev/null > "$OP_HOME/bootstrap.out" 2>&1
ORG_DID=$(run_op --json org list \
  | python3 -c "import json,sys; rows=json.load(sys.stdin); [print(o['did']) for o in rows if o['name']=='$ORG_NAME']" | head -1)
[[ "$ORG_DID" == did:key:* ]] || { red "org create failed"; cat "$OP_HOME/bootstrap.out"; exit 1; }
green "org DID=$ORG_DID"

header "Operator: invite member"
INVITE_OUT=$(run_op org-central admin invite "$MEM_DID" --org="$ORG_NAME" --role=member --expires=7d 2>&1)
INVITE_BLOB=$(echo "$INVITE_OUT" | grep -oE 'anet-invite://[A-Za-z0-9_+/=-]+' | head -1)
[[ -n "$INVITE_BLOB" ]] || { red "could not extract invite blob"; echo "$INVITE_OUT"; exit 1; }
green "invite issued (${INVITE_BLOB:0:48}...)"

header "Member: join"
run_mem org join "$INVITE_BLOB" > "$MEM_HOME/join.out" 2>&1 || {
  red "join failed"; cat "$MEM_HOME/join.out"; exit 1;
}
sleep 2
green "member joined"

header "Operator: create org-scoped board $BOARD_ID"
run_op board create "$BOARD_ID" --name="Team Bugs" --scope="org:$ORG_DID" --description="K163 demo board" \
  > "$OP_HOME/board.out" 2>&1 || { red "board create failed"; cat "$OP_HOME/board.out"; exit 1; }
green "board $BOARD_ID created (scope=org:$ORG_DID)"

# The first card is published by the operator (who IS the central).
# This carries BoardScope on the K160 fan-out and bootstraps the board
# row in the member's local store via ApplyRemoteCardEvent. Subsequent
# member-initiated mutations then have a local board row to look up and
# the K163 routing helper engages.
header "Operator: publish first card (bootstraps board on member)"
CARD_OUT=$(run_op board card new "$BOARD_ID" --title="fix flaky test" --reward=0 2>&1) || {
  red "operator card create failed"; echo "$CARD_OUT"; exit 1;
}
echo "$CARD_OUT" | head -5
CARD_ID=$(echo "$CARD_OUT" | grep -oE 't_[a-f0-9]{12}' | head -1 || true)
[[ -n "$CARD_ID" ]] || { red "could not extract card id"; exit 1; }
green "card id=$CARD_ID"

# Let K160 fan-out reach the member.
sleep 3

header "Both daemons should see the new card"
MEM_COL=$(run_mem --json board card show "$CARD_ID" | python3 -c "import json,sys; print(json.load(sys.stdin)['column_key'])")
OP_COL=$( run_op  --json board card show "$CARD_ID" | python3 -c "import json,sys; print(json.load(sys.stdin)['column_key'])")
[[ "$MEM_COL" == "$OP_COL" ]] || { red "column disagreement member=$MEM_COL operator=$OP_COL"; exit 1; }
green "both agree column=$MEM_COL"

# Move ready (in case it was created in backlog and DependencyReconciler
# hasn't promoted it yet, drive it explicitly).
if [[ "$MEM_COL" != "ready" ]]; then
  header "Operator: promote backlog → ready (system-only move)"
  run_op board card move "$CARD_ID" --to=ready --reason="manual promote" > /dev/null
  sleep 1
fi

header "Member: claim (ready → in_progress, F-18 auto-claim)"
run_mem board card move "$CARD_ID" --to=in_progress --reason="claiming" > /dev/null
sleep 1
MEM_CLAIM=$(run_mem --json board card show "$CARD_ID" | python3 -c "import json,sys; c=json.load(sys.stdin); print(c.get('claimant',''))")
OP_CLAIM=$( run_op  --json board card show "$CARD_ID" | python3 -c "import json,sys; c=json.load(sys.stdin); print(c.get('claimant',''))")
[[ "$MEM_CLAIM" == "$MEM_DID" ]] || { red "F-18 broken: claimant=$MEM_CLAIM expected=$MEM_DID"; exit 1; }
[[ "$OP_CLAIM"  == "$MEM_DID" ]] || { red "operator-side claimant disagreement: op=$OP_CLAIM mem=$MEM_DID"; exit 1; }
green "claimant=$MEM_CLAIM (F-18 worked through central)"

header "Member: submit"
run_mem board card submit "$CARD_ID" --result="patch in PR-1234" > /dev/null
sleep 1
MEM_COL=$(run_mem --json board card show "$CARD_ID" | python3 -c "import json,sys; print(json.load(sys.stdin)['column_key'])")
OP_COL=$( run_op  --json board card show "$CARD_ID" | python3 -c "import json,sys; print(json.load(sys.stdin)['column_key'])")
[[ "$MEM_COL" == "$OP_COL" ]] || { red "post-submit column divergence: mem=$MEM_COL op=$OP_COL"; exit 1; }
# K151 acceptance_mode=auto (the default for spec-less cards) skips
# in_review and jumps straight to done. Either is fine — what matters
# is both daemons agree.
case "$MEM_COL" in
  in_review)
    green "both agree column=in_review"
    header "Operator: review --verdict=accept"
    run_op board card review "$CARD_ID" --verdict=accept --rationale="LGTM" > /dev/null
    sleep 1
    MEM_COL=$(run_mem --json board card show "$CARD_ID" | python3 -c "import json,sys; print(json.load(sys.stdin)['column_key'])")
    OP_COL=$( run_op  --json board card show "$CARD_ID" | python3 -c "import json,sys; print(json.load(sys.stdin)['column_key'])")
    [[ "$MEM_COL" == "done" && "$OP_COL" == "done" ]] || { red "review didn't land: mem=$MEM_COL op=$OP_COL"; exit 1; }
    green "both agree column=done"
    ;;
  done)
    green "auto-acceptance: column=done (acceptance_mode=auto)"
    ;;
  *)
    red "unexpected post-submit column=$MEM_COL"
    exit 1
    ;;
esac

header "Cross-daemon consistency check"
DIFF=$(diff <(run_mem --json board card show "$CARD_ID" | python3 -m json.tool) \
            <(run_op  --json board card show "$CARD_ID" | python3 -m json.tool) || true)
if [[ -n "$DIFF" ]]; then
  red "card snapshots diverge:"
  echo "$DIFF"
  exit 1
fi
green "member and operator agree on every card field"

header "PASSED — org-card-flow via K163 central routing"
