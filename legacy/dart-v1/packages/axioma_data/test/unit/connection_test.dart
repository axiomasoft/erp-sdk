import 'dart:convert';
import 'dart:io';

import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_data/src/db/axioma_database.dart'
    show rejectNetworkFileSystem;
import 'package:test/test.dart';

import '../support/harness.dart';

void main() {
  test(
    'canonical SQLite path locks symlink aliases and releases on close',
    () async {
      final dir = await Directory.systemTemp.createTemp('axioma_lock_');
      final path = '${dir.path}/data.sqlite';
      final alias = '${dir.path}/alias.sqlite';
      AxiomaDatabase? first;
      AxiomaDatabase? reopened;
      try {
        first = await AxiomaDatabase.compose(
          connection: SqliteFileConnection(path),
          modules: modules(),
        );
        await Link(alias).create(path);
        await expectLater(
          AxiomaDatabase.compose(
            connection: SqliteFileConnection(alias),
            modules: modules(),
          ),
          throwsStateError,
        );
        await first.close();
        reopened = await AxiomaDatabase.compose(
          connection: SqliteFileConnection(alias),
          modules: modules(),
        );
      } finally {
        await first?.close();
        await reopened?.close();
        await dir.delete(recursive: true);
      }
    },
  );

  test('SQLite instance lock rejects another process', () async {
    final dir = await Directory.systemTemp.createTemp('axioma_process_lock_');
    final path = '${dir.path}/data.sqlite';
    final script = File('${dir.path}/hold_lock.dart');
    await script.writeAsString("""
import 'dart:io';
Future<void> main(List<String> args) async {
  final file = await File(args.single).open(mode: FileMode.append);
  await file.lock();
  stdout.writeln('locked');
  await stdin.first;
  await file.close();
}
""");
    final child = await Process.start(Platform.resolvedExecutable, [
      script.path,
      '$path.instance-lock',
    ]);
    try {
      expect(
        await child.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .first,
        'locked',
      );
      await expectLater(
        AxiomaDatabase.compose(
          connection: SqliteFileConnection(path),
          modules: modules(),
        ),
        throwsA(isA<FileSystemException>()),
      );
    } finally {
      child.stdin.writeln('release');
      await child.stdin.close();
      expect(await child.exitCode, 0);
      await dir.delete(recursive: true);
    }
  });

  test(
    'filesystem probe selects containing mount and rejects network or unknown',
    () async {
      const mounts =
          '1 0 0:1 / / rw - ext4 /dev/root rw\n'
          '2 1 0:2 / /mnt/network rw - nfs server:/data rw\n';
      await rejectNetworkFileSystem('/tmp/data.sqlite', mountInfo: mounts);
      await expectLater(
        rejectNetworkFileSystem('/mnt/network/data.sqlite', mountInfo: mounts),
        throwsStateError,
      );
      await expectLater(
        rejectNetworkFileSystem('/data.sqlite', mountInfo: ''),
        throwsStateError,
      );
    },
  );

  test(
    'invalid dependency graphs and tenant tables reject composition',
    () {
      expect(
        () => MigrationPlan([
          TestModule('a', ['missing']),
        ], schemaVersion: 1),
        throwsStateError,
      );
      expect(
        () => MigrationPlan([
          TestModule('a', ['b']),
          TestModule('b', ['a']),
        ], schemaVersion: 1),
        throwsStateError,
      );
      expect(
        () => const DdlPolicy().validateTable(
          SchemaTable(
            name: 'sample_bad',
            tenant: true,
            columns: [const SchemaColumn('id', StorageType.text)],
          ),
          {'sample_'},
        ),
        throwsStateError,
      );
    },
  );
}

final class TestModule extends SchemaModule {
  TestModule(this.key, this.dependencies);
  @override
  final String key;
  @override
  final List<String> dependencies;
  @override
  Set<String> get prefixes => {'sample_'};
  @override
  List<SchemaTable> get tables => [];
}
