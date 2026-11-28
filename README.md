# gh-agent-skills

Agent Skills (open `SKILL.md` format) that let an AI agent run a project **entirely in GitHub** —
and keep every piece linked while it works.

```
Milestone ──▶ User stories ◀── Task (parent issue) ──▶ Project v2 board
                   ▲                                        ▲
                   └──── PR "Closes #…" ── agent:<name> ────┘
```

| Skill | What it does |
|---|---|
| [`github-tracker`](skills/github-tracker/SKILL.md) | CRUD for issues, sub-issues, milestones, Projects v2 (items, fields, boards), PRs and wiki via one script, `ghtrack`, that does all linking automatically. |
| [`agent-work-tracking`](skills/agent-work-tracking/SKILL.md) | The workflow an agent follows while busy: claim → branch → log/block → PR → finish, so the board always shows who is doing what. |

Built only on the official [GitHub CLI](https://cli.github.com) + `jq` — no server, no extra tokens, MIT licensed.

## What gets linked automatically

- Every issue/PR lands on the board with **Status**, **Type** (Task/Story/Bug) and **Agent** fields.
- Stories are native **sub-issues** of a task (a task can hold many stories) and **inherit the task's milestone**.
- `agent start` adds `agent:<name>`, moves the story *and its task* to *In Progress*, creates a branch linked in the issue's Development panel.
- `pr create --issues 14,15` writes `Closes #14/#15` + `Part of #<task>`, copies the milestone, moves issues to *In Review*, comments the PR on each issue.
- `pr merge` closes the stories, sets *Done*, and **auto-closes the task when its last story closes** (tasks only, and not while a PR for the task itself is open).
- Every agent action leaves a machine-readable comment (`<!-- ghtrack:agent=… event=… -->`) → `ghtrack agent history <n>`.
- `ghtrack sync` repairs anything changed by hand (missing board items, milestones, unlinked PRs, finished tasks).

## Install

```bash
git clone https://github.com/<you>/gh-agent-skills
cp -r gh-agent-skills/skills/* <your agent's skills dir>/      # e.g. <repo>/.agents/skills/
gh auth login --scopes repo,project      # or: gh auth refresh -s project
```

## Quick start

```bash
GHT=.agents/skills/github-tracker/scripts/ghtrack
$GHT init --project 2 --owner iam-dev --agent agent-1      # labels, fields, link board ↔ repo, writes .ghtrack
$GHT plan examples/plan.json                                # milestone + task + stories, all linked
$GHT agent start 2 --branch
$GHT pr create --issues 2,3
$GHT tree 1
```

`.ghtrack` (KEY=VALUE, never executed):
```
GHTRACK_REPO=iam-dev/gh-agent-test
GHTRACK_PROJECT_OWNER=iam-dev
GHTRACK_PROJECT_NUMBER=2
GHTRACK_AGENT=agent-1
```
Optional: `GHTRACK_ASSIGNEE`, `GHTRACK_BASE`, `GHTRACK_STATUS_{TODO,IN_PROGRESS,IN_REVIEW,BLOCKED,DONE}`, `GHTRACK_AUTOCLOSE_PARENT=0`, `GHTRACK_INHERIT_MILESTONE=0`.

Board setup tips: add **In Review** and **Blocked** to the Status field; show the built-in *Parent issue*, *Sub-issues progress* and *Milestone* fields; enable the *Item closed → Done* workflow.

## Tests

```bash
tests/run-mock.sh     # offline, stateful fake gh — 27 checks of the full linking flow
GHTRACK_REPO=iam-dev/gh-agent-test GHTRACK_PROJECT_NUMBER=2 tests/run-live.sh   # real repo + board
```

## Limits

Sub-issues: one parent per issue, max 100 per parent. Wikis must be enabled and get their first page in the web UI.
GitHub Apps tokens can't reach user-owned Projects — use a user token (`gh auth login`) or a classic PAT with `repo, project`.
