#!/usr/bin/env bash
# Prints the number of the open ticket a pull request belongs to, or nothing.
# Usage: find-ticket.sh <owner/repo> <pr-body-file> <head-branch>
# Exits 0 when it finds a ticket or none, 1 when gh fails.

repository="$1"
body_file="$2"
head_branch="$3"

fail() {
  echo "find-ticket: $1" >&2
  exit 1
}

# Prints the first Refs number that names this repository, skipping fenced code blocks.
first_refs_number() {
  local repository_lower line lower_line inside_fence=0
  local pattern='(^|[^[:alnum:]])refs:?[[:space:]]+([[:alnum:]._/-]+)?#([0-9]+)'
  repository_lower="$(printf '%s' "$repository" | tr '[:upper:]' '[:lower:]')"
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    if [[ "$line" == '```'* ]]; then
      inside_fence=$((1 - inside_fence))
      continue
    fi
    [[ "$inside_fence" -eq 1 ]] && continue
    lower_line="$(printf '%s' "$line" | tr '[:upper:]' '[:lower:]')"
    if [[ "$lower_line" =~ $pattern ]]; then
      if [[ -z "${BASH_REMATCH[2]}" || "${BASH_REMATCH[2]}" == "$repository_lower" ]]; then
        echo "${BASH_REMATCH[3]}"
        return 0
      fi
    fi
  done < "$body_file"
}

# True when the issue's type is Task or Bug.
is_ticket_type() {
  local type_name
  type_name="$(printf '%s' "$1" | jq -r '.type.name // empty')"
  [[ "$type_name" == "Task" || "$type_name" == "Bug" ]]
}

# Looks up the Refs number; a missing issue, a pull request or an issue that is not a Task or Bug counts as no Refs.
refs_number="$(first_refs_number)"
if [[ -n "$refs_number" ]]; then
  error_file="$(mktemp)"
  if issue_json="$(gh api "repos/$repository/issues/$refs_number" 2>"$error_file")"; then
    if [[ "$(printf '%s' "$issue_json" | jq -r 'has("pull_request")')" == "false" ]]; then
      if [[ "$(printf '%s' "$issue_json" | jq -r '.state')" != "open" ]]; then
        rm -f "$error_file"
        exit 0
      fi
      if is_ticket_type "$issue_json"; then
        echo "$refs_number"
        rm -f "$error_file"
        exit 0
      fi
    fi
  elif ! grep -q 'HTTP 404' "$error_file"; then
    rm -f "$error_file"
    fail "gh api issues/$refs_number failed"
  fi
  rm -f "$error_file"
fi

# Escape backslash and double quote so the branch stays inside the quoted search phrase.
quoted_branch="${head_branch//\\/\\\\}"
quoted_branch="${quoted_branch//\"/\\\"}"
issues_json="$(gh issue list --repo "$repository" --state open \
  --search "\"Branch: $quoted_branch\" in:body" --limit 20 --json number,body)" \
  || fail "gh issue list failed"

# Keep issues with a line equal to "Branch: <branch>" (trailing CR and spaces removed), lowest number first.
candidates="$(printf '%s' "$issues_json" | jq -r --arg branch "Branch: $head_branch" '
  [ .[] | select(.body | split("\n") | map(sub("[ \r]+$"; "")) | any(. == $branch)) | .number ]
  | sort | .[]')"

# Print the first candidate whose issue type is Task or Bug.
for candidate in $candidates; do
  candidate_json="$(gh api "repos/$repository/issues/$candidate")" || fail "gh api issues/$candidate failed"
  if is_ticket_type "$candidate_json"; then
    echo "$candidate"
    exit 0
  fi
done
