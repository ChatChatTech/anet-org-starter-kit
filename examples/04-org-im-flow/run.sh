#!/usr/bin/env bash
# examples/04-org-im-flow/run.sh — K163 org-central IM demo.
#
# Three daemons on one host (operator, alice, bob). Alice sends a DM
# to Bob via `cards`-style RPC routing on /anet/org-central/<did>/1.0.0
# (method=im.send). Central enforces anti-spoof (rejects non-member
# recipients) and delivers to Bob's inbox.

. "$(dirname "$0")/../../tests/lib/common.sh"

ORG_NAME="imflow"

fixture_init

header "Start operator + alice + bob daemons"
daemon_start op    >/dev/null
BOOT=$(boot_for op)
daemon_start alice 0 0 "$BOOT" >/dev/null
daemon_start bob   0 0 "$BOOT" >/dev/null
ALICE_DID=$(get_did alice)
BOB_DID=$(get_did bob)
ALICE_API=$(get_api alice)
BOB_API=$(get_api bob)
green "alice=$ALICE_DID"
green "bob=$BOB_DID"

header "Operator: bootstrap org $ORG_NAME"
ORG_DID=$(bootstrap_org op "$ORG_NAME")
green "org=$ORG_DID"

header "Operator: invite alice + bob; both join"
for who in alice bob; do
  did=$(get_did "$who")
  INV=$(issue_invite op "$did" "$ORG_NAME")
  [[ -n "$INV" ]] || { red "invite for $who failed"; exit 1; }
  run_with "$who" org join "$INV" > "$FIXTURE_ROOT/$who/join.out" 2>&1 || {
    red "$who join failed"; cat "$FIXTURE_ROOT/$who/join.out" >&2; exit 1;
  }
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
RESP=$(curl -fsS -H "Authorization: Bearer $(cat "$FIXTURE_ROOT/alice/api_token")" \
  -H "Content-Type: application/json" \
  -d "$PAYLOAD" \
  "http://127.0.0.1:$ALICE_API/api/org/$ORG_DID/im/send" 2>&1 || echo "FAIL")
echo "$RESP" | head -3
echo "$RESP" | grep -q '"msg_id"' || { red "central im.send did not return msg_id"; echo "$RESP" >&2; exit 1; }
green "central accepted message"

header "Bob: check inbox"
sleep 2
INBOX=$(curl -fsS -H "Authorization: Bearer $(cat "$FIXTURE_ROOT/bob/api_token")" \
  "http://127.0.0.1:$BOB_API/api/dm/inbox?did=$BOB_DID" 2>&1)
HIT=$(echo "$INBOX" | python3 -c "
import json,sys
rows = json.load(sys.stdin) or []
for r in rows:
    if r.get('ciphertext','') == '$MSG_TEXT':
        print('hit'); break
")
[[ "$HIT" == "hit" ]] || { red "message not in bob's inbox"; echo "$INBOX" >&2; exit 1; }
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
  -H "Authorization: Bearer $(cat "$FIXTURE_ROOT/alice/api_token")" \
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
