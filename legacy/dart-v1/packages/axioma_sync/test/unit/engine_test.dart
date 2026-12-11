import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_sync/axioma_sync.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:test/test.dart';

import '../support/host.dart' as h;

final class Sink extends ObservabilitySink {
  final events = <TelemetryEvent>[];
  @override
  void record(TelemetryEvent event) {
    events.add(event);
  }
}

final class PreferenceAdapter extends SyncableEntity {
  PreferenceAdapter(this.settings);
  final SettingsRepository settings;
  @override
  String get itemType => 'test.preference';
  @override
  int get schemaVersion => 1;
  @override
  ConflictPolicy get conflictPolicy => ConflictPolicy.lastWriteWins;
  @override
  Map<String, Object?> toSyncPayload(Object entity) =>
      (entity as SyncInboundItem).payload;
  @override
  Future<SyncInboundItem?> current(
    AxiomaContext ctx,
    String aggregateId,
  ) async {
    final wire = await settings.get(aggregateId) as String;
    return wire == '{}'
        ? null
        : SyncInboundItem.fromJson(
            Map<String, Object?>.from(jsonDecode(wire) as Map),
          );
  }

  @override
  Future<void> applyRemote(AxiomaContext ctx, SyncInboundItem item) =>
      settings.set(item.aggregateId, CanonicalJson.canonicalize(item.toJson()));
}

void main() {
  late AxiomaDatabase db;
  setUp(() async {
    db = await AxiomaDatabase.compose(
      connection: const MemoryConnection(),
      modules: [...h.schema(), SysSchemaModule()],
    );
  });
  tearDown(() => db.close());

  test(
    'seeded LWW permutations converge over actual tenant preference storage '
    'and always signal conflict',
    () async {
      final clock = FixedClock(h.now);
      final ids = UuidV7UlidGenerator(clock);
      final settings = db.settings(
        definitions: [
          for (var i = 0; i < 20; i++)
            SettingDefinition(
              key: h.id(4000 + i),
              type: SettingType.text,
              defaultValue: '{}',
            ),
        ],
        clock: clock,
        ids: ids,
        orgId: h.org,
      );
      final conflicts = <Map<String, Object?>>[];
      final engine = await h.engine(db, conflicts: conflicts);
      engine.registerAdapter(PreferenceAdapter(settings));
      final random = Random(740025);
      for (var i = 0; i < 20; i++) {
        final records = [
          for (var version = 1; version <= 3; version++)
            SyncInboundItem.fromJson({
              ...h
                  .item(
                    1000 + i * 10 + version,
                    type: 'test.preference',
                    aggregate: 4000 + i,
                    version: version,
                  )
                  .toJson(),
              'payload': {'label': 'v$version'},
              // Queue time is deliberately reversed; it must not affect the
              // winner.
              'createdAt': h.now
                  .add(Duration(days: 3 - version))
                  .toIso8601String(),
            }),
        ];
        final order = [...records, ...records]..shuffle(random);
        for (final record in order) {
          await engine.receive(h.wire([record]));
        }
        final head = SyncInboundItem.fromJson(
          Map<String, Object?>.from(
            jsonDecode(await settings.get(h.id(4000 + i)) as String) as Map,
          ),
        );
        expect(head.payload, {'label': 'v3'});
        expect(head.logicalVersion, 3);
      }
      expect(conflicts, isNotEmpty);
      expect(conflicts.every((c) => c['resolver'] == 'lww'), true);
      await engine.close();
    },
  );

  test(
    'parked plugin health is explicit and telemetry inherits original '
    'correlation without payload',
    () async {
      final sink = Sink();
      final engine = await h.engine(db, observability: sink);
      final next = engine.health.first;
      final incoming = h.item(999, type: 'unknown.plugin');
      await engine.receive(h.wire([incoming]));
      final health = await next;
      expect(health.parked, 1);
      expect(health.pending, 0);
      expect(sink.events.single.context.traceHex, h.correlation);
      expect(
        sink.events.single.fields.keys,
        unorderedEquals(['pending', 'sending', 'dead', 'parked', 'online']),
      );
      expect(sink.events.single.fields.containsKey('amountMinor'), false);
      await engine.close();
    },
  );

  test(
    'real domain/inbox rollback then duplicate and immutable conflict',
    () async {
      final adapter = h.DocumentAdapter();
      final conflicts = <Map<String, Object?>>[];
      final engine = await h.engine(db, adapter: adapter, conflicts: conflicts);
      final incoming = h.item(100);
      adapter.failAfterWrite = true;
      var ack = await engine.receive(h.wire([incoming]));
      expect(ack.items[incoming.idempotencyKey], isA<Rejected>());
      final access = engine.context().data as OrgDataAccess;
      expect(
        (await access.documents.get(
          Ulid.parse(incoming.aggregateId),
        )).valueOrNull,
        isNull,
      );
      expect(
        await access.sync.transaction(
          () => access.sync.inbox(incoming.idempotencyKey),
        ),
        isNull,
      );
      adapter.failAfterWrite = false;
      ack = await engine.receive(h.wire([incoming]));
      expect(ack.items[incoming.idempotencyKey], isA<Accepted>());
      expect(
        (await engine.receive(
          h.wire([incoming]),
        )).items[incoming.idempotencyKey],
        isA<Accepted>(),
      );
      expect(adapter.applies, 1);
      final conflict = h.item(101, aggregate: 2100, amount: 999);
      expect(
        (await engine.receive(
          h.wire([conflict]),
        )).items[conflict.idempotencyKey],
        isA<Rejected>(),
      );
      expect(conflicts.single['resolver'], 'append_only_violation');
      expect(adapter.applies, 1);
      expect(await access.sync.pendingConflicts(), isEmpty);
    },
  );

  test(
    'transactional outbox, lost ack, recovery, no-network offline',
    () async {
      final strategy = h.Strategy();
      final transport = h.Transport();
      final adapter = h.DocumentAdapter();
      final engine = await h.engine(
        db,
        adapter: adapter,
        strategy: strategy,
        transport: transport,
      );
      final access = engine.context().data as OrgDataAccess;
      final incoming = h.item(200);
      await expectLater(engine.enqueue(incoming), throwsStateError);
      await expectLater(
        access.transaction(() async {
          await engine.enqueue(incoming);
          throw StateError('rollback domain');
        }),
        throwsStateError,
      );
      expect(await access.sync.outbox(), isEmpty);
      await access.transaction(() => engine.enqueue(incoming));
      strategy.online = false;
      expect((await engine.drainOnce()).offline, true);
      expect(transport.calls, 0);
      strategy.online = true;
      transport.send = (e) async {
        await engine.receive(e.encode());
        throw StateError('lost ack after receiver commit');
      };
      expect((await engine.drainOnce()).retried, 1);
      expect(adapter.applies, 1);
      // Fake time advances beyond the scheduled retry.
      (engine.clock as FixedClock).advance(const Duration(hours: 1));
      transport.send = (e) => engine.receive(e.encode());
      expect((await engine.drainOnce()).accepted, 1);
      expect(adapter.applies, 1);
      expect(
        (await access.sync.outbox()).single.item.idempotencyKey,
        incoming.idempotencyKey,
      );
    },
  );

  test(
    'parking/replay, N-1, foreign tenant and revoked session denial',
    () async {
      final engine = await h.engine(db, protocol: 2);
      final incoming = h.item(300);
      expect(
        (await engine.receive(
          h.wire([incoming]),
        )).items[incoming.idempotencyKey],
        isA<AcceptedParked>(),
      );
      expect(
        (await engine.receive(
          h.wire([incoming]),
        )).items[incoming.idempotencyKey],
        isA<AcceptedParked>(),
      );
      final adapter = h.DocumentAdapter();
      engine.registerAdapter(adapter);
      await engine.replayParked(adapter.itemType);
      expect(adapter.applies, 1);
      final future = h.item(301, schemaVersion: 2);
      expect(
        (await engine.receive(
          h.wire([future], version: 2),
        )).items[future.idempotencyKey],
        isA<AcceptedParked>(),
      );
      await expectLater(
        engine.receive('{"syncProtocolVersion":3,"items":"invalid"}'),
        throwsA(isA<SyncProtocolRejected>()),
      );
      final foreign = h.item(302, organization: 3);
      expect(
        (await engine.receive(h.wire([foreign]))).items[foreign.idempotencyKey],
        isA<Rejected>(),
      );
      (engine.context().session as h.HostSession).active = false;
      expect(
        (await engine.receive(h.wire([h.item(303)]))).items[h
            .item(303)
            .idempotencyKey],
        isA<Rejected>(),
      );
    },
  );

  test('durable restart restores sending claim and original key', () async {
    await db.close();
    final directory = await Directory.systemTemp.createTemp('it8-sync-');
    final connection = SqliteFileConnection('${directory.path}/sync.sqlite');
    try {
      db = await AxiomaDatabase.compose(
        connection: connection,
        modules: [...h.schema(), SysSchemaModule()],
      );
      final storage = db.forOrganization(h.org).sync;
      final incoming = h.item(400);
      await storage.transaction(
        () => storage.enqueue(incoming, ConflictPolicy.appendOnly),
      );
      expect((await storage.claim(100, h.now)).length, 1);
      await db.close();
      db = await AxiomaDatabase.compose(
        connection: connection,
        modules: [...h.schema(), SysSchemaModule()],
      );
      final restored = db.forOrganization(h.org).sync;
      expect((await restored.outbox()).single.status, 'sending');
      await restored.recoverSending();
      expect(
        (await restored.claim(100, h.now)).single.item.idempotencyKey,
        incoming.idempotencyKey,
      );
    } finally {
      await db.close();
      await directory.delete(recursive: true);
    }
  });

  test(
    'seeded duplicate/drop/reorder trajectories produce one effect per key',
    () async {
      final adapter = h.DocumentAdapter();
      final engine = await h.engine(db, adapter: adapter);
      final random = Random(740021);
      final items = [for (var i = 500; i < 525; i++) h.item(i)];
      for (var round = 0; round < 20; round++) {
        final shuffled = [...items]..shuffle(random);
        for (final item in shuffled) {
          if (random.nextBool()) continue; // drop before delivery
          await engine.receive(h.wire([item]));
          if (random.nextBool()) await engine.receive(h.wire([item]));
        }
      }
      for (final item in items) {
        await engine.receive(h.wire([item]));
      }
      expect(adapter.applies, items.length);
    },
  );

  test('strict frozen protocol and version gate before item decode', () {
    final item = h.item(600);
    final encoded = h.wire([item]);
    expect(SyncEnvelope.decode(encoded, currentVersion: 2).encode(), encoded);
    final json = Map<String, Object?>.from(jsonDecode(encoded) as Map);
    json['syncProtocolVersion'] = 4;
    json['items'] = ['unparseable item'];
    expect(
      () => SyncEnvelope.decode(jsonEncode(json), currentVersion: 2),
      throwsA(
        isA<SyncProtocolRejected>().having(
          (e) => e.code,
          'code',
          'protocol_too_new',
        ),
      ),
    );
    json['syncProtocolVersion'] = 1;
    expect(
      () => SyncEnvelope.decode(jsonEncode(json), currentVersion: 3),
      throwsA(
        isA<SyncProtocolRejected>().having(
          (e) => e.code,
          'code',
          'protocol_too_old',
        ),
      ),
    );
    expect(() => item.payload['amountMinor'] = 4, throwsUnsupportedError);
  });
}
