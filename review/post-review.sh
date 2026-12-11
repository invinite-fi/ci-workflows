#!/usr/bin/env bash
# Posts Claude's review of a pull request: an inline comment per issue, or one
# comment when the review found none. Issues GitHub will not place on the diff
# (HTTP 422) go together into one plain comment. Text that looks like it holds
# a credential is withheld.
# Usage: post-review.sh <owner/repo> <pr-number> <head-sha> <verdict-file>
# The verdict file is Claude's structured output:
#   {"reviewed": bool, "reason": str, "issues": [{"path", "line", "start_line"?, "body"}]}
# Writes approve (reviewed, no issues) and reason (a JSON string) to
# $GITHUB_OUTPUT when it is set. Posts nothing when Claude did not review.
# Exits 0 on success, 1 when gh fails, 2 for an invalid verdict.

repository="$1"
pull_request_number="$2"
head_sha="$3"
verdict_file="$4"

credential='gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-ant-[A-Za-z0-9_-]{10,}|eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}'

fail() {
  echo "post-review: $1" >&2
  exit 1
}

if ! jq -e '(.reviewed | type == "boolean") and (.issues | type == "array")' "$verdict_file" > /dev/null 2>&1; then
  echo "post-review: the verdict needs a boolean reviewed and an issues array" >&2
  exit 2
fi

work_directory="$(mktemp -d)"
trap 'rm -rf "$work_directory"' EXIT

verdict="$work_directory/verdict.json"
jq --arg credential "$credential" '
  def withhold(what): if test($credential) then "The \(what) was withheld because it looked like it contained a credential." else . end;
  .reason = ((.reason // "") | withhold("reason"))
  | .issues |= map(.body |= withhold("comment"))
' "$verdict_file" > "$verdict"

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  {
    echo "approve=$(jq '.reviewed and (.issues | length == 0)' "$verdict")"
    echo "reason=$(jq -c .reason "$verdict")"
  } >> "$GITHUB_OUTPUT"
fi

if [[ "$(jq -r .reviewed "$verdict")" != "true" ]]; then
  echo "Not reviewed: $(jq -r .reason "$verdict")"
  exit 0
fi

issue_count="$(jq '.issues | length' "$verdict")"
if [[ "$issue_count" -eq 0 ]]; then
  printf '## Code review\n\nNo issues found. Checked for bugs and CLAUDE.md compliance.\n' > "$work_directory/body.md"
  gh pr comment "$pull_request_number" --repo "$repository" --body-file "$work_directory/body.md" > /dev/null \
    || fail "gh pr comment $pull_request_number failed"
  exit 0
fi

: > "$work_directory/unanchored.md"
for ((index = 0; index < issue_count; index++)); do
  jq --arg sha "$head_sha" --argjson i "$index" '
    .issues[$i]
    | {body, commit_id: $sha, path: (.path | ltrimstr("./")), line, side: "RIGHT"}
      + (if (.start_line // .line) < .line then {start_line, start_side: "RIGHT"} else {} end)
  ' "$verdict" > "$work_directory/comment.json"
  place="$(jq -r '"\(.path):\(.line)"' "$work_directory/comment.json")"
  if ! error="$(gh api "repos/$repository/pulls/$pull_request_number/comments" --input "$work_directory/comment.json" 2>&1 > /dev/null)"; then
    [[ "$error" == *"HTTP 422"* ]] || fail "inline comment on $place failed: $error"
    echo "Not placed on the diff: $place"
    jq -r '"**`\(.path):\(.line)`**\n\n\(.body)\n"' "$work_directory/comment.json" >> "$work_directory/unanchored.md"
  fi
done

if [[ -s "$work_directory/unanchored.md" ]]; then
  {
    printf '## Code review\n\nGitHub would not place these comments on the diff:\n\n'
    cat "$work_directory/unanchored.md"
  } > "$work_directory/body.md"
  gh pr comment "$pull_request_number" --repo "$repository" --body-file "$work_directory/body.md" > /dev/null \
    || fail "gh pr comment $pull_request_number failed"
fi
