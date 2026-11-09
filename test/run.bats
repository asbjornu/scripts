#!/usr/bin/env bats

setup() {
  load 'test_helper/bats-support/load'
  load 'test_helper/bats-assert/load'
  DIR="$( cd "$( dirname "$BATS_TEST_FILENAME" )" >/dev/null 2>&1 && pwd )"
  TEST_REPO="$(mktemp -d)"
  mkdir -p "$TEST_REPO/test" "$TEST_REPO/bin"
  cp "$DIR/run" "$TEST_REPO/test/run"
  chmod +x "$TEST_REPO/test/run"

  cat > "$TEST_REPO/bin/gem" <<'GEM'
#!/usr/bin/env bash
exit 0
GEM
  cat > "$TEST_REPO/bin/bundle" <<'BUNDLE'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$BUNDLE_LOG"
if [[ "${FAKE_BUNDLE_FAIL:-0}" == "1" && "$*" == *"exec rspec"* ]]; then
  exit 1
fi
exit 0
BUNDLE
  chmod +x "$TEST_REPO/bin/gem" "$TEST_REPO/bin/bundle"
  export BUNDLE_LOG="$TEST_REPO/bundle.log"
  export PATH="$TEST_REPO/bin:$PATH"
}

teardown() {
  rm -rf "$TEST_REPO"
}

make_spec() {
  local dir="$1"
  local tag="${2:-}"
  mkdir -p "$TEST_REPO/$dir/spec"
  if [[ -n "$tag" ]]; then
    printf "RSpec.describe 'demo', %s do\nend\n" "$tag" > "$TEST_REPO/$dir/spec/demo_spec.rb"
  else
    printf "RSpec.describe 'demo' do\nend\n" > "$TEST_REPO/$dir/spec/demo_spec.rb"
  fi
}

@test "invalid option prints usage and exits 2" {
  run "$DIR/run" --bogus
  assert_failure 2
  assert_output --partial "Usage:"
  assert_output --partial "[--macos]"
}

@test "exits with an error when no suites exist" {
  run "$TEST_REPO/test/run"
  assert_failure 1
  assert_output --partial "No per-script RSpec suites found."
}

@test "runs all discovered suites" {
  make_spec "src/demo"
  run "$TEST_REPO/test/run"
  assert_success
  assert_output --partial "==> src/demo"
  assert_output --partial "All 1 suites passed."
  run grep -q 'exec rspec' "$BUNDLE_LOG"
  assert_success
  run grep -q -- '--tag macos' "$BUNDLE_LOG"
  assert_failure
}

@test "--macos skips suites without macOS tags" {
  make_spec "src/demo"
  run "$TEST_REPO/test/run" --macos
  assert_success
  assert_output --partial "No macOS-tagged RSpec suites found."
  run test ! -f "$BUNDLE_LOG"
  assert_success
}

@test "--macos runs only tagged suites with --tag macos" {
  make_spec "src/demo"
  make_spec "src/applescript" ":macos"
  run "$TEST_REPO/test/run" --macos
  assert_success
  assert_output --partial "==> src/applescript"
  refute_output --partial "==> src/demo"
  assert_output --partial "All 1 suites passed."
  run grep -q -- 'exec rspec --tag macos' "$BUNDLE_LOG"
  assert_success
}

@test "reports suite failures and exits 1" {
  make_spec "src/demo"
  run env FAKE_BUNDLE_FAIL=1 "$TEST_REPO/test/run"
  assert_failure 1
  assert_output --partial "==> src/demo"
  assert_output --partial "FAILED"
  assert_output --partial "1 of 1 suites failed."
}
