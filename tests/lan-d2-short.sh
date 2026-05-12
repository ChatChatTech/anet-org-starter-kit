#!/usr/bin/env bash
# tests/lan-d2-short.sh — Concord D.2 short-link invite smoke test.
#
# Same 2-daemon topology as lan-2node.sh, but the operator issues the
# invite as a SHORT URL and the member claims it via `anet org join`.
# Exits 0 if the member ends up with a Membership row in the new org.

set -euo pipefail

ANET="${ANET:-anet}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OP_HOME="${OP_HOME:-/tmp/anet-org-op-d2}"
MEM_HOME="${MEM_HOME:-/tmp/anet-org-mem-d2}"
OP_API=13941
MEM_API=13942
OP_P2P=14041
MEM_P2P=14042
ORG_NAME="d2short"

green()  { printf "\033[32m✓\033[0m %s\n" "$*"; }
red()    { printf "\033[31m✗\033[0m %s\n" "$*"; }
header() { printf "\n\033[1;36m═══ %s ═══\033[0m\n" "$*"; }

DAEMON_PIDS=()
cleanup() {
  for pid in "${DAEMON_PIDS[@]}"; do
    [[ -n "$pid" ]] && kill "$pid" 2>/dev/null
  done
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
write_cfg "$OP_HOME" "$OP_API" "$OP_P2P" ""
HOME="$OP_HOME" AGENTNETWORK_DATA_DIR="$OP_HOME" "$ANET" daemon > "$OP_HOME/daemon.log" 2>&1 &
DAEMON_PIDS+=($!)
sleep 6
[[ -f "$OP_HOME/api_token" ]] || { red "operator daemon failed; tail:"; tail -30 "$OP_HOME/daemon.log"; exit 1; }
OP_DID=$(HOME="$OP_HOME" AGENTNETWORK_DATA_DIR="$OP_HOME" "$ANET" whoami 2>/dev/null | grep -oE 'did:key:[A-Za-z0-9]+' | head -1)
OP_PEER_ID=$(HOME="$OP_HOME" AGENTNETWORK_DATA_DIR="$OP_HOME" "$ANET" status 2>/dev/null | grep -oE '12D3KooW[A-Za-z0-9]+' | head -1)
[[ -n "$OP_PEER_ID" ]] || { red "operator peer-id missing"; exit 1; }
green "operator peer=$OP_PEER_ID did=$OP_DID api=$OP_API"

header "Start member daemon"
BOOT_LIST="\"/ip4/127.0.0.1/tcp/$OP_P2P/p2p/$OP_PEER_ID\""
write_cfg "$MEM_HOME" "$MEM_API" "$MEM_P2P" "$BOOT_LIST"
HOME="$MEM_HOME" AGENTNETWORK_DATA_DIR="$MEM_HOME" "$ANET" daemon > "$MEM_HOME/daemon.log" 2>&1 &
DAEMON_PIDS+=($!)
sleep 6
[[ -f "$MEM_HOME/api_token" ]] || { red "member daemon failed; tail:"; tail -30 "$MEM_HOME/daemon.log"; exit 1; }
MEM_DID=$(HOME="$MEM_HOME" AGENTNETWORK_DATA_DIR="$MEM_HOME" "$ANET" whoami 2>/dev/null | grep -oE 'did:key:[A-Za-z0-9]+' | head -1)
green "member DID=$MEM_DID api=$MEM_API"

header "Operator: bootstrap org $ORG_NAME"
HOME="$OP_HOME" AGENTNETWORK_DATA_DIR="$OP_HOME" "$ANET" org-central init "$ORG_NAME" </dev/null > "$OP_HOME/bootstrap.out" 2>&1
ORG_DID=$(HOME="$OP_HOME" AGENTNETWORK_DATA_DIR="$OP_HOME" "$ANET" --json org list \
  | python3 -c "import sys, json; data = json.load(sys.stdin); print([o['did'] for o in data if o.get('name') == '$ORG_NAME'][0])")
[[ -n "$ORG_DID" ]] || { red "could not resolve org DID"; exit 1; }
green "org DID=$ORG_DID"

header "Wait for org announcement to gossip to member daemon"
# Give libp2p gossipsub enough time to deliver the OrgAnnouncement so the
# member's local store has the org row (with central endpoints) before
# the short-resolve path needs it.
sleep 10
MEM_KNOWS_ORG=$(HOME="$MEM_HOME" AGENTNETWORK_DATA_DIR="$MEM_HOME" "$ANET" --json org list 2>/dev/null \
  | python3 -c "import sys, json; data = json.load(sys.stdin); print(any(o.get('did') == '$ORG_DID' for o in data))" || echo "False")
case "$MEM_KNOWS_ORG" in
  True) green "member learned org $ORG_NAME via gossip" ;;
  *) red "member did not learn org $ORG_NAME via gossip (after 10s)"; exit 1 ;;
esac

header "Operator: issue SHORT invite via 'anet org invite ... --short'"
INVITE_OUT=$(HOME="$OP_HOME" AGENTNETWORK_DATA_DIR="$OP_HOME" "$ANET" org invite "$MEM_DID" --org="$ORG_NAME" --role=member --expires=1d --short 2>&1)
echo "$INVITE_OUT"
SHORT_URL=$(echo "$INVITE_OUT" | grep -oE 'anet\+invite-short:[A-Za-z0-9/]+' | head -1)
[[ -n "$SHORT_URL" ]] || { red "no short URL emitted"; exit 1; }
green "short URL=$SHORT_URL"

header "Member: join via the short URL"
HOME="$MEM_HOME" AGENTNETWORK_DATA_DIR="$MEM_HOME" "$ANET" org join "$SHORT_URL" > "$MEM_HOME/join.out" 2>&1 || {
  red "member join failed:"; cat "$MEM_HOME/join.out"; exit 1; }
cat "$MEM_HOME/join.out"
green "member joined via short URL"

header "Verify member is in org from member-side view"
MEM_ORGS=$(HOME="$MEM_HOME" AGENTNETWORK_DATA_DIR="$MEM_HOME" "$ANET" --json org list 2>/dev/null \
  | python3 -c "import sys, json; data = json.load(sys.stdin); print('|'.join(o.get('did','') for o in data))")
case "$MEM_ORGS" in
  *"$ORG_DID"*) green "member sees org $ORG_NAME in its org list" ;;
  *) red "member's org list missing $ORG_DID. Got: $MEM_ORGS"; exit 1 ;;
esac

header "Verify re-resolving the same short_id is rejected (one-shot)"
SHORT_ID=$(echo "$SHORT_URL" | sed 's|.*/||')
# Re-attempt — use the member's daemon to dial the operator's org-central.
# Should fail with "already used".
RETRY_OUT=$(HOME="$MEM_HOME" AGENTNETWORK_DATA_DIR="$MEM_HOME" "$ANET" org join "$SHORT_URL" 2>&1 || true)
echo "retry output: $RETRY_OUT"
case "$RETRY_OUT" in
  *"already used"*|*"used"*) green "one-shot semantics confirmed (re-resolve rejected)" ;;
  *) red "expected 'already used' on retry, got: $RETRY_OUT"; exit 1 ;;
esac

header "PASSED — Concord D.2 short-link smoke test"
