// Current SDK AOT acceptance using the retained SP-13 workload.
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'pdp_workload.dart';
import 'package:axioma_authz/axioma_authz.dart';

Map<String, Object> percentiles(List<int> values) {
  final xs = values.toList()..sort();
  int at(double p) => xs[(xs.length * p).ceil() - 1];
  return {
    'n': xs.length,
    'p50_us': at(.50),
    'p95_us': at(.95),
    'p99_us': at(.99),
    'max_us': xs.last,
  };
}

void main(List<String> args) {
  final mode = args.isEmpty ? 'jit' : args.first,
      work = Workload(),
      pdp = work.pdp;
  final watch = Stopwatch(), compile = <int>[];
  for (final s in work.subjects) {
    watch
      ..reset()
      ..start();
    pdp.snapshot(s);
    watch.stop();
    compile.add(watch.elapsedMicroseconds);
  }
  final cases = work.cases();
  for (var i = 0; i < 2000; i++) {
    final c = cases[i];
    pdp.can(c.subject, c.action, c.resource, c.context);
  }
  final samples = <int>[], effects = <String, int>{};
  var checksum = 0;
  for (final c in cases) {
    watch
      ..reset()
      ..start();
    final d = pdp.can(c.subject, c.action, c.resource, c.context);
    watch.stop();
    samples.add(watch.elapsedMicroseconds);
    effects.update(d.effect.name, (v) => v + 1, ifAbsent: () => 1);
    checksum += d.trace.lines.length + d.obligations.length;
  }
  final batches = <int>[], batchEffects = <String, int>{};
  final batchCorpora = <(Subject, List<(String, ResourceRef)>)>[];
  for (final subject in work.subjects) {
    final allowed = <(String, ResourceRef)>[],
        denied = <(String, ResourceRef)>[];
    for (final c in cases.where((c) => keyOf(c.subject) == keyOf(subject))) {
      final result = pdp.can(
        subject,
        c.action,
        c.resource,
        AuthzContext(),
      );
      (result.effect == Effect.allow ? allowed : denied).add((
        c.action,
        c.resource,
      ));
    }
    if (allowed.isEmpty || denied.isEmpty) continue;
    batchCorpora.add((
      subject,
      [
        for (var j = 0; j < 100; j++) ...[
          allowed[j % allowed.length],
          denied[j % denied.length],
        ],
      ],
    ));
  }
  if (batchCorpora.isEmpty) throw StateError('No balanced batch subjects');
  for (var i = 0; i < 50; i++) {
    final (subject, pairs) = batchCorpora[i % batchCorpora.length];
    watch
      ..reset()
      ..start();
    final decisions = pdp.canBatch(subject, pairs, AuthzContext());
    watch.stop();
    batches.add(watch.elapsedMicroseconds);
    for (final d in decisions) {
      batchEffects.update(d.effect.name, (v) => v + 1, ifAbsent: () => 1);
      checksum += d.trace.lines.length;
    }
  }
  final changedRole = pdp.roles.singleWhere((r) => r.id == 'role17'),
      holders = pdp.holders('role17');
  // Include delegator dependents in the expected affected set. The ten
  // depth-one fixture edges are u0..u9 -> u90..u99.
  final affected = {
    ...holders,
    for (var i = 0; i < 10; i++)
      if (holders.contains(keyOf(work.subjects[i])))
        keyOf(work.subjects[90 + i]),
  };
  final unaffected = cases
      .where((c) => !affected.contains(keyOf(c.subject)))
      .toList();
  List<int> measureUnaffected() => [
    for (final c in unaffected)
      (() {
        watch
          ..reset()
          ..start();
        final d = pdp.can(c.subject, c.action, c.resource, c.context);
        watch.stop();
        checksum += d.trace.lines.length;
        return watch.elapsedMicroseconds;
      })(),
  ];
  final beforeLatency = measureUnaffected(),
      beforeCounts = Map.of(pdp.compilations);
  final mutate = Stopwatch()..start();
  pdp.putRole(Role(changedRole.id, {}, version: changedRole.version + 1));
  mutate.stop();
  final afterLatency = measureUnaffected();
  final unrelatedRecompiled = pdp.compilations.entries
      .where((e) => !affected.contains(e.key) && e.value != beforeCounts[e.key])
      .map((e) => e.key.$2)
      .toList();
  final recompileWatch = Stopwatch()..start();
  for (final s in work.subjects) {
    pdp.snapshot(s);
  }
  recompileWatch.stop();
  final recompiled = pdp.compilations.entries
      .where((e) => e.value != beforeCounts[e.key])
      .map((e) => e.key)
      .toSet();
  final beforeGlobal = Map.of(pdp.compilations);
  pdp.putPolicy(
    Policy(
      'global-change',
      'resource_type',
      'tax.rule',
      const Lit(true),
      orgId: 'org',
    ),
  );
  for (final s in work.subjects) {
    pdp.snapshot(s);
  }
  final globalRecompiled = pdp.compilations.entries
      .where((e) => e.value != beforeGlobal[e.key])
      .length;
  final canStats = percentiles(samples),
      batchStats = percentiles(batches),
      compileStats = percentiles(compile);
  final stable =
      unrelatedRecompiled.isEmpty &&
      recompiled.length == affected.length &&
      recompiled.containsAll(affected) &&
      globalRecompiled == 100;
  final result = <String, Object>{
    'mode': mode,
    'dart': Platform.version,
    'os': Platform.operatingSystem,
    'processors': Platform.numberOfProcessors,
    'seed': seed,
    'roles': 50,
    'policies': 500,
    'abilities': 400,
    'subjects': 100,
    'delegated_subjects': 10,
    'granted_subjects': 5,
    'warmup_calls': 2000,
    'corpus_sha256': sha256
        .convert(utf8.encode(jsonEncode(cases.map((c) => c.toJson()).toList())))
        .toString(),
    'effects': effects,
    'batch_effects': batchEffects,
    'batch_eligible_subjects': batchCorpora.length,
    'can': canStats,
    'canBatch200': batchStats,
    'compile': compileStats,
    'checksum': checksum,
    'invalidation': {
      'role': 'role17',
      'holders': holders.map((k) => k.$2).toList()..sort(),
      'affected': affected.map((k) => k.$2).toList()..sort(),
      'recompiled': recompiled.map((k) => k.$2).toList()..sort(),
      'unrelated_recompiled': unrelatedRecompiled,
      'mutation_us': mutate.elapsedMicroseconds,
      'affected_recompile_total_us': recompileWatch.elapsedMicroseconds,
      'unaffected_before': percentiles(beforeLatency),
      'unaffected_after': percentiles(afterLatency),
      'org_policy_recompiled': globalRecompiled,
      'correct': stable,
    },
    'thresholds_pass':
        (canStats['p99_us'] as int) < 1000 &&
        (batchStats['p99_us'] as int) < 10000 &&
        (compileStats['p99_us'] as int) < 50000 &&
        stable,
  };
  final output = const JsonEncoder.withIndent('  ').convert(result);
  File('plans/ERP-IMPL/artifacts/P9.1/pdp-results-$mode.json').writeAsStringSync('$output\n');
  stdout.writeln(output);
  if (result['thresholds_pass'] != true ||
      effects['allow'] != 5000 ||
      effects['deny'] != 5000 ||
      batchEffects['allow'] != 5000 ||
      batchEffects['deny'] != 5000) {
    exitCode = 1;
  }
}
