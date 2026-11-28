# plan.json

Creates (or reuses) the milestone, then each task and its stories — all linked, on the board, milestone set.

```json
{
  "milestone": { "title": "v0.1", "due": "2026-12-31", "description": "MVP" },
  "tasks": [
    {
      "title": "User accounts",
      "body": "Optional task body",
      "stories": [
        { "title": "As a visitor I can sign up with email" },
        { "title": "As a user I can reset my password", "body": "## Acceptance criteria\n- [ ] mail sent" },
        { "title": "As an admin I can lock an account", "milestone": "v0.2" }
      ]
    }
  ]
}
```
`ghtrack plan plan.json` (or `-` for stdin). Prints the created numbers. A story-level `milestone` overrides the plan's.
