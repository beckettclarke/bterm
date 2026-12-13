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

**Commit each change as soon as it's done — one commit per change, not one per turn.** Don't wait to be asked.

A change is one thing you can describe in one line and could revert on its own: one bug fix, one feature, one tweak. If a turn fixes six bugs, that's six commits. Commit each one as soon as it's done and builds, *before* starting the next, so their edits never get tangled in the same files. One feature that touches many files is still one commit.

1. `git add` **only the files that change touched**. Never `git add -A` or `git add .` — another session may have unrelated changes in the tree.
2. Commit with a plain, present-tense message describing that one change for a human (e.g. "Fix the crash when a tab closes mid-run"). If the message needs "and" or a semicolon to join two unrelated things, it's two commits. Never add AI co-author or "Generated with" lines.
3. When the turn is done, `git push origin main` (one push for all of the turn's commits is fine).

**Version numbers change only at a public release.** Don't bump an app's version, or add a user-facing changelog / "What's new" entry, as part of ordinary changes. The version moves only when the user asks for a release and it goes public; that release gets one version number and one changelog entry covering everything since the previous release. If a repo needs to tell internal builds apart, its own AGENTS.md says how (a letter suffix on the last version, e.g. `1.35.0a`, `1.35.0b`); otherwise leave the version alone.

Work goes straight to `main`. Do **not** create branches on your own. If the user wants a risky overhaul kept separate, they start a worktree/branch and tell you so. If you are already on a branch, commit there and push that branch — don't switch branches on your own.

**Before pushing to `main`, make sure pushing to `main` does not publish anything.** In these repos it doesn't — sites deploy from the `live` branch. But a repo you've just cloned or created may not be set up that way yet. If pushing to `main` would deploy a site — GitHub Pages set to "Deploy from branch: `main`", or a workflow with `on: push: branches: [main]` that deploys — then do **not** push your work to `main`: it would publish unverified. Instead, commit locally and tell the user the repo isn't on the `live` split yet. To fix it, run `ship setup-site` in the repo (only when the user asks): it starts `live` at what's public now and moves the deploy onto `live`, so `main` stops publishing. Then commit and push to `main` as usual, and publish later with `ship site`. When in doubt, commit locally and ask before the first push.

**Publishing is the user's call, never automatic:**

- Websites deploy from the `live` branch, not `main`. Pushing to `main` never changes a live site. When the user says to publish a site, run `ship site` from inside the repo (preview locally first if you can).
- Apps reach users only through a tagged release. Follow the repo's own release steps, and only when the user asks.
- `ship` with no arguments shows this repo's status (uncommitted / unpushed / unshipped); `ship report` shows every repo.

A git hook on this Mac strips AI-attribution lines from commit messages and blocks accidental pushes to `live`, so these rules hold for every agent, tool and account. Don't rely on the hook — follow the rules anyway.
<!-- END AGENT GIT RULES -->
