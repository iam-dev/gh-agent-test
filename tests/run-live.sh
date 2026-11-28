#!/usr/bin/env bash
# Live end-to-end test against a real, THROW-AWAY repo and Projects v2 board (see tests/LIVE-TEST-PLAN.md).
#   GHTRACK_REPO=<you>/ghtrack-live GHTRACK_LIVE_CONFIRM=<you>/ghtrack-live \
#   GHTRACK_PROJECT_OWNER=<you> GHTRACK_PROJECT_NUMBER=<n> tests/run-live.sh
# Creates real issues, a milestone, a branch, a PR that it MERGES into the default branch, and a wiki page.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
GHT="$here/../skills/github-tracker/scripts/ghtrack"
: "${GHTRACK_REPO:?set GHTRACK_REPO}" "${GHTRACK_PROJECT_NUMBER:?set GHTRACK_PROJECT_NUMBER}"
# Opt-in guard: this run mutates the repo and merges into its default branch.
[[ ${GHTRACK_LIVE_CONFIRM:-} == "$GHTRACK_REPO" ]] \
  || { echo "refusing: set GHTRACK_LIVE_CONFIRM=$GHTRACK_REPO to confirm this throw-away repo may be changed" >&2; exit 2; }
if gh api "repos/$GHTRACK_REPO/contents/skills/github-tracker/scripts/ghtrack" >/dev/null 2>&1; then
  echo "refusing: $GHTRACK_REPO contains ghtrack's own source — use a separate throw-away repo" >&2; exit 2
fi
export GHTRACK_PROJECT_OWNER=${GHTRACK_PROJECT_OWNER:-${GHTRACK_REPO%%/*}} GHTRACK_AGENT=${GHTRACK_AGENT:-agent-test}
run=$(date +%m%d-%H%M%S)
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

step() { echo; echo "━━ $*"; }
step "doctor"; "$GHT" doctor
step "init"; (cd "$work" && "$GHT" init --project "$GHTRACK_PROJECT_NUMBER" --owner "$GHTRACK_PROJECT_OWNER" --agent "$GHTRACK_AGENT") || true

step "clone repo (bootstrap main if empty)"
gh repo clone "$GHTRACK_REPO" "$work/repo" -- -q
cd "$work/repo"
if ! git rev-parse HEAD >/dev/null 2>&1; then
  echo "# gh-agent-test" >README.md; git add README.md; git commit -qm "chore: initial commit"; git push -q -u origin HEAD:main
fi
base=$(git symbolic-ref --short HEAD)
export GHTRACK_BASE=$base

step "plan: milestone + task + 2 stories"
cat >"$work/plan.json" <<EOF
{"milestone":{"title":"live-$run","due":"2026-12-31","description":"ghtrack live test $run"},
 "tasks":[{"title":"[$run] Hello CLI","stories":[
   {"title":"[$run] As a user I can run hello"},
   {"title":"[$run] As a user I can pass --name"}]}]}
EOF
out=$("$GHT" plan "$work/plan.json"); echo "$out"
task=$(awk '/^task #/{print substr($2,2)}' <<<"$out")
s1=$(awk '/story #/{print substr($2,2)}' <<<"$out" | sed -n 1p)
s2=$(awk '/story #/{print substr($2,2)}' <<<"$out" | sed -n 2p)

step "agent start #$s1 (linked branch)"
"$GHT" agent start "$s1" --branch --note "live test"
git fetch -q origin; br=$(git branch --show-current)
[[ $br == agent/* ]] || { git checkout -q -b "agent/$GHTRACK_AGENT/$s1-live" ; br=$(git branch --show-current); }
echo "echo \"hello \${1:-world}\"" >hello.sh; git add hello.sh; git commit -qm "feat: hello (#$s1, #$s2)"; git push -q -u origin "$br"
"$GHT" agent log "$s1" "hello.sh written"
"$GHT" agent block "$s2" "testing the blocked flow"; "$GHT" agent unblock "$s2"

step "pr create closing both stories"
pr=$("$GHT" pr create --issues "$s1,$s2" --head "$br" --body "Live test $run"); echo "$pr"

step "wiki (skipped if wiki not initialised)"
"$GHT" wiki write "ghtrack-live-$run" --body "# Live test $run"$'\n'"Task #$task, PR $pr" --issue "$task" || echo "(wiki skipped)"

step "tree before merge"; "$GHT" tree "$task"
step "merge"; "$GHT" pr merge "${pr##*/}"
step "tree after merge (task should be closed)"; "$GHT" tree "$task"
step "agent history #$s1"; "$GHT" agent history "$s1"
step "sync"; "$GHT" sync
step "milestone"; "$GHT" milestone view "live-$run"
echo; echo "✓ live test finished — board: https://github.com/users/$GHTRACK_PROJECT_OWNER/projects/$GHTRACK_PROJECT_NUMBER"
