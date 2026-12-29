---
name: rubocop-cleanup
description: Use when running or fixing RuboCop violations in src/**/*.rb — house rules for refactoring Metrics/* offenses instead of raising limits in .rubocop.yml or .rubocop_todo.yml.
license: MIT
compatibility: opencode
---

# RuboCop cleanup

Run `rubocop` (from the repository root or on changed Ruby files) before
considering Ruby changes done — `test/run`, `bats test` and `shellcheck` do not
run RuboCop.

## Metrics/* violations

Fix `Metrics/*` violations (`MethodLength`, `ClassLength`, `ModuleLength`,
`AbcSize`, `PerceivedComplexity`, etc.) by refactoring, not by raising limits
in `.rubocop.yml` or `.rubocop_todo.yml`:

- Extract private helper methods for distinct steps in long methods.
- Replace long `case`/`if` chains with data-driven lookup tables where branches
  are just data.
- Split an oversized module or class into focused files under its own `lib/`
  directory (as `src/music/lib/` splits args, track and track_parser) rather
  than raising `Metrics/ModuleLength` or `Metrics/ClassLength`.

`.rubocop_todo.yml` holds grandfathered limits for existing code. Do not raise
them to silence new offenses, and prefer removing or lowering entries as the
code is cleaned up. Touch `.rubocop.yml` limits only as an absolute last
resort, never first.

## Inline disables

Fix cops instead of adding inline disables. If a rule genuinely cannot apply,
prefer a narrowly scoped inline disable with a comment explaining why, or
configure the rule in `.rubocop.yml`/`.rubocop_todo.yml` with a short reason.
Keep Ruby 2.7 compatibility (see `ruby-scripts`).
