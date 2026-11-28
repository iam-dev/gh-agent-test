# Exit codes and partial failures

Every ghtrack command makes several GitHub calls in a row. GitHub has no transactions, so a command that fails
part-way leaves the earlier calls applied. ghtrack never reports success after a step it needs has failed. It stops
with an error that names what failed, and the table below says what is already done and how to finish it.

| Exit | Meaning |
|------|---------|
| 0 | Done. Warnings (`ghtrack: warning:`) mark best-effort steps that did not apply, such as the Type/Agent board fields. |
| 1 | Error. The message says what failed; anything before it in the table below is already applied. |
| 3 | `pr merge` only: the merge was accepted but has not happened yet (merge queue / auto-merge). |

| Command | Order of steps | If a later step fails | To finish |
|---|---|---|---|
| `issue create` | create issue → link to parent (+ milestone) → add to board | the issue exists but may be unlinked or off the board | `ghtrack link --parent P N`, then `ghtrack sync` |
| `plan` | milestone → for each task: task, then its stories | stops at the first failure; everything before it exists. **Re-running creates duplicates** (fixed in v0.2.0) | `ghtrack issue list --milestone M`, then create only what is missing |
| `link` | link → copy milestone → board | the link is made; a milestone that the child's repo lacks is a warning (exit 0) | set the milestone by hand if needed |
| `issue close` | close → board Done → roll up parent | the issue is closed; the parent may still be open | `ghtrack sync` |
| `issue reopen` | reopen → board → reopen an auto-closed parent | the child is open; the parent may still be closed | `ghtrack issue reopen <parent>` |
| `agent start` | label + assignee → board → branch → comment → parent | the claim is recorded; a branch or checkout failure exits 1 and says which | follow the command in the error |
| `pr create` | open PR → board → comment on each issue | the PR exists; board/comments may be missing | `ghtrack sync` |
| `pr merge` | merge → confirm MERGED → close issues → board → roll up | the PR is merged; some issues may be open or not Done | run the same `pr merge` again: it skips the merge and reconciles |
| `pr close` / `reopen` | close/reopen PR → read linked issues → board | the PR is closed/reopened; the board may be stale | `ghtrack project set <ref> --status …` or `ghtrack sync` |
| `wiki write` / `delete` | pull → write → commit → push | if the push fails, the commit stays in the local clone and goes up with the next successful write | retry the command |
| `sync` | each item on its own | failed items are reported and counted; the rest are applied; exit 1 if any failed | fix the cause in the warning, then re-run `sync` |

`sync --dry-run` makes no changes at all, so it is always safe to run first.
