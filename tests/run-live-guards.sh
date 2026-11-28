#!/usr/bin/env bash
# Offline test of tests/run-live.sh's guards: each misconfiguration must be refused before any write call.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export PATH="$here/mock:$PATH" MOCK_STATE="$tmp/state.json" MOCK_LOG="$tmp/gh.log" MOCK_GUARDS=1 HOME="$tmp"
unset GHTRACK_LIVE GHTRACK_REPO GHTRACK_REPO_B GHTRACK_PROJECT_OWNER GHTRACK_PROJECT_NUMBER GHTRACK_LIVE_CONFIRM GHTRACK_LIVE_GUARDS_ONLY
A=o/ghtrack-live-a B=o/ghtrack-live-b
ok=("GHTRACK_LIVE=1" "GHTRACK_REPO=$A" "GHTRACK_REPO_B=$B" "GHTRACK_PROJECT_OWNER=o" "GHTRACK_PROJECT_NUMBER=2"
    "GHTRACK_LIVE_CONFIRM=$A,$B,o/2" "MOCK_DISPOSABLE=$A,$B" "MOCK_BOARD_TITLE=ghtrack-live-board" "GHTRACK_LIVE_GUARDS_ONLY=1")
pass=0 fail=0
# expect NAME WANT_EXIT PATTERN VAR=VALUE... → runs run-live.sh with the good config overridden by the given vars
expect() {
  local name=$1 want=$2 pat=$3; shift 3; : >"$MOCK_LOG"
  local got=0; env "${ok[@]}" "$@" bash "$here/run-live.sh" >"$tmp/out" 2>&1 || got=$?
  local writes; writes=$(grep -cE '^gh (issue|pr|label) (create|edit|close|delete|merge)|^gh project item-|^gh api -X' "$MOCK_LOG" || true)
  if [[ $got == "$want" ]] && grep -q -- "$pat" "$tmp/out" && [[ $writes == 0 ]]; then echo "  ✓ $name"; pass=$((pass+1))
  else echo "  ✗ $name (exit $got, writes $writes): $(head -1 "$tmp/out")"; fail=$((fail+1)); fi
}
echo "run-live.sh guards"
expect "all guards pass with a disposable setup" 0 "guards passed"
expect "no opt-in flag"                   2 "GHTRACK_LIVE=1"          GHTRACK_LIVE=
expect "missing second repo"              2 "explicitly"              GHTRACK_REPO_B=
expect "missing board number"             2 "explicitly"              GHTRACK_PROJECT_NUMBER=
expect "confirmation does not match"      2 "GHTRACK_LIVE_CONFIRM="   "GHTRACK_LIVE_CONFIRM=$A,$B"
expect "confirmation names another repo"  2 "GHTRACK_LIVE_CONFIRM="   "GHTRACK_LIVE_CONFIRM=o/prod,$B,o/2"
expect "A and B are the same repo"        2 "must be different"       GHTRACK_REPO_B=$A "GHTRACK_LIVE_CONFIRM=$A,$A,o/2"
expect "repo not named ghtrack-live*"     2 "named ghtrack-live"      GHTRACK_REPO=o/prod "GHTRACK_LIVE_CONFIRM=o/prod,$B,o/2" MOCK_DISPOSABLE=o/prod,$B
expect "repo without the disposable topic" 2 "ghtrack-disposable"     MOCK_DISPOSABLE=$A
expect "repo containing ghtrack's source" 2 "own source"              MOCK_HAS_SOURCE=$B
expect "board not titled ghtrack-live*"   2 "test board"              "MOCK_BOARD_TITLE=Product roadmap"

echo; echo "$pass passed, $fail failed"; [[ $fail == 0 ]]
