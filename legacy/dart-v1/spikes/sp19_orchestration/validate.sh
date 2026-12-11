#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
dart pub get --enforce-lockfile
dart analyze --fatal-infos .
dart format --output=none --set-exit-if-changed lib test bin
dart test --reporter expanded
dart run bin/benchmark.dart
