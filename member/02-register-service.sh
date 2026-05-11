#!/usr/bin/env bash
# member/02-register-service.sh — register an org-bound service.
#
# Usage:
#   bash member/02-register-service.sh <svc-name> \
#       --org=<orgname> \
#       --skill=<tag> [--skill=<tag> ...] \
#       --endpoint=<url> \
#       [--path-prefix=/api] [--free]
#
# Example:
#   bash member/02-register-service.sh acme-llm \
#       --org=acme --skill=llm --endpoint=http://127.0.0.1:8001 --free
#
# The svc will appear in the org's authoritative ANS (via tasks.publish
# mirror) and on public ANS with extensions.org_did = <org>. Cross-org
# lookups filter it OUT by default.

set -euo pipefail

SVC_NAME=""
ORG=""
SKILLS=()
ENDPOINT=""
PATH_PREFIX="/"
FREE="false"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --org=*)         ORG="${1#--org=}"; shift ;;
    --org)           ORG="$2"; shift 2 ;;
    --skill=*)       SKILLS+=("${1#--skill=}"); shift ;;
    --skill)         SKILLS+=("$2"); shift 2 ;;
    --endpoint=*)    ENDPOINT="${1#--endpoint=}"; shift ;;
    --endpoint)      ENDPOINT="$2"; shift 2 ;;
    --path-prefix=*) PATH_PREFIX="${1#--path-prefix=}"; shift ;;
    --free)          FREE="true"; shift ;;
    -*)              echo "unknown flag $1" >&2; exit 2 ;;
    *) if [[ -z "$SVC_NAME" ]]; then SVC_NAME="$1"; else echo "extra arg $1" >&2; exit 2; fi; shift ;;
  esac
done

if [[ -z "$SVC_NAME" || -z "$ORG" || -z "$ENDPOINT" || ${#SKILLS[@]} -eq 0 ]]; then
  cat >&2 <<USAGE
usage: $0 <svc-name> --org=<X> --skill=<tag>... --endpoint=<url> [--free]
USAGE
  exit 2
fi

# Build comma-separated skills list
IFS=,
SKILL_CSV="${SKILLS[*]}"
unset IFS

ARGS=( svc register
  "--name=$SVC_NAME"
  "--endpoint=$ENDPOINT"
  "--skill=$SKILL_CSV"
  "--path-prefix=$PATH_PREFIX"
  "--org=$ORG"
)
if [[ "$FREE" == "true" ]]; then
  ARGS+=( --free )
fi

echo "anet ${ARGS[*]}"
anet "${ARGS[@]}"

echo
echo "Verify with:"
echo "   anet --json svc list   # local view"
echo "   anet org events $ORG  # should show ans.registered event"
