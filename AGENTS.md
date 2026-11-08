# AGENTS.md — Scripts

A collection of small, independent automation scripts for macOS: Ruby CLIs,
Bash utilities, and AppleScript snippets under `src/`. There is no shared
runtime or application; each directory is its own tool with its own
dependencies. Only macOS is tested and supported.

## Environment setup

The shell's default PATH may exclude Homebrew, and Ruby can default to
US-ASCII under the `C` locale. Export Homebrew and a UTF-8 locale before
running Ruby, git, gpg or test commands:

```sh
BREW_PREFIX="/usr/local"; [ "$(uname -m)" = "arm64" ] && BREW_PREFIX="/opt/homebrew"
export PATH="$BREW_PREFIX/bin:$BREW_PREFIX/opt/ruby/bin:$PATH"
export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
```

Verify the tools on your PATH with `ruby --version`, `shellcheck --version`,
`bats --version`, and `rubocop --version`.

## Repo layout

- `src/<name>/` — one self-contained script or utility. Each has its own
  `Gemfile`/`Gemfile.lock` and an RSpec suite under `spec/`; some also have a
  local `lib/` (for example `src/gource_combinator/lib/gource_combinator.rb`).
  - Ruby entry points: `src/github-stats/stats.rb`,
    `src/gource_combinator/combine.rb`, `src/gmail/import.rb`,
    `src/music/love_importer.rb`, `src/photos/dater.rb`,
    `src/media_compressor/compress.rb`.
  - Bash entry points: `src/fader/fader.sh`,
    `src/gource_combinator/combine.sh`,
    `src/gource_combinator/commit_counter.sh`, `src/photos/reduce.sh`.
  - AppleScript: `src/address-book/`, `src/finder/`, `src/music/`.
- `test/` — bats suites (`test/fader.bats`, `test/run.bats`) and `test/run`,
  which runs the per-script RSpec suites under `src/*/spec`. The
  `bats-support` and `bats-assert` helpers live in `test/test_helper/`; CI
  supplies them and they are not committed.
- `.github/workflows/test.yml` — CI: `shellcheck`, `bats`, `rubocop`, and
  per-script RSpec tests. `.github/workflows/test-macos.yml` runs the
  macOS-tagged RSpec suites.
- `.github/dependabot.yml` and `.github/mergify.yml` — dependency updates and
  merge automation. Do not edit them unless the task is about that automation.
- `.agents/skills/` — coding-agent skills for this repo. Load the relevant
  one before working in its area.
- `readme.md` (lowercase) is the project readme.

## Skills

Load the relevant skill before working in its area:

- `ruby-scripts` — Ruby 2.7, Bash and AppleScript constraints and per-script
  dependencies.
- `scripts-tests` — test and verification commands, local prerequisites,
  accepted baseline and coverage limits.
- `rubocop-cleanup` — house rules for fixing RuboCop offenses in `src/**/*.rb`
  without raising limits.
- `script-authoring` — layout, CLI, dependency and test conventions for adding
  or changing a script under `src/`.
- `manual-verification` — per-script external tools, credentials and side
  effects for safe manual smoke testing.
- `rewrite-history` — squash a branch's commits into minimal logical commits.

## Worktrees and branches

- **Never commit on `main`.** `main` only points at `origin/main`; all work
  belongs on a branch.
- The primary checkout is `~/Dev/scripts`. It may hold long-lived or
  in-progress work (for example `duplicate-file-compressor`); do not switch it
  to another branch or discard its uncommitted files.
- Create each new branch in its **own worktree** from `origin/main`:
  `git worktree add <path> -b <branch> origin/main`. Use `git worktree list`
  to find authoritative paths. Do not check out one branch in two worktrees.
- Do all edits, tests and commits inside that worktree; never modify or commit
  in the primary checkout. If you do so by mistake, undo it there and redo the
  work in a worktree.
- Before editing anything, run `git worktree list` and
  `git status --short --branch` in the directory you intend to edit. If it has
  uncommitted changes unrelated to your task, stop and tell the user.
- Worktrees are separate directories, not symlinks. Changes in one do not
  affect another.
- Clean up only worktrees you created, and only after the user confirms.

## Languages and compatibility

- **Ruby 2.7 target.** Several shebangs point at `ruby@2.7` and
  `.rubocop.yml` sets `TargetRubyVersion: 2.7`. Do not introduce syntax or
  APIs newer than Ruby 2.7. CI lints with a newer Ruby while keeping the
  2.7 target.
- **Bash on macOS.** Scripts use `#!/usr/bin/env bash` and
  `set -o errexit`; keep them shellcheck-clean.
- **AppleScript is macOS-only** and has no CI coverage.
- Do not add a root `Gemfile` or a shared dependency layer. Install and run
  dependencies inside the relevant `src/<name>/` directory.
- See the `ruby-scripts` skill (`.agents/skills/ruby-scripts/SKILL.md`) for
  language-specific rules.

## Commit / git rules

- **GPG-sign every commit** (`git commit -S`). `commit.gpgsign` and
  `user.signingkey` are configured locally; do not disable them.
- Before committing, run the checks that match the change:
  - `shellcheck` on changed `.sh` files.
  - `ruby -c` on changed `.rb` files.
  - `bats test` when shell behaviour or bats tests change.
  - `test/run` when Ruby script behaviour or its specs change.
  - `rubocop` (see `rubocop-cleanup`) and confirm you added no new offenses.
  - `git diff --check`.
- Commit every meaningful change, ensuring that each commit represents a
  logical unit of work.
- When fixing code that was added in a previous commit on the same branch,
  perform a "fixup" and squash the fix into the original commit.
- Keep commit message headers shorter than 50 characters, in plain text. If
  more detail is needed, repeat the full header in the commit message body.
  Wrap the body at 70 characters per line; use backtick code refs in the body
  only.
- Do not merge, push, deploy, or delete branches unless requested.
- Before every `git commit`, re-run `git status --short --branch` and confirm
  the branch is not `main`.

## Tests and verification

Detailed, load-on-demand. See the `scripts-tests` skill
(`.agents/skills/scripts-tests/SKILL.md`) for exact run commands, local
prerequisites, the accepted baseline, and the limits of the test coverage.
`bats` needs the CI helper libraries in `test/test_helper/`; the skill shows
how to install them locally without committing them.

## Manual runs

The automated suites stub or skip external tools, network calls and user data.
Before running a script manually, read the `manual-verification` skill: several
scripts mutate files, timestamps, Apple Music or external accounts, and
`gource_combinator` writes `tmp/`, `combo.log` and `combo.csv` into the current
directory. Use temporary directories and throwaway data, and never point
destructive operations at real files, libraries or accounts without explicit
approval.

## Before finishing

Verify inside the worktree with the checks matching the change, commit there
once they pass, then sync with `origin/main`:

```sh
git fetch origin main && git rebase origin/main
```

## PR review feedback

After addressing review comments on a pull request, close the loop on the
review itself, not just in the code:

- **Resolve** every thread you actually fixed; leave threads you did not
  address open for a human.
- **Hide** (minimize) each addressed comment with the `resolved` classifier
  so it stops cluttering the PR.
- Only touch threads/comments you addressed; never resolve or hide ones you
  left unresolved.

Both need GraphQL node ids from `pullRequest.reviewThreads` (`PRRT_...` for
the thread, `PRRC_...` for each comment):

```bash
gh api graphql -f query='{repository(owner:"asbjornu",name:"scripts"){pullRequest(number:N){reviewThreads(first:50){nodes{id isResolved comments(first:5){nodes{id databaseId}}}}}}}'
gh api graphql -f query='mutation($id:ID!){resolveReviewThread(input:{threadId:$id}){thread{isResolved}}}' -f id=PRRT_...
gh api graphql -f query='mutation($id:ID!){minimizeComment(input:{subjectId:$id,classifier:RESOLVED}){minimizedComment{isMinimized}}}' -f id=PRRC_...
```
