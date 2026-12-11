#!/usr/bin/env bash
# In a checkout of a pull request, replaces the paths Claude Code reads at
# startup with the base commit's, and deletes those the base commit lacks.
# `claude -p` runs the hooks and env of .claude/settings.json and the servers of
# .mcp.json in its working directory, so a pull request's own would run with
# the job's tokens. The paths are those of claude-code-action's restore-config.ts.
# Usage: trusted-config.sh <base-sha>, at the root of the checkout.
set -euo pipefail

base_sha="$1"
paths=(.claude .mcp.json .claude.json .gitmodules .ripgreprc CLAUDE.md CLAUDE.local.md AGENTS.md .husky)

# Deleted before the fetch, so the pull request's .gitmodules starts no submodule fetch.
rm -rf -- "${paths[@]}"
git fetch -q --depth=1 --no-tags --no-recurse-submodules origin "$base_sha"
for path in "${paths[@]}"; do
  if git cat-file -e "$base_sha:$path" 2> /dev/null; then
    git checkout -q "$base_sha" -- "$path"
  fi
done
