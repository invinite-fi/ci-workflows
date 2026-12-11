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
withheld_comment="The comment was withheld because it looked like it contained a credential."

# Gives each test its own fake gh call log, verdict file and step output file.
setup() {
  export FAKE_GH_DIR FAKE_GH_LOG GITHUB_OUTPUT
  FAKE_GH_DIR="$(mktemp -d "$scratch_root/gh.XXXXXX")"
  FAKE_GH_LOG="$FAKE_GH_DIR/calls.log"
  GITHUB_OUTPUT="$FAKE_GH_DIR/output"
  verdict_file="$FAKE_GH_DIR/verdict.json"
  : > "$FAKE_GH_LOG"
  : > "$GITHUB_OUTPUT"
}

# Makes GitHub refuse every request whose arguments or body contain $1, with the error $2.
refuse() {
  printf '%s' "$1" > "$FAKE_GH_DIR/1.match"
  printf 'gh: %s\n' "$2" > "$FAKE_GH_DIR/1.err"
  echo 1 > "$FAKE_GH_DIR/1.code"
}

# Runs the script on $verdict_file with the fake gh first on PATH.
run_script() {
  stderr_output="$(PATH="$fake_gh_directory:$PATH" bash "$script_path" invinite-fi/x 12 "$sha" "$verdict_file" 2>&1 >/dev/null)"
  status=$?
  calls="$(cat "$FAKE_GH_LOG")"
  body="$(cat "$FAKE_GH_DIR/last-body" 2>/dev/null)"
  inputs="$(cat "$FAKE_GH_DIR/inputs" 2>/dev/null)"
  approve="$(sed -n 's/^approve=//p' "$GITHUB_OUTPUT")"
  reason="$(sed -n 's/^reason=//p' "$GITHUB_OUTPUT")"
}

test_not_reviewed() {
  setup
  echo '{"reviewed": false, "reason": "Claude has commented already.", "issues": []}' > "$verdict_file"
  run_script
  assert_eq 0 "$status" "not reviewed exits 0"
  assert_empty "$calls" "not reviewed posts nothing"
  assert_eq false "$approve" "not reviewed is not approved"
  assert_eq '"Claude has commented already."' "$reason" "not reviewed gives its reason"
}

test_no_issues() {
  setup
  echo '{"reviewed": true, "reason": "Nothing found.", "issues": []}' > "$verdict_file"
  run_script
  assert_eq 0 "$status" "no issues exits 0"
  assert_eq "pr comment 12 --repo invinite-fi/x --body-file" "${calls% *}" "no issues posts one comment"
  assert_contains "$body" "No issues found. Checked for bugs and CLAUDE.md compliance." "no issues says so"
  assert_eq true "$approve" "reviewed with no issues is approved"
  assert_eq '"Nothing found."' "$reason" "the reason is a JSON string"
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
  assert_eq 0 "$(grep -c "^pr comment" <<< "$calls")" "issues that are placed post no plain comment"
  assert_eq '{"body":"First.","commit_id":"'"$sha"'","path":"src/a.ts","line":7,"side":"RIGHT"}' \
    "$(jq -c -s '.[0]' <<< "$inputs")" "single-line comment on the head commit, path without ./"
  assert_eq '{"start_line":3,"start_side":"RIGHT","line":5}' \
    "$(jq -c -s '.[1] | {start_line, start_side, line}' <<< "$inputs")" "a range sends its start line"
  assert_eq false "$approve" "a review with issues is not approved"
}

test_start_line_not_before_line() {
  setup
  echo '{"reviewed": true, "reason": "", "issues": [{"path": "a", "start_line": 5, "line": 5, "body": "x"}]}' > "$verdict_file"
  run_script
  assert_eq "null" "$(jq -c '.start_line' <<< "$inputs")" "a start line equal to the line is dropped"
}

test_none_placed() {
  setup
  refuse 'pulls/12/comments' 'Validation Failed (HTTP 422)'
  cat > "$verdict_file" <<'EOF'
{"reviewed": true, "reason": "", "issues": [
  {"path": "a.ts", "line": 70, "body": "Outside the diff."},
  {"path": "b.ts", "line": 2, "body": "Also refused."}
]}
EOF
  run_script
  assert_eq 0 "$status" "issues GitHub refuses exit 0"
  assert_eq 1 "$(grep -c "^pr comment 12 --repo invinite-fi/x --body-file" <<< "$calls")" "refused issues go into one comment"
  # shellcheck disable=SC2016  # literal Markdown backticks
  assert_contains "$body" '**`a.ts:70`**' "the comment names the first issue's place"
  assert_contains "$body" "Outside the diff." "the comment holds the first issue"
  assert_contains "$body" "Also refused." "the comment holds the second issue"
}

test_some_placed() {
  setup
  refuse '"path": "a.ts"' 'Validation Failed (HTTP 422)'
  cat > "$verdict_file" <<'EOF'
{"reviewed": true, "reason": "", "issues": [
  {"path": "a.ts", "line": 70, "body": "Outside the diff."},
  {"path": "b.ts", "line": 2, "body": "On the diff."}
]}
EOF
  run_script
  assert_eq 0 "$status" "a mix of placed and refused issues exits 0"
  assert_contains "$body" "Outside the diff." "the refused issue is in the plain comment"
  if [[ "$body" == *"On the diff."* ]]; then
    echo "FAIL: the placed issue is not repeated in the plain comment"
    ASSERT_FAILURES=$((ASSERT_FAILURES + 1))
  else
    echo "PASS: the placed issue is not repeated in the plain comment"
  fi
}

test_other_gh_failure() {
  setup
  refuse 'pulls/12/comments' 'Server Error (HTTP 502)'
  echo '{"reviewed": true, "reason": "", "issues": [{"path": "a", "line": 1, "body": "x"}]}' > "$verdict_file"
  run_script
  assert_eq 1 "$status" "a failure other than 422 exits 1"
  assert_eq 0 "$(grep -c "^pr comment" <<< "$calls")" "a failure other than 422 posts no plain comment"
  assert_contains "$stderr_output" "HTTP 502" "the error names GitHub's answer"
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

test_credential_withheld() {
  local secret
  for secret in "ghs_abcdefghijklmnopqrstuvwx" "sk-ant-oat01-abcdefghijkl" "eyJabcdefghijkl.abcdefghijkl.sig"; do
    setup
    jq -n --arg secret "$secret" \
      '{reviewed: true, reason: "token \($secret)", issues: [{path: "a", line: 1, body: "Leaked \($secret) here."}]}' > "$verdict_file"
    run_script
    assert_eq "$withheld_comment" "$(jq -r .body <<< "$inputs")" "a comment holding $secret is withheld"
    assert_contains "$reason" "withheld" "a reason holding $secret is withheld"
  done
}

test_invalid_verdict() {
  setup
  echo '{"approve": true}' > "$verdict_file"
  run_script
  assert_eq 2 "$status" "invalid verdict exits 2"
  assert_empty "$calls" "invalid verdict posts nothing"
  assert_empty "$approve" "invalid verdict writes no approval"
}

test_gh_failure() {
  setup
  refuse 'pr comment' 'HTTP 502'
  echo '{"reviewed": true, "reason": "", "issues": []}' > "$verdict_file"
  run_script
  assert_eq 1 "$status" "gh failure exits 1"
  assert_contains "$stderr_output" "post-review: gh pr comment 12 failed" "gh failure says which call failed"
}

test_not_reviewed
test_no_issues
test_issues_inline
test_start_line_not_before_line
test_none_placed
test_some_placed
test_other_gh_failure
test_body_with_quotes
test_credential_withheld
test_invalid_verdict
test_gh_failure

exit "$ASSERT_FAILURES"
