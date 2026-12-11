# SP-14 — Linux grid, density and volume-model

Status 2026-09-24: **OSS-first PoC per [D43](../../plans/ERP-IMPL/decisions/D43-oss-first-ui.md)**. The project has no Syncfusion license; the [package license](https://pub.dev/packages/syncfusion_flutter_datagrid/license) requires one. No SfDataGrid package was downloaded, run or benchmarked. The accepted baseline is MIT-licensed [`trina_grid`](https://pub.dev/packages/trina_grid/license) and [`fl_chart`](https://pub.dev/packages/fl_chart/license), not a temporary fallback. ADR-053 and SP-14 acceptance were amended explicitly; the adapter seam remains for a future, separately approved backend.

## What runs

- `lib/grid_contract.dart`: deterministic journal fixture, fixed-height density values, backend-free grid seam and composition caps. Public PoC types are `LedgerEntry`, `GridDensity`, `LedgerGridAdapter` and `CompositionBudget`; they are not a released SDK contract.
- `lib/trina_adapter.dart`: 100,000-row, seven-column journal with frozen document column and keyboard navigation. Amounts are formatted from integer minor units before the grid builds its cells.
- `lib/dataviz.dart`: dark categorical/sequential/diverging colors, explicit series markers and labels, and a table alternative to the chart.
- `lib/main.dart`: journal/POS prototypes, runtime density/dark switches, profile benchmark and Linux screenshot capture.
- [Volume-model](../../plans/ERP-IMPL/findings/P2-volume-model.md): six segment/product scenarios and the 100k reference interpretation.

The captured Linux layouts are [comfortable](artifacts/journal_comfortable.png), [dense](artifacts/journal_dense.png), [dark compact](artifacts/journal_dark.png) and [POS touch](artifacts/pos_touch.png). The 40/32/28/48 px row heights and 48 px minimum POS target remain the §6.2 defaults; the visual pass did not justify new token values. The prototype uses the §6.3 composition caps (nav ≤9, signal-strip ≤7, dashboard ≤24, secondary actions ≤4, row actions ≤3, modal depth ≤1). It is not a manifest-linter implementation.

## Reproduce

From this directory, with Linux Flutter desktop prerequisites (`clang++`, CMake, Ninja, GTK 3):

```bash
flutter pub get --enforce-lockfile
flutter analyze
flutter test
dart format --output=none --set-exit-if-changed lib test
flutter run --profile -d linux --dart-define=SP14_BENCH=true --dart-define=SP14_ROWS=100000 --dart-define=SP14_SCROLL_STEP=240
flutter run --profile -d linux --dart-define=SP14_BENCH=true --dart-define=SP14_ROWS=100000 --dart-define=SP14_DENSITY=dense --dart-define=SP14_SCROLL_STEP=120
```

The benchmark warms for 2 s, jumps the vertical scroll controller every 16 ms for 8 s, then reports frame callbacks, p99 of UI build + raster time, frames over 16.667 ms and process RSS as `SP14_RESULT` JSON. `fps` is callback throughput over elapsed time, so it can slightly exceed a nominal 60 Hz refresh and does not prove every frame met budget. The 240 px step is intentionally faster than the 120 px dense run; compare like-for-like rows, columns, mode and step.

Host: i7-14700K, 31 GiB RAM, Ubuntu 24.04, Wayland, Flutter 3.35.7 (Dart 3.9.2), clang 18.1.3, CMake 3.28.3, Ninja 1.11.1. The three build tools were extracted into a user-local temporary directory because the system installation lacked them. No `Using software rendering` message appeared; GPU driver attribution was not separately verified. The local Flutter is older than the design's Flutter 3.44 target, so rerun before treating these figures as SDK NFRs.

| Density/mode | Step px/16 ms | Frames / ~8 s | Observed fps | p99 build+raster | >16.667 ms | RSS |
|:--|--:|--:|--:|--:|--:|--:|
| compact/light | 240 | 480 | 59.98 | 17.32 ms | 9 | 402 MB |
| compact/light repeat | 240 | 487 | 60.87 | 16.70 ms | 6 | 396 MB |
| compact/dark | 240 | 482 | 60.24 | 17.65 ms | 9 | 398 MB |
| dense/light | 240 | 448 | 55.96 | 19.02 ms | 37 | 411 MB |
| dense/light | 120 | 490 | 61.14 | 16.40 ms | 5 | 393 MB |

Exact output is in [benchmarks.json](artifacts/benchmarks.json). Compact is near 60 fps on this host but has a small jank tail. Dense misses ~60 fps at 240 px per tick and recovers at 120 px per tick. Do not advertise a blanket 60 fps guarantee. This is the OSS baseline; it is not proof of production NFRs on all hardware.

`flutter test` covers 100k data determinism, money formatting, density and budget caps, dark color contrast ≥3:1, noncolor series cues, adapter columns and row data, keyboard row movement, chart table alternative, POS touch mode and a [130% text-scale golden](test/goldens/text_scale_130.png). The golden captures the stable row preview; it does not certify all cells of the virtualized grid at 130%. Full virtualized-grid text-scale and a reference-hardware/profile performance matrix remain product follow-ups. PDF/XLSX export is not part of this spike and is not provided by the accepted OSS baseline.
