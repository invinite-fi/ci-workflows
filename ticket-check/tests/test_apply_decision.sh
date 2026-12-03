#!/usr/bin/env bash
# Tests for ticket-check/apply-decision.sh.

tests_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/assert.sh
source "$tests_directory/lib/assert.sh"
script_path="$tests_directory/../apply-decision.sh"
fake_gh_directory="$tests_directory/lib/fake-gh"

scratch_root="$(mktemp -d)"
trap 'rm -rf "$scratch_root"' EXIT

marker='<!-- work-board:ticket-check -->'
merged_question='Is the goal of this ticket met? Close the ticket if it is.'
other_branch_note='This ticket stays open: the pull request was merged into `develop`, not into the default branch `main`.'
closed_question='This pull request was closed without merging. Does the work continue in another pull request, or is it dropped? Close this ticket as not planned if it is dropped.'

# Gives each test its own fake gh call log and comment file.
setup() {
  export FAKE_GH_DIR FAKE_GH_LOG
  FAKE_GH_DIR="$(mktemp -d "$scratch_root/gh.XXXXXX")"
  FAKE_GH_LOG="$FAKE_GH_DIR/calls.log"
  comment_file="$FAKE_GH_DIR/comment.txt"
  : > "$FAKE_GH_LOG"
  printf 'The goal is covered.\n' > "$comment_file"
}

# Runs the script with the fake gh first on PATH; sets status and stderr_output. Base and default branch are main unless given.
run_script() {
  local merged="$1" decision="$2" assignees="$3" base_branch="${4-main}" default_branch="${5-main}"
  stderr_output="$(PATH="$fake_gh_directory:$PATH" bash "$script_path" invinite-fi/x 7 12 "$merged" "$decision" "$comment_file" "$assignees" "$base_branch" "$default_branch" 2>&1 >/dev/null)"
  status=$?
  first_call="$(head -n 1 "$FAKE_GH_LOG")"
  body="$(cat "$FAKE_GH_DIR/last-body" 2>/dev/null)"
}

assert_not_contains() {
  local haystack="$1" needle="$2" name="$3"
  if [[ "$haystack" != *"$needle"* ]]; then
    echo "PASS: $name"
  else
    echo "FAIL: $name"
    echo "  expected not to contain: $needle"
    ASSERT_FAILURES=$((ASSERT_FAILURES + 1))
  fi
}

test_merged_met() {
  setup
  run_script true met "alice,bob"
  assert_contains "$first_call" "issue close 7 --repo invinite-fi/x --reason completed --comment" "merged and met closes the ticket as completed"
  assert_eq "$marker" "$(printf '%s\n' "$body" | head -n 1)" "merged and met body starts with the marker"
  assert_contains "$body" "**Ticket check for #12, merged: Goal met**" "merged and met heading"
  assert_contains "$body" "The goal is covered." "merged and met includes the comment"
  assert_not_contains "$body" "?" "merged and met has no question"
  assert_not_contains "$body" "@" "merged and met has no mentions"
}

test_merged_not_met() {
  setup
  run_script true not_met "alice,bob"
  assert_contains "$first_call" "issue comment 7 --repo invinite-fi/x --body-file" "merged and not met comments"
  assert_eq "$marker" "$(printf '%s\n' "$body" | head -n 1)" "merged and not met body starts with the marker"
  assert_contains "$body" "**Ticket check for #12, merged: Goal not met**" "merged and not met heading"
  assert_not_contains "$body" "?" "merged and not met has no question"
  assert_not_contains "$body" "@" "merged and not met has no mentions"
}

test_merged_unsure() {
  setup
  run_script true unsure "alice,bob"
  assert_contains "$first_call" "issue comment 7 --repo invinite-fi/x --body-file" "merged and unsure comments"
  assert_eq "$marker" "$(printf '%s\n' "$body" | head -n 1)" "merged and unsure body starts with the marker"
  assert_contains "$body" "**Ticket check for #12, merged: Not sure**" "merged and unsure heading"
  assert_contains "$body" "$merged_question" "merged and unsure asks the question"
  assert_eq "@alice @bob" "$(printf '%s\n' "$body" | tail -n 1)" "merged and unsure mentions the assignees on the last line"
}

test_not_merged() {
  local decision
  for decision in met not_met unsure; do
    setup
    run_script false "$decision" "alice,bob"
    assert_contains "$first_call" "issue comment 7 --repo invinite-fi/x --body-file" "not merged and $decision comments"
    assert_not_contains "$(cat "$FAKE_GH_LOG")" "issue close" "not merged and $decision never closes"
    assert_eq "$marker" "$(printf '%s\n' "$body" | head -n 1)" "not merged and $decision body starts with the marker"
    assert_contains "$body" "**Ticket check for #12, closed without merging: " "not merged and $decision heading"
    assert_contains "$body" "$closed_question" "not merged and $decision asks the question"
    assert_eq "@alice @bob" "$(printf '%s\n' "$body" | tail -n 1)" "not merged and $decision mentions the assignees"
  done
  setup
  run_script false not_met "alice"
  assert_contains "$body" "closed without merging: Goal not met**" "not merged and not met outcome"
}

test_merged_met_other_branch() {
  setup
  run_script true met "alice" develop main
  assert_contains "$first_call" "issue comment 7 --repo invinite-fi/x --body-file" "met into another branch comments"
  assert_not_contains "$(cat "$FAKE_GH_LOG")" "issue close" "met into another branch never closes"
  assert_eq "$marker" "$(printf '%s\n' "$body" | head -n 1)" "met into another branch body starts with the marker"
  assert_contains "$body" "**Ticket check for #12, merged into \`develop\`: Goal met**" "met into another branch heading names the branch"
  assert_contains "$body" "$other_branch_note" "met into another branch says why the ticket stays open"
}

test_merged_not_met_other_branch() {
  setup
  run_script true not_met "alice" release/1.2 main
  assert_contains "$first_call" "issue comment 7 --repo invinite-fi/x --body-file" "not met into another branch comments"
  assert_contains "$body" "**Ticket check for #12, merged into \`release/1.2\`: Goal not met**" "not met into another branch heading names the branch"
}

test_not_merged_other_branch() {
  setup
  run_script false met "alice" develop main
  assert_contains "$body" "**Ticket check for #12, closed without merging: Goal met**" "unmerged into another branch keeps the closed heading"
  assert_not_contains "$body" "merged into" "unmerged into another branch names no branch"
}

test_missing_branch_names() {
  setup
  run_script true met "alice" "" main
  assert_eq 2 "$status" "empty base branch exits 2"
  assert_empty "$(cat "$FAKE_GH_LOG")" "empty base branch makes no gh call"
  setup
  run_script true met "alice" main ""
  assert_eq 2 "$status" "empty default branch exits 2"
  assert_empty "$(cat "$FAKE_GH_LOG")" "empty default branch makes no gh call"
}

test_no_assignees() {
  setup
  run_script true unsure ""
  assert_contains "$body" "$merged_question" "empty assignees still asks the question"
  assert_not_contains "$body" "@" "empty assignees gives no mention line"
  setup
  run_script true unsure ",alice,,bob,"
  assert_eq "@alice @bob" "$(printf '%s\n' "$body" | tail -n 1)" "empty assignee items are ignored"
}

test_invalid_decision() {
  setup
  run_script true maybe "alice"
  assert_eq 2 "$status" "invalid decision exits 2"
  assert_empty "$(cat "$FAKE_GH_LOG")" "invalid decision makes no gh call"
}

test_invalid_merged() {
  setup
  run_script yes met "alice"
  assert_eq 2 "$status" "invalid merged exits 2"
  assert_empty "$(cat "$FAKE_GH_LOG")" "invalid merged makes no gh call"
}

test_comment_with_quotes() {
  local text
  text="He said \"done\", \`ls\` and \$(touch /tmp/x) \\n end"
  setup
  printf '%s\n' "$text" > "$comment_file"
  run_script true met "alice"
  assert_contains "$body" "$text" "quotes, backticks and substitutions reach gh unchanged on close"
  setup
  printf '%s\n' "$text" > "$comment_file"
  run_script true not_met "alice"
  assert_contains "$body" "$text" "quotes, backticks and substitutions reach gh unchanged on comment"
}

test_gh_failure() {
  setup
  printf 'issue' > "$FAKE_GH_DIR/1.match"
  echo 1 > "$FAKE_GH_DIR/1.code"
  run_script true not_met "alice"
  assert_eq 1 "$status" "gh failure exits 1"
  assert_eq 1 "$(printf '%s\n' "$stderr_output" | grep -c .)" "gh failure prints one stderr line"
}

test_comment_with_credential_withheld() {
  local secret fixed
  fixed="The ticket check's comment was withheld because it looked like it contained a credential."
  for secret in "ghp_abcdefghijklmnopqrstuvwx" "github_pat_abcdefghijklmnopqrstuvwx" "sk-ant-abcdefghijkl" "eyJabcdefghijkl.abcdefghijkl.sig"; do
    setup
    printf 'Done, token %s here.\n' "$secret" > "$comment_file"
    run_script true not_met "alice"
    assert_contains "$body" "$fixed" "credential $secret is replaced by the fixed sentence"
    assert_not_contains "$body" "$secret" "credential $secret is not in the body"
  done
}

test_comment_without_credential_kept() {
  setup
  printf 'The gh_ prefix helper was renamed.\n' > "$comment_file"
  run_script true not_met "alice"
  assert_contains "$body" "The gh_ prefix helper was renamed." "harmless gh_ word is kept"
}

test_merged_met
test_merged_not_met
test_merged_unsure
test_not_merged
test_merged_met_other_branch
test_merged_not_met_other_branch
test_not_merged_other_branch
test_missing_branch_names
test_no_assignees
test_invalid_decision
test_invalid_merged
test_comment_with_quotes
test_gh_failure
test_comment_with_credential_withheld
test_comment_without_credential_kept

exit "$ASSERT_FAILURES"
