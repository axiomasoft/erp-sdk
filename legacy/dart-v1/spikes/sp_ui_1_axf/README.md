# SP-UI-1 — AXF v1 compiler PoC

Verdict: the six AXF primitives can be parsed from YAML into JSON-compatible data and compiled to a `reactive_forms` `FormGroup`. The receipt fixture exercises fields, sections, table rows (`FormArray`), actions and rules via the same parser. Metadata merges in order EntitySchema → ext_field_def → AXF → user overlay. Unknown nodes are retained as fallback descriptors; unregistered actions are disabled.

Rules use `expressions` with a pre-evaluation AST gate. Only declared `record`/`row`/`user` fields, `env.today` and calls to `sum`, `round`, `lookup` are accepted; member calls, indexes, undeclared references and malformed expressions are rejected. Record rules update on form changes; row-scoped rules are evaluated with a row context. This is a PoC compiler, not a widget catalog, shell renderer or persistence layer. The local Flutter 3.35.7 toolchain embeds Dart 3.9.2, so this isolated spike uses a compatible SDK floor; workspace SDK remains unchanged.

Validation: `flutter pub get --directory=spikes/sp_ui_1_axf`, then from the spike directory `dart format --output=none --set-exit-if-changed lib test`, `flutter analyze`, `flutter test`.
