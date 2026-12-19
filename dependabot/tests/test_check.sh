#!/usr/bin/env bash
# Tests for dependabot/check.sh: good.yml passes, short.yml fails saying what short.out says,
# and a missing file fails. Needs mikefarah yq 4, as GitHub's Ubuntu runners have.

tests_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
script_path="$tests_directory/../check.sh"
cd "$tests_directory" || exit 1

status=0
if bash "$script_path" good.yml; then
  echo "ok   good.yml"
else
  echo "FAIL good.yml"
  status=1
fi
out="$(bash "$script_path" short.yml)"
code=$?
if [ "$code" -eq 1 ] && diff -u short.out <(printf '%s\n' "$out"); then
  echo "ok   short.yml"
else
  echo "FAIL short.yml (exit $code)"
  status=1
fi
if bash "$script_path" missing.yml 2> /dev/null; then
  echo "FAIL a missing file passed"
  status=1
else
  echo "ok   a missing file fails"
fi
exit "$status"
