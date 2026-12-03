#!/usr/bin/env bash
# Writes the ticket check's result on the ticket; closes it when the goal is met by a pull request merged into the default branch.
# Usage: apply-decision.sh <owner/repo> <ticket> <pr-number> <merged: true|false> <met|not_met|unsure> <comment-file> <assignees, comma-separated> <base-branch> <default-branch>
# Exits 0 on success, 1 when gh fails, 2 for an invalid merged, decision or branch value.

repository="$1"
ticket="$2"
pull_request_number="$3"
merged="$4"
decision="$5"
comment_file="$6"
assignees="$7"
base_branch="$8"
default_branch="$9"

fail() {
  echo "apply-decision: $1" >&2
  exit 1
}

case "$merged" in
  true) outcome_text="merged" ;;
  false) outcome_text="closed without merging" ;;
  *) echo "apply-decision: merged must be true or false" >&2; exit 2 ;;
esac

case "$decision" in
  met) decision_text="Goal met" ;;
  not_met) decision_text="Goal not met" ;;
  unsure) decision_text="Not sure" ;;
  *) echo "apply-decision: decision must be met, not_met or unsure" >&2; exit 2 ;;
esac

if [[ -z "$base_branch" || -z "$default_branch" ]]; then
  echo "apply-decision: base branch and default branch must not be empty" >&2
  exit 2
fi

# A merge into a branch other than the default branch names that branch and never closes the ticket.
other_branch_note=""
if [[ "$merged" == "true" && "$base_branch" != "$default_branch" ]]; then
  outcome_text="merged into \`$base_branch\`"
  other_branch_note="This ticket stays open: the pull request was merged into \`$base_branch\`, not into the default branch \`$default_branch\`."
fi

# Pick the question: none for a merged pull request unless the goal is unsure.
question=""
if [[ "$merged" == "false" ]]; then
  question="This pull request was closed without merging. Does the work continue in another pull request, or is it dropped? Close this ticket as not planned if it is dropped."
elif [[ "$decision" == "unsure" ]]; then
  question="Is the goal of this ticket met? Close the ticket if it is."
fi

# Build one line of @login mentions from the comma-separated list, skipping empty items.
mentions=""
if [[ -n "$question" ]]; then
  IFS=',' read -r -a assignee_list <<< "$assignees"
  for assignee in "${assignee_list[@]}"; do
    [[ -n "$assignee" ]] && mentions="${mentions:+$mentions }@$assignee"
  done
fi

# Replace a comment that looks like it holds a credential.
comment_text="$(cat "$comment_file")"
if printf '%s' "$comment_text" | grep -Eq 'gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-ant-[A-Za-z0-9_-]{10,}|eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}'; then
  comment_text="The ticket check's comment was withheld because it looked like it contained a credential."
fi

body_file="$(mktemp)"
trap 'rm -f "$body_file"' EXIT

{
  echo '<!-- work-board:ticket-check -->'
  echo "**Ticket check for #$pull_request_number, $outcome_text: $decision_text**"
  echo
  printf '%s\n' "$comment_text"
  if [[ -n "$other_branch_note" ]]; then
    echo
    echo "$other_branch_note"
  fi
  if [[ -n "$question" ]]; then
    echo
    echo "$question"
  fi
  if [[ -n "$mentions" ]]; then
    echo
    echo "$mentions"
  fi
} > "$body_file"

if [[ "$merged" == "true" && "$decision" == "met" && "$base_branch" == "$default_branch" ]]; then
  body="$(cat "$body_file")"
  gh issue close "$ticket" --repo "$repository" --reason completed --comment "$body" >/dev/null \
    || fail "gh issue close $ticket failed"
else
  gh issue comment "$ticket" --repo "$repository" --body-file "$body_file" >/dev/null \
    || fail "gh issue comment $ticket failed"
fi
