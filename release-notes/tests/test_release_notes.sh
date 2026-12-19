#!/usr/bin/env bash
# Tests for release-notes/release-notes.sh against CHANGELOG.md here: each expected/<tag>.md is
# what the tag prints, and a tag without a section fails.

tests_directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
script_path="$tests_directory/../release-notes.sh"
cd "$tests_directory" || exit 1

status=0
for want in expected/*.md; do
  tag="$(basename "$want" .md)"
  if sh "$script_path" "$tag" CHANGELOG.md | diff -u "$want" -; then
    echo "ok   $tag"
  else
    echo "FAIL $tag"
    status=1
  fi
done
if sh "$script_path" v9.9.9 CHANGELOG.md > /dev/null 2>&1; then
  echo "FAIL v9.9.9 has no section and passed"
  status=1
else
  echo "ok   v9.9.9 fails"
fi
exit "$status"
