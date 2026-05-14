#!/usr/bin/env bash
# tests/lib/common.sh — shared bash helpers for the kit's test suite.
#
# Source this from a test:
#
#     . "$(dirname "$0")/../lib/common.sh"
#     fixture_init
#     d1=$(daemon_start op  13931 14031 "")
#     d2=$(daemon_start mem 13932 14032 "$(boot_for op)")
#     run_with op  org-central init lan2node </dev/null
#     ...
#     fixture_assert "task on board" \
#       run_with mem --json org board lan2node \| has_id "$TASK_ID"
#
# Why a lib at all:
#   - Without it the same 50-line "start two daemons, parse PEER, write
#     config.json" boilerplate appears in lan-2node.sh, lan-d2-short.sh,
#     and every example. Any change ripples to N files; bugs only get
#     fixed in one.
#   - Per-script unit tests need cheap setup. The lib makes "start one
#     daemon, smoke-test a single helper, tear down" a 5-line job.
#
# Conventions:
#   - $ANET points at the anet binary (defaults to `anet` on PATH).
#   - Each daemon is identified by a SHORT NAME ("op", "mem", "alice"...).
#     daemon_start records its $HOME, ports, peer ID, and DID in a per-name
#     scratch dir under $FIXTURE_ROOT. Helpers like run_with op accept the
#     same short name.
#   - fixture_init creates $FIXTURE_ROOT (defaults to mktemp -d) and
#     registers a trap that kills every started daemon + rm -rf the root.
#     Run fixture_init exactly once per test.
#   - All shell-out is via `run_with` so HOME/AGENTNETWORK_DATA_DIR are
#     always isolated — direct calls to $ANET will leak host state.

set -euo pipefail

# --- Public knobs ------------------------------------------------------------
: "${ANET:=anet}"
: "${FIXTURE_VERBOSE:=0}"       # set =1 to keep daemon logs on success
: "${FIXTURE_DAEMON_TIMEOUT:=10}" # seconds to wait for api_token

# --- Internal state ----------------------------------------------------------
FIXTURE_ROOT=""
FIXTURE_DAEMONS=()              # short names started this run

# --- Colors ------------------------------------------------------------------
green()  { printf "\033[32m✓\033[0m %s\n" "$*"; }
red()    { printf "\033[31m✗\033[0m %s\n" "$*"; }
header() { printf "\n\033[1;36m═══ %s ═══\033[0m\n" "$*"; }
warn()   { printf "\033[33m⚠\033[0m %s\n" "$*" >&2; }

# --- Lifecycle ---------------------------------------------------------------
fixture_init() {
  if [[ -n "$FIXTURE_ROOT" ]]; then
    warn "fixture_init: already initialised at $FIXTURE_ROOT"
    return 0
  fi
  FIXTURE_ROOT="$(mktemp -d -t anet-kit-fixture.XXXXXX)"
  trap fixture_cleanup EXIT
  # Ensure every sub-script launched by the test (bash operator/01-bootstrap.sh
  # etc.) resolves `anet` to the binary under test rather than whatever
  # is on the system. We do this by symlinking $ANET into a private
  # bindir as `anet` and putting that dir first on $PATH. Without this,
  # `--json` output shapes can silently differ across versions and tests
  # fail in confusing ways (we hit this once with system anet 1.1.13d
  # vs built 1.1.14).
  if [[ -x "$ANET" && "$(basename "$ANET")" != "anet" ]]; then
    mkdir -p "$FIXTURE_ROOT/bin"
    ln -sf "$(readlink -f "$ANET" 2>/dev/null || echo "$ANET")" "$FIXTURE_ROOT/bin/anet"
    export PATH="$FIXTURE_ROOT/bin:$PATH"
  fi
  if (( FIXTURE_VERBOSE )); then
    warn "fixture root: $FIXTURE_ROOT (kept on success)"
  fi
}

fixture_cleanup() {
  local rc=$?
  local pids=()
  for name in "${FIXTURE_DAEMONS[@]:-}"; do
    [[ -z "$name" ]] && continue
    local home="$FIXTURE_ROOT/$name"
    for pidfile in "$home/launched.pid" "$home/daemon.pid"; do
      [[ -f "$pidfile" ]] || continue
      local pid
      pid=$(cat "$pidfile" 2>/dev/null || true)
      [[ -n "$pid" ]] || continue
      kill "$pid" 2>/dev/null || true
      pids+=("$pid")
    done
  done
  # Wait up to 5s for the daemons to actually exit so they release ports
  # (libp2p binds + mDNS announcements) before the NEXT test starts.
  # Without this, run-all.sh sees its later tests discover ghosts via
  # mDNS and behaves non-deterministically.
  local deadline=$(( SECONDS + 5 ))
  while (( ${#pids[@]} > 0 && SECONDS < deadline )); do
    local alive=()
    for pid in "${pids[@]}"; do
      kill -0 "$pid" 2>/dev/null && alive+=("$pid")
    done
    if (( ${#alive[@]} > 0 )); then
      pids=("${alive[@]}")
    else
      pids=()
    fi
    (( ${#pids[@]} > 0 )) && sleep 0.2
  done
  # Anything still alive gets SIGKILL.
  if (( ${#pids[@]} > 0 )); then
    for pid in "${pids[@]}"; do
      kill -9 "$pid" 2>/dev/null || true
    done
  fi
  if (( rc != 0 )); then
    for name in "${FIXTURE_DAEMONS[@]:-}"; do
      [[ -z "$name" ]] && continue
      local log="$FIXTURE_ROOT/$name/daemon.log"
      [[ -f "$log" ]] || continue
      warn "--- $name daemon log (last 20 lines, exit=$rc) ---"
      tail -20 "$log" >&2 || true
    done
  fi
  if (( rc == 0 && FIXTURE_VERBOSE == 0 )); then
    rm -rf "$FIXTURE_ROOT"
  else
    warn "fixture preserved at $FIXTURE_ROOT (exit=$rc)"
  fi
  return $rc
}

# --- Port allocator ----------------------------------------------------------
# Hands out a free TCP port. We persist the cursor on disk under
# $FIXTURE_ROOT so that subshell invocations (free_port is typically
# called inside $(...) capture) see each other's allocations. The base is
# randomised per-process so parallel test runs land in different ranges.
_PORT_BASE=$(( 14000 + ($$ * 17 + RANDOM) % 1500 ))
free_port() {
  local _salt="${1:-x}"
  local cursor_file="${FIXTURE_ROOT:-/tmp}/.port-cursor"
  local cursor=0
  [[ -f "$cursor_file" ]] && cursor=$(cat "$cursor_file" 2>/dev/null || echo 0)
  local p
  for ((i=0; i<400; ++i)); do
    p=$(( _PORT_BASE + cursor ))
    cursor=$(( cursor + 1 ))
    if (echo > "/dev/tcp/127.0.0.1/$p") >/dev/null 2>&1; then
      continue   # already bound by some other process
    fi
    echo "$cursor" > "$cursor_file"
    echo "$p"
    return 0
  done
  red "free_port: no free port found after 400 attempts (base=$_PORT_BASE)" >&2
  return 1
}

# --- Daemon startup ----------------------------------------------------------
# daemon_start <name> [api_port] [p2p_port] [bootstrap_csv]
#
# api_port / p2p_port: auto-allocated if "0" or missing.
# bootstrap_csv: literal CSV of quoted multiaddrs, or empty for none.
#
# Echoes the daemon's short name (same as $1) on success. On failure
# returns non-zero and dumps the daemon log.
daemon_start() {
  local name="${1:?daemon_start: name required}"
  local api="${2:-0}"
  local p2p="${3:-0}"
  local boot_csv="${4:-}"

  [[ -z "$FIXTURE_ROOT" ]] && { red "daemon_start: call fixture_init first"; return 1; }

  local home="$FIXTURE_ROOT/$name"
  mkdir -p "$home"

  [[ "$api" == "0" ]] && api=$(free_port "$name-api")
  [[ "$p2p" == "0" ]] && p2p=$(free_port "$name-p2p")

  cat > "$home/config.json" <<EOF
{
  "api_port": $api,
  "listen_addrs": ["/ip4/127.0.0.1/tcp/$p2p"],
  "bootstrap_peers": [${boot_csv}],
  "relay_enabled": false
}
EOF

  # Save metadata for run_with / boot_for.
  echo "$api"  > "$home/api_port"
  echo "$p2p"  > "$home/p2p_port"

  HOME="$home" AGENTNETWORK_DATA_DIR="$home" "$ANET" daemon \
    > "$home/daemon.log" 2>&1 &
  local pid=$!
  # NOTE: do NOT pre-write $home/daemon.pid — the daemon itself manages
  # that file and treats an existing-and-alive pid there as "already
  # running" and refuses to start. We track our shell-launched pid in a
  # separate file used only by fixture_cleanup.
  echo "$pid" > "$home/launched.pid"
  FIXTURE_DAEMONS+=("$name")

  # Wait for api_token to appear (signals API server is up).
  local waited=0
  while [[ ! -f "$home/api_token" ]]; do
    if ! kill -0 "$pid" 2>/dev/null; then
      red "daemon $name died before api_token. Log:"
      tail -30 "$home/daemon.log" >&2
      return 1
    fi
    waited=$(( waited + 1 ))
    if (( waited > FIXTURE_DAEMON_TIMEOUT * 10 )); then
      red "daemon $name: timed out waiting for api_token after ${FIXTURE_DAEMON_TIMEOUT}s"
      tail -30 "$home/daemon.log" >&2
      return 1
    fi
    sleep 0.1
  done

  # Cache PEER + DID for boot_for / get_did.
  local peer did
  for ((i=0; i<20; ++i)); do
    peer=$(grep -oE 'peer=12D3KooW[A-Za-z0-9]+' "$home/daemon.log" 2>/dev/null \
           | head -1 | sed 's/peer=//' || true)
    [[ -n "$peer" ]] && break
    sleep 0.2
  done
  if [[ -z "$peer" ]]; then
    red "daemon $name: could not parse peer id"
    tail -30 "$home/daemon.log" >&2
    return 1
  fi
  echo "$peer" > "$home/peer_id"

  did=$(run_with "$name" whoami 2>/dev/null \
        | grep -oE 'did:key:[A-Za-z0-9]+' | head -1)
  if [[ -z "$did" ]]; then
    red "daemon $name: could not extract DID"
    return 1
  fi
  echo "$did" > "$home/did"

  echo "$name"
}

# Print the libp2p bootstrap entry for an already-started daemon.
# Wraps in `""` for direct CSV concatenation.
boot_for() {
  local name="${1:?boot_for: name required}"
  local home="$FIXTURE_ROOT/$name"
  local peer p2p
  peer=$(cat "$home/peer_id" 2>/dev/null)
  p2p=$(cat "$home/p2p_port" 2>/dev/null)
  [[ -z "$peer" || -z "$p2p" ]] && { red "boot_for: daemon $name not started"; return 1; }
  printf '"/ip4/127.0.0.1/tcp/%s/p2p/%s"' "$p2p" "$peer"
}

get_did()  { cat "$FIXTURE_ROOT/${1:?}/did"; }
get_peer() { cat "$FIXTURE_ROOT/${1:?}/peer_id"; }
get_api()  { cat "$FIXTURE_ROOT/${1:?}/api_port"; }

# run_with <name> <anet-args...> — invoke anet in this daemon's HOME jail.
run_with() {
  local name="${1:?run_with: name required}"
  shift
  HOME="$FIXTURE_ROOT/$name" AGENTNETWORK_DATA_DIR="$FIXTURE_ROOT/$name" \
    "$ANET" "$@"
}

# --- Org bootstrap convenience ----------------------------------------------
# Bootstraps an org on a daemon and echoes the resulting DID.
bootstrap_org() {
  local name="${1:?bootstrap_org: daemon name required}"
  local org="${2:?bootstrap_org: org name required}"
  run_with "$name" org-central init "$org" </dev/null \
    > "$FIXTURE_ROOT/$name/bootstrap.out" 2>&1
  run_with "$name" --json org list 2>/dev/null \
    | python3 -c "
import json, sys
rows = json.load(sys.stdin)
hit = [o['did'] for o in rows if o.get('name') == '$org']
if not hit:
    sys.exit('org $org not in list after bootstrap')
print(hit[0])
"
}

# issue_invite <op-name> <member-did> <org-name> [role] [expires]
# Echoes the bare invite blob (anet-invite://...).
issue_invite() {
  local op="${1:?op}" mem_did="${2:?member did}" org="${3:?org name}"
  local role="${4:-member}" expires="${5:-7d}"
  run_with "$op" org-central admin invite "$mem_did" \
    --org="$org" --role="$role" --expires="$expires" 2>&1 \
    | grep -oE 'anet-invite://[A-Za-z0-9_+/=-]+' | head -1
}

# --- Assertions --------------------------------------------------------------
# fixture_assert <label> <command...>
# Runs <command...> and emits ✓/✗ + non-zero exit on failure.
fixture_assert() {
  local label="$1"; shift
  if "$@"; then
    green "$label"
    return 0
  else
    red "$label"
    return 1
  fi
}

# Returns 0 if the JSON array on stdin contains any element with id==$1.
has_id() {
  local id="$1"
  python3 -c "
import json, sys
rows = json.load(sys.stdin)
if isinstance(rows, dict):
    rows = rows.get('items', [])
sys.exit(0 if any(r.get('id') == '$id' for r in rows) else 1)
"
}

# --- One-line cross-check helper --------------------------------------------
# Echo to stderr if a command's output doesn't include the expected substring.
# Useful inside test bodies.
expect_contains() {
  local needle="$1" output="$2"
  if [[ "$output" != *"$needle"* ]]; then
    red "expected output to contain: $needle"
    echo "$output" >&2
    return 1
  fi
}
