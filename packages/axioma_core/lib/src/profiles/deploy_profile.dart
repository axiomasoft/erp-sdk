/// Product deployment topology.
enum DeployKind {
  /// Single-user local process.
  standalone,

  /// Local network authority node.
  localServer,

  /// Hosted multi-tenant service.
  cloud,
}

/// Database family selected by the product adapter.
enum DbDialect {
  /// Embedded local database.
  sqlite,

  /// Server PostgreSQL database.
  postgres,
}

/// Scheduler adapter selected by the deployment matrix.
enum SchedulerKind {
  /// Core timer scheduler.
  inProcess,

  /// Shelf server adapter outside this package.
  shelf,

  /// Serverpod future-call adapter outside this package.
  serverpodFutureCalls,
}

/// Immutable capability matrix; business code must not branch on deployment.
final class DeployProfile {
  /// Creates an explicit capability matrix.
  const DeployProfile({
    required this.kind,
    required this.dialect,
    required this.multiOrg,
    required this.hasHttpSurface,
    required this.schedulerKind,
  });

  /// Single-process standalone profile.
  static const standalone = DeployProfile(
    kind: DeployKind.standalone,
    dialect: DbDialect.sqlite,
    multiOrg: false,
    hasHttpSurface: false,
    schedulerKind: SchedulerKind.inProcess,
  );

  /// Local authority-node profile.
  static const localServer = DeployProfile(
    kind: DeployKind.localServer,
    dialect: DbDialect.sqlite,
    multiOrg: false,
    hasHttpSurface: true,
    schedulerKind: SchedulerKind.shelf,
  );

  /// Hosted service profile.
  static const cloud = DeployProfile(
    kind: DeployKind.cloud,
    dialect: DbDialect.postgres,
    multiOrg: true,
    hasHttpSurface: true,
    schedulerKind: SchedulerKind.serverpodFutureCalls,
  );

  /// Deployment topology.
  final DeployKind kind;

  /// Database family.
  final DbDialect dialect;

  /// Whether one process may host multiple organizations.
  final bool multiOrg;

  /// Whether an HTTP boundary exists.
  final bool hasHttpSurface;

  /// Scheduler adapter family.
  final SchedulerKind schedulerKind;
}
