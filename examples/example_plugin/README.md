# example_plugin

Skeleton for an Axioma plugin. Its public entrypoint is
`lib/example_plugin.dart`; it currently exports no plugin implementation.
The only runtime dependency is `axioma_module_api`.

This example runs as a pure Dart package. Flutter support can be considered
after OQ-9 is resolved and the local Flutter SDK supports the workspace's Dart
SDK constraint. Plugin contract tests belong to a later implementation item.
