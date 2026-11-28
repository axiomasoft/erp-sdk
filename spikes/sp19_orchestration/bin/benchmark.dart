import 'dart:convert';
import 'dart:io';
import 'package:sp19_orchestration/orchestration.dart';

Future<void> main(List<String> args) async {
  final samples = args.isEmpty ? 200 : int.parse(args.first);
  if (samples < 20) throw ArgumentError('At least twenty samples');
  final temp = Directory.systemTemp.createTempSync('sp19-bench-');
  final reports = <Map<String, Object>>[];
  try {
    for (final route in Route.values) {
      for (final n in [1, 4, 16]) {
        final bus = CommandBus('${temp.path}/${route.name}-$n.sqlite');
        final reads = List.generate(
          n,
          (i) => Call('read-$i', Ability.read, 'org-a', 'doc-a'),
        );
        final write = Call(
          'draft',
          Ability.draft,
          'org-a',
          'doc-a',
          amountMinor: 1200,
          after: reads.map((r) => r.id).toList(),
        );
        final plan = FrozenPlan(
          Session(
            user: 'alice',
            org: 'org-a',
            targets: {'doc-a'},
            abilities: {Ability.read, Ability.draft},
          ),
          [write],
        );
        var cloudCalls = 0, localCalls = 0, deterministicCalls = 0;
        Future<List<Call>> proposal(int round, List<Receipt> _) async =>
            round == 0 ? [...reads, write] : [];
        final router = Router(
          cloud: (r, out) {
            cloudCalls++;
            return proposal(r, out);
          },
          local: (r, out) {
            localCalls++;
            return proposal(r, out);
          },
          deterministic: (r, out) {
            deterministicCalls++;
            return proposal(r, out);
          },
        );
        final executor = Executor(
          bus,
          router,
          readTool: (_) =>
              Future<void>.delayed(const Duration(milliseconds: 1)),
        );
        final timings = <int>[];
        for (var i = -20; i < samples; i++) {
          final watch = Stopwatch()..start();
          final turn = await executor.run(
            plan,
            'turn-$i',
            connected: route == Route.cloud,
            localAvailable: route == Route.local,
          );
          watch.stop();
          if (turn.stop != 'complete' || turn.results.length != n + 1) {
            throw StateError('Incomplete benchmark turn');
          }
          if (i >= 0) timings.add(watch.elapsedMicroseconds);
        }
        timings.sort();
        int percentile(double p) => timings[(p * timings.length).ceil() - 1];
        if (bus.writes != samples + 20 ||
            (route != Route.cloud && cloudCalls != 0)) {
          throw StateError('Write count or cloud isolation failed');
        }
        reports.add({
          'route': route.name,
          'read_tools': n,
          'write_tools': 1,
          'samples': samples,
          'warmup': 20,
          'p50_us': percentile(.50),
          'p95_us': percentile(.95),
          'p99_us': percentile(.99),
          'max_us': timings.last,
          'writes': bus.writes,
          'planner_calls': {
            'cloud': cloudCalls,
            'local': localCalls,
            'deterministic': deterministicCalls,
          },
          'raw_us': timings,
        });
        bus.close();
      }
    }
    final report = {
      'schema': 'sp19-benchmark/v1',
      'dart': Platform.version,
      'os': Platform.operatingSystemVersion,
      'processors': Platform.numberOfProcessors,
      'executed_at': DateTime.now().toUtc().toIso8601String(),
      'method':
          'warm JIT; one turn = two mock planner calls + N concurrent 1ms read tools + one durable SQLite draft commit; no network/model inference',
      'acceptance':
          'measured only; specification supplies no numeric turn-latency SLA',
      'reports': reports,
    };
    File('artifacts/latency.json').writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(report)}\n',
    );
    for (final r in reports) {
      print('${r['route']} N=${r['read_tools']}+1 p95=${r['p95_us']}us');
    }
  } finally {
    temp.deleteSync(recursive: true);
  }
}
