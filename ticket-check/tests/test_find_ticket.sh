#!/usr/bin/env bash
# Tests for ticket-check/find-ticket.sh.

tests_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/assert.sh
source "$tests_directory/lib/assert.sh"
script_path="$tests_directory/../find-ticket.sh"
fake_gh_directory="$tests_directory/lib/fake-gh"


scratch_root="$(mktemp -d)"
trap 'rm -rf "$scratch_root"' EXIT

# Gives each test its own fake gh answers, call log and pull request body file.
setup() {
  export FAKE_GH_DIR FAKE_GH_LOG body_file
  FAKE_GH_DIR="$(mktemp -d "$scratch_root/gh.XXXXXX")"
  FAKE_GH_LOG="$FAKE_GH_DIR/calls.log"
  body_file="$FAKE_GH_DIR/body.txt"
  : > "$FAKE_GH_LOG"
}

# Adds a canned gh answer: a text to find in the arguments, the output, the exit code.
add_answer() {
  local number="$1" match_text="$2" output="$3" code="${4:-0}"
  printf '%s' "$match_text" > "$FAKE_GH_DIR/$number.match"
  printf '%s' "$output" > "$FAKE_GH_DIR/$number.out"
  echo "$code" > "$FAKE_GH_DIR/$number.code"
}

# Runs the script with the fake gh first on PATH; sets output and status.
run_script() {
  local repository="$1" branch="$2"
  output="$(PATH="$fake_gh_directory:$PATH" bash "$script_path" "$repository" "$body_file" "$branch" 2>/dev/null)"
  status=$?
}

test_refs_same_repo() {
  setup
  printf 'Refs #12\n' > "$body_file"
  add_answer 1 "api repos/invinite-fi/x/issues/12" '{"state":"open","type":{"name":"Task"}}'
  run_script invinite-fi/x feat/x
  assert_eq 12 "$output" "Refs #12 finds ticket 12"
}

test_refs_full_name() {
  setup
  printf 'Refs invinite-fi/x#12\n' > "$body_file"
  add_answer 1 "api repos/invinite-fi/x/issues/12" '{"state":"open","type":{"name":"Task"}}'
  run_script invinite-fi/x feat/x
  assert_eq 12 "$output" "Refs with full repository name finds ticket 12"
}

test_refs_case_colon() {
  setup
  printf 'refs: #12\n' > "$body_file"
  add_answer 1 "api repos/invinite-fi/x/issues/12" '{"state":"open","type":{"name":"Task"}}'
  run_script invinite-fi/x feat/x
  assert_eq 12 "$output" "lower case refs with a colon finds ticket 12"
}

test_refs_other_repo_ignored() {
  setup
  printf 'Refs invinite-fi/y#3\n' > "$body_file"
  add_answer 1 "api repos/invinite-fi/y/issues/3" '{"state":"open","type":{"name":"Task"}}'
  add_answer 2 "issue list" '[]'
  run_script invinite-fi/x feat/x
  assert_empty "$output" "Refs to another repository is ignored"
  assert_eq 0 "$status" "exit status is 0"
}

test_refs_in_code_fence_ignored() {
  setup
  printf 'text\n```\nRefs #12\n```\n' > "$body_file"
  add_answer 1 "api repos/invinite-fi/x/issues/12" '{"state":"open","type":{"name":"Task"}}'
  add_answer 2 "issue list" '[{"number":5,"body":"Branch: feat/x"}]'
  add_answer 3 "api repos/invinite-fi/x/issues/5" '{"state":"open","type":{"name":"Task"}}'
  run_script invinite-fi/x feat/x
  assert_eq 5 "$output" "Refs in a code fence falls through to the branch search"
}

test_refs_after_code_fence_counts() {
  setup
  printf '```bash\nx\n```\nRefs #12\n' > "$body_file"
  add_answer 1 "api repos/invinite-fi/x/issues/12" '{"state":"open","type":{"name":"Task"}}'
  run_script invinite-fi/x feat/x
  assert_eq 12 "$output" "Refs after a closed code fence counts"
}

test_refs_not_found_falls_through() {
  setup
  printf 'Refs #99999\n' > "$body_file"
  add_answer 1 "api repos/invinite-fi/x/issues/99999" '' 1
  printf 'gh: Not Found (HTTP 404)\n' > "$FAKE_GH_DIR/1.err"
  add_answer 2 "issue list" '[{"number":5,"body":"Branch: feat/x"}]'
  add_answer 3 "api repos/invinite-fi/x/issues/5" '{"state":"open","type":{"name":"Task"}}'
  run_script invinite-fi/x feat/x
  assert_eq 5 "$output" "missing Refs issue falls through to the branch search"
  assert_eq 0 "$status" "exit status is 0"
}

test_refs_is_pull_request_falls_through() {
  setup
  printf 'Refs #12\n' > "$body_file"
  add_answer 1 "api repos/invinite-fi/x/issues/12" '{"state":"open","type":{"name":"Task"},"pull_request":{"url":"u"}}'
  add_answer 2 "issue list" '[{"number":5,"body":"Branch: feat/x"}]'
  add_answer 3 "api repos/invinite-fi/x/issues/5" '{"state":"open","type":{"name":"Task"}}'
  run_script invinite-fi/x feat/x
  assert_eq 5 "$output" "Refs to a pull request falls through to the branch search"
}

test_refs_untyped_falls_through() {
  setup
  printf 'Refs #12\n' > "$body_file"
  add_answer 1 "api repos/invinite-fi/x/issues/12" '{"state":"open","type":null}'
  add_answer 2 "issue list" '[{"number":5,"body":"Branch: feat/x"}]'
  add_answer 3 "api repos/invinite-fi/x/issues/5" '{"state":"open","type":{"name":"Bug"}}'
  run_script invinite-fi/x feat/x
  assert_eq 5 "$output" "Refs to an untyped issue falls through to the branch search"
}

test_branch_candidate_without_type_skipped() {
  setup
  : > "$body_file"
  add_answer 1 "issue list" '[{"number":4,"body":"Branch: feat/x"},{"number":9,"body":"Branch: feat/x"}]'
  add_answer 2 "api repos/invinite-fi/x/issues/4" '{"state":"open","type":null}'
  add_answer 3 "api repos/invinite-fi/x/issues/9" '{"state":"open","type":{"name":"Task"}}'
  run_script invinite-fi/x feat/x
  assert_eq 9 "$output" "candidate without a type is skipped, the next Task is printed"
}

test_refs_api_other_failure() {
  setup
  printf 'Refs #12\n' > "$body_file"
  add_answer 1 "api repos/invinite-fi/x/issues/12" '' 1
  printf 'gh: Server Error (HTTP 500)\n' > "$FAKE_GH_DIR/1.err"
  run_script invinite-fi/x feat/x
  assert_eq 1 "$status" "other gh api failure exits 1"
}

test_refs_closed() {
  setup
  printf 'Refs #12\n' > "$body_file"
  add_answer 1 "api repos/invinite-fi/x/issues/12" '{"state":"closed"}'
  add_answer 2 "issue list" '[{"number":5,"body":"Branch: feat/x"}]'
  add_answer 3 "api repos/invinite-fi/x/issues/5" '{"state":"open","type":{"name":"Task"}}'
  run_script invinite-fi/x feat/x
  assert_empty "$output" "closed ticket prints nothing"
  assert_eq 0 "$status" "exit status is 0"
  local log
  log="$(cat "$FAKE_GH_LOG")"
  if [[ "$log" == *"issue list"* ]]; then
    echo "FAIL: no issue list call after a closed ticket"
    ASSERT_FAILURES=$((ASSERT_FAILURES + 1))
  else
    echo "PASS: no issue list call after a closed ticket"
  fi
}

test_branch_match_crlf() {
  setup
  : > "$body_file"
  add_answer 1 "issue list" '[{"number":7,"body":"## Goal\r\n\r\nx\r\n\r\nBranch: feat/x\r\n"}]'
  add_answer 2 "api repos/invinite-fi/x/issues/7" '{"state":"open","type":{"name":"Task"}}'
  run_script invinite-fi/x feat/x
  assert_eq 7 "$output" "CRLF issue body matches the branch line"
}

test_branch_prefix_not_match() {
  setup
  : > "$body_file"
  add_answer 1 "issue list" '[{"number":7,"body":"Branch: feat/x-2"}]'
  run_script invinite-fi/x feat/x
  assert_empty "$output" "longer branch name does not match"
}

test_branch_lowest_number() {
  setup
  : > "$body_file"
  add_answer 1 "issue list" '[{"number":9,"body":"Branch: feat/x"},{"number":4,"body":"Branch: other\nBranch: feat/x"}]'
  add_answer 2 "api repos/invinite-fi/x/issues/4" '{"state":"open","type":{"name":"Task"}}'
  add_answer 3 "api repos/invinite-fi/x/issues/9" '{"state":"open","type":{"name":"Task"}}'
  run_script invinite-fi/x feat/x
  assert_eq 4 "$output" "lowest matching number wins"
}

test_branch_search_quoting() {
  setup
  : > "$body_file"
  add_answer 1 "issue list" '[]'
  run_script invinite-fi/x 'feat/$(touch pwned)"x'
  assert_contains "$(cat "$FAKE_GH_LOG")" '"Branch: feat/$(touch pwned)\"x" in:body' "branch is quoted in the search"
  assert_eq 0 "$status" "exit status is 0"
  if [[ -e pwned ]]; then
    echo "FAIL: branch was not evaluated by the shell"
    rm -f pwned
    ASSERT_FAILURES=$((ASSERT_FAILURES + 1))
  else
    echo "PASS: branch was not evaluated by the shell"
  fi
}

test_gh_fails() {
  setup
  : > "$body_file"
  add_answer 1 "issue list" '' 1
  run_script invinite-fi/x feat/x
  assert_eq 1 "$status" "gh failure exits 1"
  assert_empty "$output" "nothing on stdout when gh fails"
}

for test_name in $(compgen -A function | grep '^test_'); do
  "$test_name"
done

if [[ "$ASSERT_FAILURES" -gt 0 ]]; then
  echo "$ASSERT_FAILURES assertion(s) failed"
  exit 1
fi
