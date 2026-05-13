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

if ! command -v anet >/dev/null 2>&1; then
  echo "✗ 'anet' not on PATH" >&2
  exit 1
fi
if ! anet status >/dev/null 2>&1; then
  echo "✗ local daemon unreachable. Start it: anet daemon &" >&2
  exit 1
fi

extract_version() {
  # `anet org keychain <org>` prints lines like:
  #   Version: 1
  # We rely on the literal "Version:" prefix. If the CLI format ever
  # changes, prefer --json (TODO when the CLI gains that flag here).
  grep -E '^[[:space:]]*Version:' | awk '{print $2}' | head -1
}

OLD=$(anet org keychain "$ORG" 2>/dev/null | extract_version || true)
OLD="${OLD:-?}"
echo "Before rotation: version $OLD"

if ! anet org-central admin keychain-rotate --org="$ORG"; then
  echo "✗ rotation failed (above)" >&2
  exit 1
fi

NEW=$(anet org keychain "$ORG" 2>/dev/null | extract_version || true)
NEW="${NEW:-?}"
echo "After rotation:  version $NEW"

if [[ "$OLD" != "?" && "$NEW" != "?" && "$OLD" == "$NEW" ]]; then
  echo "⚠ version unchanged ($OLD → $NEW) — rotation may have been a no-op" >&2
  exit 1
fi

echo
echo "Members should re-fetch with: anet org keychain $ORG"
echo "  (the wrap will be sealed for their current X25519 pubkey)"
