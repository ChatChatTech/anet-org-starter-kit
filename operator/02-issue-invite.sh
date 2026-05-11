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
#
# Hand the printed `concord-invite://...` URL to the member. They run:
#   bash member/01-join.sh "concord-invite://..."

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
  *) echo "✗ role must be admin|member|guest"; exit 1 ;;
esac

echo "Inviting $MEMBER_DID as $ROLE (expires in $EXPIRES) to $ORG"
anet org-central admin invite "$MEMBER_DID" \
    --org="$ORG" \
    --role="$ROLE" \
    --expires="$EXPIRES"
