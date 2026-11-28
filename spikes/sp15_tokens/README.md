# SP-15 — DTCG token pipeline

`tokens/primitive.json` → `tokens/semantic.json` → `tokens/component.json`.
Tokens use DTCG 2025.10 `$type`/`$value` objects (sRGB color with components
and hex fallback; px dimension) and adjacent-layer `{reference}` aliases.
The supported object shapes follow the [DTCG format](https://www.designtokens.org/tr/2025.10/format/)
and [color module](https://www.designtokens.org/tr/2025.10/color/).
Mode (`light`, `dark`) and density (`comfortable`, `compact`, `dense`, `touch`)
are resolver axes. The generated `AxTokens` ThemeExtension and `ColorScheme`
can be switched at runtime; brand *values* currently require regeneration.

```sh
flutter pub get
dart run tool/contrast_lint.dart
dart run tool/generate.dart
dart run tool/check_generated.dart
flutter analyze
flutter test
```

Run `check_generated.dart` in CI to reject manual edits or stale generated
files. The explicit `tokens/contrast_registry.json` checks every listed pair in
both modes at WCAG AA 4.5:1. Its lint exits nonzero on a failed pair; the test
injects the previous light `slate500` muted/sunken failure and verifies the
same CLI path fails. Current light muted uses `slate600`; dark muted uses
`slate300` to keep the raised surface legible.

This spike uses only Flutter/Dart SDK and the open-source `flutter_lints`
development dependency; `dart_style` is BSD-licensed and formats generated
code deterministically. It does not include typography/motion, complete
component coverage, or a runtime brand-JSON loader.
