#!/usr/bin/env bash
# operator/03-rotate-key.sh — rotate the org's group key.
#
# Members holding the old key can still decrypt past traffic, but new
# wraps will use the new key. Run this:
#   - on a schedule (e.g. quarterly)
#   - immediately after revoking a member (so revoked DIDs lose access)
#
# Usage:
#   bash operator/03-rotate-key.sh <orgname>

set -euo pipefail

ORG="${1:-}"
if [[ -z "$ORG" ]]; then
  echo "usage: $0 <orgname>"
  exit 2
fi

OLD=$(anet org keychain "$ORG" 2>/dev/null | grep -E 'Version:' | awk '{print $2}' || echo "?")
echo "Before rotation: version $OLD"

anet org-central admin keychain-rotate --org="$ORG"

NEW=$(anet org keychain "$ORG" 2>/dev/null | grep -E 'Version:' | awk '{print $2}' || echo "?")
echo "After rotation:  version $NEW"

echo
echo "Members should re-fetch with: anet org keychain $ORG"
echo "  (the wrap will be sealed for their current X25519 pubkey)"
