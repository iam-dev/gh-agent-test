# Issues & sub-issues

Types are labels: `type:task`, `type:story`, `type:bug` (works on personal repos, where GitHub issue *types* are unavailable).
The project `Type` field mirrors the label.

```bash
ghtrack issue create --type story --title "As a user I can reset my password" \
  --parent 12 --milestone v0.1 --status Todo --label auth --assignee @me --agent agent-1
ghtrack task create  --title "Password reset"           # shorthand for --type task
ghtrack story create --title "…" --parent 12 --body-file story.md
ghtrack issue view 14            # same as: ghtrack tree 14
ghtrack issue list --type story --milestone v0.1 --agent agent-1 --state all [--json]
ghtrack issue edit 14 --title "…" --add-label ui --remove-label wip --milestone v0.2 --status "In Progress"
ghtrack issue edit 14 --remove-milestone
ghtrack issue comment 14 "text"
ghtrack issue close 14 [--reason "not planned"] [--comment "…"]   # sets Done, rolls up parent
ghtrack issue reopen 14                                            # back to Todo
ghtrack issue delete 14 --yes                                      # admin only, permanent
```

Empty bodies get a template (story: *As a … I want … so that …* + acceptance criteria; task: goal + definition of done).

## Sub-issues (task ⇄ stories)
```bash
ghtrack link   --parent 12 14 15 16     # stories become sub-issues of task 12
ghtrack link   --parent 20 14 --replace # move story 14 to task 20
# Linking a story that already has a different parent fails (exit ≠ 0, names the current parent)
# unless --replace is given; re-linking under the same parent is a no-op.
ghtrack unlink --parent 12 15
ghtrack tree 12                         # progress "2/3 done", each story's milestone, PRs
```
GitHub limits: one parent per issue, 100 sub-issues per parent, 8 nesting levels. Cross-repo refs (`owner/repo#5`) work.
Set `GHTRACK_AUTOCLOSE_PARENT=0` to stop automatic task closing; `GHTRACK_INHERIT_MILESTONE=0` to stop milestone inheritance.
