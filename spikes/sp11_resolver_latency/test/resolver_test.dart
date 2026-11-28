import 'dart:math';

import 'package:sp11_resolver_latency/resolver.dart';
import 'package:test/test.dart';

final from = DateTime.utc(2025);
final cutover = DateTime.utc(2026);

TaxRule rule(
  String id,
  String zone, {
  Applicability? selector,
  int priority = 0,
  String payload = 'rate',
  String contentPackageId = 'pack-1',
  DateTime? validTo,
  DateTime? validFrom,
}) => TaxRule(
  id: id,
  ruleKey: 'vat',
  jurisdictionId: zone,
  validFrom: validFrom ?? from,
  validTo: validTo,
  applicability: selector ?? Applicability(),
  priority: priority,
  payload: payload,
  contentPackageId: contentPackageId,
);

final goods = ResolveFacts(
  payerKind: 'entrepreneur',
  regime: 'usn',
  objectKind: 'goods',
  amountMinor: 1000,
  statuses: {'msp'},
);

TaxRule? select(
  TaxRuleResolver resolver, {
  String org = 'a',
  DateTime? date,
  String zone = 'ru/73/1',
  ResolveFacts? facts,
  Set<String> specialZones = const {},
}) => resolver.resolve(
  orgId: org,
  date: date ?? cutover,
  ruleKey: 'vat',
  jurisdictionId: zone,
  facts: facts ?? goods,
  specialZones: specialZones,
);

void main() {
  test('cascade, specificity, and context are deterministic on cache hits', () {
    final rules = [
      rule('federal', 'ru'),
      rule('regional', 'ru/73'),
      rule('municipal', 'ru/73/1'),
      rule(
        'targeted',
        'ru/73/1',
        selector: Applicability(
          payerKinds: {'entrepreneur'},
          objectKinds: {'goods'},
        ),
      ),
    ];
    final source = InMemoryRuleSource({'a': rules});
    final resolver = TaxRuleResolver(source: source, cache: RulesetCache());
    expect(select(resolver)?.id, 'targeted');
    expect(
      select(
        resolver,
        facts: ResolveFacts(
          payerKind: 'company',
          regime: 'osn',
          objectKind: 'service',
          amountMinor: 1000,
        ),
      )?.id,
      'municipal',
    );
    expect(select(resolver, zone: 'ru/73/2')?.id, 'regional');
    expect(select(resolver, zone: 'ru/50/2')?.id, 'federal');
    expect(source.loadCount, 1);
    for (var seed = 0; seed < 100; seed++) {
      rules.shuffle(Random(seed));
      resolver.cache.invalidateAll();
      expect(select(resolver)?.id, 'targeted');
    }
  });

  test('date is half-open and cache is isolated by org and date', () {
    final source = InMemoryRuleSource({
      'a': [
        rule('old', 'ru', validTo: cutover),
        rule('new', 'ru', validFrom: cutover),
      ],
      'b': [rule('other-org', 'ru')],
    });
    final resolver = TaxRuleResolver(source: source, cache: RulesetCache());
    expect(
      select(resolver, date: cutover.subtract(const Duration(days: 1)))?.id,
      'old',
    );
    expect(select(resolver)?.id, 'new');
    expect(select(resolver, date: DateTime.utc(2026, 1, 1, 18))?.id, 'new');
    expect(select(resolver, org: 'b')?.id, 'other-org');
    expect(source.loadCount, 3);
  });

  test('package invalidation reloads the snapshot', () {
    final source = InMemoryRuleSource({
      'a': [rule('first', 'ru')],
    });
    final cache = RulesetCache();
    final resolver = TaxRuleResolver(source: source, cache: cache);
    expect(select(resolver)?.id, 'first');
    source.rulesByOrg['a'] = [rule('second', 'ru')];
    expect(select(resolver)?.id, 'first');
    cache.invalidateByPackage('pack-2');
    expect(select(resolver)?.id, 'second');
    expect(source.loadCount, 2);
  });

  test('equal score and priority with different content fail in any order', () {
    for (final pair in [
      [
        rule('a', 'ru/73', payload: 'one'),
        rule('b', 'ru/73', payload: 'two', contentPackageId: 'pack-2'),
      ],
      [
        rule('b', 'ru/73', payload: 'two', contentPackageId: 'pack-2'),
        rule('a', 'ru/73', payload: 'one'),
      ],
    ]) {
      final resolver = TaxRuleResolver(
        source: InMemoryRuleSource({'a': pair}),
        cache: RulesetCache(),
      );
      expect(() => select(resolver), throwsA(isA<TaxResolveTieError>()));
    }
  });

  test('byte-equivalent duplicates choose stable ID; priority breaks tie', () {
    final first = rule('b', 'ru/73');
    final second = rule('a', 'ru/73');
    final source = InMemoryRuleSource({
      'a': [first, second],
    });
    final resolver = TaxRuleResolver(source: source, cache: RulesetCache());
    expect(select(resolver)?.id, 'a');
    source.rulesByOrg['a'] = [
      first,
      second,
      rule('top', 'ru/73', priority: 1, payload: 'different'),
    ];
    resolver.cache.invalidateAll();
    expect(select(resolver)?.id, 'top');
  });

  test('special zones participate in cascade', () {
    final resolver = TaxRuleResolver(
      source: InMemoryRuleSource({
        'a': [rule('base', 'ru'), rule('special', 'ru/special/zone')],
      }),
      cache: RulesetCache(),
    );
    expect(select(resolver)?.id, 'base');
    expect(select(resolver, specialZones: {'ru/special/zone'})?.id, 'special');
  });

  test('LRU evicts the least recently used org-date snapshot', () {
    final source = InMemoryRuleSource({
      'a': [rule('base', 'ru')],
    });
    final resolver = TaxRuleResolver(
      source: source,
      cache: RulesetCache(capacity: 2),
    );
    select(resolver, date: DateTime.utc(2026, 1));
    select(resolver, date: DateTime.utc(2026, 2));
    select(resolver, date: DateTime.utc(2026, 1));
    select(resolver, date: DateTime.utc(2026, 3));
    select(resolver, date: DateTime.utc(2026, 2));
    expect(source.loadCount, 4);
  });
}
