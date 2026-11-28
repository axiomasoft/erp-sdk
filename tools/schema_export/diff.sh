#!/usr/bin/env bash
# Compare the same dialect on two revisions. "-" means the base had no SDK.
set -euo pipefail
[[ $# == 2 && -d "$2" ]]
for name in sqlite.sql postgres.sql; do
  base="$1/$name"
  if [[ "$1" == - ]]; then base=/dev/null; fi
  diff -u --label "base/$name" --label "candidate/$name" "$base" "$2/$name" || [[ $? == 1 ]]
done
