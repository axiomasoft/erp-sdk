# SP-7 — Riverpod 3 scope isolation

Verdict (2026-09-24): **confirmed for the PoC scope**. Three independent
`ProviderContainer`s keep org/module identity and notifier state separate.
`bootstrapContainer` runs in pure Dart without Flutter and requires explicit
scope IDs. The caller disposes the container at lifecycle end.

From this package directory run `dart pub get --enforce-lockfile`,
`dart analyze --fatal-infos .`, `dart format --output=none --set-exit-if-changed .`,
and `dart test`. Two tests cover org/module isolation and server bootstrap.

The PoC deliberately creates multiple containers to prove isolation. The
production server convention in `02_Codebase_Architecture.md` §7.4 remains one
process container with org scope carried by Session/context. This does not
implement that session path or lifecycle FSM.

API checked on 2026-09-24 against the [Riverpod 3 container docs](https://riverpod.dev/docs/concepts2/containers)
and [ProviderContainer API](https://pub.dev/documentation/riverpod/latest/riverpod/ProviderContainer-class.html).
