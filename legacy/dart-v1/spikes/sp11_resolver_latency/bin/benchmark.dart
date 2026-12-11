import 'dart:convert';
import 'dart:io';

import 'package:sp11_resolver_latency/resolver.dart';

void main(List<String> args) {
  final samples = args.isEmpty ? 10000 : int.parse(args.first);
  final runs = args.length < 2 ? 3 : int.parse(args[1]);
  if (samples < 1000 || runs < 1) {
    throw ArgumentError('Use at least 1000 samples and one run');
  }

  final date = DateTime.utc(2026, 9, 24);
  final from = DateTime.utc(2024);
  final rules = <TaxRule>[];
  var id = 0;
  for (var family = 0; family < 200; family++) {
    final key = 'tax.$family';
    for (var zone = 0; zone < 41; zone++) {
      final jurisdiction = switch (zone) {
        0 => 'ru',
        < 9 => 'ru/${zone - 1}',
        _ => 'ru/${(zone - 9) ~/ 4}/${(zone - 9) % 4}',
      };
      for (var selector = 0; selector < 3; selector++) {
        rules.add(
          TaxRule(
            id: '${id++}',
            ruleKey: key,
            jurisdictionId: jurisdiction,
            validFrom: from,
            validTo: null,
            applicability: switch (selector) {
              0 => Applicability(),
              1 => Applicability(payerKinds: {'entrepreneur'}),
              _ => Applicability(
                payerKinds: {'entrepreneur'},
                objectKinds: {'goods'},
              ),
            },
            priority: 0,
            payload: 'illustrative-$family-$zone-$selector',
            contentPackageId: 'synthetic-v1',
          ),
        );
      }
    }
  }

  final source = InMemoryRuleSource({'org-a': rules});
  final resolver = TaxRuleResolver(source: source, cache: RulesetCache());
  final facts = [
    ResolveFacts(
      payerKind: 'entrepreneur',
      regime: 'usn',
      objectKind: 'goods',
      amountMinor: 1000,
    ),
    ResolveFacts(
      payerKind: 'company',
      regime: 'osn',
      objectKind: 'service',
      amountMinor: 2000,
    ),
  ];
  final zones = [
    for (var r = 0; r < 8; r++)
      for (var m = 0; m < 4; m++) 'ru/$r/$m',
  ];

  String? one(int i) => resolver
      .resolve(
        orgId: 'org-a',
        date: date,
        ruleKey: 'tax.${i % 200}',
        jurisdictionId: zones[i % zones.length],
        facts: facts[i % facts.length],
      )
      ?.id;

  // Populate the cache, then exercise all rule families and both fact shapes.
  one(0);
  for (var i = 0; i < 2000; i++) {
    one(i);
  }
  final results = <Map<String, Object>>[];
  var checksum = 0;
  for (var run = 0; run < runs; run++) {
    final elapsed = List<int>.filled(samples, 0);
    final watch = Stopwatch();
    for (var i = 0; i < samples; i++) {
      watch
        ..reset()
        ..start();
      final selected = one(i + run * samples);
      watch.stop();
      if (selected == null) throw StateError('Missing winner');
      checksum += int.parse(selected);
      elapsed[i] = watch.elapsedTicks;
    }
    elapsed.sort();
    final p99Ticks = elapsed[(samples * .99).ceil() - 1];
    results.add({
      'run': run + 1,
      'p50_us': elapsed[(samples * .50).ceil() - 1] * 1e6 / watch.frequency,
      'p99_us': p99Ticks * 1e6 / watch.frequency,
      'max_us': elapsed.last * 1e6 / watch.frequency,
      'pass': p99Ticks * 1000 < 10 * watch.frequency,
    });
  }
  final report = {
    'case':
        'warm per-line resolution, in-memory source, one rule family per line',
    'rule_count': rules.length,
    'family_count': 200,
    'jurisdictions_per_family': 41,
    'selector_variants_per_jurisdiction': 3,
    'samples_per_run': samples,
    'warmup_calls': 2001,
    'source_loads': source.loadCount,
    'dart': Platform.version,
    'os': Platform.operatingSystemVersion,
    'processors': Platform.numberOfProcessors,
    'checksum': checksum,
    'runs': results,
  };
  stdout.writeln(const JsonEncoder.withIndent('  ').convert(report));
  if (results.any((r) => r['pass'] == false)) exitCode = 1;
}
