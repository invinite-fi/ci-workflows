#!/usr/bin/env bash
# Posts Claude's review of a pull request: an inline comment per issue, or one
# comment when the review found none. Issues GitHub will not anchor to the diff
# go together into one plain comment.
# Usage: post-review.sh <owner/repo> <pr-number> <head-sha> <verdict-file>
# The verdict file is Claude's structured output:
#   {"reviewed": bool, "reason": str, "issues": [{"path", "line", "start_line"?, "body"}]}
# Posts nothing when Claude did not review. Exits 0 on success, 1 when gh
# fails, 2 for an invalid verdict.

repository="$1"
pull_request_number="$2"
head_sha="$3"
verdict_file="$4"

fail() {
  echo "post-review: $1" >&2
  exit 1
}

if ! jq -e '(.reviewed | type == "boolean") and (.issues | type == "array")' "$verdict_file" > /dev/null 2>&1; then
  echo "post-review: the verdict needs a boolean reviewed and an issues array" >&2
  exit 2
fi

if [[ "$(jq -r .reviewed "$verdict_file")" != "true" ]]; then
  echo "Not reviewed: $(jq -r '.reason // ""' "$verdict_file")"
  exit 0
fi

work_directory="$(mktemp -d)"
trap 'rm -rf "$work_directory"' EXIT

issue_count="$(jq '.issues | length' "$verdict_file")"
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
  ' "$verdict_file" > "$work_directory/comment.json"
  if ! error="$(gh api "repos/$repository/pulls/$pull_request_number/comments" --input "$work_directory/comment.json" 2>&1 > /dev/null)"; then
    echo "Not anchored inline: $(jq -r '"\(.path):\(.line)"' "$work_directory/comment.json"): $error"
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
