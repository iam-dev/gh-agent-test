#!/usr/bin/env bash
# Offline end-to-end test of ghtrack against a stateful fake `gh`.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
GHTRACK="$here/../skills/github-tracker/scripts/ghtrack"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export PATH="$here/mock:$PATH" MOCK_STATE="$tmp/state.json" MOCK_LOG="$tmp/gh.log"
export GHTRACK_REPO=o/r GHTRACK_PROJECT_OWNER=o GHTRACK_PROJECT_NUMBER=2 GHTRACK_AGENT=agent-1 GHTRACK_QUIET=1
cd "$tmp"
pass=0; fail=0
check() { if eval "$2"; then echo "  ✓ $1"; pass=$((pass+1)); else echo "  ✗ $1"; fail=$((fail+1)); fi; }
pc() { if python3 -c "import json,sys;S=json.load(open('$MOCK_STATE'));sys.exit(0 if eval(sys.argv[1]) else 1)" "$2"; then echo "  ✓ $1"; pass=$((pass+1)); else echo "  ✗ $1"; fail=$((fail+1)); fi; }
st() { python3 -c "import json,sys;S=json.load(open('$MOCK_STATE'));print(eval(sys.argv[1]))" "$1"; }

echo "init"
"$GHTRACK" init >/dev/null 2>&1 || true
pc "Type + Agent fields created" 'sorted(f["name"] for f in S["fields"]) == ['"'"'Agent'"'"', '"'"'Status'"'"', '"'"'Title'"'"', '"'"'Type'"'"']'
pc "labels created" '"type:story" in S["labels"] and "agent:agent-1" in S["labels"]'

echo "plan (milestone → task → stories)"
cat >plan.json <<'EOF'
{"milestone":{"title":"v0.1","due":"2026-12-31"},
 "tasks":[{"title":"Login feature","stories":[{"title":"As a user I can sign in"},{"title":"As a user I can reset my password"}]}]}
EOF
"$GHTRACK" plan plan.json >/dev/null
pc "task #1 has 2 sub-issues" 'S["issues"]["1"]["subs"] == [2, 3]'
pc "stories carry milestone v0.1" '[S["issues"][k]["milestone"] for k in "123"] == [1, 1, 1]'
pc "all on the board as Todo" '[S["items"][u]["F_STATUS"] for u in sorted(S["items"])] == ['"'"'o_todo'"'"', '"'"'o_todo'"'"', '"'"'o_todo'"'"']'
pc "Type field set to Story" 'S["items"]["https://github.com/o/r/issues/2"]["F_TYPE"] == '"'"'o_story'"'"''

echo "story created later with --parent inherits milestone"
"$GHTRACK" story create --title "As an admin I can lock accounts" --parent 1 >/dev/null
pc "story #4 parent=1, milestone=1" '(S["issues"]["4"]["parent"],S["issues"]["4"]["milestone"]) == (1, 1)'

echo "agent start"
"$GHTRACK" agent start 2 --branch >/dev/null
pc "story #2 In Progress + Agent field" '(S["items"]["https://github.com/o/r/issues/2"]["F_STATUS"],S["items"]["https://github.com/o/r/issues/2"]["F_AGENT"]) == ('"'"'o_prog'"'"', '"'"'agent-1'"'"')'
pc "parent task #1 moved to In Progress" 'S["items"]["https://github.com/o/r/issues/1"]["F_STATUS"] == '"'"'o_prog'"'"''
pc "agent label + start comment" '"agent:agent-1" in S["issues"]["2"]["labels"] and "event=start" in S["comments"]["2"][0]'

echo "agent block → fallback (board has no Blocked column)"
"$GHTRACK" agent block 2 "waiting on API key" >/dev/null 2>&1
pc "status:blocked label" '"status:blocked" in S["issues"]["2"]["labels"]'
"$GHTRACK" agent unblock 2 >/dev/null

echo "pr create"
"$GHTRACK" pr create --issues 2,3 --head agent/agent-1/2-x >/dev/null 2>&1
pc "PR #5 closes #2 and #3" 'S["prs"]["5"]["closes"] == [2, 3]'
pc "PR body has Part of #1" '"Part of #1" in S["prs"]["5"]["body"]'
pc "PR inherits milestone" 'S["prs"]["5"]["milestone"] == '"'"'v0.1'"'"''
pc "PR on board, review→fallback In Progress" 'S["items"]["https://github.com/o/r/pull/5"]["F_STATUS"] == '"'"'o_prog'"'"''

echo "tree"
"$GHTRACK" tree 1 >"$tmp/tree.txt"
check "tree shows 3 sub-issues" 'grep -q "sub-issues: 0/3" "$tmp/tree.txt"'
"$GHTRACK" tree 2 >"$tmp/tree2.txt"
check "tree shows PR + agent" 'grep -q "#5 OPEN" "$tmp/tree2.txt" && grep -q "agents:    agent-1" "$tmp/tree2.txt"'

echo "pr merge → issues Done, task not yet closed (story #4 open)"
"$GHTRACK" pr merge 5 >/dev/null 2>&1
pc "#2,#3 closed + Done" '[S["issues"][k]["state"] for k in "23"]+[S["items"]["https://github.com/o/r/issues/2"]["F_STATUS"]] == ['"'"'CLOSED'"'"', '"'"'CLOSED'"'"', '"'"'o_done'"'"']'
pc "task #1 still open" 'S["issues"]["1"]["state"] == '"'"'OPEN'"'"''

echo "close last story → task rolls up"
"$GHTRACK" agent finish 4 --close "no code needed" >/dev/null 2>&1
pc "task #1 auto-closed + Done" '(S["issues"]["1"]["state"],S["items"]["https://github.com/o/r/issues/1"]["F_STATUS"]) == ('"'"'CLOSED'"'"', '"'"'o_done'"'"')'

echo "link / unlink / replace"
"$GHTRACK" task create --title "Second task" >/dev/null
"$GHTRACK" story create --title "Orphan story" >/dev/null
"$GHTRACK" link --parent 6 7 >/dev/null 2>&1
pc "linked #7 under #6" 'S["issues"]["7"]["parent"] == 6'
"$GHTRACK" link --parent 1 7 2>/dev/null >/dev/null
pc "relink without --replace keeps parent" 'S["issues"]["7"]["parent"] == 6'
"$GHTRACK" link --parent 1 7 --replace >/dev/null 2>&1
pc "--replace moves it" 'S["issues"]["7"]["parent"] == 1'
"$GHTRACK" unlink --parent 1 7 >/dev/null
pc "unlinked" 'S["issues"]["7"]["parent"] == None'

echo "milestones"
"$GHTRACK" milestone create "v0.2" --due 2027-01-31 >/dev/null
"$GHTRACK" milestone add v0.2 7 >/dev/null
pc "#7 in v0.2" 'S["issues"]["7"]["milestone"] == 2'
"$GHTRACK" milestone view v0.2 | grep -q "Orphan story" && check "milestone view lists stories" true

echo "sync"
"$GHTRACK" link --parent 6 7 >/dev/null 2>&1
"$GHTRACK" milestone create "v0.3" >/dev/null; "$GHTRACK" issue edit 6 --milestone v0.3 >/dev/null
"$GHTRACK" milestone remove x 7 >/dev/null
GHTRACK_QUIET=0 "$GHTRACK" sync 2>"$tmp/sync.txt" || true
pc "sync gives orphan story the task milestone" 'S["issues"]["7"]["milestone"] == 3'

echo; echo "$pass passed, $fail failed"; [[ $fail == 0 ]]
