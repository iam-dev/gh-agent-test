---
name: github-tracker
description: Create, read, update and delete GitHub issues, sub-issues (user stories under tasks), milestones, Projects v2 boards and fields, pull requests and wiki pages, keeping them all linked automatically. Use whenever work must be tracked in GitHub — creating tasks or user stories, moving cards on a project board, opening PRs that close issues, planning a milestone, or editing the repo wiki.
license: MIT
compatibility: Requires gh (GitHub CLI) ≥ 2.60 authenticated with scopes repo + project (+ read:org for org boards), jq, git, bash 4+.
metadata:
  version: "0.1.0"
---

# GitHub tracker

All GitHub writes go through one script, `scripts/ghtrack`, which does the linking for you.
Never call `gh issue create` / `gh pr create` directly for tracked work — the link steps would be skipped.

```bash
GHT="<this skill dir>/scripts/ghtrack"   # e.g. ~/.agents/skills/github-tracker/scripts/ghtrack
```

## The model (what gets linked to what)

```
Milestone ──contains──▶ Story issues              (issue.milestone)
Task issue ──parent of──▶ Story issues            (native GitHub sub-issues, one parent per story)
Task / Story / Bug / PR ──item on──▶ Project v2   (Status, Type, Agent fields)
PR ──closes──▶ Stories (or the Task)              ("Closes #N" → Development panel)
Agent ──works on──▶ issue / PR                    (agent:<name> label, Agent field, comment trail)
```

Automatic rules applied by every command:
- Every created issue/PR is added to the project board with `Type` and `Status` set.
- A story created with `--parent` (or linked later) is a sub-issue of the task and **inherits the task's milestone** if it has none.
- A PR must close at least one issue; it inherits the milestone, adds `Part of #<task>`, moves issues to *In Review*.
- Merging a PR closes its issues, sets them *Done*, and **closes the parent task when its last sub-issue closes**.
- When a board lacks a column (e.g. *In Review*, *Blocked*), ghtrack falls back (*In Progress* / `status:blocked` label) and warns.

## First use in a repo

```bash
$GHT doctor                                   # auth, scopes, repo, project, fields
$GHT init --project 2 --owner iam-dev --agent agent-1   # labels, Type+Agent fields, link board↔repo, writes .ghtrack
```
If `doctor` reports a missing `project` scope: `gh auth refresh -s project` (or a classic PAT with `repo, project`).

## Command reference (most used)

| Goal | Command |
|---|---|
| Plan a milestone with tasks+stories | `$GHT plan plan.json` (format: [references/plan-format.md](references/plan-format.md)) |
| Create task | `$GHT task create --title "Auth" --milestone v0.1` |
| Create story under a task | `$GHT story create --title "As a user I can log in" --parent 12` |
| Link existing stories to task | `$GHT link --parent 12 14 15` (`--replace` to move from another task) |
| See everything linked to an item | `$GHT tree 12` (`--json` for machine use) |
| List | `$GHT issue list --type story --milestone v0.1 --state all` |
| Edit / move on board | `$GHT issue edit 14 --status "In Progress" --add-label ui` |
| Close (rolls up parent) | `$GHT issue close 14 --comment "done"` |
| Milestones | `$GHT milestone create v0.2 --due 2027-01-31` · `list` · `view v0.2` · `add v0.2 14 15` · `close v0.2` |
| Board | `$GHT project items` · `fields` · `set 14 --status Done --field Agent=agent-2` · `add 14` · `archive 14` |
| Projects CRUD | `$GHT project create "Board"` · `edit --title …` · `close` · `delete <n> --yes` · `link` |
| PR | `$GHT pr create --issues 14,15 --draft` · `ready 20` · `merge 20` · `close 20` · `view 20` |
| Wiki | `$GHT wiki list` · `read Home` · `write "Architecture" --file docs/arch.md --issue 12` · `delete Old --yes` |
| Repair links | `$GHT sync --dry-run` then `$GHT sync` (reads every issue and open PR; exits non-zero if any item failed) |

Issue refs accept `14`, `#14`, `owner/repo#14` or a full URL.
Full details per area: [issues](references/issues.md) · [projects](references/projects.md) · [milestones](references/milestones.md) · [pull requests](references/pull-requests.md) · [wiki](references/wiki.md) · [exit codes and partial failures](references/failures.md).

## Rules for the agent

1. Work is tracked **before** code is written: the story exists, is on the board and has a parent task.
2. Destructive commands (`delete`, `project delete`, `wiki delete`, `milestone delete`) need `--yes` — ask the user first.
3. Prefer stories as the unit a PR closes; tasks close by roll-up.
4. After bulk or manual changes, run `$GHT sync` so links and the board are consistent.
5. Read `$GHT --help` if a flag is unclear; don't guess `gh project` field/option IDs — ghtrack resolves them by name.
