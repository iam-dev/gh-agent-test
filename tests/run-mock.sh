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
if "$GHTRACK" link --parent 1 7 2>/dev/null >/dev/null; then relink=0; else relink=1; fi
check "relink without --replace fails" '[[ $relink == 1 ]]'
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

# ───────────── v0.1.1 regression tests ─────────────
rc() { if "$@" >"$tmp/out.txt" 2>"$tmp/err.txt"; then echo 0; else echo $?; fi; }
num() { local u; u=$("$GHTRACK" "$@" 2>/dev/null); echo "${u##*/}"; }

echo "agent start --branch when branch creation fails"
b=$(num story create --title "Branch fails")
r=$(MOCK_FAIL_DEVELOP=1 rc "$GHTRACK" agent start "$b" --branch)
check "exits non-zero" '[[ $r != 0 ]]'
check "prints no branch name" '! grep -q "agent/" "$tmp/out.txt"'
pc "start comment does not claim a branch" '"event=start" in S["comments"]["'"$b"'"][-1] and "branch" not in S["comments"]["'"$b"'"][-1]'
r=$(rc "$GHTRACK" agent start "$b" --branch)
check "succeeds and prints branch when creation works" '[[ $r == 0 ]] && grep -q "agent/agent-1/$b-branch-fails" "$tmp/out.txt"'

echo "pr merge when the PR is queued, not merged"
q=$(num story create --title "Queued story")
p=$(num pr create --issues "$q" --head agent/x/q)
r=$(MOCK_MERGE_QUEUE=1 rc "$GHTRACK" pr merge "$p")
check "exits non-zero" '[[ $r != 0 ]]'
check "explains the PR is not merged" 'grep -qi "not merged" "$tmp/err.txt"'
pc "linked issue stays OPEN" 'S["issues"]["'"$q"'"]["state"] == "OPEN"'
pc "linked issue not moved to Done" 'S["items"]["https://github.com/o/r/issues/'"$q"'"].get("F_STATUS") != "o_done"'

echo "wiki page names cannot escape the wiki directory"
export XDG_CACHE_HOME="$tmp/cache"
wd="$XDG_CACHE_HOME/ghtrack/wiki/o__r"
git init -q --bare "$tmp/wiki-remote.git"
git clone -q "$tmp/wiki-remote.git" "$wd" 2>/dev/null
git -C "$wd" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init && git -C "$wd" push -q origin HEAD 2>/dev/null
echo "secret" >"$XDG_CACHE_HOME/ghtrack/secret.md"
r=$(rc "$GHTRACK" wiki read "../../secret")
check "read ../../secret rejected" '[[ $r != 0 ]] && ! grep -q secret "$tmp/out.txt"'
r=$(rc "$GHTRACK" wiki write "../../pwned" --body x)
check "write ../../pwned rejected, nothing written" '[[ $r != 0 ]] && [[ ! -e $XDG_CACHE_HOME/ghtrack/pwned.md ]]'
r=$(rc "$GHTRACK" wiki write "/tmp/abs" --body x)
check "absolute page name rejected" '[[ $r != 0 ]]'
r=$(rc "$GHTRACK" wiki write ".git/config" --body x)
check ".git page name rejected" '[[ $r != 0 ]]'
r=$(rc "$GHTRACK" wiki write "Design Notes" --body "hello")
check "normal page written and pushed" '[[ $r == 0 ]] && git --git-dir="$tmp/wiki-remote.git" show HEAD:Design-Notes.md | grep -q hello'
r=$(rc "$GHTRACK" wiki read "Design Notes")
check "normal page readable" '[[ $r == 0 ]] && grep -q hello "$tmp/out.txt"'

echo "wiki mutations stop when sync fails"
git -C "$wd" remote set-url origin "$tmp/missing-remote.git"
before=$(git -C "$wd" rev-parse HEAD)
r=$(rc "$GHTRACK" wiki write "Offline" --body x)
check "write exits non-zero" '[[ $r != 0 ]]'
check "no local commit made" '[[ $(git -C "$wd" rev-parse HEAD) == "$before" ]] && [[ ! -e $wd/Offline.md ]]'
git -C "$wd" remote set-url origin "$tmp/wiki-remote.git"

echo "temporary files go through mktemp"
export TMPDIR="$tmp/tmpdir"; mkdir -p "$TMPDIR"
t1=$(num task create --title "Temp A"); t2=$(num task create --title "Temp B"); c=$(num story create --title "Temp child")
"$GHTRACK" link --parent "$t1" "$c" >/dev/null 2>&1
MOCK_STDERR_LOG="$tmp/stderr.log" rc "$GHTRACK" link --parent "$t1" "$c" >/dev/null
check "sub-issue error capture is under \$TMPDIR" 'grep -q "^$TMPDIR/" "$tmp/stderr.log" && ! grep -q "^/tmp/ghtrack.err" "$tmp/stderr.log"'
check "no temp files left behind" '[[ -z $(ls -A "$TMPDIR") ]]'
unset TMPDIR

echo "linking a child that already has a different parent"
"$GHTRACK" milestone create "v0.4" >/dev/null; "$GHTRACK" issue edit "$t2" --milestone v0.4 >/dev/null
r=$(rc "$GHTRACK" link --parent "$t2" "$c")
check "exits non-zero" '[[ $r != 0 ]]'
check "names the existing parent" 'grep -q "#$t1" "$tmp/err.txt"'
pc "parent unchanged" 'S["issues"]["'"$c"'"]["parent"] == '"$t1"
pc "milestone not inherited from the requested parent" 'S["issues"]["'"$c"'"]["milestone"] is None'
r=$(rc "$GHTRACK" link --parent "$t1" "$c")
check "relinking to the same parent succeeds" '[[ $r == 0 ]]'

echo "doctor checks for the project write scope"
r=$(MOCK_SCOPES="repo, read:project" rc "$GHTRACK" doctor)
check "read:project only → fails" '[[ $r != 0 ]] && grep -q "lacks the .project. scope" "$tmp/out.txt"'
r=$(MOCK_SCOPES="repo, project" rc "$GHTRACK" doctor)
check "project scope → passes" '[[ $r == 0 ]] && ! grep -q "lacks" "$tmp/out.txt"'

# ───────────── PR #1 review follow-ups (GH-01 … GH-05) ─────────────
echo "GH-01 wiki refuses symlinked destinations"
echo "outside" >"$XDG_CACHE_HOME/ghtrack/outside.md"; mkdir -p "$tmp/outdir"
ln -s ../../outside.md "$wd/Linked.md"; ln -s "$tmp/outdir" "$wd/ext"
r=$(rc "$GHTRACK" wiki read Linked)
check "read through symlinked file rejected" '[[ $r != 0 ]] && ! grep -q outside "$tmp/out.txt"'
r=$(rc "$GHTRACK" wiki write Linked --body pwned)
check "write through symlinked file rejected" '[[ $r != 0 ]] && [[ $(cat "$XDG_CACHE_HOME/ghtrack/outside.md") == outside ]]'
r=$(rc "$GHTRACK" wiki write ext/Page --body pwned)
check "write through symlinked directory rejected" '[[ $r != 0 ]] && [[ ! -e $tmp/outdir/Page.md ]]'
rm -f "$wd/Linked.md" "$wd/ext"

echo "GH-02 wiki page names are literal paths, not git pathspecs"
echo untracked >"$wd/Other.md"
r=$(rc "$GHTRACK" wiki write "O[t]her" --body x)
check "write commits only the requested page" '[[ $r == 0 ]] && [[ $(git -C "$wd" show --name-only --format= HEAD) == "O[t]her.md" ]]'
rm -f "$wd/Other.md"
(cd "$wd" && echo kept >Other.md && git add Other.md && git -c user.name=t -c user.email=t@t commit -q -m other && git push -q origin HEAD 2>/dev/null)
r=$(rc "$GHTRACK" wiki delete "O[t]her" --yes)
check "delete removes only the requested page" '[[ $r == 0 ]] && git -C "$wd" cat-file -e HEAD:Other.md && ! git -C "$wd" cat-file -e "HEAD:O[t]her.md" 2>/dev/null'

echo "GH-03 pr merge: queued, then merged asynchronously, then reconciled"
q2=$(num story create --title "Async merge story")
p2=$(num pr create --issues "$q2" --head agent/x/q2)
r=$(MOCK_MERGE_QUEUE=1 rc "$GHTRACK" pr merge "$p2")
check "queued merge exits 3" '[[ $r == 3 ]]'
python3 -c "import json;S=json.load(open('$MOCK_STATE'));S['prs']['$p2']['state']='MERGED';S['issues']['$q2']['state']='CLOSED';json.dump(S,open('$MOCK_STATE','w'))"
merges=$(grep -c '^gh pr merge' "$MOCK_LOG")
r=$(rc "$GHTRACK" pr merge "$p2")
check "re-run on a merged PR succeeds" '[[ $r == 0 ]]'
check "re-run does not attempt another merge" '[[ $(grep -c "^gh pr merge" "$MOCK_LOG") == "$merges" ]]'
pc "issue and PR reconciled to Done" '(S["items"]["https://github.com/o/r/issues/'"$q2"'"]["F_STATUS"],S["items"]["https://github.com/o/r/pull/'"$p2"'"]["F_STATUS"]) == ("o_done","o_done")'
q3=$(num story create --title "Rejected PR story"); p3=$(num pr create --issues "$q3" --head agent/x/q3)
python3 -c "import json;S=json.load(open('$MOCK_STATE'));S['prs']['$p3']['state']='CLOSED';json.dump(S,open('$MOCK_STATE','w'))"
r=$(rc "$GHTRACK" pr merge "$p3")
check "closed-unmerged PR fails with a different code" '[[ $r != 0 && $r != 3 ]]'
pc "its issue stays open" 'S["issues"]["'"$q3"'"]["state"] == "OPEN"'

echo "GH-04 branch created but local checkout fails"
git init -q "$tmp/work"
b2=$(num story create --title "Checkout fails")
r=$(cd "$tmp/work" && MOCK_FAIL_CHECKOUT=1 rc "$GHTRACK" agent start "$b2" --branch)
check "exits non-zero" '[[ $r != 0 ]]'
check "prints the branch that exists" 'grep -q "agent/agent-1/$b2-checkout-fails" "$tmp/out.txt"'
check "error says checkout failed" 'grep -qi "checkout" "$tmp/err.txt"'
pc "start comment names the branch" '"agent/agent-1/'"$b2"'-checkout-fails" in S["comments"]["'"$b2"'"][-1]'

echo "GH-05 temp file removed when the parent lookup also fails"
export TMPDIR="$tmp/tmpdir2"; mkdir -p "$TMPDIR"
r=$(MOCK_FAIL_GRAPHQL=1 rc "$GHTRACK" link --parent "$t2" "$c")
check "exits non-zero" '[[ $r != 0 ]]'
check "no temp files left behind" '[[ -z $(ls -A "$TMPDIR") ]]'
unset TMPDIR

# ───────────── v0.1.2 ─────────────
# py 'python statements' — edit the mock state directly (S); add(S, key, title, labels, parent) injects an issue.
cat >"$tmp/inj.py" <<'PY'
def add(S, k, title, labels, parent=None):
    n = int(k.split("#")[-1])
    S["issues"][k] = {"number": n, "key": k, "title": title, "body": "", "state": "OPEN", "labels": labels,
                      "milestone": None, "subs": [], "parent": parent, "assignees": []}
    if parent is not None: S["issues"][str(parent)]["subs"].append(int(k) if "#" not in k else k)
def local(S):
    n = S["next"]; S["next"] += 1; return str(n)
PY
py() { python3 -c "import json,sys;sys.path.insert(0,'$tmp');from inj import *;S=json.load(open('$MOCK_STATE'));$1;json.dump(S,open('$MOCK_STATE','w'))"; }
# mutations <log> → number of gh calls that change GitHub state
mutations() { grep -cE '^gh (issue (create|edit|close|reopen|comment|delete|develop)|pr (create|edit|merge|close|reopen|ready|comment)|project (create|edit|close|delete|link|unlink|item-add|item-edit|item-delete|item-archive|item-create|field-create|field-delete)|label create|api -X (POST|PATCH|PUT|DELETE)|api graphql .*mutation)' "$1" || true; }

echo "GH-07 failures inside \$(...) stop plan"
cat >plan2.json <<'J'
{"tasks":[{"title":"Plan task","stories":[{"title":"Plan story"}]}]}
J
before=$(st 'len(S["issues"])')
r=$(MOCK_FAIL_ITEM_ADD=1 rc "$GHTRACK" plan plan2.json)
check "plan exits non-zero when adding to the board fails" '[[ $r != 0 ]]'
check "plan stops after the failed step (no story created)" '[[ $(st "len(S[\"issues\"])") == $((before+1)) ]]'

echo "GH-11 cross-repo: sync edits the child in its own repo"
T=$(num task create --title "Cross task"); "$GHTRACK" milestone create "v0.5" >/dev/null; "$GHTRACK" issue edit "$T" --milestone v0.5 >/dev/null
L=$(num story create --title "Local namesake")
py "add(S, 'x/y#$L', 'Foreign story', ['type:story'], parent=$T)"
GHTRACK_QUIET=0 "$GHTRACK" sync >/dev/null 2>"$tmp/sync2.txt" || true
pc "local issue with the same number untouched" 'S["issues"]["'"$L"'"]["milestone"] is None'
check "milestone set on x/y#$L" 'grep -q "^gh issue edit $L -R x/y --milestone v0.5" "$MOCK_LOG"'
py "S['issues']['x/y#$L']['milestone']=None"
r=$(MOCK_FAIL_EDIT_FOREIGN=1 GHTRACK_QUIET=0 rc "$GHTRACK" sync)
check "sync reports a failed item and exits non-zero" '[[ $r != 0 ]] && grep -q "1 failed" "$tmp/err.txt"'

echo "GH-07 audit: lookups whose failure used to be skipped"
ca=$(num story create --title "Close me"); pca=$(num pr create --issues "$ca" --head agent/x/ca)
r=$(MOCK_FAIL_PR_GRAPHQL=1 rc "$GHTRACK" pr close "$pca")
check "pr close fails when its linked issues can't be read" '[[ $r != 0 ]]'
pcb=$(num pr create --issues "$ca" --head agent/x/cb)
r=$(MOCK_FAIL_PR_GRAPHQL=1 rc "$GHTRACK" pr ready "$pcb")
check "pr ready fails when its linked issues can't be read" '[[ $r != 0 ]]'
r=$(MOCK_FAIL_GRAPHQL=1 rc "$GHTRACK" issue edit "$ca" --type task)
check "issue edit --type fails when the current labels can't be read" '[[ $r != 0 ]]'
pc "and changes no labels" '"type:task" not in S["issues"]["'"$ca"'"]["labels"]'
cat >plan3.json <<'J'
{"milestone":{"title":"v0.1"},"tasks":[]}
J
posts=$(grep -c "api -X POST repos/o/r/milestones" "$MOCK_LOG" || true)
r=$(MOCK_FAIL_MILESTONE_LIST=1 rc "$GHTRACK" plan plan3.json)
check "plan fails when milestones can't be listed" '[[ $r != 0 ]]'
check "and does not create a duplicate milestone" '[[ $(grep -c "api -X POST repos/o/r/milestones" "$MOCK_LOG" || true) == "$posts" ]]'
r=$(MOCK_FAIL_FIELD=F_AGENT rc "$GHTRACK" agent start "$ca")
check "a failed Agent field update is reported, not swallowed" 'grep -q "could not set the Agent field" "$tmp/err.txt"'

echo "GH-11 cross-repo: PR body qualifies a parent in another repo"
F=$(st 'S["next"]'); py "add(S, 'x/y#$F', 'Foreign task', ['type:task'])"
Z=$(num story create --title "Story under foreign task")
py "S['issues']['$Z']['parent']='x/y#$F'; S['issues']['x/y#$F']['subs'].append($Z)"
pz=$(num pr create --issues "$Z" --head agent/x/z)
pc "body says Part of x/y#$F" '"Part of x/y#'"$F"'" in S["prs"]["'"$pz"'"]["body"] and "Part of #'"$F"'" not in S["prs"]["'"$pz"'"]["body"]'

echo "GH-11 cross-repo: link keeps the link when the child's repo lacks the milestone"
K=$(st 'S["next"]'); py "add(S, 'x/y#$K', 'Foreign child', ['type:story'])"
r=$(MOCK_FAIL_EDIT_FOREIGN=1 rc "$GHTRACK" link --parent "$T" "x/y#$K")
check "link succeeds" '[[ $r == 0 ]]'
pc "child linked under the task" 'S["issues"]["x/y#'"$K"'"]["parent"] == '"$T"
check "warns that the milestone was not set" 'grep -q "could not set milestone" "$tmp/err.txt"'

echo "GH-11 same issue and milestone numbers in two repos"
py "S['xmilestones']={'1':{'number':1,'title':'xy-one','state':'open'}}"
"$GHTRACK" issue edit "x/y#$L" --milestone 1 >/dev/null 2>&1
check "issue edit: milestone number resolved in the issue's repo" 'grep -q "^gh issue edit $L -R x/y --milestone xy-one" "$MOCK_LOG"'
pc "local issue with the same number untouched" 'S["issues"]["'"$L"'"]["milestone"] is None'
"$GHTRACK" milestone add 1 "x/y#$K" >/dev/null 2>&1
check "milestone add: number resolved in the issue's repo" 'grep -q "^gh issue edit $K -R x/y --milestone xy-one" "$MOCK_LOG"'
"$GHTRACK" tree "$Z" >"$tmp/treez.txt"
check "tree names a parent in another repo with its repo" 'grep -q "parent:    x/y#$F " "$tmp/treez.txt"'
"$GHTRACK" tree "$T" >"$tmp/treet.txt"
check "tree names sub-issues in another repo with their repo" 'grep -q "x/y#$L Foreign story" "$tmp/treet.txt" && ! grep -qE "○ #$L Foreign" "$tmp/treet.txt"'
"$GHTRACK" issue edit "x/y#$K" --type bug >/dev/null 2>&1
check "type labels are created in the issue's own repo" 'grep -q "^gh label create type:bug -R x/y" "$MOCK_LOG"'

echo "GH-16 changing type replaces the old type label"
y=$(num story create --title "Actually a bug")
"$GHTRACK" issue edit "$y" --type bug >/dev/null 2>&1
pc "only type:bug remains" '[l for l in S["issues"]["'"$y"'"]["labels"] if l.startswith("type:")] == ["type:bug"]'
r=$(rc "$GHTRACK" issue edit "$y" --type epic)
check "unknown type rejected" '[[ $r != 0 ]]'

before=$(mutations "$MOCK_LOG"); r=$(rc "$GHTRACK" issue edit 9999 --type bug)
check "editing a missing issue fails before any write call" '[[ $r != 0 && $(mutations "$MOCK_LOG") == "$before" ]]'

echo "GH-12 project remove/archive never add an item"
u=$(st 'S["next"]'); py "add(S, '$u', 'Never tracked', [])"; S_next=$((u+1)); py "S['next']=$S_next"
r=$(rc "$GHTRACK" project archive "$u")
check "archive of an untracked issue succeeds" '[[ $r == 0 ]]'
pc "and does not put it on the board" '"https://github.com/o/r/issues/'"$u"'" not in S["items"]'
r=$(rc "$GHTRACK" project remove "$u")
check "remove/archive of an untracked issue made no item-add call" '! grep -Eq "item-add .*--url https://github.com/o/r/issues/$u( |\$)" "$MOCK_LOG"'
"$GHTRACK" project archive "$y" >/dev/null 2>&1
pc "archive of a tracked issue still works" 'S["items"]["https://github.com/o/r/issues/'"$y"'"].get("archived") is True'

echo "GH-18 sync fails when the PR list cannot be read"
r=$(MOCK_FAIL_PR_LIST=1 rc "$GHTRACK" sync)
check "exits non-zero" '[[ $r != 0 ]]'
check "sync reads issues with pagination, not a capped list" 'grep -q "^gh api repos/o/r/issues?state=all.*--paginate" "$MOCK_LOG" && ! grep -q "^gh issue list -R o/r --state all --limit 1000" "$MOCK_LOG"'

echo "GH-10 reopening a child reopens an auto-closed parent"
"$GHTRACK" issue reopen 4 >/dev/null 2>&1
pc "auto-closed task #1 reopened, In Progress" '(S["issues"]["1"]["state"], S["items"]["https://github.com/o/r/issues/1"]["F_STATUS"]) == ("OPEN","o_prog")'
H=$(num task create --title "Human-closed task"); h=$(num story create --title "Child of human-closed" --parent "$H")
"$GHTRACK" issue close "$H" >/dev/null 2>&1; "$GHTRACK" issue close "$h" >/dev/null 2>&1
r=$(rc "$GHTRACK" issue reopen "$h")
pc "deliberately closed parent stays closed" 'S["issues"]["'"$H"'"]["state"] == "CLOSED"'
check "and the reopen warns about it" '[[ $r == 0 ]] && grep -q "#$H" "$tmp/err.txt"'
GHTRACK_QUIET=0 "$GHTRACK" sync >/dev/null 2>"$tmp/sync3.txt" || true
check "sync flags a closed task with open sub-issues" 'grep -q "task #$H is closed but has open sub-issues" "$tmp/sync3.txt"'

echo "GH-15 PR close/reopen keep PR and issue board state consistent"
py "[f['options'].append({'id':'o_review','name':'In Review'}) for f in S['fields'] if f['id']=='F_STATUS']"
zz=$(num story create --title "Two PRs")
pa=$(num pr create --issues "$zz" --head agent/x/a); pb=$(num pr create --issues "$zz" --head agent/x/b)
"$GHTRACK" pr close "$pa" >/dev/null 2>&1
pc "closed PR is Done on the board" 'S["items"]["https://github.com/o/r/pull/'"$pa"'"]["F_STATUS"] == "o_done"'
pc "issue stays In Review while another PR is open" 'S["items"]["https://github.com/o/r/issues/'"$zz"'"]["F_STATUS"] == "o_review"'
"$GHTRACK" pr close "$pb" >/dev/null 2>&1
pc "issue back to In Progress once no PR is open" 'S["items"]["https://github.com/o/r/issues/'"$zz"'"]["F_STATUS"] == "o_prog"'
"$GHTRACK" pr reopen "$pa" >/dev/null 2>&1
pc "reopened PR and its issue are In Review" '(S["items"]["https://github.com/o/r/pull/'"$pa"'"]["F_STATUS"], S["items"]["https://github.com/o/r/issues/'"$zz"'"]["F_STATUS"]) == ("o_review","o_review")'

echo "auto-close only completed tasks"
B=$(num bug create --title "Bug with a sub-issue"); bs=$(num story create --title "Bug sub" --parent "$B")
"$GHTRACK" issue close "$bs" >/dev/null 2>&1
pc "non-task parent stays open" 'S["issues"]["'"$B"'"]["state"] == "OPEN"'
P2=$(num task create --title "Task with own PR"); ps=$(num story create --title "Sub" --parent "$P2")
"$GHTRACK" pr create --issues "$P2" --head agent/x/p2 >/dev/null 2>&1
"$GHTRACK" issue close "$ps" >/dev/null 2>&1
pc "task with an open PR stays open" 'S["issues"]["'"$P2"'"]["state"] == "OPEN"'
N2=$(num task create --title "Abandoned task"); ns=$(num story create --title "Dropped" --parent "$N2")
"$GHTRACK" issue close "$ns" --reason "not planned" >/dev/null 2>&1
pc "task whose sub-issues were all not planned stays open" 'S["issues"]["'"$N2"'"]["state"] == "OPEN"'

echo "handoff removes the current owner's label"
ho=$(num story create --title "Handoff me")
"$GHTRACK" agent start "$ho" >/dev/null 2>&1
GHTRACK_AGENT=coordinator "$GHTRACK" agent handoff "$ho" agent-2 >/dev/null 2>&1
pc "only agent:agent-2 remains" '[l for l in S["issues"]["'"$ho"'"]["labels"] if l.startswith("agent:")] == ["agent:agent-2"]'


echo "sync --dry-run changes nothing"
py "S['issues']['7']['milestone']=None"   # story #7 under task #6 (v0.3) needs a fix
before=$(mutations "$MOCK_LOG")
GHTRACK_QUIET=0 "$GHTRACK" sync --dry-run >/dev/null 2>"$tmp/dry.txt" || true
check "dry run reports the pending fix" 'grep -q "o/r#7 has no milestone" "$tmp/dry.txt" && grep -q "(dry run)" "$tmp/dry.txt"'
check "dry run made zero mutation calls" '[[ $(mutations "$MOCK_LOG") == "$before" ]]'
"$GHTRACK" sync >/dev/null 2>&1 || true
check "control: a real sync right after does make changes" '[[ $(mutations "$MOCK_LOG") -gt "$before" ]]'
py "S['issues']['7']['milestone']=None"

echo "sync pagination"
typed=$(st 'len([i for k,i in S["issues"].items() if "#" not in k and any(l.startswith("type:") for l in i["labels"])])')
MOCK_PAGE_SIZE=3 GHTRACK_QUIET=0 "$GHTRACK" sync --dry-run >/dev/null 2>"$tmp/pages.txt" || true
check "reads every issue across pages ($typed)" 'grep -q "sync complete: $typed issues" "$tmp/pages.txt" && grep -qE "^# paginate: ([2-9]|[1-9][0-9]+) pages: repos/o/r/issues\?" "$MOCK_LOG"'
before=$(mutations "$MOCK_LOG")
r=$(MOCK_PAGE_SIZE=3 MOCK_FAIL_PAGE=2 GHTRACK_QUIET=0 rc "$GHTRACK" sync)
check "a failure on a later page fails sync" '[[ $r != 0 ]] && ! grep -q "sync complete" "$tmp/err.txt"'
check "and nothing was changed from the partial listing" '[[ $(mutations "$MOCK_LOG") == "$before" ]]'

echo "GHTRACK_PAGE_SIZE sets the REST page size"
GHTRACK_PAGE_SIZE=7 "$GHTRACK" sync --dry-run >/dev/null 2>&1 || true
check "listing requests use per_page=7" 'grep -q "^gh api repos/o/r/issues?state=all&per_page=7 " "$MOCK_LOG"'
r=$(GHTRACK_PAGE_SIZE=0 rc "$GHTRACK" sync --dry-run)
check "out-of-range page size rejected" '[[ $r != 0 ]] && grep -q "GHTRACK_PAGE_SIZE" "$tmp/err.txt"'

echo "auto-close provenance: a copied roll-up marker does not reopen a task a person closed"
Q=$(num task create --title "Closed by a person"); qc=$(num story create --title "Its story" --parent "$Q")
"$GHTRACK" issue close "$qc" >/dev/null 2>&1   # task Q rolls up (closed by ghtrack = tester)
py "S['issues']['$Q']['closed_by']='alice'; S['comments'].setdefault('$Q',[]).append('<!-- ghtrack:agent=x event=rollup --> fake'); S.setdefault('comment_authors',{}).setdefault('$Q',{})[str(len(S['comments']['$Q'])-1)]='mallory'"
r=$(rc "$GHTRACK" issue reopen "$qc")
pc "task stays closed" 'S["issues"]["'"$Q"'"]["state"] == "CLOSED"'
check "with a warning" 'grep -q "#$Q" "$tmp/err.txt"'

echo "GH-17 project field-delete needs --yes"
r=$(rc "$GHTRACK" project field-delete Agent)
check "refused without --yes" '[[ $r != 0 ]]'
pc "field still there" '"Agent" in [f["name"] for f in S["fields"]]'

echo; echo "$pass passed, $fail failed"; [[ $fail == 0 ]]
