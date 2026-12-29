---
name: script-authoring
description: Use when adding or modifying a script under src/ — layout, CLI conventions, per-script Gemfiles, RSpec/bats tests and dependency declarations.
license: MIT
compatibility: opencode
---

# Script authoring

## Layout

- One self-contained tool per directory: `src/<name>/`.
- Entry points:
  - Ruby: `#!/usr/bin/env ruby` with `require_relative` for local modules.
  - Bash: `#!/usr/bin/env bash`, `set -o errexit`, and `[[ ... ]]` checks.
  - AppleScript: `.applescript` files, tab-indented.
  Existing legacy scripts may still use hard-coded Homebrew Ruby shebangs; do
  not copy those into new files.
- Put reusable Ruby code in `src/<name>/lib/` and require it with
  `require_relative`. Shared/testable CLI parsers live in `lib/args.rb` for
  `docopt`-based scripts (`music`, `photos`).
- Keep entry-point scripts executable only when they are meant to be run
  directly; AppleScript snippets need not be executable.

## CLI behavior

- Provide a clear usage/help message using the pattern already used in that
  script directory (bash `parse_args`, `docopt`, etc.) rather than introducing
  a new CLI framework.
- Require explicit arguments for destructive operations (move, delete, retag,
  re-date, import or mutate accounts); print usage and exit non-zero when
  missing. See `manual-verification` for the side effects of each script.
- Exit non-zero on invalid input and avoid destructive defaults.
- Keep changes scoped: do not refactor unrelated legacy code, hard-coded repo
  lists or TODOs unless the task asks.

## Dependencies

- Each script owns its `Gemfile` and `Gemfile.lock`; there is no root Gemfile.
  Add gems to the script's Gemfile and run `bundle install` inside that
  directory.
- Declare non-default stdlib gems explicitly (for example `base64`) so the
  suites load on newer Ruby versions as well as CI's Ruby 3.3.
- Do not commit `tmp/`, logs, generated videos, bundle output or
  `test/test_helper/`.

## Tests

- Put specs under `src/<name>/spec/` with `.rspec` (`--require spec_helper`,
  `--format progress`) and `spec/spec_helper.rb` requiring `bundler/setup`.
  Copy the standard RSpec config block used by sibling scripts.
- `test/run` discovers every `src/*/spec` directory automatically; no
  registration is needed. Run `test/run` for all suites or
  `cd src/<name> && bundle exec rspec` for one.
- Stub network calls with WebMock (see `gmail`, `github-stats`,
  `gource_combinator`). Use `Dir.mktmpdir` and fake tool binaries on `PATH`
  for shell/external-command tests (see `fader`). Keep specs independent of
  real user files, accounts and live tools.
- Tag macOS-only AppleScript specs with `:macos`, compile with `osacompile`
  and skip off macOS (see `address-book`, `finder`).
- Add bats tests under `test/` for shell-script behaviour; load the helpers
  from `test/test_helper/`.
- Update the Repo layout section in `AGENTS.md` when adding or removing an
  entry point.
