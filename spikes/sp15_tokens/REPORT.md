# SP-15 mini-report — 2026-09-24

Result: three-layer DTCG 2025.10 JSON source resolves to deterministic,
formatted `AxTokens` ThemeExtension and `ColorScheme`. The `AxThemePreview`
widget switches light/dark and comfortable/compact at runtime without codegen.
The resolver also emits dense/touch heights of 28/48 px. Component table
surface/text tokens are generated through the component→semantic reference.

Contrast: explicit registry has 13 foreground/background pairs; all 26
mode-specific checks pass 4.5:1. Previous light `onSurfaceMuted=slate500` on
`surfaceSunken=slate100` fails, and the test verifies that the *same* CLI lint
returns exit 1 and codegen refuses the source. The accepted tokens use
`slate600` in light and `slate300` in dark, including raised/sunken surfaces.

Validation: `flutter pub get`, generator, CI drift checker, contrast lint,
`flutter analyze`, `flutter test` (6 tests), and Dart formatter check passed on
local Flutter 3.35.7 / Dart 3.9.2. No commercial UI packages or license keys.

Limits: spike palette/layout and explicit registry only; no full component or
typography catalogue, motion, runtime brand-file ingestion, visual golden, or
different-device validation. Brand values presently need regeneration;
mode/density do not. `ColorScheme.fromSeed` derives unspecified Material roles,
while listed semantic roles are copied exactly. A production integration must
expand the registry and generated role mapping.
