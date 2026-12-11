#!/usr/bin/env bash
# Tests for claude/run.sh, with stub curl (the OIDC endpoint and the installer) and claude.

tests_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=ticket-check/tests/lib/assert.sh
source "$tests_directory/../../ticket-check/tests/lib/assert.sh"
script_path="$tests_directory/../run.sh"

scratch_root="$(mktemp -d)"
trap 'rm -rf "$scratch_root"' EXIT

# Gives each test stub commands, a home, a runner temp directory and a log of the claude calls.
setup() {
  root="$(mktemp -d "$scratch_root/run.XXXXXX")"
  mkdir -p "$root/bin" "$root/home/.local/bin" "$root/temp"
  cat > "$root/bin/curl" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  *install.sh*) echo 'echo "installed $*" >> "$STUB_LOG"' ;;
  *oidc.test*audience=https://api.anthropic.com*) echo '{"value":"fake-jwt"}' ;;
  *) exit 22 ;;
esac
EOF
  cat > "$root/home/.local/bin/claude" <<'EOF'
#!/usr/bin/env bash
echo "claude $*" >> "$STUB_LOG"
[[ "$1" == "plugin" ]] && exit 0
{
  echo "token=$(cat "$ANTHROPIC_IDENTITY_TOKEN_FILE")"
  echo "profile=$ANTHROPIC_PROFILE"
  echo "config=$(cat "$ANTHROPIC_CONFIG_DIR/configs/default.json")"
} >> "$STUB_LOG"
echo "$STUB_RESULT"
[[ "$STUB_RESULT" == *'"is_error":false'* ]]
EOF
  chmod +x "$root/bin/curl" "$root/home/.local/bin/claude"
  printf 'Review this.\n' > "$root/prompt.md"
  export STUB_LOG="$root/log"
  : > "$STUB_LOG"
}

# Runs the script with the stubs; $1 is what the stub claude prints. Sets status, output, log, seconds.
run_script() {
  local started=$SECONDS
  output="$(STUB_RESULT="$1" HOME="$root/home" RUNNER_TEMP="$root/temp" PATH="$root/bin:$PATH" \
    CLAUDE_CODE_VERSION=2.1.337 ANTHROPIC_FEDERATION_RULE_ID=fdrl_x ANTHROPIC_ORGANIZATION_ID=org \
    ANTHROPIC_SERVICE_ACCOUNT_ID=svac_x ACTIONS_ID_TOKEN_REQUEST_URL="https://oidc.test/?x=1" \
    ACTIONS_ID_TOKEN_REQUEST_TOKEN=t CLAUDE_PLUGIN_MARKETPLACE=https://example.test/m.git CLAUDE_PLUGINS="a@m b@m" \
    bash "$script_path" "$root/prompt.md" "$root/result.json" --model m 2>&1)"
  status=$?
  seconds=$((SECONDS - started))
  log="$(cat "$STUB_LOG")"
}

test_success() {
  setup
  run_script '{"is_error":false,"num_turns":3,"total_cost_usd":0.12,"result":"done","structured_output":{"x":1}}'
  assert_eq 0 "$status" "a successful run exits 0"
  assert_contains "$log" "installed 2.1.337" "the pinned Claude Code version is installed"
  assert_contains "$log" $'claude plugin marketplace add https://example.test/m.git\nclaude plugin install a@m\nclaude plugin install b@m' "the marketplace and plugins are added first"
  assert_contains "$log" "claude -p --output-format json --model m -- Review this." "the prompt comes after --"
  assert_contains "$log" "token=fake-jwt" "Claude reads the GitHub OIDC token from the file"
  assert_contains "$log" 'config={"version":"1.0","authentication":{"type":"oidc_federation"}}' "a federation profile shares the exchanged token"
  assert_contains "$log" "profile=default" "the profile is selected"
  assert_contains "$output" "Claude: 3 turns, 0.12 USD" "the run's cost is logged"
  assert_eq "" "$(ls "$root/temp")" "the token and profile are removed"
  if [[ "$seconds" -lt 30 ]]; then
    echo "PASS: the token refresher leaves the output closed"
  else
    echo "FAIL: the token refresher leaves the output closed ($seconds s)"
    ASSERT_FAILURES=$((ASSERT_FAILURES + 1))
  fi
}

test_api_error() {
  setup
  run_script '{"is_error":true,"subtype":"success","result":"Credit balance is too low"}'
  assert_eq 1 "$status" "an API error exits 1"
  assert_contains "$output" "::error::Claude failed: Credit balance is too low" "the API error is logged"
}

test_error_subtype() {
  setup
  run_script '{"is_error":true,"subtype":"error_max_turns"}'
  assert_eq 1 "$status" "an error subtype exits 1"
  assert_contains "$output" "::error::Claude failed: error_max_turns" "the subtype is logged when there is no result"
  setup
  run_script '{"is_error":true,"subtype":"error_during_execution","errors":["boom"]}'
  assert_contains "$output" "::error::Claude failed: boom" "errors are logged when there is no result"
}

test_prompt_starting_with_dash() {
  setup
  printf -- '--help me\n' > "$root/prompt.md"
  run_script '{"is_error":false,"num_turns":1,"total_cost_usd":0}'
  assert_contains "$log" "-- --help me" "a prompt starting with - is passed after --"
}

test_no_id_token() {
  setup
  output="$(env -u ACTIONS_ID_TOKEN_REQUEST_URL HOME="$root/home" RUNNER_TEMP="$root/temp" CLAUDE_CODE_VERSION=1 \
    ANTHROPIC_FEDERATION_RULE_ID=a ANTHROPIC_ORGANIZATION_ID=b ANTHROPIC_SERVICE_ACCOUNT_ID=c \
    bash "$script_path" "$root/prompt.md" "$root/result.json" 2>&1)"
  status=$?
  assert_eq 1 "$status" "no id-token exits 1"
  assert_contains "$output" "the job must grant 'id-token: write'" "no id-token says what to grant"
  assert_empty "$(cat "$STUB_LOG")" "no id-token runs no claude"
}

test_success
test_api_error
test_error_subtype
test_prompt_starting_with_dash
test_no_id_token

exit "$ASSERT_FAILURES"
