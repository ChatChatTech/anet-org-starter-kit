#!/usr/bin/env bash
# operator/04-monitor-central.sh — snapshot of the org-central's activity.
#
# Usage:
#   bash operator/04-monitor-central.sh <orgname> [--limit=100] [--since=24h]
#
# Prints:
#   - org-central handler registration + uptime hints
#   - membership: total / active / revoked
#   - recent org-events (B.3 event log): join/leave/task.published/card.*/im.sent
#   - recent audit rows (B.2 admin audit log)
#   - K151 board summary if any boards are scoped to this org
#
# This is the day-2 operator's first stop when someone asks "is the
# central healthy / is anything flowing?".

set -euo pipefail

ORG="${1:-}"
LIMIT=100
SINCE=""

shift 1 2>/dev/null || true
while [[ $# -gt 0 ]]; do
  case "$1" in
    --limit=*)   LIMIT="${1#--limit=}"; shift ;;
    --limit)     LIMIT="$2"; shift 2 ;;
    --since=*)   SINCE="${1#--since=}"; shift ;;
    --since)     SINCE="$2"; shift 2 ;;
    *)           echo "unknown arg $1" >&2; exit 2 ;;
  esac
done

if [[ -z "$ORG" ]]; then
  echo "usage: $0 <orgname> [--limit=100] [--since=24h]"
  exit 2
fi

if ! command -v anet >/dev/null 2>&1; then
  echo "✗ 'anet' not on PATH" >&2
  exit 1
fi
if ! anet status >/dev/null 2>&1; then
  echo "✗ local daemon unreachable" >&2
  exit 1
fi

header() { printf "\n\033[1;36m═══ %s ═══\033[0m\n" "$*"; }
green()  { printf "\033[32m✓\033[0m %s\n" "$*"; }
warn()   { printf "\033[33m⚠\033[0m %s\n" "$*"; }

# --- Resolve org ---
ORG_DID=$(anet --json org list 2>/dev/null \
  | python3 -c "import json,sys; rows=json.load(sys.stdin); [print(o['did']) for o in rows if o['name']=='$ORG']" \
  | head -1)
if [[ -z "$ORG_DID" ]]; then
  echo "✗ org $ORG not found locally" >&2
  exit 1
fi
green "org=$ORG  did=$ORG_DID"

# --- Self-managed check ---
IS_SELF=$(anet --json org list 2>/dev/null \
  | python3 -c "import json,sys; rows=json.load(sys.stdin); print([o.get('is_self_managed') for o in rows if o.get('did')=='$ORG_DID'][0])")
case "$IS_SELF" in
  True|true)  green "this daemon IS the org-central (self-managed)" ;;
  *)          warn "this daemon is NOT the central for $ORG — output below shows only LOCAL view" ;;
esac

# --- Handler registration ---
header "Central handler registration"
anet org-central status 2>/dev/null | grep -E "$ORG|$ORG_DID" || warn "no handler line for $ORG in org-central status"

# --- Membership snapshot ---
# `anet --json org members` doesn't honor --json (always table); we hit
# the REST API directly. The token + port live next to the daemon's
# data dir.
header "Membership"
ANET_HOME="${AGENTNETWORK_DATA_DIR:-${ANET_HOME:-$HOME/.anet}}"
API_PORT=""
if [[ -f "$ANET_HOME/config.json" ]]; then
  API_PORT=$(python3 -c "
import json
try: print(json.load(open('$ANET_HOME/config.json')).get('api_port',''))
except Exception: pass
")
fi
[[ -z "$API_PORT" ]] && API_PORT=13931
TOKEN_FILE="$ANET_HOME/api_token"
MEMBERS_JSON="[]"
if [[ -f "$TOKEN_FILE" ]]; then
  MEMBERS_JSON=$(curl -fsS -H "Authorization: Bearer $(cat "$TOKEN_FILE")" \
    "http://127.0.0.1:$API_PORT/api/org/$ORG_DID/members" 2>/dev/null || echo "[]")
fi
echo "$MEMBERS_JSON" | python3 -c "
import json, sys
try:
    rows = json.load(sys.stdin) or []
except Exception:
    rows = []
total   = len(rows)
revoked = sum(1 for r in rows if r.get('revoked'))
active  = total - revoked
roles   = {}
for r in rows:
    roles[r.get('role','?')] = roles.get(r.get('role','?'), 0) + 1
print(f'  total={total}  active={active}  revoked={revoked}')
print(f'  by role: {roles}')
"

# --- Event log (B.3) ---
header "Recent org-events (limit=$LIMIT)"
EVENTS_JSON=$(anet --json org events "$ORG" 2>/dev/null || echo "[]")
echo "$EVENTS_JSON" | python3 -c "
import json, sys
rows = json.load(sys.stdin) or []
counts = {}
for e in rows[:$LIMIT]:
    t = e.get('type','?')
    counts[t] = counts.get(t, 0) + 1
print('  by type:')
for k in sorted(counts):
    print(f'    {k:30}  {counts[k]}')
print()
print('  last 10:')
for e in rows[:10]:
    actor = (e.get('actor_did','') or '')[:16]
    print(f'    {e.get(\"ts\",\"\"):<22}  {e.get(\"type\",\"\"):<24}  actor={actor}...')
"

# --- Admin audit (B.2) ---
header "Recent admin audit rows"
anet org-central admin audit --org="$ORG" --limit=20 2>/dev/null \
  || warn "audit feed unavailable (may not be central)"

# --- K151 boards scoped to this org ---
header "K151 boards scoped to org:$ORG_DID"
BOARDS_JSON=$(anet --json board list --scope="org:$ORG_DID" 2>/dev/null || echo "[]")
echo "$BOARDS_JSON" | python3 -c "
import json, sys
rows = json.load(sys.stdin) or []
if not rows:
    print('  (none yet)')
else:
    for b in rows:
        print(f'  {b.get(\"id\",\"\"):<24}  name={b.get(\"name\",\"\"):<28}  archived={b.get(\"archived_at\",0)>0}')
"

# --- IM volume (count of im.sent events in window) ---
header "IM traffic (im.sent events in last window)"
echo "$EVENTS_JSON" | python3 -c "
import json, sys
rows = json.load(sys.stdin) or []
ims = [e for e in rows if e.get('type') == 'im.sent']
total = len(ims)
peers = {}
for e in ims:
    p = (e.get('payload') or {})
    fr  = p.get('from','?')[:24]
    to  = p.get('to','?')[:24]
    key = f'{fr}→{to}'
    peers[key] = peers.get(key, 0) + 1
print(f'  total im.sent events in feed: {total}')
if peers:
    print('  top pairs:')
    for k, v in sorted(peers.items(), key=lambda kv: -kv[1])[:10]:
        print(f'    {k}  {v}')
"

echo
echo "Tips:"
echo "  Watch live:   anet org events $ORG          # repeat / pipe to less"
echo "  Force a key rotation: bash operator/03-rotate-key.sh $ORG"
echo "  Audit a member: anet org-central admin audit --org=$ORG --limit=500 | grep <did-prefix>"
