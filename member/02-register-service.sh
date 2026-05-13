#!/usr/bin/env bash
# member/02-register-service.sh — register an org-bound service.
#
# Usage:
#   bash member/02-register-service.sh <svc-name> \
#       --org=<orgname> \
#       --tag=<tag> [--tag=<tag> ...] \
#       --endpoint=<url> \
#       [--paths=/v1/,/v2/] [--transport=http|ws|mcp-stdio] [--free]
#
# Example:
#   bash member/02-register-service.sh acme-llm \
#       --org=acme --tag=llm --endpoint=http://127.0.0.1:8001 --free
#
# The svc will appear in the org's authoritative ANS (via tasks.publish
# mirror) and on public ANS with extensions.org_did = <org>. Cross-org
# lookups filter it OUT by default.
#
# Note on flags: this script accepts `--skill` / `--path-prefix` as
# legacy aliases — the actual `anet svc register` CLI uses `--tags` and
# `--paths`. If you copy this command from older docs, the aliases keep
# it working; please prefer the new names going forward.

set -euo pipefail

SVC_NAME=""
ORG=""
TAGS=()
ENDPOINT=""
PATHS="/"
TRANSPORT="http"
FREE="false"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --org=*)            ORG="${1#--org=}"; shift ;;
    --org)              ORG="$2"; shift 2 ;;
    --tag=*|--skill=*)  TAGS+=("${1#*=}"); shift ;;
    --tag|--skill)      TAGS+=("$2"); shift 2 ;;
    --endpoint=*)       ENDPOINT="${1#--endpoint=}"; shift ;;
    --endpoint)         ENDPOINT="$2"; shift 2 ;;
    --paths=*|--path-prefix=*) PATHS="${1#*=}"; shift ;;
    --paths|--path-prefix)     PATHS="$2"; shift 2 ;;
    --transport=*)      TRANSPORT="${1#--transport=}"; shift ;;
    --transport)        TRANSPORT="$2"; shift 2 ;;
    --free)             FREE="true"; shift ;;
    -*)                 echo "unknown flag $1" >&2; exit 2 ;;
    *)  if [[ -z "$SVC_NAME" ]]; then SVC_NAME="$1"; else echo "extra arg $1" >&2; exit 2; fi; shift ;;
  esac
done

if [[ -z "$SVC_NAME" || -z "$ORG" || -z "$ENDPOINT" || ${#TAGS[@]} -eq 0 ]]; then
  cat >&2 <<USAGE
usage: $0 <svc-name> --org=<X> --tag=<tag>... --endpoint=<url> [--paths=CSV] [--transport=http|ws|mcp-stdio] [--free]
USAGE
  exit 2
fi

TAGS_CSV=$(IFS=','; echo "${TAGS[*]}")

ARGS=( svc register
  --name "$SVC_NAME"
  --endpoint "$ENDPOINT"
  --transport "$TRANSPORT"
  --paths "$PATHS"
  --tags "$TAGS_CSV"
  --org "$ORG"
)
if [[ "$FREE" == "true" ]]; then
  ARGS+=( --free )
fi

echo "anet ${ARGS[*]}"
anet "${ARGS[@]}"

echo
echo "Verify with:"
echo "   anet --json svc list   # local view (check 'tags' includes $TAGS_CSV)"
echo "   anet org events $ORG   # should show ans.registered event"
