#!/usr/bin/env bash
set -euo pipefail
coverage_dir=$1
shift

# Dart builds native assets from the launching package's dependency graph.
# Keep each suite's VM files separate for the combined LCOV report.
run_suite() {
  local package=$1
  shift
  (cd "$package" && dart test "$@" --coverage="$coverage_dir/${package##*/}" --reporter=expanded)
}

for package in "$@"; do
  run_suite "$package" test
done
run_suite packages/axioma_core test/unit
run_suite packages/axioma_authz test/pdp_test.dart test/query_authorization_test.dart test/security_edges_test.dart
run_suite packages/axioma_sync test/unit
run_suite contracts/axioma_dev_runtime test
