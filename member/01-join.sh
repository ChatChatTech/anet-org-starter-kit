#!/usr/bin/env bash
# member/01-join.sh — join an organization using an invite blob.
#
# Usage:
#   bash member/01-join.sh "anet-invite://acme/..."
#
# After this script returns successfully you will:
#   - Have a Membership cert from the org root cached locally
#   - Be subscribed to the per-org event topic
#   - Have heartbeat-verified the central is reachable

set -euo pipefail

BLOB="${1:-}"
if [[ -z "$BLOB" ]]; then
  echo "usage: $0 \"anet-invite://...\""
  exit 2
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
anet org join "$BLOB"

echo
echo "Refreshing org keychain (lazy-init on first fetch)..."
ORG_NAME=$(anet --json org list 2>/dev/null \
  | python3 -c 'import json,sys
rows=json.load(sys.stdin)
mine=[o for o in rows if not o.get("is_self_managed", False)]
print(mine[-1]["name"] if mine else "")')

if [[ -n "$ORG_NAME" ]]; then
  anet org keychain "$ORG_NAME" || echo "(keychain fetch failed — central may still be reaching you over relay; retry in a minute)"
  echo
  echo "Org state:"
  anet org info "$ORG_NAME"
fi

echo
cat <<'EOF'
Welcome to the org. Common next moves:

   # Register an org-bound service
   bash member/02-register-service.sh my-svc \
       --skill=echo --endpoint=http://127.0.0.1:8001

   # Publish an org-internal task
   bash member/03-publish-task.sh "review PR #42" 0

   # See the org task board
   anet org board <orgname>

   # See recent events (who joined, what tasks were posted, …)
   anet org events <orgname>
EOF
