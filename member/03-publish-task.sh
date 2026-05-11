#!/usr/bin/env bash
# member/03-publish-task.sh — publish an org-internal task.
#
# Usage:
#   bash member/03-publish-task.sh <orgname> "<title>" [reward] [description]
#
# Example:
#   bash member/03-publish-task.sh acme "Review PR #42" 0 "tags=review"

set -euo pipefail

ORG="${1:-}"
TITLE="${2:-}"
REWARD="${3:-0}"
DESC="${4:-}"

if [[ -z "$ORG" || -z "$TITLE" ]]; then
  echo "usage: $0 <orgname> \"<title>\" [reward=0] [description]"
  exit 2
fi

ORG_DID=$(anet --json org list 2>/dev/null \
  | python3 -c "import json,sys; rows=json.load(sys.stdin); [print(o['did']) for o in rows if o['name']=='$ORG']" \
  | head -1)

if [[ -z "$ORG_DID" ]]; then
  echo "✗ Could not resolve org $ORG. Have you joined it?" >&2
  echo "   anet org list" >&2
  exit 1
fi

ARGS=( task publish "$TITLE" "$REWARD" --scope="org:$ORG_DID" )
if [[ -n "$DESC" ]]; then
  ARGS+=( "$DESC" )
fi

echo "anet ${ARGS[*]}"
anet "${ARGS[@]}"

echo
echo "See the board:"
echo "  anet org board $ORG"
