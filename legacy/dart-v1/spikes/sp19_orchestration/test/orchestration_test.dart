import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:sp19_orchestration/orchestration.dart';
import 'package:test/test.dart';

Session session({
  Set<Ability>? abilities,
  Set<String>? targets,
  bool standing = false,
}) => Session(
  user: 'alice',
  org: 'org-a',
  targets: targets ?? {'doc-a'},
  abilities: abilities ?? Ability.values.toSet(),
  caps: {Ability.post: standing ? 3 : 2, Ability.pay: 3},
  standingAuthorization: standing,
);
Call draft([String id = 'draft']) =>
    Call(id, Ability.draft, 'org-a', 'doc-a', amountMinor: 1200);
Call read([String id = 'read']) => Call(id, Ability.read, 'org-a', 'doc-a');
Router router(Planner p) => Router(cloud: p, local: p, deterministic: p);
Planner once(List<Call> calls) =>
    (round, _) async => round == 0 ? calls : [];

Future<void> concurrentDispatch(String path) => Isolate.run(() {
  final other = CommandBus(path);
  try {
    final c = draft();
    other.dispatch(FrozenPlan(session(), [c]), 'concurrent', c);
  } finally {
    other.close();
  }
});

void main() {
  late Directory temp;
  late String path;
  late CommandBus bus;
  setUp(() {
    temp = Directory.systemTemp.createTempSync('sp19-test-');
    path = '${temp.path}/commands.sqlite';
    bus = CommandBus(path);
  });
  tearDown(() {
    bus.close();
    temp.deleteSync(recursive: true);
  });

  test(
    'lost reply after commit survives dispatcher restart without duplicate write',
    () {
      final c = draft();
      final plan = FrozenPlan(session(), [c]);
      expect(
        () => bus.dispatch(plan, 'turn-a', c, loseReplyAfterCommit: true),
        throwsA(isA<LostReply>()),
      );
      bus.close();
      bus = CommandBus(path);
      final retry = bus.dispatch(plan, 'turn-a', c);
      expect(retry.replayed, isTrue);
      expect(bus.writes, 1);
      expect(bus.audit.map((r) => r['verdict']), ['written', 'replayed']);
      expect(
        bus.audit.every(
          (r) => r['correlation'] == 'turn-a' && r['user'] == 'alice',
        ),
        isTrue,
      );
    },
  );

  test('effect and receipt roll back together before commit', () {
    final c = draft();
    final plan = FrozenPlan(session(), [c]);
    expect(
      () => bus.dispatch(plan, 'turn-a', c, failBeforeCommit: true),
      throwsA(isA<TransactionFailure>()),
    );
    expect(bus.writes, 0);
    expect(bus.audit, isEmpty);
    expect(bus.dispatch(plan, 'turn-a', c).replayed, isFalse);
    expect(bus.writes, 1);
  });

  test(
    'concurrent independent connections deduplicate the same call',
    () async {
      await Future.wait(List.generate(8, (_) => concurrentDispatch(path)));
      expect(bus.writes, 1);
      expect(bus.audit.where((r) => r['verdict'] == 'replayed'), hasLength(7));
    },
  );

  test(
    'same key with changed payload is denied even under a newly frozen plan',
    () {
      final c = draft();
      bus.dispatch(FrozenPlan(session(), [c]), 'turn-a', c);
      final changed = Call(c.id, c.ability, c.org, c.target, amountMinor: 999);
      expect(
        bus
            .dispatch(FrozenPlan(session(), [changed]), 'turn-a', changed)
            .status,
        'denied:key-conflict',
      );
      expect(bus.writes, 1);
    },
  );

  test('dedup separates steps and turns; revoked rights cannot replay', () {
    final a = draft('a'), b = draft('b');
    final plan = FrozenPlan(session(), [a, b]);
    bus.dispatch(plan, 'turn-a', a);
    bus.dispatch(plan, 'turn-a', b);
    bus.dispatch(plan, 'turn-b', a);
    expect(bus.writes, 3);
    expect(
      bus.dispatch(FrozenPlan(session(abilities: {}), [a]), 'turn-a', a).status,
      'denied:ability',
    );
  });

  test(
    'PDP scope, frozen writes, money exclusion and missing correlation fail closed',
    () {
      final c = draft();
      final plan = FrozenPlan(session(), [c]);
      final attacks = [
        Call('draft', Ability.draft, 'org-b', 'doc-a'),
        Call('draft', Ability.draft, 'org-a', 'doc-b'),
        draft('new-step'),
        Call('pay', Ability.pay, 'org-a', 'doc-a'),
      ];
      for (final a in attacks) {
        expect(bus.dispatch(plan, 't', a).status, startsWith('denied:'));
      }
      expect(() => bus.dispatch(plan, '', c), throwsArgumentError);
      expect(bus.writes, 0);
      expect(bus.audit, hasLength(4));
    },
  );

  test(
    'confirmation binds initiator, correlation, payload and current facts',
    () {
      final c = Call('post', Ability.post, 'org-a', 'doc-a', amountMinor: 1200);
      final plan = FrozenPlan(session(), [c]);
      expect(bus.dispatch(plan, 't', c).status, 'need-confirmation');
      bus.confirm(plan, 't', c, 'old');
      expect(bus.dispatch(plan, 't', c).status, 'need-confirmation');
      bus.confirm(plan, 't', c, 'current');
      expect(bus.dispatch(plan, 'other-turn', c).status, 'need-confirmation');
      expect(bus.dispatch(plan, 't', c).status, 'written');
      expect(bus.writes, 1);
    },
  );

  test(
    'standing preauthorization writes mandatory post-hoc review atomically',
    () {
      final c = Call('post', Ability.post, 'org-a', 'doc-a');
      final plan = FrozenPlan(session(standing: true), [c]);
      expect(bus.dispatch(plan, 't', c).tier, 3);
      bus.dispatch(plan, 't', c);
      expect(bus.writes, 1);
      expect(bus.reviews, 1);
    },
  );

  test(
    'cloud/local/deterministic planners share commands, tiers and PDP outcomes',
    () async {
      final c = draft(),
          denied = Call('denied', Ability.read, 'org-a', 'doc-b');
      final calls = [read(), c];
      final plan = FrozenPlan(session(), [c]);
      final signatures = <String>[];
      for (final r in Route.values) {
        final separate = CommandBus(':memory:');
        try {
          final turn = await Executor(separate, router(once(calls))).run(
            plan,
            'same',
            connected: r == Route.cloud,
            localAvailable: r == Route.local,
          );
          expect(turn.route, r);
          signatures.add(
            '${turn.stop}:${turn.results.map((r) => r.toJson()).toList()}',
          );
        } finally {
          separate.close();
        }
      }
      expect(signatures.toSet(), hasLength(1));
      expect(signatures.first, contains('written'));
      for (final r in Route.values) {
        final turn = await Executor(bus, router(once([denied]))).run(
          plan,
          'denied',
          connected: r == Route.cloud,
          localAvailable: r == Route.local,
        );
        expect(turn.stop, 'denied:scope');
      }
    },
  );

  test(
    'DAG runs independent reads concurrently and writes after dependencies',
    () async {
      final a = read('a'), b = read('b');
      final c = Call(
        'draft',
        Ability.draft,
        'org-a',
        'doc-a',
        after: ['a', 'b'],
      );
      var active = 0, peak = 0;
      final turn = await Executor(
        bus,
        router(once([c, a, b])),
        readTool: (_) async {
          active++;
          if (active > peak) peak = active;
          await Future<void>.delayed(const Duration(milliseconds: 5));
          active--;
        },
      ).run(FrozenPlan(session(), [c]), 't');
      expect(turn.stop, 'complete');
      expect(peak, 2);
      expect(turn.results.map((r) => r.step), ['a', 'b', 'draft']);
      expect(bus.writes, 1);
    },
  );

  test(
    'L2 never invokes cloud; read/draft survive and high-risk intent is queued',
    () async {
      final c = draft();
      final r = Router(
        cloud: (_, _) => throw StateError('cloud forbidden'),
        local: (_, _) => throw StateError('local unavailable'),
        deterministic: once([read(), c]),
      );
      final turn = await Executor(
        bus,
        r,
      ).run(FrozenPlan(session(), [c]), 't', connected: false);
      expect(turn.stop, 'complete');
      expect(turn.banner, 'offline-limited');
      expect(bus.writes, 1);
      final post = Call('post', Ability.post, 'org-a', 'doc-a');
      final queued = await Executor(
        bus,
        router(once([post])),
      ).run(FrozenPlan(session(), [post]), 'q', connected: false);
      expect(queued.stop, 'queued-reconfirm');
      expect(bus.writes, 1);
      // Reconnect has no recycled confirmation.
      expect(
        bus.dispatch(FrozenPlan(session(), [post]), 'q', post).status,
        'need-confirmation',
      );
    },
  );

  test(
    'verifier stops repeated steps, endlessly new steps and excess calls',
    () async {
      final plan = FrozenPlan(session(), []);
      final repeated = await Executor(
        bus,
        router((_, _) async => [read()]),
      ).run(plan, 'repeat');
      expect(repeated.stop, 'no-progress');
      final endless = await Executor(
        bus,
        router((n, _) async => [read('r$n')]),
        maxRounds: 3,
      ).run(plan, 'endless');
      expect(endless.stop, 'round-budget');
      expect(endless.results, hasLength(3));
      final excess = await Executor(
        bus,
        router(once([read('a'), read('b')])),
        maxCalls: 1,
      ).run(plan, 'excess');
      expect(excess.stop, 'call-budget');
      expect(excess.results, isEmpty);
    },
  );

  test(
    'cycles, duplicate IDs, changed steps and planner failures terminate',
    () async {
      final plan = FrozenPlan(session(), []);
      final cyclic = Call(
        'cycle',
        Ability.read,
        'org-a',
        'doc-a',
        after: ['cycle'],
      );
      expect(
        (await Executor(bus, router(once([cyclic]))).run(plan, 't')).stop,
        'dependency-cycle-or-missing',
      );
      expect(
        (await Executor(
          bus,
          router(once([read(), read()])),
        ).run(plan, 't')).stop,
        'duplicate-step',
      );
      expect(
        (await Executor(
          bus,
          router(
            (n, _) async => [
              n == 0
                  ? read()
                  : Call(
                      'read',
                      Ability.read,
                      'org-a',
                      'doc-a',
                      amountMinor: 1,
                    ),
            ],
          ),
        ).run(plan, 't')).stop,
        'step-conflict',
      );
      expect(
        (await Executor(
          bus,
          router((_, _) async => throw StateError('bad')),
        ).run(plan, 't')).stop,
        'tool-or-planner-failed',
      );
    },
  );

  test(
    'hanging planner/read stop at deadline and cannot write after timeout',
    () async {
      final c = Call('draft', Ability.draft, 'org-a', 'doc-a', after: ['read']);
      final plan = FrozenPlan(session(), [c]);
      final stalled = await Executor(
        bus,
        router((_, _) => Completer<List<Call>>().future),
        timeout: const Duration(milliseconds: 20),
      ).run(plan, 't');
      expect(stalled.stop, 'timeout');
      final delayed = await Executor(
        bus,
        router(once([read(), c])),
        timeout: const Duration(milliseconds: 20),
        readTool: (_) => Future<void>.delayed(const Duration(milliseconds: 50)),
      ).run(plan, 't');
      expect(delayed.stop, 'timeout');
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(bus.writes, 0);
    },
  );
}
