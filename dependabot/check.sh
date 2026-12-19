#!/usr/bin/env bash
# Holds dependabot.yml to the cooldowns and groups below and prints each update that falls short.
# Every update waits out a cooldown of default-days 7 or more. A code ecosystem also groups
# its pull requests and has semver-major-days 14, semver-minor-days 7 and semver-patch-days 5
# or more; docker, docker-compose and github-actions take default-days alone, as the semver
# keys break their parsing.
# Usage: check.sh [dependabot.yml]   (mikefarah yq 4, as GitHub's Ubuntu runners have)
set -euo pipefail
file=${1:-}
if [ -z "$file" ]; then
  for f in .github/dependabot.yml .github/dependabot.yaml; do
    if [ -f "$f" ]; then file=$f; fi
  done
fi
if [ -z "$file" ] || [ ! -f "$file" ]; then
  echo "no .github/dependabot.yml" >&2
  exit 1
fi
rows=$(yq -r '.updates[] | [
  .["package-ecosystem"],
  (.directory // (.directories // [] | join(","))),
  (.groups // {} | length),
  (.cooldown["default-days"] // 0),
  (.cooldown["semver-major-days"] // -1),
  (.cooldown["semver-minor-days"] // -1),
  (.cooldown["semver-patch-days"] // -1)
] | @tsv' "$file")
status=0
while IFS=$'\t' read -r eco dir groups default major minor patch; do
  short() { echo "$file: $eco $dir: $1"; status=1; }
  [ "$default" -ge 7 ] || short "cooldown default-days under 7"
  case $eco in
    docker | docker-compose | github-actions)
      [ "$major$minor$patch" = "-1-1-1" ] || short "semver-*-days set; $eco takes default-days alone"
      ;;
    *)
      [ "$groups" -gt 0 ] || short "no groups"
      [ "$major" -ge 14 ] || short "cooldown semver-major-days under 14"
      [ "$minor" -ge 7 ] || short "cooldown semver-minor-days under 7"
      [ "$patch" -ge 5 ] || short "cooldown semver-patch-days under 5"
      ;;
  esac
done <<<"$rows"
exit $status
