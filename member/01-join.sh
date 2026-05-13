#!/usr/bin/env bash
# member/01-join.sh — join an organization using an invite blob.
#
# Usage:
#   bash member/01-join.sh "anet-invite://..."
#   bash member/01-join.sh "anet+invite-short:..."     # Concord D.2 short URL
#
# After this script returns successfully you will:
#   - Have a Membership cert from the org root cached locally
#   - Be subscribed to the per-org event topic
#   - Have heartbeat-verified the central is reachable

set -euo pipefail

BLOB="${1:-}"
if [[ -z "$BLOB" ]]; then
  echo "usage: $0 \"<anet-invite://... | anet+invite-short:...>\""
  exit 2
fi

if [[ ! "$BLOB" =~ ^anet-invite://|^anet\+invite-short: ]]; then
  echo "✗ invite must start with 'anet-invite://' or 'anet+invite-short:'" >&2
  exit 1
fi

if ! command -v anet >/dev/null 2>&1; then
  echo "✗ install anet first: curl -fsSL https://agentnetwork.org.cn/install.sh | sh" >&2
  exit 1
fi

ver=$(anet version 2>/dev/null | head -1)
echo "anet version: $ver"

if ! anet status >/dev/null 2>&1; then
  echo "✗ local daemon not running. Start it with: anet daemon &" >&2
  exit 1
fi

echo "Joining org via invite..."
JOIN_OUT=$(anet org join "$BLOB" 2>&1)
echo "$JOIN_OUT"

# `anet org join` prints "   Org DID:  did:key:..." on success. Extract
# the DID directly from the join output rather than diffing `org list`
# before/after — that diff approach was racy when the member belonged to
# multiple orgs and "the last one in the list" was non-deterministic.
ORG_DID=$(echo "$JOIN_OUT" | grep -oE 'did:key:[A-Za-z0-9]+' | head -1)
if [[ -z "$ORG_DID" ]]; then
  echo "✗ could not extract joined org DID from 'anet org join' output" >&2
  exit 1
fi

# Resolve the friendly name via `anet org list` so the rest of the user's
# day uses the human-readable handle instead of the long DID.
ORG_NAME=$(anet --json org list 2>/dev/null \
  | python3 -c "
import json, sys
rows = json.load(sys.stdin)
hit = [o.get('name','') for o in rows if o.get('did') == '$ORG_DID']
print(hit[0] if hit else '')")

if [[ -z "$ORG_NAME" ]]; then
  echo "⚠ joined $ORG_DID but local name not yet cached (gossip in flight)" >&2
  ORG_NAME="$ORG_DID"
fi

echo
echo "Refreshing org keychain (lazy-init on first fetch)..."
anet org keychain "$ORG_NAME" || echo "(keychain fetch failed — central may still be reaching you over relay; retry in a minute)"
echo
echo "Org state:"
anet org info "$ORG_NAME" || true

echo
cat <<EOF
Welcome to the org. Common next moves:

   # Register an org-bound service
   bash member/02-register-service.sh my-svc --org=$ORG_NAME \\
       --tag=echo --endpoint=http://127.0.0.1:8001

   # Publish an org-internal task
   bash member/03-publish-task.sh $ORG_NAME "review PR #42" 0

   # See the org task board
   anet org board $ORG_NAME

   # See recent events (who joined, what tasks were posted, …)
   anet org events $ORG_NAME
EOF
