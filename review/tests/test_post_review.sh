#!/usr/bin/env bash
# Tests for review/post-review.sh, with ticket-check's assert helpers and fake gh.

tests_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
library_directory="$tests_directory/../../ticket-check/tests/lib"
# shellcheck source=ticket-check/tests/lib/assert.sh
source "$library_directory/assert.sh"
script_path="$tests_directory/../post-review.sh"
fake_gh_directory="$library_directory/fake-gh"

scratch_root="$(mktemp -d)"
trap 'rm -rf "$scratch_root"' EXIT

sha=0123456789abcdef0123456789abcdef01234567

# Gives each test its own fake gh call log and verdict file.
setup() {
  export FAKE_GH_DIR FAKE_GH_LOG
  FAKE_GH_DIR="$(mktemp -d "$scratch_root/gh.XXXXXX")"
  FAKE_GH_LOG="$FAKE_GH_DIR/calls.log"
  verdict_file="$FAKE_GH_DIR/verdict.json"
  : > "$FAKE_GH_LOG"
}

# Runs the script on $verdict_file with the fake gh first on PATH.
run_script() {
  stderr_output="$(PATH="$fake_gh_directory:$PATH" bash "$script_path" invinite-fi/x 12 "$sha" "$verdict_file" 2>&1 >/dev/null)"
  status=$?
  calls="$(cat "$FAKE_GH_LOG")"
  body="$(cat "$FAKE_GH_DIR/last-body" 2>/dev/null)"
  inputs="$(cat "$FAKE_GH_DIR/inputs" 2>/dev/null)"
}

test_not_reviewed() {
  setup
  echo '{"reviewed": false, "reason": "Claude has commented already.", "issues": []}' > "$verdict_file"
  run_script
  assert_eq 0 "$status" "not reviewed exits 0"
  assert_empty "$calls" "not reviewed posts nothing"
}

test_no_issues() {
  setup
  echo '{"reviewed": true, "reason": "Nothing found.", "issues": []}' > "$verdict_file"
  run_script
  assert_eq 0 "$status" "no issues exits 0"
  assert_eq "pr comment 12 --repo invinite-fi/x --body-file" "${calls% *}" "no issues posts one comment"
  assert_contains "$body" "No issues found. Checked for bugs and CLAUDE.md compliance." "no issues says so"
}

test_issues_inline() {
  setup
  cat > "$verdict_file" <<'EOF'
{"reviewed": true, "reason": "Two bugs.", "issues": [
  {"path": "./src/a.ts", "line": 7, "body": "First."},
  {"path": "src/b.ts", "start_line": 3, "line": 5, "body": "Second."}
]}
EOF
  run_script
  assert_eq 0 "$status" "issues exit 0"
  assert_eq 2 "$(grep -c "^api repos/invinite-fi/x/pulls/12/comments --input " <<< "$calls")" "one inline comment per issue"
  assert_eq 0 "$(grep -c "^pr comment" <<< "$calls")" "issues that anchor post no plain comment"
  assert_eq '{"body":"First.","commit_id":"'"$sha"'","path":"src/a.ts","line":7,"side":"RIGHT"}' \
    "$(jq -c -s '.[0]' <<< "$inputs")" "single-line comment on the head commit, path without ./"
  assert_eq '{"start_line":3,"start_side":"RIGHT","line":5}' \
    "$(jq -c -s '.[1] | {start_line, start_side, line}' <<< "$inputs")" "a range sends its start line"
}

test_start_line_not_before_line() {
  setup
  echo '{"reviewed": true, "reason": "", "issues": [{"path": "a", "start_line": 5, "line": 5, "body": "x"}]}' > "$verdict_file"
  run_script
  assert_eq "null" "$(jq -c '.start_line' <<< "$inputs")" "a start line equal to the line is dropped"
}

test_unanchored() {
  setup
  printf 'pulls/12/comments' > "$FAKE_GH_DIR/1.match"
  echo 1 > "$FAKE_GH_DIR/1.code"
  cat > "$verdict_file" <<'EOF'
{"reviewed": true, "reason": "", "issues": [
  {"path": "a.ts", "line": 70, "body": "Outside the diff."},
  {"path": "b.ts", "line": 2, "body": "Also refused."}
]}
EOF
  run_script
  assert_eq 0 "$status" "unanchored issues exit 0"
  assert_eq 1 "$(grep -c "^pr comment 12 --repo invinite-fi/x --body-file" <<< "$calls")" "unanchored issues go into one comment"
  # shellcheck disable=SC2016  # literal Markdown backticks
  assert_contains "$body" '**`a.ts:70`**' "the comment names the first issue's place"
  assert_contains "$body" "Outside the diff." "the comment holds the first issue"
  assert_contains "$body" "Also refused." "the comment holds the second issue"
}

test_body_with_quotes() {
  local text
  # shellcheck disable=SC2016  # the text must reach gh unexpanded
  text='He said "done", `ls` and $(touch /tmp/x) \n end'
  setup
  jq -n --arg body "$text" '{reviewed: true, reason: "", issues: [{path: "a", line: 1, body: $body}]}' > "$verdict_file"
  run_script
  assert_eq "$text" "$(jq -r .body <<< "$inputs")" "quotes, backticks and substitutions reach gh unchanged"
}

test_invalid_verdict() {
  setup
  echo '{"approve": true}' > "$verdict_file"
  run_script
  assert_eq 2 "$status" "invalid verdict exits 2"
  assert_empty "$calls" "invalid verdict posts nothing"
}

test_gh_failure() {
  setup
  printf 'pr comment' > "$FAKE_GH_DIR/1.match"
  echo 1 > "$FAKE_GH_DIR/1.code"
  echo '{"reviewed": true, "reason": "", "issues": []}' > "$verdict_file"
  run_script
  assert_eq 1 "$status" "gh failure exits 1"
  assert_eq 1 "$(printf '%s\n' "$stderr_output" | grep -c .)" "gh failure prints one stderr line"
}

test_not_reviewed
test_no_issues
test_issues_inline
test_start_line_not_before_line
test_unanchored
test_body_with_quotes
test_invalid_verdict
test_gh_failure

exit "$ASSERT_FAILURES"
