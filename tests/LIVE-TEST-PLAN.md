# Live integration test plan

The offline suite (`tests/run-mock.sh`) runs ghtrack against a fake `gh`. CI also validates every GraphQL query
against GitHub's public schema (`tests/graphql/`). Neither proves how real GitHub behaves. This plan does, in an
isolated setup. **It changes real GitHub data. Run it only with the owner's approval and only against throw-away
resources.**

## 1. Isolated setup (one-time)

| Resource | Notes |
|---|---|
| Repo **A**, e.g. `<you>/ghtrack-live` | New and empty, *not* `gh-agent-test` (`run-live.sh` refuses any repo that contains ghtrack's source). Enable Issues and Wikis, and create the first wiki page in the web UI. |
| Repo **B**, e.g. `<you>/ghtrack-live-b` | Second repo for the cross-repo checks. Create issues there until B has an issue numbered the same as one in A. |
| Project v2 board, user-owned | Status options: Todo, In Progress, In Review, Blocked, Done. Link it to A. |
| Token | **Run 1:** classic PAT with `repo` and `project`. **Run 2:** fine-grained PAT with Issues RW, Pull requests RW, Contents RW and Metadata R on A and B, to record which steps fail. A fine-grained token's access to *user-owned* Projects v2 is unverified and is expected to fail. |

Both runs set `GHTRACK_REPO=<A>`, `GHTRACK_LIVE_CONFIRM=<A>`, `GHTRACK_PROJECT_OWNER=<you>` and
`GHTRACK_PROJECT_NUMBER=<n>`.

## 2. Read-only checks (safe on any repo)

| # | Command | Verifies | Expected |
|---|---|---|---|
| R1 | `ghtrack doctor` | auth, `project` scope, repo, board, fields | all ✓ (classic PAT) |
| R2 | `ghtrack tree <existing issue> --json` | `ISSUE_Q` incl. `subIssues`, `stateReason`, `parent` (sub-issues header) | JSON with those fields |
| R3 | `ghtrack sync --dry-run` | REST `issues?state=all` and `pulls?state=open` with `--paginate` | summary line; no changes |
| R4 | `gh api 'repos/cli/cli/issues?state=all&per_page=100' --paginate --jq '.[].number' \| wc -l` | gh applies `--jq` per page and follows every page | far more than 100 |
| R5 | `gh issue develop <n> --list -R <A>` on an issue with a linked branch | output format parsed by GH-04 (`branch<TAB>url`) | first column = branch name |
| R6 | `gh api repos/<A>/issues/<closed n> --jq .closed_by.login` | `closed_by` used by roll-up provenance | the closer's login |

## 3. Mutating checks (repo A / B only)

| # | Steps | Verifies | Expected |
|---|---|---|---|
| M1 | `tests/run-live.sh` | full lifecycle: plan, agent start --branch, PR, wiki, merge, roll-up, sync | finishes; task closed by roll-up |
| M2 | `ghtrack project archive <issue not on board>`, then `archive <issue on board>` | `ITEM_Q` / `resource(url:)` lookup (GH-12) | first: "not on the project", no item added; second: archived |
| M3 | task with one story; `ghtrack issue close <story> --reason "not planned"` | `stateReason` NOT_PLANNED | task stays open, reason logged |
| M4 | task with story; `ghtrack pr create --issues <task>`; close the story | open PR on the task blocks auto-close | task stays open |
| M5 | after M1: `ghtrack issue reopen <story>` | roll-up provenance via `closed_by` | task reopened, In Progress |
| M6 | close a task by hand in the web UI; reopen its closed story with ghtrack | person-closed parent | task stays closed, warning |
| M7 | B issue (same number as an A issue) as sub-issue of an A task with a milestone; `ghtrack sync` | GH-11 targets `B#N`, not `A#N` | B issue edited or warned (milestone missing in B); A issue untouched |
| M8 | `ghtrack issue edit B#N --milestone <number>` | milestone numbers resolved per repo | B's milestone of that number |
| M9 | story in A under a task in B; `ghtrack pr create --issues <story>` | PR body `Part of B#N` | qualified reference |
| M10 | `ghtrack link --parent <A task 2> <story already under A task 1>` | the real "already has a parent" error | exit 1, names task 1 |
| M11 | `ghtrack wiki write "O[t]her" --body x` with a page `Other` present | literal pathspecs against GitHub's wiki remote | only `O[t]her.md` committed |
| M12 | *(optional; org repo with a merge queue)* `ghtrack pr merge <n>` | queued merge returns exit 3; re-run after it merges reconciles | exit 3, then 0 |
| M13 | 2 open PRs closing one story; `ghtrack pr close` one, then the other | GH-15 board states | In Review, then In Progress |

## 4. Recording and cleanup

- Record each row as pass / fail / blocked, with the command output for failures, and note the token used.
- A failure becomes an offline regression test that reproduces it, then a fix.
- Cleanup: delete repos A and B (or close their issues and PRs) and the board items. Never reuse A for anything else.
