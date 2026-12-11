/// Explicit connection configuration; no Drift types cross this boundary.
sealed class DataConnection {
  /// Base constructor for explicit storage profiles.
  const DataConnection();

  /// Optional restricted PostgreSQL role selected after schema setup.
  String? get runtimeRole => null;

  /// Whether this connection is the host responsible for core schema upgrades.
  bool get manageSchema => true;
}

/// Isolated in-memory SQLite profile.
final class MemoryConnection extends DataConnection {
  /// Opens an isolated SQLite database in memory.
  const MemoryConnection();
}

/// Persistent local SQLite profile; network filesystems are rejected.
final class SqliteFileConnection extends DataConnection {
  /// Opens a local SQLite file with an exclusive instance lock.
  const SqliteFileConnection(this.path);

  /// Local database file path, canonicalized before acquiring its lock.
  final String path;
}

/// PostgreSQL profile with TLS enabled by default.
final class PostgresConnection extends DataConnection {
  /// Configures PostgreSQL storage and the optional application role.
  const PostgresConnection({
    required this.host,
    required this.database,
    required this.username,
    required this.password,
    this.port = 5432,
    this.requireTls = true,
    this.manageSchema = false,
    this.runtimeRole,
  });

  /// PostgreSQL server host.
  final String host;

  /// PostgreSQL server TCP port.
  final int port;

  /// PostgreSQL database name.
  final String database;

  /// PostgreSQL login identity.
  final String username;

  /// PostgreSQL login credential.
  final String password;

  /// Whether the PostgreSQL connection requires TLS.
  final bool requireTls;

  /// Enables core migrations only for a dedicated, serialized migration host.
  /// Application nodes keep the default false and use a deployed schema.
  @override
  final bool manageSchema;

  /// Restricted application role selected after schema setup.
  @override
  final String? runtimeRole;
}
