# Axioma native analysis rules

This package and its fixtures resolve independently of the root pub workspace.
Only `tools/dep_graph_check` is a workspace member. The native analysis server
loads `lib/main.dart` through the root `analysis_options.yaml`; consumers need no
plugin dependencies. Exact plugin/analyzer pins also constrain the separate
native host resolution.

From the repository root:

```sh
dart pub get --directory=tools/axioma_lints
dart pub get --directory=tools/axioma_lints_fixtures
(cd tools/axioma_lints && dart analyze --fatal-infos && dart test)
dart run melos run analyze
dart run tools/dep_graph_check/bin/dep_graph_check.dart
```

The fixture suite compares every diagnostic code, file and line against
`// expect_lint: ...` markers and rejects unexpected diagnostics, including on
`good.dart`. The separate canary must report an actual CLI diagnostic; disabling
the plugin makes that test fail. Another CLI test checks inheritance of the root
options. Raw SQL boundary tests use a separate package genuinely named
`axioma_data`, not a filename special case.

P1.6 implements the blueprint's initial coverage:

- `axioma_no_double_money`: type-based double declarations, parameters and
  explicit return types in `axioma_*`, with the blueprint's `axioma_ui` exemption.
  It includes inferred variables and nullable/aliased double. Money-specific
  narrowing, expression-only double and inferred return types belong to P2.9.
- `axioma_no_raw_sql`: Drift `customStatement`, `customSelect`, `customUpdate`,
  `customInsert` and `customWriteReturning` outside `axioma_data/lib/src`.
  Unrelated methods with these names are allowed; tear-offs are outside v1.
- `axioma_no_autoincrement`: Drift autoIncrement calls, including its extension.
- `axioma_no_temporal_update`: update/delete on types marked `Temporal` anywhere
  in their inheritance chain or carrying validFrom/validTo (also snake_case).
  Drift tables with those fields must carry the marker even without a write.
  `axioma_data` owns legitimate TemporalRepository writes. P5.3 owns the product
  annotation and must preserve the name `Temporal`; fixtures own only a stub.
  Batch/managers and other write APIs remain P2.9 scope.
- `axioma_no_src_import`: imports and exports of another `axioma_*` package's src;
  own src and public barrels are allowed. Conditional URI branches remain P2.9.

For an intentional exception use the native namespace, for example
`// ignore: axioma_lints/axioma_no_double_money`.

The CI lint job runs full workspace analysis and these tests even for changes
only to the plugin, so a melos diff filter cannot silently bypass enforcement.
