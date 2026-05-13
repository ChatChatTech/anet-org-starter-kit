#!/usr/bin/env bash
# member/04-publish-card.sh — publish a K151 board card via K163 central routing.
#
# Usage:
#   bash member/04-publish-card.sh <orgname> <board-id> "<title>" [--reward=N] [--depends-on=t1,t2] [--desc=...]
#
# Example:
#   bash member/04-publish-card.sh acme team-bugs "fix login flakiness" --reward=0
#
# Why this exists separately from member/03-publish-task.sh:
#   - 03-publish-task uses the LEGACY `anet task publish --scope=org:<did>`
#     path (K131): gossipsub /anet/tasks, no per-edit invariants, no
#     formal column transitions.
#   - 04-publish-card uses K151 boards (`anet board card new`). The CLI
#     auto-routes through the org-central via K163 when the board's
#     scope is org:<did> and you are not the central — so the central
#     sees the canonical write + emits the audit/board-event/K160 fan-out.
#
#   For new deployments, prefer 04-publish-card. The legacy 03 is kept
#   for back-compat with daemons that don't have K151 boards yet.

set -euo pipefail

ORG="${1:-}"
BOARD="${2:-}"
TITLE="${3:-}"
shift 3 2>/dev/null || true

REWARD=0
DEPS=""
DESC=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --reward=*)     REWARD="${1#--reward=}"; shift ;;
    --reward)       REWARD="$2"; shift 2 ;;
    --depends-on=*) DEPS="${1#--depends-on=}"; shift ;;
    --depends-on)   DEPS="$2"; shift 2 ;;
    --desc=*)       DESC="${1#--desc=}"; shift ;;
    --desc)         DESC="$2"; shift 2 ;;
    -*)             echo "unknown flag $1" >&2; exit 2 ;;
    *)              echo "extra arg $1" >&2; exit 2 ;;
  esac
done

if [[ -z "$ORG" || -z "$BOARD" || -z "$TITLE" ]]; then
  cat >&2 <<USAGE
usage: $0 <orgname> <board-id> "<title>" [--reward=N] [--depends-on=t1,t2] [--desc=text]
USAGE
  exit 2
fi

if ! command -v anet >/dev/null 2>&1; then
  echo "✗ 'anet' not on PATH" >&2
  exit 1
fi
if ! anet status >/dev/null 2>&1; then
  echo "✗ local daemon unreachable. Start it: anet daemon &" >&2
  exit 1
fi

ORG_DID=$(anet --json org list 2>/dev/null \
  | python3 -c "import json,sys; rows=json.load(sys.stdin); [print(o['did']) for o in rows if o['name']=='$ORG']" \
  | head -1)
if [[ -z "$ORG_DID" ]]; then
  echo "✗ Could not resolve org $ORG. Have you joined it? (anet org list)" >&2
  exit 1
fi

# Sanity-check the board exists locally + is org-scoped.
BOARD_JSON=$(anet --json board info "$BOARD" 2>/dev/null || true)
if [[ -z "$BOARD_JSON" || "$BOARD_JSON" == "null" ]]; then
  echo "⚠ board $BOARD not in your local store yet." >&2
  echo "  The operator publishes the first card → K160 fan-out → your DB learns the board." >&2
  echo "  Either ask the operator to seed a card, or try again after seeing $BOARD on 'anet board list'." >&2
  exit 1
fi
SCOPE=$(echo "$BOARD_JSON" | python3 -c "import json,sys; print(json.load(sys.stdin).get('scope',''))")
case "$SCOPE" in
  org:*) ;;
  *)     echo "✗ board $BOARD has scope=$SCOPE (expected org:<did>)" >&2; exit 1 ;;
esac
BOARD_ORG="${SCOPE#org:}"
if [[ "$BOARD_ORG" != "$ORG_DID" ]]; then
  echo "✗ board $BOARD belongs to a different org ($BOARD_ORG ≠ $ORG_DID)" >&2
  exit 1
fi

ARGS=( board card new "$BOARD" --title="$TITLE" --reward="$REWARD" )
if [[ -n "$DEPS" ]]; then ARGS+=( --depends-on="$DEPS" ); fi
if [[ -n "$DESC" ]]; then ARGS+=( --desc="$DESC" );        fi

echo "anet ${ARGS[*]}"
OUT=$(anet "${ARGS[@]}" 2>&1)
echo "$OUT"

CARD_ID=$(echo "$OUT" | grep -oE 't_[a-f0-9]{12}' | head -1)
if [[ -z "$CARD_ID" ]]; then
  echo "✗ no card id in output — publish may have failed" >&2
  exit 1
fi

echo
echo "Card $CARD_ID published via org-central ($ORG → $ORG_DID)"
echo "Verify with:"
echo "   anet --json board card show $CARD_ID"
echo "   anet org-central admin audit --org=$ORG | grep $CARD_ID"
