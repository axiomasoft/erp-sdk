/// Typed repository and transaction access implemented by `axioma_data`.
abstract base class DataAccess {
  /// Creates a data-access implementation.
  const DataAccess();

  /// Resolves a registered repository contract.
  R repository<R extends Object>();

  /// Executes one application transaction.
  Future<T> transaction<T>(Future<T> Function() body);
}

/// Zero-Flutter navigation contribution port.
// A port object keeps future compatible methods on one evolvable boundary.
// ignore: one_member_abstracts
abstract base class RouterRegistry {
  /// Creates a router registry implementation.
  const RouterRegistry();

  /// Registers an opaque typed route contribution owned by the router layer.
  void registerRoute(Object route);
}

/// Zero-Flutter UI contribution port.
// A port object keeps future compatible methods on one evolvable boundary.
// ignore: one_member_abstracts
abstract base class UiRegistry {
  /// Creates a UI registry implementation.
  const UiRegistry();

  /// Registers an opaque typed UI contribution owned by the UI layer.
  void contribute(Object contribution);
}

/// MCP tool contribution port.
// A port object keeps future compatible methods on one evolvable boundary.
// ignore: one_member_abstracts
abstract base class McpRegistry {
  /// Creates an MCP registry implementation.
  const McpRegistry();

  /// Registers an opaque typed tool contribution owned by the MCP layer.
  void registerTool(Object tool);
}
