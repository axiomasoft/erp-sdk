import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:test/test.dart';
import '../support/harness.dart' as h;
import '../temporal/support.dart' show TestClock, TestIds;

final class Journal implements ProjectionSource {
  final events = <OrgId, List<ProjectionEvent>>{};
  bool omitTail = false;
  bool reverse = false;
  @override
  Future<int> head(OrgId orgId) async =>
      events[orgId]?.lastOrNull?.sequence ?? 0;
  @override
  Future<List<ProjectionEvent>> read(
    OrgId orgId, {
    required int after,
    required int through,
  }) async {
    final result = (events[orgId] ?? [])
        .where((e) => e.sequence > after && e.sequence <= through)
        .toList();
    if (omitTail && result.isNotEmpty) result.removeLast();
    return reverse ? result.reversed.toList() : result;
  }
}

void main() {
  for (final postgres in [false, true]) {
    group(postgres ? 'projections PG' : 'projections SQLite', () {
      late h.Fixture fixture;
      late AxiomaDatabase db;
      late Journal journal;
      late TestIds ids;
      ProjectionBuilder builder({
        OrgId? org,
        int version = 1,
        bool fail = false,
      }) => db.projection(
        orgId: org ?? h.orgA,
        key: 'balance',
        version: version,
        source: journal,
        initial: () => 0,
        reduce: (state, event) {
          if (fail) throw StateError('Reducer failed');
          return (state! as int) + (event! as int);
        },
        clock: TestClock(),
        ids: ids,
      );
      setUp(() async {
        fixture = await (postgres ? h.Fixture.postgres() : h.Fixture.sqlite());
        db = await fixture.open();
        journal = Journal();
        ids = TestIds();
      });
      tearDown(() => fixture.close());
      test(
        'incremental == rebuild; startup, invalidation and version',
        () async {
          journal.events[h.orgA] = [
            ProjectionEvent(1, 100),
            ProjectionEvent(2, -35),
          ];
          final projection = builder();
          expect((await projection.ensureReady()).state, 65);
          journal.events[h.orgA]!.addAll([
            ProjectionEvent(3, 12),
            ProjectionEvent(4, -7),
          ]);
          final incremental = await projection.ensureReady();
          expect(incremental.state, 70);
          expect(incremental.watermark, 4);
          final rebuilt = await projection.rebuild();
          expect(rebuilt.state, incremental.state);
          expect(rebuilt.watermark, incremental.watermark);
          await projection.invalidate();
          expect((await projection.ensureReady()).state, 70);
          expect((await builder(version: 2).ensureReady()).version, 2);
          await fixture.db!.close();
          db = await fixture.open();
          final restored = await builder(version: 2).ensureReady();
          expect(restored.state, 70);
          expect(restored.watermark, 4);
        },
      );
      test(
        'failed or incomplete builds never advance watermark',
        () async {
          journal.events[h.orgA] = [ProjectionEvent(1, 10)];
          final projection = builder();
          await projection.ensureReady();
          journal.events[h.orgA]!.addAll([
            ProjectionEvent(2, -3),
            ProjectionEvent(3, 5),
          ]);
          await expectLater(
            builder(fail: true).ensureReady(),
            throwsStateError,
          );
          journal.omitTail = true;
          await expectLater(projection.ensureReady(), throwsStateError);
          journal
            ..omitTail = false
            ..reverse = true;
          await expectLater(projection.ensureReady(), throwsStateError);
          journal.reverse = false;
          expect((await projection.ensureReady()).state, 12);
          journal.events[h.orgA]!.removeLast();
          await expectLater(projection.ensureReady(), throwsStateError);
        },
      );
      if (postgres) {
        test('independent PG connections serialize one projection', () async {
          final connection = fixture.connection as PostgresConnection;
          final peer = await AxiomaDatabase.compose(
            connection: PostgresConnection(
              host: connection.host,
              port: connection.port,
              database: connection.database,
              username: connection.username,
              password: connection.password,
              requireTls: false,
              runtimeRole: connection.runtimeRole,
            ),
            modules: h.modules(),
          );
          addTearDown(peer.close);
          journal.events[h.orgA] = [
            ProjectionEvent(1, 50),
            ProjectionEvent(2, -5),
          ];
          final other = peer.projection(
            orgId: h.orgA,
            key: 'balance',
            version: 1,
            source: journal,
            initial: () => 0,
            reduce: (state, event) => (state! as int) + (event! as int),
            clock: TestClock(),
            ids: ids,
          );
          final values = await Future.wait([
            builder().ensureReady(),
            other.ensureReady(),
          ]);
          expect(values.map((s) => s.state), [45, 45]);
          expect((await other.rebuild()).state, 45);
        });
      }
      test(
        'organizations and competing builders keep state isolated',
        () async {
          journal.events[h.orgA] = [
            ProjectionEvent(1, 100),
            ProjectionEvent(2, -10),
          ];
          journal.events[h.orgB] = [ProjectionEvent(1, 7)];
          final snapshots = await Future.wait([
            builder().ensureReady(),
            builder().ensureReady(),
          ]);
          expect(snapshots.map((s) => s.state), [90, 90]);
          expect((await builder(org: h.orgB).ensureReady()).state, 7);
          expect((await builder().rebuild()).state, 90);
        },
      );
    });
  }
}
