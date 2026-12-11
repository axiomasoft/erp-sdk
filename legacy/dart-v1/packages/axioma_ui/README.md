# axioma_ui

Host-owned Material shell, typed placement registries, AXF reactive forms and
semantic catalog adapters. Public API: `lib/axioma_ui.dart`.

`HostUiRegistry` publishes disjoint shell/screen slots. Modules receive the
`UiRegistry` facet and contribute references, never render trees. The host calls
`registerCore` before module activation and supplies its curated priority map.
Composition reads a fresh PDP/capability/persona snapshot; persona grants nothing.
Navigation budgets are five entries for owners and nine for other personas;
overflow remains in the authorized searchable catalog. Cleanup methods support
module unloading. Action callbacks use `UiActionDispatcher` and core middleware.

`ShellCapabilities` describes structure and organization entitlements;
`ShellRuntimeState` is independently reactive. `AxiomaShell` has one workspace,
product-localized labels and capability-gated organization/admin/sync regions.
Products inject notification and Ask AI surfaces. No live model is bundled.

AXF v1 compiles metadata, repeating rows, visibility/required/read-only rules and
row computations and action guards into `reactive_forms`. Host capability/runtime
attributes can refresh existing controls through `updateEnvironment`. Evaluation
belongs to `axioma_utils`;
unknown nodes retain a localized fallback. Computed values are presentation
values; commands remain responsible for domain validation and financial writes.
The compiler enforces semantic block contracts (primary action, guided empty/error
states, signal comparison, async ETA/history, narrative-first reporting) and
rejects authored visual literals. Product labels are locale maps. Semantic block
references require host-resolved `AxfBlockData`: certified values/comparisons,
guided business text, status/ETA/history, narrative what/why/check and chart series.
Unbound or mismatched blocks retain a localized fallback. Narrative precedes form
rows; action intent roles render one primary and secondary alternatives.

Table/chart adapters isolate `trina_grid`/`fl_chart` types behind the catalog.
CSV uses RFC 4180 escaping and formula neutralization. Printing is an injected OS
operation; PDF/XLSX is not a capability of this package. SP-14 measured a 100k-row,
seven-column Linux fixture on Flutter 3.35.7: compact had a jank tail and dense
fell to 55.96 observed fps at 240 px/16 ms. This is not a blanket 60 fps guarantee
or certification on the current SDK/all hardware. Use governed pagination and
chart aggregation; full virtualized-grid text scaling remains a product follow-up.
See `spikes/sp14_grid/README.md` and its benchmark artifact in the repository.

Tokens are DTCG JSON under `theme/tokens/`. Generated Dart is never edited:

```bash
cd packages/axioma_ui
dart run tool/generate_tokens.dart
flutter test
```

Tests use the Flutter runner (validated with Flutter 3.47.0 / Dart 3.13.0),
including keyboard/semantics and light/dark/high-contrast goldens. Generation is
deterministic and checks the contrast registry for all three modes. Use
`flutter test --update-goldens` only when deliberately reviewing visual changes.
