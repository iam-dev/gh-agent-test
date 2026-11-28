#!/usr/bin/env bash
# shellcheck disable=SC2034  # many variables are only read inside check()'s eval'd condition strings
# Live integration suite for ghtrack. Plan, resources and permissions: tests/LIVE-TEST-PLAN.md.
#
# It CHANGES REAL GITHUB DATA in two disposable repositories and one Projects (v2) board, and merges a PR
# into repo A's default branch. It refuses to start unless every guard below passes.
#
#   GHTRACK_LIVE=1 \
#   GHTRACK_REPO=<owner>/ghtrack-live-a  GHTRACK_REPO_B=<owner>/ghtrack-live-b \
#   GHTRACK_PROJECT_OWNER=<owner>        GHTRACK_PROJECT_NUMBER=<n> \
#   GHTRACK_LIVE_CONFIRM="<owner>/ghtrack-live-a,<owner>/ghtrack-live-b,<owner>/<n>" \
#   tests/run-live.sh                    # run the suite (prints a run id)
#   tests/run-live.sh cleanup <run-id>   # close/remove what that run created (same guards)
set -Eeuo pipefail
shopt -s inherit_errexit
here=$(cd "$(dirname "$0")" && pwd)
GHT="$here/../skills/github-tracker/scripts/ghtrack"
refuse() { echo "run-live: refusing: $*" >&2; exit 2; }
mode=${1:-run}; [[ $mode == run || $mode == cleanup ]] || refuse "usage: run-live.sh [run | cleanup <run-id>]"

# ─────────── guards: nothing that writes to GitHub runs unless all of these pass ───────────
[[ ${GHTRACK_LIVE:-} == 1 ]] || refuse "set GHTRACK_LIVE=1 to opt in (this suite changes real GitHub data)"
A=${GHTRACK_REPO:-} B=${GHTRACK_REPO_B:-} PO=${GHTRACK_PROJECT_OWNER:-} PN=${GHTRACK_PROJECT_NUMBER:-}
[[ -n $A && -n $B && -n $PO && -n $PN ]] \
  || refuse "set GHTRACK_REPO, GHTRACK_REPO_B, GHTRACK_PROJECT_OWNER and GHTRACK_PROJECT_NUMBER explicitly (no defaults, no .ghtrack file)"
[[ ${GHTRACK_LIVE_CONFIRM:-} == "$A,$B,$PO/$PN" ]] \
  || refuse "set GHTRACK_LIVE_CONFIRM=$A,$B,$PO/$PN to confirm that exactly these may be changed"
[[ $A != "$B" ]] || refuse "GHTRACK_REPO and GHTRACK_REPO_B must be different repositories"
for r in "$A" "$B"; do
  [[ ${r##*/} == ghtrack-live* ]] || refuse "$r: disposable repositories must be named ghtrack-live*"
  meta=$(gh api "repos/$r" --jq '"\(.archived) \(.topics|index("ghtrack-disposable") != null)"') || refuse "$r: cannot be read"
  [[ $meta == "false true" ]] || refuse "$r: must be unarchived and carry the repository topic 'ghtrack-disposable'"
  # fail closed: anything but a clean 404 (source present, network error, no access) refuses
  code=$(gh api -i "repos/$r/contents/skills/github-tracker/scripts/ghtrack" 2>/dev/null | head -1 | awk '{print $2}' || true)
  [[ $code == 404 ]] || refuse "$r contains ghtrack's own source, or could not be checked — use a disposable repository"
done
title=$(gh project view "$PN" --owner "$PO" --format json --jq .title) || refuse "board $PO/$PN cannot be read"
[[ $title == ghtrack-live* ]] || refuse "board $PO/$PN is titled '$title'; the test board's title must start with ghtrack-live"
[[ ${GHTRACK_LIVE_GUARDS_ONLY:-} == 1 ]] && { echo "run-live: guards passed for $A, $B, board $PO/$PN"; exit 0; }

# From here on every gh call (ours and ghtrack's) goes through a logging shim.
REAL_GH=$(command -v gh); work=$(mktemp -d "${TMPDIR:-/tmp}/ghtrack-live.XXXXXX"); LIVE_LOG=$work/gh.log; : >"$LIVE_LOG"
export REAL_GH LIVE_LOG PATH="$here/live:$PATH"
export GHTRACK_REPO=$A GHTRACK_PROJECT_OWNER=$PO GHTRACK_PROJECT_NUMBER=$PN GHTRACK_QUIET=1
unset GHTRACK_ASSIGNEE GHTRACK_BASE GHTRACK_PAGE_SIZE
cd "$work"   # no .ghtrack file above a fresh temp dir

# ─────────── cleanup <run-id> ───────────
if [[ $mode == cleanup ]]; then
  run=${2:-}; [[ $run =~ ^[0-9]{10}$ ]] || refuse "cleanup needs the 10-digit run id printed by the run"
  for r in "$A" "$B"; do
    # the issues endpoint lists PRs too; PATCH state=closed closes either
    for n in $(gh api "repos/$r/issues?state=open&per_page=100" --paginate --jq ".[]|select(.title|startswith(\"[$run]\"))|.number"); do
      gh api -X PATCH "repos/$r/issues/$n" -f state=closed >/dev/null && echo "closed $r#$n"; done
    for m in $(gh api "repos/$r/milestones?state=all&per_page=100" --paginate --jq ".[]|select(.title|endswith(\"-$run\"))|.number"); do
      gh api -X DELETE "repos/$r/milestones/$m" >/dev/null && echo "deleted milestone $r/$m"; done
    for b in $(gh api "repos/$r/branches?per_page=100" --paginate --jq ".[].name|select(contains(\"$run\"))"); do
      gh api -X DELETE "repos/$r/git/refs/heads/$b" >/dev/null && echo "deleted branch $r:$b"; done
    for l in $(gh api "repos/$r/labels?per_page=100" --paginate --jq ".[].name|select(contains(\"$run\"))"); do
      gh label delete "$l" -R "$r" --yes >/dev/null && echo "deleted label $l in $r"; done
  done
  for id in $(gh project item-list "$PN" --owner "$PO" --limit 1000 --format json --jq ".items[]|select((.content.title // .title)|startswith(\"[$run]\"))|.id"); do
    gh project item-delete "$PN" --owner "$PO" --id "$id" >/dev/null && echo "removed board item $id"; done
  if [[ $(gh api "repos/$A" --jq .has_wiki) == true ]]; then
    for p in $("$GHT" wiki list 2>/dev/null | grep -- "-$run$" || true); do "$GHT" wiki delete "$p" --yes && echo "deleted wiki page $p"; done
  fi
  echo "cleanup of run $run done (the merged commit on $A's default branch and the type:/status: labels stay)"; exit 0
fi

# ─────────── helpers ───────────
run=$(date +%m%d%H%M%S); P="[$run]"; ME=$(gh api user --jq .login)
export GHTRACK_AGENT=live-$run
pass=0 fail=0 FAILS=()
step()  { echo; echo "━━ $*"; }
check() { if eval "$2"; then echo "  ✓ $1"; pass=$((pass+1)); else echo "  ✗ $1"; fail=$((fail+1)); FAILS+=("$1"); fi; }
rc()    { if "$@" >"$work/out.txt" 2>"$work/err.txt"; then echo 0; else echo $?; fi; }
num()   { local u; u=$("$GHT" "$@"); echo "${u##*/}"; }
url()   { echo "https://github.com/${2:-$A}/issues/$1"; }
prurl() { echo "https://github.com/$A/pull/$1"; }
graph() { "$GHT" tree "$1" --json; }
state() { graph "$1" | jq -r .state; }
# board URL KEY → that item's value on the test board (keys as gh prints them: status, type, agent); empty if not on it
board() { gh project item-list "$PN" --owner "$PO" --limit 1000 --format json | jq -r --arg u "$1" --arg k "$2" '.items[]|select(.content.url==$u)|.[$k] // empty'; }
labels() { graph "$1" | jq -r --arg p "$2" '[.labels.nodes[].name|select(startswith($p))]|sort|join(",")'; }
mutations() { grep -cE '^gh (issue (create|edit|close|reopen|comment|delete|develop)|pr (create|edit|merge|close|reopen|ready|comment)|project (create|edit|close|delete|link|unlink|item-add|item-edit|item-delete|item-archive|item-create|field-create|field-delete)|label (create|delete)|api -X (POST|PATCH|PUT|DELETE)|api graphql .*mutation)' "$LIVE_LOG" || true; }
mkbranch() { # name → pushes a branch with one commit from the default branch
  git -C "$work/repo" checkout -q -B "$1" "origin/$base"
  echo "$run $1" >"$work/repo/live-${1//\//-}.txt"; git -C "$work/repo" add -A; git -C "$work/repo" commit -qm "live $run: $1"
  git -C "$work/repo" push -q -u origin "$1"
}
trap 'echo "run-live: aborted at line $LINENO — inspect $work, then: tests/run-live.sh cleanup $run" >&2' ERR
echo "run id $run · repos $A + $B · board $PO/$PN ($title) · token user $ME · log $LIVE_LOG"

# ─────────── R: read-only and setup ───────────
step "R1 doctor + init"
check "R1 doctor passes" '[[ $(rc "$GHT" doctor) == 0 ]]'
"$GHT" init --project "$PN" --owner "$PO" --agent "$GHTRACK_AGENT" >/dev/null 2>&1 || true
check "board has Todo / In Progress / In Review / Done" '"$GHT" project fields | grep "^Status" | grep -q "Todo.*In Progress.*In Review.*Done"'
gh repo clone "$A" "$work/repo" -- -q
if ! git -C "$work/repo" rev-parse HEAD >/dev/null 2>&1; then
  echo "# ghtrack live test repo" >"$work/repo/README.md"; git -C "$work/repo" add README.md
  git -C "$work/repo" commit -qm "chore: initial commit"; git -C "$work/repo" push -q -u origin HEAD:main
fi
git -C "$work/repo" fetch -q origin; base=$(gh api "repos/$A" --jq .default_branch); export GHTRACK_BASE=$base
r=$(GHTRACK_QUIET=0 rc "$GHT" sync --dry-run)
check "R3 sync --dry-run runs on the real API" '[[ $r == 0 ]] && grep -q "sync complete" "$work/err.txt"'

# ─────────── L: lifecycle in repo A ───────────
step "L1 plan: milestone → task → 2 stories"
printf '{"milestone":{"title":"live-%s"},"tasks":[{"title":"%s Task A","stories":[{"title":"%s Story 1"},{"title":"%s Story 2"}]}]}' \
  "$run" "$P" "$P" "$P" >"$work/plan.json"
out=$("$GHT" plan "$work/plan.json")
task=$(awk '/^task #/{print substr($2,2)}' <<<"$out"); s1=$(awk '/story #/{print substr($2,2)}' <<<"$out" | sed -n 1p); s2=$(awk '/story #/{print substr($2,2)}' <<<"$out" | sed -n 2p)
check "task has 2 sub-issues" '[[ $(graph "$task" | jq .subIssuesSummary.total) == 2 ]]'
check "stories carry the milestone" '[[ $(graph "$s1" | jq -r .milestone.title) == "live-$run" && $(graph "$s2" | jq -r .milestone.title) == "live-$run" ]]'
check "stories on the board: Todo, Type=Story" '[[ $(board "$(url "$s1")" status) == Todo && $(board "$(url "$s1")" type) == Story ]]'
check "R2 issue graph has parent and stateReason fields" 'graph "$s1" | jq -e ".parent.number == $task" >/dev/null && graph "$task" | jq -e ".subIssues.nodes[0]|has(\"stateReason\")" >/dev/null'

step "L2 agent start --branch"
br=$(cd "$work/repo" && "$GHT" agent start "$s1" --branch)
check "linked branch exists on GitHub" 'gh api "repos/$A/git/ref/heads/$br" >/dev/null 2>&1'
check "R5 'gh issue develop --list' prints the branch first" 'gh issue develop "$s1" --list -R "$A" | awk "{print \$1}" | grep -qxF "$br"'
check "story In Progress, Agent field, agent label" '[[ $(board "$(url "$s1")" status) == "In Progress" && $(board "$(url "$s1")" agent) == "$GHTRACK_AGENT" && $(labels "$s1" agent:) == "agent:$GHTRACK_AGENT" ]]'
check "parent task In Progress" '[[ $(board "$(url "$task")" status) == "In Progress" ]]'
git -C "$work/repo" fetch -q origin; git -C "$work/repo" checkout -q -B "$br" "origin/$br"
echo "hello $run" >"$work/repo/hello-$run.txt"; git -C "$work/repo" add -A; git -C "$work/repo" commit -qm "feat: hello ($P)"; git -C "$work/repo" push -q origin "$br"

step "L3 pr create closing both stories"
pr=$("$GHT" pr create --issues "$s1,$s2" --head "$br" --body "live $run"); prn=${pr##*/}
body=$(gh pr view "$prn" -R "$A" --json body --jq .body)
check "body: Closes both stories, Part of the task" '[[ $body == *"Closes #$s1"* && $body == *"Closes #$s2"* && $body == *"Part of #$task"* ]]'
check "PR inherits the milestone" '[[ $(gh pr view "$prn" -R "$A" --json milestone --jq .milestone.title) == "live-$run" ]]'
check "PR and stories In Review" '[[ $(board "$(prurl "$prn")" status) == "In Review" && $(board "$(url "$s1")" status) == "In Review" ]]'

step "L4 pr merge (confirmed merge, roll-up)"
r=$(rc "$GHT" pr merge "$prn")
check "pr merge exits 0" '[[ $r == 0 ]]'
check "PR is MERGED on GitHub" '[[ $(gh pr view "$prn" -R "$A" --json state --jq .state) == MERGED ]]'
check "stories closed and Done" '[[ $(state "$s1") == CLOSED && $(state "$s2") == CLOSED && $(board "$(url "$s2")" status) == Done ]]'
check "task auto-closed by the roll-up" '[[ $(state "$task") == CLOSED ]] && gh api "repos/$A/issues/$task/comments" --jq ".[].body" | grep -q "event=rollup"'
check "R6 closed_by is the token account" '[[ $(gh api "repos/$A/issues/$task" --jq .closed_by.login) == "$ME" ]]'

step "L5 reopen a story → auto-closed task reopens; close it → task closes again"
"$GHT" issue reopen "$s1" >/dev/null 2>&1
check "task reopened and In Progress" '[[ $(state "$task") == OPEN && $(board "$(url "$task")" status) == "In Progress" ]]'
"$GHT" issue close "$s1" >/dev/null 2>&1
check "task closed again by roll-up" '[[ $(state "$task") == CLOSED ]]'

step "L6 a task closed outside the roll-up is not reopened"
t2=$(num task create --title "$P Closed outside roll-up"); c2=$(num story create --title "$P Its story" --parent "$t2")
gh issue close "$t2" -R "$A" >/dev/null; "$GHT" issue close "$c2" >/dev/null 2>&1
r=$(rc "$GHT" issue reopen "$c2")
check "task stays closed, with a warning naming it" '[[ $r == 0 && $(state "$t2") == CLOSED ]] && grep -q "#$t2" "$work/err.txt"'

step "L7 all sub-issues closed as not planned → task stays open"
t3=$(num task create --title "$P Abandoned task"); c3=$(num story create --title "$P Dropped story" --parent "$t3")
"$GHT" issue close "$c3" --reason "not planned" >/dev/null 2>&1
check "stateReason NOT_PLANNED is read" '[[ $(graph "$t3" | jq -r ".subIssues.nodes[0].stateReason") == NOT_PLANNED ]]'
check "task stays open" '[[ $(state "$t3") == OPEN ]]'

step "L8 an open PR for the task itself blocks auto-close"
t4=$(num task create --title "$P Task with its own PR"); c4=$(num story create --title "$P Story of t4" --parent "$t4")
mkbranch "live-$run-t4"; p4=$(num pr create --issues "$t4" --head "live-$run-t4")
"$GHT" issue close "$c4" >/dev/null 2>&1
check "task stays open while its PR is open" '[[ $(state "$t4") == OPEN ]]'

step "L9 two PRs for one story: close / close / reopen"
z=$(num story create --title "$P Story with two PRs")
mkbranch "live-$run-za"; pa=$(num pr create --issues "$z" --head "live-$run-za")
mkbranch "live-$run-zb"; pb=$(num pr create --issues "$z" --head "live-$run-zb")
"$GHT" pr close "$pa" >/dev/null 2>&1
check "closed PR Done; story stays In Review (other PR open)" '[[ $(board "$(prurl "$pa")" status) == Done && $(board "$(url "$z")" status) == "In Review" ]]'
"$GHT" pr close "$pb" >/dev/null 2>&1
check "no open PR left → story In Progress" '[[ $(board "$(url "$z")" status) == "In Progress" ]]'
"$GHT" pr reopen "$pa" >/dev/null 2>&1
check "reopened PR and its story In Review" '[[ $(board "$(prurl "$pa")" status) == "In Review" && $(board "$(url "$z")" status) == "In Review" ]]'

step "L10 board lookup, archive, remove"
un=$(gh issue create -R "$A" --title "$P Never on the board" --body "live $run"); un=${un##*/}
r=$(rc "$GHT" project archive "$un")
check "archive of an untracked issue: exit 0, no item-add call" '[[ $r == 0 ]] && ! grep -Eq "item-add .*--url $(url "$un")( |$)" "$LIVE_LOG"'
y=$(num story create --title "$P Archive me")
"$GHT" project archive "$y" >/dev/null 2>&1
check "archived item leaves the board view" '[[ -z $(board "$(url "$y")" status) ]]'
"$GHT" project remove "$y" >/dev/null 2>&1
check "removed item is off the project" '[[ $(graph "$y" | jq --argjson n "$PN" "[.projectItems.nodes[]|select(.project.number==\$n)]|length") == 0 ]]'

step "L11 type change, field-delete guard, handoff"
w=$(num story create --title "$P Actually a bug")
"$GHT" issue edit "$w" --type bug >/dev/null 2>&1
check "one type label, Type field Bug" '[[ $(labels "$w" type:) == type:bug && $(board "$(url "$w")" type) == Bug ]]'
before=$(mutations); r=$(rc "$GHT" project field-delete Agent)
check "field-delete without --yes refused, nothing changed" '[[ $r != 0 && $(mutations) == "$before" ]]'
h=$(num story create --title "$P Hand me off"); "$GHT" agent start "$h" >/dev/null 2>&1
GHTRACK_AGENT=live-coordinator "$GHT" agent handoff "$h" "live-other-$run" >/dev/null 2>&1
check "handoff: only the new owner's label, Agent field updated" '[[ $(labels "$h" agent:) == "agent:live-other-$run" && $(board "$(url "$h")" agent) == "live-other-$run" ]]'

# ─────────── X: cross-repository (A and B) ───────────
step "X setup: an issue number that exists in both A and B"
bn=$(gh issue create -R "$B" --title "$P B story" --body "live $run"); bn=${bn##*/}
for _ in $(seq 1 40); do gh api "repos/$A/issues/$bn" >/dev/null 2>&1 && break; gh issue create -R "$A" --title "$P filler" --body x >/dev/null; done
am=$(gh api "repos/$A/issues/$bn" --jq '.milestone.title // ""')
tx=$(num task create --title "$P Cross-repo task" --milestone "live-$run")

step "X1 link B#$bn under an A task (B lacks the milestone)"
r=$(rc "$GHT" link --parent "$tx" "$B#$bn")
check "link succeeds and warns about the milestone" '[[ $r == 0 ]] && grep -q "could not set milestone" "$work/err.txt"'
check "B#$bn's parent is the A task" '[[ $(graph "$B#$bn" | jq -r .parent.url) == "$(url "$tx")" ]]'
check "tree shows B#$bn with its repo" '"$GHT" tree "$tx" | grep -qF "$B#$bn"'

step "X2 sync: failure counted, then fixed once B has the milestone"
r=$(GHTRACK_QUIET=0 rc "$GHT" sync)
check "sync exits 1 and reports the failed item" '[[ $r != 0 ]] && grep -q "failed item" "$work/err.txt" && grep -q "$B#$bn" "$work/err.txt"'
gh api -X POST "repos/$B/milestones" -f "title=live-$run" >/dev/null
r=$(GHTRACK_QUIET=0 rc "$GHT" sync)
check "sync then exits 0 and sets B#$bn's milestone" '[[ $r == 0 && $(graph "$B#$bn" | jq -r .milestone.title) == "live-$run" ]]'
check "A#$bn (same number) untouched" '[[ $(gh api "repos/$A/issues/$bn" --jq ".milestone.title // \"\"") == "$am" ]]'

step "X3 milestone number resolved in the issue's repo"
bm=$(gh api -X POST "repos/$B/milestones" -f "title=b-only-$run" --jq .number)
"$GHT" issue edit "$B#$bn" --milestone "$bm" >/dev/null 2>&1
check "B#$bn gets B's milestone #$bm" '[[ $(graph "$B#$bn" | jq -r .milestone.title) == "b-only-$run" ]]'

step "X4 A story under a B task: PR body qualifies the parent"
tb=$(gh issue create -R "$B" --title "$P B task" --body x); tb=${tb##*/}
sa=$(num story create --title "$P A story under B task" --parent "$B#$tb")
mkbranch "live-$run-x4"; px=$(num pr create --issues "$sa" --head "live-$run-x4")
check "PR body says Part of $B#$tb" 'gh pr view "$px" -R "$A" --json body --jq .body | grep -qF "Part of $B#$tb"'

# ─────────── D / P: dry run and pagination ───────────
step "D sync --dry-run makes zero changes"
ds=$(num story create --title "$P Lost its milestone" --parent "$tx"); "$GHT" issue edit "$ds" --remove-milestone >/dev/null 2>&1
before=$(mutations); r=$(GHTRACK_QUIET=0 rc "$GHT" sync --dry-run)
check "dry run reports the pending fix" '[[ $r == 0 ]] && grep -q "#$ds has no milestone" "$work/err.txt"'
check "dry run made zero mutation calls" '[[ $(mutations) == "$before" ]]'
"$GHT" sync >/dev/null 2>&1 || true
check "control: the real sync changes things and fixes it" '[[ $(mutations) -gt "$before" && $(graph "$ds" | jq -r .milestone.title) == "live-$run" ]]'

step "P pagination: page size 2 sees the same issues as page size 100"
c100=$(GHTRACK_QUIET=0 "$GHT" sync --dry-run 2>&1 | grep -o "sync complete: [0-9]* issues" || true)
c2=$(GHTRACK_PAGE_SIZE=2 GHTRACK_QUIET=0 "$GHT" sync --dry-run 2>&1 | grep -o "sync complete: [0-9]* issues" || true)
check "same count across pages ($c100)" '[[ -n $c100 && $c2 == "$c100" && ${c100//[^0-9]/} -gt 2 ]]'

# ─────────── F: failure propagation ───────────
step "F failures are reported, not hidden"
r=$(rc "$GHT" link --parent "$t3" "$c4")
check "F1 link to a second parent: exit 1, names the current one, nothing moved" '[[ $r != 0 && $(graph "$c4" | jq -r .parent.number) == "$t4" ]] && grep -q "#$t4" "$work/err.txt"'
r=$(rc "$GHT" pr merge "$pb")
check "F2 merge of a closed PR: exit 1, its story stays open" '[[ $r == 1 && $(state "$z") == OPEN ]]'
before=$(mutations); r=$(rc "$GHT" issue edit 999999 --type bug)
check "F3 edit of a missing issue: non-zero, no change made" '[[ $r != 0 && $(mutations) == "$before" ]]'
r=$(rc "$GHT" project set "$z" --status "No such column")
check "F4 unknown status is reported" 'grep -q "no option" "$work/err.txt"'

# ─────────── W: wiki (skipped if the wiki is not initialised) ───────────
step "W wiki"
if "$GHT" wiki list >/dev/null 2>&1; then
  "$GHT" wiki write "Other-$run" --body "plain" >/dev/null
  r=$(rc "$GHT" wiki write "O[t]her-$run" --body "bracket")
  wd="${XDG_CACHE_HOME:-$HOME/.cache}/ghtrack/wiki/${A//\//__}"
  check "literal page name: commit holds only that page" '[[ $r == 0 && $(git -C "$wd" show --name-only --format= HEAD) == "O[t]her-$run.md" ]]'
  check "both pages read back" '[[ $("$GHT" wiki read "Other-$run") == plain && $("$GHT" wiki read "O[t]her-$run") == bracket ]]'
  r=$(rc "$GHT" wiki write "../escape-$run" --body x)
  check "page name outside the wiki refused" '[[ $r != 0 ]]'
else echo "  • wiki not initialised in $A — skipped (create the first page in the web UI to include it)"; fi

# ─────────── summary ───────────
trap - ERR
echo; echo "run $run: $pass passed, $fail failed  ·  gh calls: $(grep -c '^gh ' "$LIVE_LOG"), mutations: $(mutations)  ·  log: $LIVE_LOG"
for f in "${FAILS[@]}"; do echo "  ✗ $f"; done
echo "cleanup: GHTRACK_LIVE=1 … tests/run-live.sh cleanup $run"
[[ $fail == 0 ]]
