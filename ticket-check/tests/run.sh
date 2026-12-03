#!/usr/bin/env bash
# Runs every tests/test_*.sh and exits non-zero if any fails.

tests_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
failed_files=0

for test_file in "$tests_directory"/test_*.sh; do
  [[ -e "$test_file" ]] || continue
  echo "== $(basename "$test_file")"
  if ! bash "$test_file"; then
    failed_files=$((failed_files + 1))
  fi
done

if [[ "$failed_files" -gt 0 ]]; then
  echo "$failed_files test file(s) failed"
  exit 1
fi
echo "all test files passed"
