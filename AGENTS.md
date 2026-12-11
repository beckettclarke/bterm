# bterm

## Releases

Pushing a `vX.Y.Z` tag runs `.github/workflows/release.yml`, which builds, publishes the GitHub release and updates the Homebrew cask. The release notes start with that version's section of `CHANGELOG.md`, and the in-app updater shows them, so add the section before tagging.

Write changelog entries as short sentences a user would understand, about what changed for them rather than how. For example:

- Redesigned app icon
- New space selector dropdown in horizontal tabs mode
- Added onboarding screen
- Revamped adblocker


<!-- BEGIN AGENT GIT RULES — managed by ~/.config/agent-rules/git.md; edit there and run `agent-rules-sync` -->
## Git: how to commit, and how to publish

Committing is not publishing. Commit freely; publishing is a separate step the user asks for.

**When a task is done and the code builds, commit it — don't wait to be asked:**

1. `git add` **only the files your task changed**. Never `git add -A` or `git add .` — another session may have unrelated changes in the tree.
2. Commit with a plain, present-tense message describing the change for a human (e.g. "Add path suggestions to the prompt"). One commit per task; split clearly unrelated work into separate commits. Never add AI co-author or "Generated with" lines.
3. `git push origin main`.

Work goes straight to `main`. Do **not** create branches on your own. If the user wants a risky overhaul kept separate, they start a worktree/branch and tell you so. If you are already on a branch, commit there and push that branch — don't switch branches on your own.

**Publishing is the user's call, never automatic:**

- Websites deploy from the `live` branch, not `main`. Pushing to `main` never changes a live site. When the user says to publish a site, run `ship site` from inside the repo (preview locally first if you can).
- Apps reach users only through a tagged release. Follow the repo's own release steps, and only when the user asks.
- `ship` with no arguments shows this repo's status (uncommitted / unpushed / unshipped); `ship report` shows every repo.

A git hook on this Mac strips AI-attribution lines from commit messages and blocks accidental pushes to `live`, so these rules hold for every agent, tool and account. Don't rely on the hook — follow the rules anyway.
<!-- END AGENT GIT RULES -->
