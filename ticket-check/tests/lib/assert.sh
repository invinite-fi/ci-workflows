#!/usr/bin/env bash
# Assert helpers; each prints PASS or FAIL and counts failures in ASSERT_FAILURES.

ASSERT_FAILURES=0

assert_eq() {
  local expected="$1" actual="$2" name="$3"
  if [[ "$expected" == "$actual" ]]; then
    echo "PASS: $name"
  else
    echo "FAIL: $name"
    echo "  expected: $expected"
    echo "  actual:   $actual"
    ASSERT_FAILURES=$((ASSERT_FAILURES + 1))
  fi
}

assert_contains() {
  local haystack="$1" needle="$2" name="$3"
  if [[ "$haystack" == *"$needle"* ]]; then
    echo "PASS: $name"
  else
    echo "FAIL: $name"
    echo "  expected to contain: $needle"
    echo "  actual:              $haystack"
    ASSERT_FAILURES=$((ASSERT_FAILURES + 1))
  fi
}

assert_empty() {
  local value="$1" name="$2"
  if [[ -z "$value" ]]; then
    echo "PASS: $name"
  else
    echo "FAIL: $name"
    echo "  expected empty, got: $value"
    ASSERT_FAILURES=$((ASSERT_FAILURES + 1))
  fi
}
