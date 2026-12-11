import 'dart:async';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:test/test.dart';
import '../support/domain.dart';

void main() {
  group('resolver', () {
    test(
      'changing jurisdiction in an org/date slot reloads candidates',
      () async {
        final port = MemoryPort([
          rule('country'),
          rule('region', jurisdiction: 'region'),
          rule('town', jurisdiction: 'town'),
        ]);
        final r = resolver(port);
        final first = await r.resolve(
          dates: dates,
          jurisdictionId: 'region',
          context: facts(),
        );
        final second = await resolve(r);
        expect(first.rules.single.id, 'region');
        expect(second.rules.single.id, 'town');
        expect(port.reads, 2);
      },
    );
    test('special zones never enter the territorial prefix cascade', () {
      final index = JurisdictionIndex([
        Jurisdiction(id: 'c', path: 'xx', kind: 'country'),
        Jurisdiction(id: 'z', path: 'xx/r', kind: 'special_zone'),
        Jurisdiction(id: 't', path: 'xx/r/t', kind: 'municipality'),
      ]);
      expect(index.cascade('t', const []), {'c', 't'});
      expect(index.cascade('t', const ['z']), {'c', 'z', 't'});
    });
    test('formula parameters preserve denomination', () async {
      final port =
          MemoryPort([
              rule('a', formula: const [MultiplyParam(paramRef: 'factor')]),
            ])
            ..parameters = {
              2026: {
                'factor': TaxParameter(
                  id: 'p',
                  key: 'factor',
                  year: 2026,
                  legalSourceId: 'law',
                  valueNano: 1000000000,
                ),
              },
            };
      expect((await resolve(resolver(port))).params, {'factor': 1000000000});
      port.parameters = {
        2026: {
          'factor': TaxParameter(
            id: 'p',
            key: 'factor',
            year: 2026,
            legalSourceId: 'law',
            valueMinor: 100,
          ),
        },
      };
      expect((await resolve(resolver(port))).params, {'factor': 100});
      port
        ..rules = [
          rule('a', formula: const [MinCap(paramRef: 'factor')]),
        ]
        ..parameters = {
          2026: {
            'factor': TaxParameter(
              id: 'p',
              key: 'factor',
              year: 2026,
              legalSourceId: 'law',
              valueNano: 1000000000,
            ),
          },
        };
      await expectLater(
        resolve(resolver(port)),
        throwsA(isA<RulesetBuildError>()),
      );
    });
    test(
      'accrual and cash select different years on the same document',
      () async {
        final port = MemoryPort([
          for (final basis in [DateBasis.accrual, DateBasis.cash]) ...[
            rule(
              '${basis.name}25',
              key: basis.name,
              basis: basis,
              to: '2026-01-01',
            ),
            rule(
              '${basis.name}26',
              key: basis.name,
              basis: basis,
              from: '2026-01-01',
            ),
          ],
        ]);
        final result = await resolve(
          resolver(port),
          on: const FactDates(
            docDate: BusinessDate(2026, 1, 5),
            shipmentDate: BusinessDate(2025, 12, 31),
            paymentDate: BusinessDate(2026, 1, 5),
          ),
        );
        expect(result.rules.map((r) => r.id), ['accrual25', 'cash26']);
      },
    );
    test(
      'replay uses half-open knowledge time and bypasses warm cache',
      () async {
        final boundary = DateTime.utc(2026, 3);
        final port = MemoryPort([
          rule('old', replacedBy: 'new', retired: boundary),
          rule('new', value: 200, recorded: boundary),
        ]);
        final r = resolver(port);
        expect((await resolve(r)).rules.single.id, 'new');
        expect(
          (await resolve(
            r,
            knowledgeAt: boundary.subtract(const Duration(microseconds: 1)),
          )).rules.single.id,
          'old',
        );
        expect(
          (await resolve(r, knowledgeAt: boundary)).rules.single.id,
          'new',
        );
        expect(port.reads, 3);
      },
    );
    test(
      'depth dominates priority, selectors break ties within depth',
      () async {
        final port = MemoryPort([
          rule('country', priority: 99999),
          rule('region', jurisdiction: 'region'),
          rule('town', jurisdiction: 'town'),
          rule(
            'selected',
            jurisdiction: 'town',
            applicability: Applicability(payerKind: ['ip']),
          ),
        ]);
        expect((await resolve(resolver(port))).rules.single.id, 'selected');
        expect(specificityScore(port.rules.last, jurisdictions), 301);
      },
    );
    test('priority only breaks equal specificity', () async {
      final port = MemoryPort([rule('a', priority: 1), rule('b', priority: 2)]);
      expect((await resolve(resolver(port))).rules.single.id, 'b');
    });
    test(
      'non-equivalent tie throws; identical duplicate has stable id',
      () async {
        final port = MemoryPort([rule('b', value: 1), rule('a', value: 2)]);
        await expectLater(
          resolve(resolver(port)),
          throwsA(
            isA<TaxResolveTieError>().having((e) => e.candidateIds, 'ids', [
              'a',
              'b',
            ]),
          ),
        );
        port.rules = [rule('b'), rule('a')];
        expect((await resolve(resolver(port))).rules.single.id, 'a');
      },
    );
    test(
      'special zones require explicit membership; equal zone scores tie',
      () async {
        final port = MemoryPort([
          rule('base'),
          rule('special', jurisdiction: 'zone'),
        ]);
        expect((await resolve(resolver(port))).rules.single.id, 'base');
        expect(
          (await resolve(
            resolver(port),
            context: facts(zones: ['zone']),
          )).rules.single.id,
          'special',
        );
        port.rules.add(rule('other', jurisdiction: 'zone2'));
        await expectLater(
          resolve(resolver(port), context: facts(zones: ['zone', 'zone2'])),
          throwsA(isA<TaxResolveTieError>()),
        );
      },
    );
    test('same org/date candidates re-evaluate changing line facts', () async {
      final port = MemoryPort([
        rule('a', applicability: Applicability(objectKind: 'service')),
        rule('b', applicability: Applicability(objectKind: 'goods')),
      ]);
      final r = resolver(port);
      expect(
        (await resolve(
          r,
          context: facts(objectKind: 'service'),
        )).rules.single.id,
        'a',
      );
      expect(
        (await resolve(r, context: facts(objectKind: 'goods'))).rules.single.id,
        'b',
      );
      expect(port.reads, 1);
    });
    test('all basis dates, regime and org partition the cache', () async {
      final port = MemoryPort([rule('a')]);
      final r = resolver(port);
      await resolve(r);
      await resolve(r);
      expect(port.reads, 1);
      await resolve(
        r,
        on: FactDates(
          docDate: dates.docDate,
          paymentDate: const BusinessDate(2025, 12, 31),
        ),
      );
      await resolve(r, regime: 'new');
      await resolve(r, context: facts(org: 'another'));
      expect(port.reads, 4);
    });
    test('package invalidation refreshes cached candidates', () async {
      final cache = LruRulesetCache();
      final port = MemoryPort([rule('old')]);
      final r = resolver(port, cache: cache);
      await resolve(r);
      port.rules = [rule('new')];
      cache.invalidateByPackage('retroactive');
      expect((await resolve(r)).rules.single.id, 'new');
      expect(port.reads, 2);
    });
    test('in-flight load cannot republish after invalidation', () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      final port = MemoryPort([rule('old')])
        ..beforeReturn = () async {
          entered.complete();
          await release.future;
        };
      final cache = LruRulesetCache();
      final r = resolver(port, cache: cache);
      final pending = resolve(r);
      await entered.future;
      cache.invalidateAll();
      port.rules = [rule('new')];
      release.complete();
      await pending;
      port.beforeReturn = null;
      expect((await resolve(r)).rules.single.id, 'new');
      expect(port.reads, 2);
    });
    test('LRU evicts least recently read organization', () async {
      final port = MemoryPort([rule('a')]);
      final r = resolver(port, cache: LruRulesetCache(capacity: 2));
      await resolve(r);
      await resolve(r, context: facts(org: 'b'));
      await resolve(r);
      await resolve(r, context: facts(org: 'c'));
      await resolve(r, context: facts(org: 'b'));
      expect(port.reads, 4);
    });
    test(
      'boundaries materialize from the rule year before freezing ruleset',
      () async {
        final schedule = MarginalSchedule(
          id: 's',
          baseRef: 'base',
          brackets: const [
            Bracket(id: 'b0', seq: 0, rateNano: 1, fromMinor: 0),
            Bracket(id: 'b1', seq: 1, rateNano: 2, lowerParamRef: 'boundary'),
          ],
        );
        final port = MemoryPort([rule('a', schedule: schedule)])
          ..parameters = {
            2026: {
              'boundary': TaxParameter(
                id: 'p',
                key: 'boundary',
                year: 2026,
                legalSourceId: 'law',
                valueMinor: 400,
              ),
            },
          };
        final result = await resolve(resolver(port));
        final brackets = result.rules.single.schedule!.brackets;
        expect(brackets.first.toMinor, 400);
        expect(brackets.last.fromMinor, 400);
        expect(schedule.brackets.last.fromMinor, isNull);
        expect(result.rules.clear, throwsUnsupportedError);
        expect(brackets.clear, throwsUnsupportedError);
        port.parameters = {};
        await expectLater(
          resolve(resolver(port)),
          throwsA(isA<RulesetBuildError>()),
        );
      },
    );
    test('resolver does not repair invalid literal schedules', () async {
      final s = MarginalSchedule(
        id: 's',
        baseRef: 'b',
        brackets: const [
          Bracket(id: 'a', seq: 0, rateNano: 1, fromMinor: 0, toMinor: 10),
          Bracket(id: 'b', seq: 1, rateNano: 2, fromMinor: 20),
        ],
      );
      await expectLater(
        resolve(resolver(MemoryPort([rule('a', schedule: s)]))),
        throwsArgumentError,
      );
    });
    test(
      'ruleset hash ignores candidate order, covers values and knowledge',
      () async {
        final a = rule('a', key: 'a');
        final b = rule('b', key: 'b');
        final k = DateTime.utc(2026);
        TaxRuleset make(List<TaxRule> rows, {DateTime? at}) => TaxRuleset(
          rules: rows,
          params: const {},
          knowledgeAt: at ?? k,
          engineVersion: 'v',
        );
        expect(make([a, b]).rulesetHash, make([b, a]).rulesetHash);
        expect(
          make([a]).rulesetHash,
          isNot(make([rule('a', key: 'a', value: 2)]).rulesetHash),
        );
        expect(
          make([a]).rulesetHash,
          isNot(make([a], at: DateTime.utc(2027)).rulesetHash),
        );
      },
    );
  });
}
