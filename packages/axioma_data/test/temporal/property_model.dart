import 'dart:math';
import 'package:axioma_data/axioma_data.dart';
import 'package:test/test.dart';
import 'support.dart';

/// Independent oracle represents effective intervals as sets of covered days.
final _coverageCache = <(String, String?), Set<int>>{};
Set<int> coverage(Row row) =>
    _coverageCache.putIfAbsent((row.validFrom, row.validTo), () {
      final start = DateTime.parse(
        '${row.validFrom}T00:00:00Z',
      ).difference(DateTime.utc(2026)).inDays;
      final end = row.validTo == null
          ? 66
          : DateTime.parse(
              '${row.validTo}T00:00:00Z',
            ).difference(DateTime.utc(2026)).inDays;
      return {for (var d = max(-10, start); d < min(66, end); d++) d};
    });

Future<String> modelRun(Fixture f, List<int> commands) async {
  final model = <Map<String, Object?>>[];
  final r = f.repo();
  f.ids.counter = 0;
  for (var op = 0; op < commands.length; op++) {
    final random = Random(commands[op]);
    final key = 'k${random.nextInt(4)}';
    final zone = 'RU-${random.nextInt(3)}';
    final active = model
        .where(
          (v) =>
              v['rule_key'] == key &&
              v['jurisdiction_id'] == zone &&
              v['superseded_by_id'] == null,
        )
        .toList();
    final targets = random.nextBool()
        ? active
              .where((_) => random.nextBool())
              .map((v) => v['id']! as String)
              .toList()
        : <String>[];
    final start = random.nextInt(45) - 10;
    final next = Row(
      key: key,
      zone: zone,
      validFrom: day(start),
      validTo: random.nextInt(4) == 0 ? null : day(start + random.nextInt(16)),
      payload: json({'op': op}),
      ext: json({
        'plg_x': {'field': op.isEven ? 22 : '22'},
      }),
    );
    // Mostly advancing, with fixed/backward ticks to exercise logical ordering.
    f.clock.tick = op.isEven ? op * 10 : op * 10 - 20;
    final invalid = next.validTo == next.validFrom;
    final overlaps = active
        .where((v) => !targets.contains(v['id']))
        .any(
          (v) =>
              coverage(Row.fromMap(v)).intersection(coverage(next)).isNotEmpty,
        );
    final before = dump(model.map(Row.fromMap));
    final oldSlice = await r.asOfKey(
      [key, zone],
      DateTime.parse(day(5)),
      knowledgeAt: instant(-100),
    );
    if (invalid || overlaps) {
      await expectLater(
        r.supersede(next, supersedes: targets),
        throwsA(invalid ? isA<InvalidInterval>() : isA<OverlapViolation>()),
      );
      expect(
        dump(await f.rows()),
        before,
        reason: 'S2 failed operation leaves entire state unchanged',
      );
    } else {
      final expectedTime = active.fold(
        epoch + f.clock.tick,
        (t, v) => max(t, (v['recorded_at']! as int) + 1),
      );
      final stored = await r.supersede(next, supersedes: targets);
      expect(stored.recordedAt, expectedTime);
      for (final old in model.where((v) => targets.contains(v['id']))) {
        old['superseded_by_id'] = stored.id;
        old['superseded_at'] = expectedTime;
      }
      model.add({
        ...next.toMap(),
        'id': stored.id,
        'recorded_at': expectedTime,
      });
      expect(
        dump(await f.rows()),
        dump(model.map(Row.fromMap)),
        reason: 'S3 all columns match reference model',
      );
    }
    final covered = <String, Set<int>>{};
    for (final v in model.where((v) => v['superseded_by_id'] == null)) {
      final k = '${v['rule_key']}/${v['jurisdiction_id']}';
      final days = coverage(Row.fromMap(v));
      final previous = covered.putIfAbsent(k, () => {});
      expect(
        previous.intersection(days),
        isEmpty,
        reason: 'S1 active intervals never intersect',
      );
      previous.addAll(days);
    }
    final byId = {for (final v in model) v['id']: v};
    for (final v in model) {
      var cursor = v;
      final seen = <Object?>{};
      while (cursor['superseded_by_id'] != null) {
        expect(seen.add(cursor['id']), isTrue, reason: 'S8 acyclic');
        final successor = byId[cursor['superseded_by_id']]!;
        expect(
          successor['recorded_at']! as int,
          greaterThan(cursor['recorded_at']! as int),
          reason: 'S7 monotonic',
        );
        expect(
          cursor['superseded_at'],
          successor['recorded_at'],
          reason: 'S7 prime denormalization',
        );
        cursor = successor;
      }
    }
    expect(
      dump(
        await r.asOfKey(
          [key, zone],
          DateTime.parse(day(5)),
          knowledgeAt: instant(-100),
        ),
      ),
      dump(oldSlice),
    );
    if (op % 10 == 0) {
      final date = DateTime.parse(day(random.nextInt(60) - 10));
      final current = await r.asOf(date);
      expect(
        dump(await r.asOf(date)),
        dump(current),
        reason: 'S4 deterministic',
      );
      expect(
        current.map((v) => '${v.key}/${v.zone}').toSet().length,
        current.length,
        reason: 'S5 unique key',
      );
      expect(
        dump(await r.asOf(date, knowledgeAt: instant(100000))),
        dump(current),
        reason: 'S6 current equals later knowledge',
      );
      // For every older knowledge boundary, identity/content/validity follows
      // the model; retirement metadata itself intentionally records
      // new knowledge.
      final k = epoch + random.nextInt(1 + op * 10);
      final expected = model
          .where(
            (v) =>
                (v['recorded_at']! as int) <= k &&
                (v['superseded_at'] == null ||
                    (v['superseded_at']! as int) > k),
          )
          .map(Row.fromMap)
          .where(
            (v) =>
                !date.isBefore(DateTime.parse(v.validFrom)) &&
                (v.validTo == null ||
                    date.isBefore(DateTime.parse(v.validTo!))),
          );
      expect(
        dump(
          await r.asOf(
            date,
            knowledgeAt: DateTime.fromMicrosecondsSinceEpoch(k, isUtc: true),
          ),
        ),
        dump(expected),
        reason: 'S6 prime historical model slice',
      );
    }
  }
  return dump(await f.rows());
}
