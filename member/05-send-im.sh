#!/usr/bin/env bash
# member/05-send-im.sh — send an org-internal DM via the K163 central RPC.
#
# Usage:
#   bash member/05-send-im.sh <orgname> <to-did> "<ciphertext>" [--algo=nacl|hpke] [--nonce=...] [--priority=normal|high|urgent|low]
#
# Example:
#   bash member/05-send-im.sh acme did:key:z6MkBob... "ciphertext-or-plaintext-blob"
#
# Why this exists:
#   anet ships a K162 direct-peer IM (`/anet/org-im/1.0.0`) which is
#   tried first by the local `dm` plane. K163 adds a fallback path:
#   route the message through the org-central, which has the
#   authoritative member list. Use this when:
#   - your peer isn't directly reachable (NAT, off-LAN);
#   - you want central-side audit and rate-limit;
#   - your local membership view might be stale.
#
#   The central enforces "recipient is a non-revoked member of this org"
#   (anti-spoof) before storing + delivering the message via its
#   existing dm plane.

set -euo pipefail

ORG="${1:-}"
TO_DID="${2:-}"
CIPHERTEXT="${3:-}"
shift 3 2>/dev/null || true

ALGO="nacl"
NONCE=""
PRIORITY=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --algo=*)     ALGO="${1#--algo=}"; shift ;;
    --algo)       ALGO="$2"; shift 2 ;;
    --nonce=*)    NONCE="${1#--nonce=}"; shift ;;
    --nonce)      NONCE="$2"; shift 2 ;;
    --priority=*) PRIORITY="${1#--priority=}"; shift ;;
    --priority)   PRIORITY="$2"; shift 2 ;;
    -*)           echo "unknown flag $1" >&2; exit 2 ;;
    *)            echo "extra arg $1" >&2; exit 2 ;;
  esac
done

if [[ -z "$ORG" || -z "$TO_DID" || -z "$CIPHERTEXT" ]]; then
  cat >&2 <<USAGE
usage: $0 <orgname> <to-did> "<ciphertext>" [--algo=nacl|hpke] [--nonce=...] [--priority=...]
USAGE
  exit 2
fi

if [[ ! "$TO_DID" =~ ^did:key: ]]; then
  echo "✗ to-did should look like 'did:key:z6Mk...'" >&2
  exit 1
fi

case "$ALGO" in
  nacl|hpke|plain) ;;
  *) echo "✗ algo must be nacl|hpke|plain" >&2; exit 1 ;;
esac

if ! command -v anet >/dev/null 2>&1; then
  echo "✗ 'anet' not on PATH" >&2
  exit 1
fi
if ! anet status >/dev/null 2>&1; then
  echo "✗ local daemon unreachable. Start it: anet daemon &" >&2
  exit 1
fi

# Resolve org name → DID + API port + token from the local store.
ORG_DID=$(anet --json org list 2>/dev/null \
  | python3 -c "import json,sys; rows=json.load(sys.stdin); [print(o['did']) for o in rows if o['name']=='$ORG']" \
  | head -1)
if [[ -z "$ORG_DID" ]]; then
  echo "✗ Could not resolve org $ORG. Have you joined it? (anet org list)" >&2
  exit 1
fi

ANET_HOME="${AGENTNETWORK_DATA_DIR:-${ANET_HOME:-$HOME/.anet}}"
TOKEN_FILE="$ANET_HOME/api_token"
[[ -f "$TOKEN_FILE" ]] || { echo "✗ no api_token at $TOKEN_FILE — is the daemon running?" >&2; exit 1; }
TOKEN=$(cat "$TOKEN_FILE")

# Read API port from config.json sitting next to api_token. `anet status`
# doesn't expose the port so this is the most reliable source.
API_PORT=""
if [[ -f "$ANET_HOME/config.json" ]]; then
  API_PORT=$(python3 -c "
import json
try:
    print(json.load(open('$ANET_HOME/config.json')).get('api_port',''))
except Exception:
    pass
")
fi
if [[ -z "$API_PORT" ]]; then
  API_PORT=13931  # anet's default
fi

# Build the JSON payload. We use python so weird ciphertext (with quotes etc) is escaped safely.
PAYLOAD=$(python3 -c "
import json, sys
body = {
  'to_did':   '$TO_DID',
  'ciphertext': '''$CIPHERTEXT''',
  'algo':     '$ALGO',
}
if '$NONCE':    body['nonce']    = '$NONCE'
if '$PRIORITY': body['priority'] = '$PRIORITY'
print(json.dumps(body))
")

URL="http://127.0.0.1:$API_PORT/api/org/$ORG_DID/im/send"
echo "POST $URL"

HTTP_CODE=$(curl -sS -o /tmp/im-send.out -w '%{http_code}' \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  -d "$PAYLOAD" \
  "$URL")
BODY=$(cat /tmp/im-send.out)
rm -f /tmp/im-send.out

case "$HTTP_CODE" in
  200)
    echo "$BODY"
    MSG_ID=$(echo "$BODY" | python3 -c "import json,sys; print(json.load(sys.stdin).get('msg_id',''))" 2>/dev/null || echo "")
    [[ -n "$MSG_ID" ]] && echo "✓ delivered via central (msg_id=$MSG_ID)"
    ;;
  403)
    echo "✗ central rejected: $BODY" >&2
    echo "  (recipient is probably not a non-revoked member of $ORG)" >&2
    exit 1
    ;;
  *)
    echo "✗ HTTP $HTTP_CODE: $BODY" >&2
    exit 1
    ;;
esac
