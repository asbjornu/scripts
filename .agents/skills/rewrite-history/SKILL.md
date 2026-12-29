---
name: rewrite-history
description: Use when squashing or cleaning up a branch's Git history into minimal logical commits — folding fixups, WIP and debug changes.
---

# Rewrite branch history

Reduce a branch to the fewest commits that still capture its logical changes.

## Rules

- **Only the branch's own commits.** Rewrite only commits after `origin/main`'s
  tip (unreachable from `main`); never touch `main` or anything it already
  contains.
- **Group by logical feature.** One commit per feature the final diff
  delivers; drop WIP, refactor and reshuffle commits that leave the final
  state unchanged.
- **Drop debug-logging commits.** Squash any commit that adds or removes
  diagnostics/logging so the logging is gone from the final tree.
- **Fold fixups into the original.** Fixes to code added earlier in the branch
  become `git commit --fixup=<sha>`; no standalone "fix" commits remain.
- **Messages describe the final diff only.** Never mention squashed-away code,
  intermediate steps or removed paths; the message must be accurate for what
  the commit actually contains.

## Workflow

1. Work in the branch's own worktree, never in the primary checkout.
2. Fetch and rebase onto `origin/main` first:
   `git fetch origin main && git rebase origin/main`, before any rewrite, so
   `origin/main` is the base.
3. Record the old tip (`old=$(git rev-parse HEAD)`) and plan:
   `base=$(git merge-base origin/main HEAD)`,
   `git log --oneline $base..HEAD`, `git diff $base...HEAD --stat`. Map each
   commit to a feature, drop or fixup bucket.
4. Rewrite: `git rebase -i --autosquash $base` (reorder, `fixup`/`squash`,
   `reword`, `drop`).
5. Verify every rewritten commit with the checks relevant to its changes
   (`shellcheck`, `ruby -c`, `test/run`, `bats test`, `rubocop`,
   `git diff --check`; see the `scripts-tests` skill). They must pass at each
   commit, not just the tip.
6. Verify the final tree: `git diff $old HEAD` must be empty, so the branch's
   resulting diff equals its pre-rewrite state.
7. Follow AGENTS.md commit conventions: `git commit -S`, terse header under
   50 characters (repeat the full header in the body if truncated), body
   wrapped at 70 characters.
8. Never rewrite `main` or other shared branches; only push when asked, using
   `git push --force-with-lease`.
