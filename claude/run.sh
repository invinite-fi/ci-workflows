#!/usr/bin/env bash
# Runs Claude Code headless (`claude -p`) on a prompt and writes its JSON result.
#
# Headless Claude Code started by our own step is billed as Claude Agent SDK
# usage, which the Team plan's monthly API credits cover. Runs started by
# anthropics/claude-code-action count as Claude Code usage, which they don't:
# https://support.claude.com/en/articles/17154008
#
# Usage: run.sh <prompt-file> <result-file> [claude arguments...]
# Environment: CLAUDE_CODE_VERSION, ANTHROPIC_FEDERATION_RULE_ID,
# ANTHROPIC_ORGANIZATION_ID, ANTHROPIC_SERVICE_ACCOUNT_ID; optionally
# CLAUDE_PLUGIN_MARKETPLACE and CLAUDE_PLUGINS (space-separated), installed
# before the run. The job grants `id-token: write`.
# Exits 1 when Claude's run fails, with the error Claude reports.
set -euo pipefail

prompt_file="$1"
result_file="$2"
shift 2

for var in CLAUDE_CODE_VERSION ANTHROPIC_FEDERATION_RULE_ID ANTHROPIC_ORGANIZATION_ID ANTHROPIC_SERVICE_ACCOUNT_ID; do
  if [[ -z "${!var:-}" ]]; then
    echo "::error::${var} is not set."
    exit 1
  fi
done
if [[ -z "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" || -z "${ACTIONS_ID_TOKEN_REQUEST_TOKEN:-}" ]]; then
  echo "::error::No OIDC token available: the job must grant 'id-token: write'."
  exit 1
fi

# Claude Code exchanges the job's GitHub OIDC token for a short-lived Anthropic
# token, and reads the token file again at each refresh. GitHub's tokens last
# about five minutes, so a background loop writes a fresh one every four.
federation_directory="$RUNNER_TEMP/claude-federation"
(umask 077 && mkdir -p "$federation_directory/config/configs")
export ANTHROPIC_IDENTITY_TOKEN_FILE="$federation_directory/identity-token"

write_identity_token() {
  local token
  token=$(curl -fsS --retry 3 -H "Authorization: Bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
    "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=https://api.anthropic.com" | jq -r '.value // empty')
  [[ -n "$token" ]] || return 1
  echo "::add-mask::$token"
  (umask 077 && printf '%s' "$token" > "$ANTHROPIC_IDENTITY_TOKEN_FILE.new")
  mv "$ANTHROPIC_IDENTITY_TOKEN_FILE.new" "$ANTHROPIC_IDENTITY_TOKEN_FILE"
}

write_identity_token || { echo "::error::Could not get a GitHub OIDC token."; exit 1; }
# Stopped, the loop stops its sleep too, which would otherwise hold the step's
# output open.
(
  sleeper=""
  trap 'kill "$sleeper" 2>/dev/null; exit 0' TERM
  while true; do
    sleep 240 &
    sleeper=$!
    wait "$sleeper"
    write_identity_token || echo "::warning::Could not refresh the GitHub OIDC token."
  done
) &
refresher=$!
trap 'kill "$refresher" 2>/dev/null || true; rm -rf "$federation_directory"' EXIT

# Anthropic accepts each GitHub token once. A profile with federation turns on
# Claude Code's credential cache, so the claude processes below, run one after
# another, share one exchanged token.
printf '{"version":"1.0","authentication":{"type":"oidc_federation"}}\n' \
  > "$federation_directory/config/configs/default.json"
export ANTHROPIC_CONFIG_DIR="$federation_directory/config" ANTHROPIC_PROFILE=default

curl -fsSL --retry 3 https://claude.ai/install.sh | bash -s -- "$CLAUDE_CODE_VERSION"
export PATH="$HOME/.local/bin:$PATH"

if [[ -n "${CLAUDE_PLUGIN_MARKETPLACE:-}" ]]; then
  claude plugin marketplace add "$CLAUDE_PLUGIN_MARKETPLACE"
fi
for plugin in ${CLAUDE_PLUGINS:-}; do
  claude plugin install "$plugin"
done

# After --, a prompt that starts with - is not read as a flag.
claude -p --output-format json "$@" -- "$(cat "$prompt_file")" > "$result_file" || true

# A run that ends in an error subtype, such as error_max_turns, has no result.
if ! jq -e '.is_error == false' "$result_file" > /dev/null 2>&1; then
  error="$(jq -r '
    if (.result // "") != "" then .result
    elif (.errors // []) != [] then .errors | join("; ")
    else .subtype // "no result" end
  ' "$result_file" 2> /dev/null || echo "no result")"
  echo "::error::Claude failed: ${error:0:2000}"
  exit 1
fi
jq -r '"Claude: \(.num_turns) turns, \(.total_cost_usd) USD"' "$result_file"
