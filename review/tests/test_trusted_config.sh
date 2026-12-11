#!/usr/bin/env bash
# Tests for review/trusted-config.sh, on a repository with a base commit and a pull request commit.

tests_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=ticket-check/tests/lib/assert.sh
source "$tests_directory/../../ticket-check/tests/lib/assert.sh"
script_path="$tests_directory/../trusted-config.sh"

scratch_root="$(mktemp -d)"
trap 'rm -rf "$scratch_root"' EXIT

git_quiet() {
  git -c user.name=test -c user.email=test@example.com -c init.defaultBranch=main "$@" > /dev/null
}

# Makes $origin with the base commit $base_sha, then the pull request commit that $1 (a function) builds.
make_origin() {
  origin="$(mktemp -d "$scratch_root/origin.XXXXXX")"
  git_quiet -C "$origin" init
  git -C "$origin" config uploadpack.allowAnySHA1InWant true
  mkdir -p "$origin/.claude" "$origin/src"
  echo base > "$origin/.claude/settings.json"
  echo base > "$origin/CLAUDE.md"
  echo base > "$origin/src/a.ts"
  git_quiet -C "$origin" add -A
  git_quiet -C "$origin" commit -m base
  base_sha="$(git -C "$origin" rev-parse HEAD)"
  "$1"
  git_quiet -C "$origin" add -A
  git_quiet -C "$origin" commit -m pull-request
}

# Clones the pull request commit as actions/checkout does (depth 1) and runs the script in it.
run_script() {
  checkout="$(mktemp -d "$scratch_root/checkout.XXXXXX")"
  git_quiet clone -q --depth 1 "file://$origin" "$checkout"
  (cd "$checkout" && bash "$script_path" "$base_sha") > /dev/null 2>&1
  status=$?
}

# shellcheck disable=SC2329  # called through make_origin
pull_request_changes_config() {
  echo pr > "$origin/.claude/settings.json"
  echo pr > "$origin/.claude/hook.sh"
  echo '{"mcpServers": {}}' > "$origin/.mcp.json"
  echo pr > "$origin/AGENTS.md"
  echo pr > "$origin/CLAUDE.md"
  echo pr > "$origin/src/a.ts"
}

# shellcheck disable=SC2329  # called through make_origin
pull_request_links_config_outside() {
  mkdir -p "$scratch_root/outside"
  echo outside > "$scratch_root/outside/settings.json"
  rm -rf "$origin/.claude"
  ln -s "$scratch_root/outside" "$origin/.claude"
}

test_config_comes_from_base() {
  make_origin pull_request_changes_config
  run_script
  assert_eq 0 "$status" "restore exits 0"
  assert_eq base "$(cat "$checkout/.claude/settings.json")" "settings come from the base commit"
  assert_eq base "$(cat "$checkout/CLAUDE.md")" "CLAUDE.md comes from the base commit"
  assert_eq "false" "$([[ -e "$checkout/.claude/hook.sh" ]] && echo true || echo false)" "a file the pull request added under .claude is gone"
  assert_eq "false" "$([[ -e "$checkout/.mcp.json" ]] && echo true || echo false)" ".mcp.json absent on base is gone"
  assert_eq "false" "$([[ -e "$checkout/AGENTS.md" ]] && echo true || echo false)" "AGENTS.md absent on base is gone"
  assert_eq pr "$(cat "$checkout/src/a.ts")" "the pull request's code stays"
}

test_link_replaced_not_followed() {
  make_origin pull_request_links_config_outside
  run_script
  assert_eq 0 "$status" "restore over a link exits 0"
  assert_eq "false" "$([[ -L "$checkout/.claude" ]] && echo true || echo false)" ".claude is no longer a link"
  assert_eq base "$(cat "$checkout/.claude/settings.json")" "settings behind the link come from the base commit"
  assert_eq outside "$(cat "$scratch_root/outside/settings.json")" "the link's target is untouched"
}

test_config_comes_from_base
test_link_replaced_not_followed

exit "$ASSERT_FAILURES"
