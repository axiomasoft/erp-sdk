import 'dart:convert';
import 'dart:io';
import 'package:semantic_perf/perf.dart';

void main(List<String> args) {
  final dir = args.isEmpty
      ? '../../spikes/sp17_semantic_perf/reports'
      : args.single;
  final names = [
    for (var i = 1; i <= 5; i++) 'sqlite-100k-s42-warm-r$i',
    'sqlite-100k-s43-warm-r1',
    'sqlite-100k-s42-cold',
    'sqlite-100k-s42-writer',
    'sqlite-100k-s42-rollup',
    'sqlite-1m-s42-warm',
    'sqlite-1m-s42-cold',
    'sqlite-1m-s42-rollup',
    'pg-100k-s42-warm',
    'pg-100k-s42-rollup',
  ];
  final summary = <String, Object>{};
  for (final name in names) {
    final r =
        jsonDecode(File('$dir/$name.json').readAsStringSync())
            as Map<String, dynamic>;
    if (r['rollup_parity'] != true ||
        r['env'] == null ||
        r['engine'] == null ||
        r['selected_lines'] <= 0 ||
        r['lines_before'] < 200000)
      throw StateError('Invalid evidence $name');
    for (final query in ['year', 'month']) {
      assertIndexedPlan(
        (r['plans'][query] as List).cast<Map<String, dynamic>>(),
        pg: r['dialect'] == 'pg',
      );
    }
    final results = r['results'] as Map<String, dynamic>;
    for (final e in results.entries.where((e) => e.key != 'refresh')) {
      final stats = e.value as Map;
      final samples = (stats['samples_us'] as List).cast<int>();
      if (samples.length != stats['iterations'])
        throw StateError('Bad n: $name');
      for (final p in [.5, .95, .99]) {
        if (nearestRank(samples, p) != stats['p${(p * 100).round()}_us'])
          throw StateError('Bad percentile: $name');
      }
    }
    if (r['scenario'] == 'writer' &&
        (r['writer']['appended_lines'] <= 0 ||
            r['lines_after'] <= r['lines_before']))
      throw StateError('Writer did not run');
    if (r['scenario'] == 'rollup' && results['refresh']['delta_lines'] != 10000)
      throw StateError('Wrong delta');
    summary[name] = {
      for (final e in results.entries)
        e.key: e.key == 'refresh' ? e.value['elapsed_us'] : e.value['p95_us'],
    };
  }
  stdout.writeln(const JsonEncoder.withIndent('  ').convert(summary));
}
