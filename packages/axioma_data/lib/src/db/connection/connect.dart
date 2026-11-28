part of '../axioma_database.dart';

/// Internal executor lease: instance-lock outlives every database operation.
final class _ExecutorLease {
  _ExecutorLease(this.executor, this.release);
  final QueryExecutor executor;
  final Future<void> Function() release;
}

final _lockedFiles = <String>{};

Future<_ExecutorLease> _connect(DataConnection options) async {
  return switch (options) {
    MemoryConnection() => _ExecutorLease(
      NativeDatabase.memory(setup: _DataDialect.configureSqlite),
      () async {},
    ),

    SqliteFileConnection(:final path) => _file(path),

    PostgresConnection() => _ExecutorLease(
      PgDatabase(
        enableMigrations: options.manageSchema,
        endpoint: pg.Endpoint(
          host: options.host,
          port: options.port,
          database: options.database,
          username: options.username,
          password: options.password,
        ),
        settings: pg.ConnectionSettings(
          sslMode: options.requireTls ? pg.SslMode.require : pg.SslMode.disable,
        ),
      ),
      () async {},
    ),
  };
}

Future<_ExecutorLease> _file(String path) async {
  final file = File(path).absolute;
  await file.parent.create(recursive: true);
  final canonical = file.existsSync()
      ? await file.resolveSymbolicLinks()
      : '${await file.parent.resolveSymbolicLinks()}/${file.uri.pathSegments.last}';
  if (FileSystemEntity.isLinkSync(file.path) && !file.existsSync()) {
    throw StateError('Dangling database symlink');
  }
  await rejectNetworkFileSystem(canonical);
  if (!_lockedFiles.add(canonical)) {
    throw StateError('Database already open in this process');
  }
  RandomAccessFile? lock;
  try {
    lock = await File('$canonical.instance-lock').open(mode: FileMode.append);
    await lock.lock();
    final held = lock;
    return _ExecutorLease(
      NativeDatabase(File(canonical), setup: _DataDialect.configureSqlite),
      () async {
        try {
          await held.unlock();
        } finally {
          await held.close();
          _lockedFiles.remove(canonical);
        }
      },
    );
  } catch (_) {
    await lock?.close();
    _lockedFiles.remove(canonical);
    rethrow;
  }
}

/// Uses the actual mount containing the canonical path; unknown probes fail
/// closed.
Future<void> rejectNetworkFileSystem(String path, {String? mountInfo}) async {
  final mounts = mountInfo ?? await File('/proc/self/mountinfo').readAsString();
  String? selectedType;
  var longest = -1;
  for (final line in mounts.split('\n')) {
    final halves = line.split(' - ');
    if (halves.length != 2) continue;
    final fields = halves.first.split(' ');
    if (fields.length < 5) continue;
    final mount = fields[4].replaceAll(r'\040', ' ');
    if ((mount == '/' || path == mount || path.startsWith('$mount/')) &&
        mount.length > longest) {
      selectedType = halves.last.split(' ').first;
      longest = mount.length;
    }
  }
  if (selectedType == null) {
    throw StateError('Filesystem type cannot be verified');
  }
  if ({
    'nfs',
    'nfs4',
    'cifs',
    'smb3',
    '9p',
    'fuse.sshfs',
  }.contains(selectedType)) {
    throw StateError('SQLite requires a local filesystem');
  }
}
