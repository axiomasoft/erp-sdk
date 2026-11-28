// Keep independently inspectable setup and mutation steps in security tests.
import 'dart:math';
import 'package:axioma_authz/axioma_authz.dart';

const ownership = Binary('eq', Attr('resource.created_by'), Attr('subject.id'));
const costCenter = Binary(
  'eq',
  Attr('resource.cost_center'),
  Attr('subject.cost_center'),
);
const draft = Binary('eq', Attr('resource.state'), Lit('draft'));
const limit = Binary(
  'le',
  Attr('resource.amount_minor'),
  Attr('subject.post_limit_minor'),
);

class Corpus {
  Corpus(this.seed) {
    final random = Random(seed);
    for (var i = 0; i < 40; i++) {
      final s = Subject('u${i % 20}', 'o${i ~/ 20}', const [], {
        'cost_center': 'c${i % 3}',
        'post_limit_minor': 100,
      });
      subjects.add(s);
      final compiled = <String, List<CompiledSource>>{};
      for (final table in tables) {
        for (final action in commands.keys) {
          final a = Ability('${table.type}.$action', table.type);
          final expressions = <AxfExpr>[
            ownership,
            costCenter,
            draft,
            const Binary('or', ownership, costCenter),
            const Not(draft),
            limit,
            const Not(limit),
          ];
          final mode = i % 10;
          final sources = <SourceEntry>[
            if (mode != 9)
              SourceEntry(
                's$i',
                'role$i',
                mode == 7 ? [] : [expressions[mode % 7]],
              ),
            if (mode == 8) SourceEntry('broad$i', 'broad', []),
          ];
          compiled[a.key] = compileSources(s, a, sources, []);
        }
        rows[table.name] ??= [];
      }
      access['${s.orgId}/${s.id}'] = compiled;
    }
    for (final table in tables) {
      for (var i = 0; i < 1000; i++) {
        rows[table.name]!.add(
          ResourceRef(table.type, 'r$i', 'o${i ~/ 500}', {
            'created_by': 'u${random.nextInt(20)}',
            'cost_center': random.nextInt(8) == 0
                ? null
                : 'c${random.nextInt(3)}',
            'state': random.nextBool() ? 'draft' : 'posted',
            'amount_minor': random.nextInt(200),
          }),
        );
      }
    }
  }
  final int seed;
  final subjects = <Subject>[];
  final access = <String, Map<String, List<CompiledSource>>>{};
  final rows = <String, List<ResourceRef>>{};
}
