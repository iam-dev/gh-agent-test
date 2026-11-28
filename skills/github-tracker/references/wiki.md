# Wiki

The wiki is a separate git repo (`<repo>.wiki.git`), cloned to `~/.cache/ghtrack/wiki/<owner>__<repo>`.
**One-time:** enable Wikis in repo Settings → Features and create the first page in the web UI — GitHub can't initialise a wiki over git.

```bash
ghtrack wiki list
ghtrack wiki read Home
ghtrack wiki write "Architecture" --file docs/architecture.md --issue 12 [--message "…"]
echo "## Decision" | ghtrack wiki append "Decisions"          # stdin works
ghtrack wiki delete "Old page" --yes
ghtrack wiki url
```
Page names map to files: spaces → `-`, `.md` added. Names may use `/` for sub-folders but cannot be absolute or
contain `.`, `..`, `.git` or empty segments, and are used literally (`*` or `[x]` are not patterns). Paths that pass
through a symlink in the clone are refused. Each write or delete commits only its own page. If the local clone
cannot be updated from GitHub, wiki commands stop before changing anything. `--issue N` appends a "Related" link on the page and comments the page URL on the issue, so docs stay linked to work.
