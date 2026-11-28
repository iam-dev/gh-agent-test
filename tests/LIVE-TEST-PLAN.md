# Live integration test plan

The offline suite (`tests/run-mock.sh`) runs ghtrack against a fake `gh`. CI also validates the GraphQL queries
against GitHub's public schema (`tests/graphql/`). Neither shows how real GitHub behaves: runtime semantics, token
permissions, Projects v2. `tests/run-live.sh` does, in an isolated setup.

**It changes real GitHub data and merges a PR. Run it only with the owner's approval, only against the disposable
resources below, and with a token that can reach nothing else.**

## 1. Where it runs

Not from a Claude Code cloud session: those block GitHub GraphQL, and ghtrack needs GraphQL for issue graphs,
sub-issues and Projects v2. Run it on a machine with `git`, `gh` ≥ 2.60, `jq` and bash ≥ 4.4:
- your own computer, or
- a Claude Code session attached to it with Remote Control.

Set `GH_TOKEN` to the test token for that command only, so your normal `gh` login is never used:

```bash
GH_TOKEN=<test token> GHTRACK_LIVE=1 \
GHTRACK_REPO=<org>/ghtrack-live-a GHTRACK_REPO_B=<org>/ghtrack-live-b \
GHTRACK_PROJECT_OWNER=<org> GHTRACK_PROJECT_NUMBER=<n> \
GHTRACK_LIVE_CONFIRM="<org>/ghtrack-live-a,<org>/ghtrack-live-b,<org>/<n>" \
tests/run-live.sh                    # later: … tests/run-live.sh cleanup <run-id>
```

## 2. Disposable resources (one-time setup)

| Resource | Setup |
|---|---|
| **Test organization** `<org>` (free plan) | Holds everything below, so the token can be limited to it. |
| Repo **A** `<org>/ghtrack-live-a` | New and empty. Issues and Wikis on; create the first wiki page in the web UI. Add the repository topic **`ghtrack-disposable`**. No branch protection. |
| Repo **B** `<org>/ghtrack-live-b` | New and empty. Issues on; topic **`ghtrack-disposable`**. |
| **Board** (org Projects v2), titled `ghtrack-live …` | Status options **Todo, In Progress, In Review, Blocked, Done**. Turn **off** all built-in workflows (auto-add, item closed, PR merged…) so only ghtrack changes the board. `ghtrack init` adds the Type and Agent fields on the first run. |
| **Token** | Preferred: fine-grained PAT, resource owner `<org>`, **only repos A and B**. Repository permissions: Issues RW, Pull requests RW, Contents RW (branches, merge, wiki); Metadata R is automatic. Organization permission: **Projects RW**. Short expiry. |
| Token, fallback | Classic PAT (`repo`, `project`) of a **separate test account** that is a member of `<org>` only. A classic PAT on your main account can reach all your repos: don't use one. |

Unverified until the first run: fine-grained tokens and wiki git pushes; `gh project` commands with a fine-grained
token. If either fails, the run records it, and the fallback token is the way forward.

## 3. Guards: why nothing else can be targeted

`run-live.sh` checks all of these **before any write**, and refuses with exit 2 otherwise.
`tests/run-live-guards.sh` tests every refusal offline in CI, and confirms no write call is made.

1. `GHTRACK_LIVE=1` opt-in.
2. `GHTRACK_REPO`, `GHTRACK_REPO_B`, `GHTRACK_PROJECT_OWNER` and `GHTRACK_PROJECT_NUMBER` are all set explicitly. No
   defaults and no `.ghtrack` file: the suite runs from a fresh temp directory.
3. `GHTRACK_LIVE_CONFIRM` repeats exactly `A,B,owner/number`.
4. A ≠ B; both are named `ghtrack-live*`, unarchived, and carry the topic `ghtrack-disposable`.
5. Neither contains ghtrack's own source. This fails closed: anything but a clean 404 refuses.
6. The board's title starts with `ghtrack-live`.

The scoped token is the second, independent barrier: even a guard bug can't reach a repo the token can't access.

## 4. What it checks

Each run has a 10-digit run id; everything it creates is titled `[<run id>] …` or named `…-<run id>`.

| Area | Checks |
|---|---|
| Read-only / setup | R1 `doctor`; board Status options; R2 issue graph has `parent`, `subIssues`, `stateReason` (sub-issues header); R3 `sync --dry-run` on the real REST listings; R5 `gh issue develop --list` format; R6 `closed_by` |
| Issues, sub-issues, linking | L1 `plan`: milestone → task → 2 stories, milestones inherited, board Todo + Type; L2 `agent start --branch`: linked branch on GitHub, In Progress, Agent field + label, parent moves |
| PR lifecycle, confirmed merge | L3 PR body `Closes`/`Part of`, milestone, In Review; L4 `pr merge`: exit 0, PR `MERGED`, stories closed + Done, task auto-closed; L9 two PRs on one story: close / close / reopen states |
| Auto-close and reopening | L5 reopening a story reopens the auto-closed task, and closing it re-closes; L6 a task closed outside the roll-up stays closed (warning); L7 all sub-issues "not planned" → task stays open; L8 open PR on the task itself → stays open |
| Projects v2 | L10 archive of an untracked issue makes no item-add; archive and remove of a tracked one; L11 type change → one label + Type field; `field-delete` without `--yes` refused with zero writes; handoff updates label and Agent field |
| Cross-repo | X1 link `B#n` under an A task: link made, milestone warning, `tree` prints `B#n`; X2 `sync` counts the failure (exit 1), then fixes it once B has the milestone, and `A#n` (same number) is untouched; X3 milestone number resolved in B; X4 PR body `Part of B#n` |
| Dry run | D `sync --dry-run` reports the pending fix with **zero write calls** (counted by a logging `gh` shim); a real sync right after does write and fixes it |
| Pagination | P `sync --dry-run` with `GHTRACK_PAGE_SIZE=2` sees the same number of issues as with 100 |
| Failure propagation | F1 link to a second parent: exit 1, names the parent, nothing moved; F2 merging a closed PR: exit 1, story open; F3 editing a missing issue: non-zero, zero writes; F4 unknown status reported; X2 per-item failure in `sync` |
| Wiki | literal page name commits only that page; read back; `../` refused (skipped if the wiki isn't initialised) |

Not covered: the merge-queue exit 3, which needs a merge queue. GitHub offers merge queues only for organization
repos, and the plan doesn't set one up; it is mock-tested only.

## 5. Expected writes per run

| Where | What |
|---|---|
| Repo A | ~25 issues (incl. a few "filler" issues to give A an issue with B's number); milestone `live-<run>`; ~6 branches; ~6 PRs, **one merged into the default branch** (adds `hello-<run>.txt` and one `live-*.txt`); labels `type:*` and `status:blocked` (created once), plus `agent:live-<run>`, `agent:live-other-<run>` and `agent:live-coordinator`; comments; 2 wiki pages |
| Repo B | 3 issues; milestones `live-<run>` and `b-only-<run>`; labels |
| Board | ~25 items with Status/Type/Agent values (one archived, one removed); fields Type and Agent on the first run |

Roughly 400–600 API calls per run, well within the hourly limit. The run prints its log path, and
`gh.log` lists every call.

## 6. Cleanup

- After each run: `tests/run-live.sh cleanup <run-id>`, with the same guards. It closes the run's open issues and
  PRs, deletes its milestones, branches, labels and wiki pages, and removes its board items. The merged commit
  stays on A's default branch.
- When testing is finished: delete repos A and B and the board, and revoke the token.

## 7. Recording results

Keep the run's summary and `gh.log`. A failing check is either a ghtrack bug, which first becomes an offline
regression test that reproduces it and then gets a fix, or a harness assumption that real GitHub contradicts, which
gets fixed in `run-live.sh`. The first run is also the first execution of `run-live.sh` beyond its guards, so expect
some harness fixes from it.
