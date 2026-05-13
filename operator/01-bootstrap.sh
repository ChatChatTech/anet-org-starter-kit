#!/usr/bin/env bash
# operator/01-bootstrap.sh — bring up an org-central from scratch.
#
# Usage:
#   bash operator/01-bootstrap.sh <orgname> [description]
#
# Produces:
#   - A self-managed org in this daemon's local store
#   - A backup of the root.key at $ANET_HOME/orgs/<did>/root.key (mode 0400)
#   - A RECOVERY.md alongside the root key
#   - A printed invite for the operator's own admin agent
#   - A printed systemd unit you can save to /etc/systemd/system/
#
# Prereqs:
#   - `anet` ≥ 1.1.13 on $PATH
#   - `anet daemon` already running (this script does NOT start it)
#   - $ANET_HOME defaults to ~/.anet

set -euo pipefail

ORGNAME="${1:-}"
DESC="${2:-Internal agent network}"

if [[ -z "$ORGNAME" ]]; then
  echo "usage: $0 <orgname> [description]"
  exit 2
fi

green()  { printf "\033[32m✓\033[0m %s\n" "$*"; }
warn()   { printf "\033[33m⚠\033[0m %s\n" "$*"; }
header() { printf "\n\033[1;36m═══ %s ═══\033[0m\n" "$*"; }

require_anet() {
  if ! command -v anet >/dev/null 2>&1; then
    echo "✗ 'anet' not on PATH. Install with: curl -fsSL https://agentnetwork.org.cn/install.sh | sh" >&2
    exit 1
  fi
  ver=$(anet version 2>/dev/null | head -1)
  if [[ ! "$ver" =~ ^1\.1\.1[3-9]|^1\.1\.[2-9][0-9]|^1\.[2-9] ]]; then
    warn "anet version is '$ver' — Concord features need ≥ 1.1.13. Upgrade may be required."
  fi
  green "anet version: $ver"
}

require_daemon() {
  # AGENTNETWORK_DATA_DIR takes precedence over the default ~/.anet so
  # the kit's own tests (and ops folks who shard daemons by data-dir) can
  # run this script in an isolated jail.
  ANET_HOME="${AGENTNETWORK_DATA_DIR:-${ANET_HOME:-$HOME/.anet}}"
  if [[ ! -f "$ANET_HOME/api_token" ]]; then
    echo "✗ No api_token at $ANET_HOME/api_token. Is the daemon running?" >&2
    echo "  Start it with:  anet daemon &" >&2
    exit 1
  fi
  if ! anet status >/dev/null 2>&1; then
    echo "✗ Local daemon unreachable. Start it with: anet daemon &" >&2
    exit 1
  fi
  green "daemon reachable"
}

header "Bootstrap org-central: $ORGNAME"
require_anet
require_daemon

# Non-TTY stdin → wizard skips prompts and accepts defaults
# (public-discoverable, max_members=100, quota=unlimited). Operator who
# wants to customise can rerun anet org-central init <name> from a tty.
header "Create org + register central handler"
anet org-central init "$ORGNAME" </dev/null >/tmp/anet-bootstrap.log 2>&1 || {
  echo "✗ org-central init failed. Last lines:" >&2
  tail -20 /tmp/anet-bootstrap.log >&2
  exit 1
}
cat /tmp/anet-bootstrap.log
green "org $ORGNAME created"

ORG_DID=$(anet --json org list 2>/dev/null \
  | python3 -c "import json,sys; rows=json.load(sys.stdin); [print(o['did']) for o in rows if o['name']=='$ORGNAME']" \
  | head -1)

if [[ -z "$ORG_DID" ]]; then
  echo "✗ Could not resolve org DID after create. Inspect with: anet org list" >&2
  exit 1
fi
green "org_did: $ORG_DID"

header "Issue self-admin invite"
SELF_DID=$(anet whoami 2>/dev/null | grep -oE 'did:key:[A-Za-z0-9]+' | head -1)
if [[ -z "$SELF_DID" ]]; then
  warn "could not detect self DID via 'anet whoami'; skip self-invite"
else
  # Self-invite is mostly informational — operator already auto-gets admin
  # on org create. We print the command for invitng peers.
  echo
  echo "Your own DID (already admin):"
  echo "    $SELF_DID"
  echo
  echo "Invite a teammate:"
  echo "    anet org-central admin invite <their-did> --org=$ORGNAME --role=member --expires=30d"
  echo
fi

header "Snapshot final state"
anet org-central status
echo
anet org info "$ORGNAME"

header "Next steps for the operator"
cat <<EOF
  1. Hand the invite blob (above) to your teammates. They should run:

         bash member/01-join.sh "anet-invite://..."

  2. Back up the root key OFFLINE (e.g. GPG-encrypted to your personal key):

         gpg -e -r your-key \\
             $ANET_HOME/orgs/${ORG_DID#did:key:}/root.key

     Without this key you cannot issue new memberships or rotate the org.

  3. Install the systemd unit so the daemon survives reboot:

         sudo cp operator/systemd/anet-org-central.service \\
                 /etc/systemd/system/
         sudo systemctl daemon-reload
         sudo systemctl enable --now anet-org-central

  4. (Optional) Daily ops:
         anet org-central admin members  --org=$ORGNAME
         anet org-central admin audit    --org=$ORGNAME --limit=50
         anet org events                 $ORGNAME
EOF
