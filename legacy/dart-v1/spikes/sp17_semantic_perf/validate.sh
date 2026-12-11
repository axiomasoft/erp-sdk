#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../tools/perf"
dart pub get --enforce-lockfile
dart analyze --fatal-infos .
dart format --output=none --set-exit-if-changed lib bin test
dart test --reporter expanded
dart run bin/verify_reports.dart
