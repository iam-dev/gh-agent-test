# Pull requests

```bash
ghtrack pr create --issues 14,15 [--title "…"] [--body "…"] [--draft] [--base main] [--head agent/agent-1/14-reset]
```
Does, in one step: body with `Closes #14`, `Closes #15`, `Part of #<task>`; milestone from the issues; `agent:<name>` label;
PR on the board (*In Review*, or *In Progress* if draft); issues moved to *In Review*; a comment on each issue linking the PR.
Title defaults to the first issue's title.

```bash
ghtrack pr ready 20            # draft → review, board follows
ghtrack pr view 20             # gh view + list of closing issues
ghtrack pr list [gh pr list flags]
ghtrack pr edit 20 --add-reviewer someone
ghtrack pr comment 20 "…" | review 20 --approve | checks 20
ghtrack pr merge 20 [--merge|--rebase|--squash] [--keep-branch]   # closes issues, Done, task roll-up
ghtrack pr close 20 ["reason"]  # PR → Done; its issues back to In Progress (In Review if another open PR covers them)
ghtrack pr reopen 20            # PR and its issues → In Review (In Progress if draft)
```
A linked parent in another repository is written as `Part of owner/repo#N`.
GitHub only auto-closes issues when the PR merges into the **default** branch; `pr merge` closes them regardless.
`pr merge` only touches linked issues once GitHub reports the PR as `MERGED`. If the merge was only queued
(merge queue, auto-merge) it exits **3** and leaves the issues open. Re-running it on a PR that has merged in the
meantime skips the merge and just closes the linked issues and updates the board. A PR closed without merging
fails with exit 1.
