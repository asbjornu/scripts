---
name: manual-verification
description: Use when manually running or smoke-testing a script, or when a change touches external tools, credentials or destructive file/account actions — required macOS tools, side effects and safe test setups per script.
license: MIT
compatibility: opencode
---

# Manual verification and side effects

The automated checks stub or skip external tools, network calls and user data;
run them first (see `scripts-tests`). Before running a script manually, use a
temporary directory and throwaway data. Never point destructive operations at
real photos, music libraries, contacts or accounts without explicit approval.

## Per-script tools and side effects

| Script | Needs | Side effects / safe checks |
| --- | --- | --- |
| `media_compressor/compress.rb` | `ffmpeg`, `ffprobe`, `sips`, `exiftool`, `trash` (macOS `/usr/bin/trash` fallback) | Dry-run by default; `--apply` replaces media files, moves originals and replaced outputs to the macOS Trash, creates private `.mc-*` temporary/recovery files, and optionally writes a JSON `--report`. Run only against throwaway directories; specs use fake tools. |
| `fader/fader.sh` | `ffmpeg`, `ffprobe`, `bc` | Writes `<input>.mp4` or `<input>_<w>x<h>.mp4` beside the input; run on a temp copy. Specs use fake tools. |
| `photos/reduce.sh` | `gifsicle`, GNU `grep` (`-P`) | Copies input to output, then deletes every other frame from output; test with temp GIFs. |
| `photos/dater.rb` | `touch` | Rewrites directory and file timestamps under the given path; only run on a disposable copy. Specs cover args only. |
| `music/love_importer.rb` | `osascript`, Apple Music/Music app | Sets `loved` on matching library tracks; `contains` matching can hit the wrong track. Do not run against a real library unless asked. Specs cover args/XML only. |
| `github-stats/stats.rb` | GitHub API, `GITHUB_TOKEN` or interactive credentials | Legacy script requires a `lib/gource_combinator` that is not present in its directory; specs use WebMock. |
| `gource_combinator/combine.rb` | `git`, `gource`, GitHub API, `GITHUB_TOKEN` or interactive credentials | Clones/updates repos into `tmp/repos` and writes `combo.log` in CWD; run from a scratch directory/worktree. |
| `gource_combinator/combine.sh` | `git`, `gource`, `curl` | Hard-coded `PayEx` repo list; writes `tmp/`, `combo.log` and `combo.csv` in CWD. `--no-clone` skips clone/update. |
| `gource_combinator/commit_counter.sh` | `git` | Clones the hard-coded repo list into `tmp/repos` in CWD; `--date` is required. |
| `gmail/import.rb` | Gmail API OAuth client JSON/token, `google-apis-gmail_v1` | Imports `.mime` files into a real Gmail account and modifies labels; read `src/gmail/readme.md`; never run live in tests. Specs use WebMock. |
| `address-book/export-address-book.applescript` | Address Book/Contacts, `osascript` | Prompts for folder and groups and writes `.vcf` files; macOS only, specs compile and source-check. |
| `finder/new-finder-window.applescript` | Finder, `osascript` | Opens the home folder in Finder; macOS only. |
| `music/volume-up.appplescript`, `volume-down.applescript` | Music/system volume, `osascript` | Adjusts output volume by ±2; note the existing typo in the `volume-up.appplescript` filename. |

## Rules

- Prefer automated specs. If behaviour depends on a real tool or macOS
  service, state that manual verification was not run.
- Never commit credentials, tokens, generated logs or videos; `.gitignore`
  ignores `tmp`, `*.log*`, `gource_combinator/combo.csv` and `*.mp4`.
- `gource_combinator` writes into the current working directory: run it from
  a scratch directory, not the primary checkout.
- Clean up temporary files and directories you create.
