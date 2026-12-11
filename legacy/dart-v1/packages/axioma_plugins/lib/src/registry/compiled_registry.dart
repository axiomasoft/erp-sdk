/// One statically linked module emitted by the build-time registry generator.
final class CompiledPlugin {
  /// Stores decoded manifest and handlers indexed by `extensionPoint:key`.
  CompiledPlugin({
    required Map<String, Object?> manifest,
    required Map<String, Object> handlers,
  }) : manifest = _copy(manifest),
       handlers = Map.unmodifiable(handlers);

  /// Detached manifest transport; loader freezes the validated representation.
  final Map<String, Object?> manifest;

  /// Compiled handlers; declarations alone cannot activate code.
  final Map<String, Object> handlers;
}

/// Consumer of generated registry.g.dart, with no code generation at runtime.
final class CompiledRegistry {
  /// Captures the generated module list.
  CompiledRegistry(Iterable<CompiledPlugin> plugins)
    : plugins = List.unmodifiable(plugins);

  /// Statically linked modules in deterministic plugin-key order.
  final List<CompiledPlugin> plugins;
}

Map<String, Object?> _copy(Map<String, Object?> map) =>
    Map.unmodifiable(map.map((k, v) => MapEntry(k, _freeze(v))));
Object? _freeze(Object? value) {
  if (value is Map<String, Object?>) return _copy(value);
  if (value is List<Object?>) {
    return List<Object?>.unmodifiable(value.map(_freeze));
  }
  return value;
}
