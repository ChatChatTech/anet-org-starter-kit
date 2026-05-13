#!/usr/bin/env bash
# operator/02-issue-invite.sh — generate an invite blob for a new member.
#
# Usage:
#   bash operator/02-issue-invite.sh <orgname> <member-did> [role] [expires]
#
#   role    : admin | member | guest      (default: member)
#   expires : duration like 30d / 7d / 24h (default: 30d)
#
# Prereqs:
#   - You are the operator (your daemon owns the org)
#   - The member already knows their own DID (`anet whoami` on their side)
#   - Your daemon is running (`anet status` must work)
#
# Hand the printed `anet-invite://...` URL to the member. They run:
#   bash member/01-join.sh "anet-invite://..."

set -euo pipefail

ORG="${1:-}"
MEMBER_DID="${2:-}"
ROLE="${3:-member}"
EXPIRES="${4:-30d}"

if [[ -z "$ORG" || -z "$MEMBER_DID" ]]; then
  echo "usage: $0 <orgname> <member-did> [role=member] [expires=30d]"
  exit 2
fi

if [[ ! "$MEMBER_DID" =~ ^did:key: ]]; then
  echo "✗ member-did should look like 'did:key:z6Mk...'" >&2
  exit 1
fi

case "$ROLE" in
  admin|member|guest) ;;
  *) echo "✗ role must be admin|member|guest" >&2; exit 1 ;;
esac

if ! command -v anet >/dev/null 2>&1; then
  echo "✗ 'anet' not on PATH" >&2
  exit 1
fi
if ! anet status >/dev/null 2>&1; then
  echo "✗ local daemon unreachable. Start it: anet daemon &" >&2
  exit 1
fi

echo "Inviting $MEMBER_DID as $ROLE (expires in $EXPIRES) to $ORG"
OUTPUT=$(anet org-central admin invite "$MEMBER_DID" \
    --org="$ORG" \
    --role="$ROLE" \
    --expires="$EXPIRES" 2>&1)
echo "$OUTPUT"

# Validate that an actual invite blob was emitted; otherwise the script
# would exit 0 even when the daemon printed an error.
BLOB=$(echo "$OUTPUT" | grep -oE 'anet-invite://[A-Za-z0-9_+/=-]+' | head -1)
if [[ -z "$BLOB" ]]; then
  echo "✗ no invite blob in output — invite issue likely failed" >&2
  exit 1
fi

echo
echo "Tell the recipient to run:"
echo "  bash member/01-join.sh \"$BLOB\""
