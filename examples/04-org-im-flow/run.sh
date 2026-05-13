#!/usr/bin/env bash
# examples/04-org-im-flow/run.sh — K163 org-central IM demo.
#
# Three daemons on one host (operator, alice, bob). Alice sends a DM
# to Bob via `cards`-style RPC routing on /anet/org-central/<did>/1.0.0
# (method=im.send). Central enforces anti-spoof (rejects non-member
# recipients) and delivers to Bob's inbox.

set -euo pipefail

ANET="${ANET:-anet}"
OP_HOME="${OP_HOME:-/tmp/anet-org-imflow-op}"
ALICE_HOME="${ALICE_HOME:-/tmp/anet-org-imflow-alice}"
BOB_HOME="${BOB_HOME:-/tmp/anet-org-imflow-bob}"
OP_API=14051;    ALICE_API=14052;    BOB_API=14053
OP_P2P=14151;    ALICE_P2P=14152;    BOB_P2P=14153
ORG_NAME="imflow"

green()  { printf "\033[32m✓\033[0m %s\n" "$*"; }
red()    { printf "\033[31m✗\033[0m %s\n" "$*"; }
header() { printf "\n\033[1;36m═══ %s ═══\033[0m\n" "$*"; }

DAEMON_PIDS=()
cleanup() {
  for pid in "${DAEMON_PIDS[@]}"; do
    [[ -n "$pid" ]] && kill "$pid" 2>/dev/null || true
  done
  for f in "$OP_HOME/daemon.pid" "$ALICE_HOME/daemon.pid" "$BOB_HOME/daemon.pid"; do
    [[ -f "$f" ]] || continue
    pid=$(cat "$f" 2>/dev/null || true)
    [[ -n "$pid" ]] && kill "$pid" 2>/dev/null || true
  done
  true
}
trap cleanup EXIT

cleanup
rm -rf "$OP_HOME" "$ALICE_HOME" "$BOB_HOME"
mkdir -p "$OP_HOME" "$ALICE_HOME" "$BOB_HOME"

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

run_op()    { HOME="$OP_HOME"    AGENTNETWORK_DATA_DIR="$OP_HOME"    "$ANET" "$@"; }
run_alice() { HOME="$ALICE_HOME" AGENTNETWORK_DATA_DIR="$ALICE_HOME" "$ANET" "$@"; }
run_bob()   { HOME="$BOB_HOME"   AGENTNETWORK_DATA_DIR="$BOB_HOME"   "$ANET" "$@"; }

header "Start operator daemon"
write_cfg "$OP_HOME" $OP_API $OP_P2P '""'
HOME="$OP_HOME" AGENTNETWORK_DATA_DIR="$OP_HOME" "$ANET" daemon > "$OP_HOME/daemon.log" 2>&1 &
DAEMON_PIDS+=($!)
sleep 4
OP_PEER=$(grep -oE 'peer=12D3KooW[A-Za-z0-9]+' "$OP_HOME/daemon.log" | head -1 | sed 's/peer=//')
OP_DID=$(run_op whoami | grep -oE 'did:key:[A-Za-z0-9]+' | head -1)
BOOT="\"/ip4/127.0.0.1/tcp/$OP_P2P/p2p/$OP_PEER\""
green "operator did=$OP_DID"

header "Start alice + bob"
write_cfg "$ALICE_HOME" $ALICE_API $ALICE_P2P "$BOOT"
HOME="$ALICE_HOME" AGENTNETWORK_DATA_DIR="$ALICE_HOME" "$ANET" daemon > "$ALICE_HOME/daemon.log" 2>&1 &
DAEMON_PIDS+=($!)
write_cfg "$BOB_HOME" $BOB_API $BOB_P2P "$BOOT"
HOME="$BOB_HOME" AGENTNETWORK_DATA_DIR="$BOB_HOME" "$ANET" daemon > "$BOB_HOME/daemon.log" 2>&1 &
DAEMON_PIDS+=($!)
sleep 4
ALICE_DID=$(run_alice whoami | grep -oE 'did:key:[A-Za-z0-9]+' | head -1)
BOB_DID=$(  run_bob   whoami | grep -oE 'did:key:[A-Za-z0-9]+' | head -1)
green "alice=$ALICE_DID"
green "bob=$BOB_DID"

header "Operator: bootstrap org $ORG_NAME"
run_op org-central init "$ORG_NAME" </dev/null > "$OP_HOME/bootstrap.out" 2>&1
ORG_DID=$(run_op --json org list \
  | python3 -c "import json,sys; rows=json.load(sys.stdin); [print(o['did']) for o in rows if o['name']=='$ORG_NAME']" | head -1)
[[ "$ORG_DID" == did:key:* ]] || { red "org create failed"; exit 1; }
green "org=$ORG_DID"

header "Operator: invite alice + bob"
for DID in "$ALICE_DID" "$BOB_DID"; do
  OUT=$(run_op org-central admin invite "$DID" --org="$ORG_NAME" --role=member --expires=7d 2>&1)
  BLOB=$(echo "$OUT" | grep -oE 'anet-invite://[A-Za-z0-9_+/=-]+' | head -1)
  [[ -n "$BLOB" ]] || { red "invite for $DID failed"; echo "$OUT"; exit 1; }
  case "$DID" in
    "$ALICE_DID") run_alice org join "$BLOB" > "$ALICE_HOME/join.out" 2>&1 ;;
    "$BOB_DID")   run_bob   org join "$BLOB" > "$BOB_HOME/join.out"   2>&1 ;;
  esac
done
sleep 2
green "alice + bob joined"

header "Alice → Bob via central (POST /api/org/<did>/im/send)"
# The REST shim wraps CallOrgCentral(method=im.send) — see
# handleOrgIMSend in org_api.go. The central enforces anti-spoof
# (recipient must be a non-revoked member of this org) and routes via
# the standard deliverDM path.
MSG_TEXT="hello-from-alice-via-central-$$"
PAYLOAD=$(python3 -c "
import json
print(json.dumps({
  'to_did':'$BOB_DID',
  'ciphertext':'$MSG_TEXT',
  'algo':'nacl',
  'nonce':'demo-nonce-$$',
}))
")
RESP=$(curl -fsS -H "Authorization: Bearer $(cat "$ALICE_HOME/api_token")" \
  -H "Content-Type: application/json" \
  -d "$PAYLOAD" \
  "http://127.0.0.1:$ALICE_API/api/org/$ORG_DID/im/send" 2>&1 || echo "FAIL")
echo "$RESP" | head -3
echo "$RESP" | grep -q '"msg_id"' || { red "central im.send did not return msg_id"; echo "$RESP"; exit 1; }
green "central accepted message"

header "Bob: check inbox"
sleep 2
INBOX=$(curl -fsS -H "Authorization: Bearer $(cat "$BOB_HOME/api_token")" \
  "http://127.0.0.1:$BOB_API/api/dm/inbox?did=$BOB_DID" 2>&1)
HIT=$(echo "$INBOX" | python3 -c "
import json,sys
rows = json.load(sys.stdin) or []
for r in rows:
    if r.get('ciphertext','') == '$MSG_TEXT':
        print('hit'); break
")
[[ "$HIT" == "hit" ]] || { red "message not in bob's inbox"; echo "$INBOX"; exit 1; }
green "bob received alice's message"

header "Alice → non-member (should be denied)"
# Generate a throwaway DID that is NOT in the org.
STRANGER="did:key:zNotInOrg$(date +%s)"
PAYLOAD=$(python3 -c "
import json
print(json.dumps({
  'to_did':'$STRANGER',
  'ciphertext':'leak attempt',
  'algo':'nacl',
}))
")
DENIED=$(curl -sS -o /tmp/denied.body -w '%{http_code}' \
  -H "Authorization: Bearer $(cat "$ALICE_HOME/api_token")" \
  -H "Content-Type: application/json" \
  -d "$PAYLOAD" \
  "http://127.0.0.1:$ALICE_API/api/org/$ORG_DID/im/send" 2>&1)
BODY=$(cat /tmp/denied.body)
echo "HTTP $DENIED  $BODY"
if [[ "$DENIED" != "403" ]] && ! echo "$BODY" | grep -qE '"code":"denied"|not.*member'; then
  red "expected 403 denied for non-member"
  exit 1
fi
green "central rejected non-member recipient"

header "PASSED — org-im-flow via K163 central RPC"
