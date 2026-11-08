---
name: scripts-tests
description: How to run and verify the Scripts test suites (shellcheck, RSpec via test/run, bats, rubocop, Ruby/AppleScript syntax) on macOS and in CI, the accepted baseline, and what the tests do not cover. Load before running tests or reporting test results.
license: MIT
compatibility: opencode
---

# Tests and verification

There is no rendered site or preview server; these checks are the full
verification.

## Run the checks

Run from the repository root inside your worktree:

```sh
find src -name '*.sh' -print0 | xargs -0 shellcheck
bats test
test/run
rubocop
git diff --check
```

`test/run` runs the RSpec suite in every `src/*/spec` directory with each
script's locked `Gemfile`. `test/run --macos` runs only suites tagged `:macos`
(used by the macOS workflow).

Syntax-check changed entry points and libraries:

```sh
find src -name '*.rb' -print0 | xargs -0 -n1 ruby -c
osacompile -o /dev/null src/finder/new-finder-window.applescript
```

Only syntax-check the AppleScript files that run on the current macOS; they
have no CI coverage beyond the `:macos`-tagged RSpec specs.

## Local prerequisites

- `bats` (Homebrew `bats-core`), `shellcheck`, `rubocop`, and a Ruby with
  Bundler. CI uses Ruby 3.3 via `ruby/setup-ruby`; `test/run` installs Bundler
  2.4.1 if missing and runs `bundle install` in each suite. Declare any
  non-default stdlib gems (such as `base64`) in the affected script's Gemfile.
- The bats suites load helpers from `test/test_helper/`, which CI creates.
  Install them locally (they are gitignored and must not be committed):

  ```sh
  mkdir -p test/test_helper
  git clone --depth 1 --branch v0.3.0 \
    https://github.com/bats-core/bats-support.git \
    test/test_helper/bats-support
  git clone --depth 1 --branch v2.1.0 \
    https://github.com/bats-core/bats-assert.git \
    test/test_helper/bats-assert
  ```

- Some scripts shell out to macOS-only tools (`ffmpeg`, `ffprobe`,
  `gifsicle`, `gource`, `osascript`, `plutil`, Music/Photos/Finder). The test
  suites stub or skip these; missing tools do not affect the checks above.

## Accepted baseline

- `shellcheck`: 0 findings for every `.sh` file.
- `bats test`: 14/14 tests pass (`test/fader.bats` 8/8, `test/run.bats` 6/6).
- `test/run`: all 9 per-script RSpec suites pass.
- `rubocop`: 0 offenses.
- `git diff --check`: clean.

CI runs `shellcheck`, `bats`, `rubocop`, and `test/run` on Ubuntu;
`test-macos` runs `test/run --macos` for AppleScript changes. Local Ruby and
RuboCop may differ, so a green local run is not proof of CI compatibility.

## What the tests cover

- `test/fader.bats` exercises argument validation and help output in
  `src/fader/fader.sh` using temporary files and fake tools.
- `test/run.bats` tests the per-script RSpec runner itself.
- The RSpec suites under `src/*/spec` cover argument parsing, track parsing and
  model behavior (`music`, `photos`), GitHub/Gmail/Gource clients with WebMock
  stubs (`github-stats`, `gmail`, `gource_combinator`), and the fader script.
  `address-book` and `finder` specs are tagged `:macos`, compile the
  AppleScript with `osacompile`, and check source content. The
  `media_compressor` specs use fake `ffmpeg`, `ffprobe`, `sips`, `exiftool`
  and `trash` commands; real media encoding and interactive cancellation
  (Ctrl+C, TERM, HUP) remain untested.
- There are no integration tests for live network calls, real
  `ffmpeg`/`ffprobe`/`gifsicle`/`gource` runs, or Music/Photos/Finder
  automation. Report those changes as unverified unless you ran them
  manually.

## Verification before reporting done

- Run the checks that match the change; do not claim a suite passed if its
  helper prerequisites were missing.
- Check `git diff --check` before committing.
- Commit messages: GPG-signed, header under 50 characters, body wrapped at 70.
- After committing inside the worktree, run
  `git fetch origin main && git rebase origin/main`.
