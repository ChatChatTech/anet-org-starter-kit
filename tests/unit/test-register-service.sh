#!/usr/bin/env bash
# tests/unit/test-register-service.sh — guards against the silent-failure
# bug we found in member/02-register-service.sh: the script used to pass
# --skill / --path-prefix, neither of which `anet svc register` recognises,
# so it appeared to succeed but produced a service with empty tags. ANS
# would then never match it on skill lookup.
#
# This test asserts that after running the helper, `anet svc list` shows
# the registered service with both `tags` and `paths` populated.

. "$(dirname "$0")/../lib/common.sh"

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"

fixture_init

header "Start single daemon (member-only smoke)"
daemon_start mem >/dev/null

ORG_NAME="svctest"
ORG_DID=$(run_with mem whoami | grep -oE 'did:key:[A-Za-z0-9]+' | head -1)
green "member daemon up, did=$ORG_DID"

# The svc register call must work without an org cert too — but the kit
# script demands --org=<X>, and the daemon will refuse `--org=` against a
# non-existent org. Use the operator's own org to keep this scoped.
header "Bootstrap a throwaway org so --org has something to attach to"
NEW_ORG=$(bootstrap_org mem "$ORG_NAME")
green "org $ORG_NAME = $NEW_ORG"

header "Invoke member/02-register-service.sh"
PATH="$ROOT/member:$PATH"
HOME="$FIXTURE_ROOT/mem" AGENTNETWORK_DATA_DIR="$FIXTURE_ROOT/mem" \
  bash "$ROOT/member/02-register-service.sh" my-llm \
    --org="$ORG_NAME" \
    --tag=llm --tag=demo \
    --endpoint=http://127.0.0.1:8001 \
    --paths=/v1/ \
    --free \
  > "$FIXTURE_ROOT/mem/register.out" 2>&1 || {
    red "register-service script exited non-zero"; cat "$FIXTURE_ROOT/mem/register.out" >&2; exit 1;
  }
green "register-service script returned 0"

header "Verify svc list reflects what we asked for"
SVC_JSON=$(run_with mem --json svc list 2>&1)
HIT=$(echo "$SVC_JSON" | python3 -c "
import json, sys
rows = json.load(sys.stdin) or []
if isinstance(rows, dict):
    rows = rows.get('items', []) or rows.get('services', [])
def path_str(p):
    if isinstance(p, dict):
        return p.get('prefix') or p.get('path') or ''
    return str(p)
for r in rows:
    if r.get('name') != 'my-llm':
        continue
    tags = r.get('tags') or r.get('skills') or []
    paths = r.get('paths') or []
    if isinstance(tags, str):  tags = [t for t in tags.split(',') if t]
    if isinstance(paths, str): paths = [p for p in paths.split(',') if p]
    path_strs = [path_str(p) for p in paths]
    missing = []
    if 'llm' not in tags:    missing.append('tag=llm')
    if 'demo' not in tags:   missing.append('tag=demo')
    if not any('/v1' in p for p in path_strs): missing.append('path=/v1/ (got %r)' % path_strs)
    if missing:
        print('MISSING:' + ','.join(missing)); sys.exit(0)
    print('OK')
    sys.exit(0)
print('NOT-REGISTERED')
")
case "$HIT" in
  OK)
    green "svc has tags=[llm,demo] paths=/v1/"
    ;;
  MISSING:*)
    red "svc registered but fields are wrong: $HIT"
    echo "Full json:" >&2; echo "$SVC_JSON" >&2
    exit 1
    ;;
  NOT-REGISTERED)
    red "svc 'my-llm' not found in 'anet svc list'"
    echo "$SVC_JSON" >&2
    exit 1
    ;;
  *)
    red "unexpected check output: $HIT"
    exit 1
    ;;
esac

header "PASSED — register-service flags are honored end-to-end"
