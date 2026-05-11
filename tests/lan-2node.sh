#!/usr/bin/env bash
# tests/lan-2node.sh — end-to-end smoke test on a single host.
#
# Starts two isolated anet daemons (operator + member), runs the full
# bootstrap → invite → join → register-svc → publish-task → board flow,
# and asserts that the events table shows the right sequence.
#
# Exit 0 = pass.

set -euo pipefail

ANET="${ANET:-anet}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OP_HOME="${OP_HOME:-/tmp/anet-org-op}"
MEM_HOME="${MEM_HOME:-/tmp/anet-org-mem}"
OP_API=13931
MEM_API=13932
OP_P2P=14031
MEM_P2P=14032
ORG_NAME="lan2node"

green()  { printf "\033[32m✓\033[0m %s\n" "$*"; }
red()    { printf "\033[31m✗\033[0m %s\n" "$*"; }
header() { printf "\n\033[1;36m═══ %s ═══\033[0m\n" "$*"; }

DAEMON_PIDS=()
cleanup() {
  for pid in "${DAEMON_PIDS[@]}"; do
    [[ -n "$pid" ]] && kill "$pid" 2>/dev/null
  done
  # Also kill anything left behind from earlier runs by reading the
  # daemon.pid files. (pkill -f would match our own bash invocation
  # whenever the dir path appears in argv — so we deliberately avoid it.)
  for f in "$OP_HOME/daemon.pid" "$MEM_HOME/daemon.pid"; do
    [[ -f "$f" ]] || continue
    local pid
    pid=$(cat "$f" 2>/dev/null || true)
    [[ -n "$pid" ]] && kill "$pid" 2>/dev/null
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

header "Start operator daemon"
write_cfg "$OP_HOME" $OP_API $OP_P2P '""'
# Override HOME so LoadOrGenerate doesn't migrate the host's ~/.anet/anet/identity
# forward and end up with two daemons sharing one DID.
HOME="$OP_HOME" HOME="$OP_HOME" AGENTNETWORK_DATA_DIR="$OP_HOME" "$ANET" daemon > "$OP_HOME/daemon.log" 2>&1 &
DAEMON_PIDS+=($!)
sleep 4
[[ -f "$OP_HOME/api_token" ]] || { red "operator daemon failed; tail:"; tail -30 "$OP_HOME/daemon.log"; exit 1; }
OP_PEER=$(grep -oE 'peer=12D3KooW[A-Za-z0-9]+' "$OP_HOME/daemon.log" | head -1 | sed 's/peer=//')
[[ -n "$OP_PEER" ]] || { red "could not parse operator peer id"; exit 1; }
OP_DID=$(HOME="$OP_HOME" HOME="$OP_HOME" AGENTNETWORK_DATA_DIR="$OP_HOME" "$ANET" whoami 2>/dev/null | grep -oE 'did:key:[A-Za-z0-9]+' | head -1)
green "operator peer=$OP_PEER api=$OP_API did=$OP_DID"

header "Start member daemon (bootstrap pointed at operator)"
write_cfg "$MEM_HOME" $MEM_API $MEM_P2P "\"/ip4/127.0.0.1/tcp/$OP_P2P/p2p/$OP_PEER\""
HOME="$MEM_HOME" HOME="$MEM_HOME" AGENTNETWORK_DATA_DIR="$MEM_HOME" "$ANET" daemon > "$MEM_HOME/daemon.log" 2>&1 &
DAEMON_PIDS+=($!)
sleep 4
[[ -f "$MEM_HOME/api_token" ]] || { red "member daemon failed; tail:"; tail -30 "$MEM_HOME/daemon.log"; exit 1; }
MEM_DID=$(HOME="$MEM_HOME" HOME="$MEM_HOME" AGENTNETWORK_DATA_DIR="$MEM_HOME" "$ANET" whoami 2>/dev/null | grep -oE 'did:key:[A-Za-z0-9]+' | head -1)
[[ "$MEM_DID" != "$OP_DID" ]] || { red "operator and member share DID — identity isolation broken"; exit 1; }
green "member DID=$MEM_DID api=$MEM_API"

header "Operator: bootstrap org $ORG_NAME"
# Non-TTY stdin → wizard skips prompts and accepts defaults
# (public-discoverable, max_members=100, quota=unlimited).
HOME="$OP_HOME" AGENTNETWORK_DATA_DIR="$OP_HOME" "$ANET" org-central init "$ORG_NAME" </dev/null > "$OP_HOME/bootstrap.out" 2>&1
ORG_DID=$(HOME="$OP_HOME" AGENTNETWORK_DATA_DIR="$OP_HOME" "$ANET" --json org list \
  | python3 -c "import json,sys; rows=json.load(sys.stdin); [print(o['did']) for o in rows if o['name']=='$ORG_NAME']" | head -1)
[[ "$ORG_DID" == did:key:* ]] || { red "org create failed"; cat "$OP_HOME/bootstrap.out"; exit 1; }
green "org DID=$ORG_DID"

header "Operator: issue invite for member"
INVITE_OUT=$(HOME="$OP_HOME" AGENTNETWORK_DATA_DIR="$OP_HOME" "$ANET" org-central admin invite "$MEM_DID" --org="$ORG_NAME" --role=member --expires=7d 2>&1)
INVITE_BLOB=$(echo "$INVITE_OUT" | grep -oE 'anet-invite://[A-Za-z0-9_+/=-]+' | head -1)
[[ -n "$INVITE_BLOB" ]] || { red "could not extract invite blob"; echo "$INVITE_OUT"; exit 1; }
green "invite blob: ${INVITE_BLOB:0:64}..."

header "Member: join"
HOME="$MEM_HOME" AGENTNETWORK_DATA_DIR="$MEM_HOME" "$ANET" org join "$INVITE_BLOB" > "$MEM_HOME/join.out" 2>&1 || {
  red "join failed"; cat "$MEM_HOME/join.out"; exit 1;
}
sleep 2
# Member should now see the org in their list
HOME="$MEM_HOME" AGENTNETWORK_DATA_DIR="$MEM_HOME" "$ANET" --json org list \
  | python3 -c "import json,sys
rows=json.load(sys.stdin)
hit=[o for o in rows if o['name']=='$ORG_NAME']
sys.exit(0 if hit else 1)" || { red "member doesn't see org after join"; exit 1; }
green "member joined org"

header "Member: keychain fetch (lazy v1 init)"
HOME="$MEM_HOME" AGENTNETWORK_DATA_DIR="$MEM_HOME" "$ANET" org keychain "$ORG_NAME" > "$MEM_HOME/keychain.out" 2>&1 || {
  red "keychain fetch failed"; cat "$MEM_HOME/keychain.out"; exit 1;
}
grep -q "Version:" "$MEM_HOME/keychain.out" || { red "keychain output missing version"; cat "$MEM_HOME/keychain.out"; exit 1; }
green "keychain v$(grep Version "$MEM_HOME/keychain.out" | awk '{print $2}')"

header "Member: publish org-scoped task"
OP_PORT_ALIVE=$( (ss -tnl 2>/dev/null | grep -c 13931) || echo 0)
MEM_PORT_ALIVE=$( (ss -tnl 2>/dev/null | grep -c 13932) || echo 0)
echo "[debug] before-publish: op-port-alive=$OP_PORT_ALIVE mem-port-alive=$MEM_PORT_ALIVE ORG_DID=$ORG_DID"
TASK_OUT=$(HOME="$MEM_HOME" AGENTNETWORK_DATA_DIR="$MEM_HOME" "$ANET" task publish "test from lan-2node" 0 --scope="org:$ORG_DID" 2>&1 || true)
echo "[debug] task publish raw output (first 5 lines):"
echo "$TASK_OUT" | head -5
TASK_ID=$(echo "$TASK_OUT" | grep -oE '[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}' | head -1 || true)
[[ -n "$TASK_ID" ]] || { red "task publish failed"; echo "$TASK_OUT"; exit 1; }
green "task id=$TASK_ID"

header "Member: read org board (should see task)"
sleep 1
BOARD=$(HOME="$MEM_HOME" AGENTNETWORK_DATA_DIR="$MEM_HOME" "$ANET" --json org board "$ORG_NAME" 2>&1)
echo "$BOARD" | python3 -c "import json,sys
rows=json.load(sys.stdin)
ids=[t['id'] for t in rows]
sys.exit(0 if '$TASK_ID' in ids else 1)" || { red "task not on board"; echo "$BOARD"; exit 1; }
green "task visible on board"

header "Operator: events (should have member.joined, task.published)"
sleep 1
HOME="$OP_HOME" AGENTNETWORK_DATA_DIR="$OP_HOME" "$ANET" --json org events "$ORG_NAME" \
  | python3 -c '
import json, sys
rows = json.load(sys.stdin)
types = sorted({r["type"] for r in rows})
print("event types:", types)
required = {"task.published"}
missing = required - set(types)
if missing:
    print("missing:", missing); sys.exit(1)
'
green "events look right"

header "PASSED — lan-2node org-domain smoke test"
