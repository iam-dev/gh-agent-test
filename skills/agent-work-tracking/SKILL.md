---
name: agent-work-tracking
description: Mandatory workflow that keeps GitHub in sync while an AI agent works — claims the issue, moves the project card, creates a linked branch, logs progress and blockers, opens the PR that closes the stories, and rolls tasks and milestones up when done. Use at the start of any coding task in a repo tracked with GitHub Projects, and whenever the agent starts, pauses, hands off or finishes work.
license: MIT
compatibility: Depends on the github-tracker skill (scripts/ghtrack). Requires gh authenticated with repo + project scopes.
metadata:
  version: "0.1.0"
---

# Agent work tracking

While you are busy, GitHub must always show **who** is working on **what**, **where** it sits on the board,
and **which PR** delivers it. You do that with `ghtrack agent …` — every call writes the label, board fields and a
machine-readable comment (`<!-- ghtrack:agent=… event=… -->`) so the trail can be audited with `agent history`.

```bash
GHT="<skills dir>/github-tracker/scripts/ghtrack"
export GHTRACK_AGENT=<your agent name>      # e.g. agent-backend-1; stays the same for the whole session
```

## The loop

**0. Orient** — `$GHT agent whoami` and `$GHT doctor`. If the repo has no `.ghtrack`, run `$GHT init` (ask the user for the project number).

**1. Make sure the work exists as tracked issues**
- Request maps to an existing story → use it (`$GHT issue list --type story --state open`).
- New feature → create the task, then one story per user-visible outcome:
  `$GHT task create --title "…" --milestone "<milestone>"` → `$GHT story create --title "As a … I want …" --parent <task>`
- For several stories at once use `$GHT plan plan.json`.
- Bug → `$GHT bug create --title "…" --parent <task>` when it belongs to a task.

**2. Claim** — `$GHT agent start <story> --branch` (exits non-zero if the branch could not be created or checked out; the claim is still recorded, and the error says which step failed and what to run next)
Adds `agent:<name>`, sets Status *In Progress* + Agent field, moves the parent task to *In Progress*, creates and checks out
the branch `agent/<name>/<n>-<slug>` linked in the issue's Development panel. Commit on that branch.

**3. While working**
- Meaningful milestones of progress: `$GHT agent log <story> "API endpoint done, writing tests"`
- Decisions / docs worth keeping: `$GHT wiki write "<Page>" --file notes.md --issue <story>`
- Found extra work: create a new story under the same task — don't widen the current one.
- Stuck (missing secret, unclear requirement, failing external service): `$GHT agent block <story> "<reason>"`, tell the user; later `$GHT agent unblock <story>`.

**4. Deliver** — push the branch, then `$GHT pr create --issues <story>[,<story>…] [--draft]`
The PR closes the stories, references the parent task, inherits the milestone, lands on the board and moves the stories to *In Review*.

**5. Finish**
- Merge only if the user allows it: `$GHT pr merge <pr>` → stories closed + *Done*, task auto-closes when its last story closes. Exit 3 means the merge is queued: re-run the same command after it merges.
- Otherwise: `$GHT agent finish <story> "summary of what changed"` (status → *In Review*).
- Work that needs no PR: `$GHT agent finish <story> --close "why"`.
- Handing to another agent: `$GHT agent handoff <story> <other-agent> "context"` (moves ownership from whoever holds it now).

**6. Verify** — `$GHT tree <task>` shows stories, milestone, board status and PRs. Run `$GHT sync` if anything looks unlinked.
If a ghtrack command exits non-zero, read its error and finish the step as described in the github-tracker skill's `references/failures.md` — do not re-run `plan` (it is not yet safe to retry).

## Hard rules
- Never push code for work that has no issue; never open a PR without `--issues`.
- One story ↔ one parent task. Use `link --replace` to move a story, never duplicate it.
- Don't close or delete issues, milestones, projects or wiki pages the user didn't ask you to touch.
- Report blockers both on GitHub (`agent block`) and to the user.
