# Projects (v2)

Config: `GHTRACK_PROJECT_OWNER` (user or org login) + `GHTRACK_PROJECT_NUMBER` (the number in `/users/<owner>/projects/<n>`).
Fields and options are resolved **by name** (case-insensitive) — never hard-code IDs.

```bash
ghtrack project list                     # all boards of the owner
ghtrack project create "Sprint board"    # creates + links to current repo, prints number
ghtrack project view [n]
ghtrack project edit [n] --title "…" --description "…" --readme "…" --visibility PUBLIC
ghtrack project close [n] | reopen [n] | delete <n> --yes
ghtrack project link [n] | unlink [n]    # show board in the repo's Projects tab

ghtrack project fields                   # name, type, options
ghtrack project field-create Priority SINGLE_SELECT "P0,P1,P2"
ghtrack project field-create Estimate NUMBER
ghtrack project field-delete Estimate --yes   # removes the field and its values from every item

ghtrack project add 14 15 https://github.com/o/r/pull/20
ghtrack project set 14 --status "In Review" --field Priority=P1 --field Estimate=3 --field Sprint="Sprint 4"
ghtrack project items                    # status, type, number, title
ghtrack project archive 14 | remove 14       # no-op (logged) if 14 is not on the board
ghtrack project draft "Idea: dark mode" "body"   # draft item (not an issue)
```

Statuses used by ghtrack (rename via env `GHTRACK_STATUS_TODO|IN_PROGRESS|IN_REVIEW|BLOCKED|DONE`):
`Todo → In Progress → In Review → Done`, plus `Blocked`. The default board only has Todo/In Progress/Done —
add *In Review* and *Blocked* under the board's Status field settings for full tracking.

Tip: in the board UI, add the built-in **Parent issue**, **Sub-issues progress** and **Milestone** fields to the view, and group by Milestone or Parent issue.
Recommended built-in workflows (board ⋯ → Workflows): *Item closed → Done*, *Pull request merged → Done*, *Auto-add from repo*.
