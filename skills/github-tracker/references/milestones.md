# Milestones

Milestones group user stories (and optionally tasks/PRs). Accept a title or number everywhere.

```bash
ghtrack milestone create "v0.1" --due 2026-12-31 --description "MVP"
ghtrack milestone list [open|closed|all]       # progress + due date
ghtrack milestone view v0.1                    # all issues with type and state
ghtrack milestone edit v0.1 --title "v0.1 MVP" --due 2027-01-15 --state open
ghtrack milestone add v0.1 14 15 16            # assign stories
ghtrack milestone remove x 14                  # unassign (first arg ignored)
ghtrack milestone close v0.1 | reopen v0.1
ghtrack milestone delete v0.1 --yes
```
Stories linked under a task inherit its milestone; PRs inherit the milestone of the issues they close.
