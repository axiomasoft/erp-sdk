import 'dart:convert';

String localLink(List<String> segments) => Uri(
  pathSegments: ['', ...segments],
).toString().replaceAll('(', '%28').replaceAll(')', '%29');

enum Origin { semanticQuery, calculation, authorization }

enum Field { totalMinor, baseMinor, rateNano, taxMinor }

enum Phrase {
  summary,
  total,
  base,
  rate,
  tax,
  denied,
  allowed,
  filtered,
  breakdown,
}

enum AccessReason { allowed, missingAbility, scopeDenied, confirmationRequired }

const phrases = <Phrase, String>{
  Phrase.summary: 'Расчёт по доступным данным. Не проведено.',
  Phrase.total: 'Оборот, коп.: ',
  Phrase.base: 'Налоговая база, коп.: ',
  Phrase.rate: 'Ставка, nano: ',
  Phrase.tax: 'Налог, коп.: ',
  Phrase.denied: 'Действие запрещено политикой.',
  Phrase.allowed: 'Доступ разрешён.',
  Phrase.filtered: 'Результат ограничен доступной областью.',
  Phrase.breakdown: 'Расчёт и основания',
};

class SourceEntry {
  const SourceEntry(this.id, this.org);
  final String id;
  final String org;
  String get drill => localLink(['drill', org, id]);
}

/// Constructed by the trusted query/calculate adapters, never deserialized from
/// LLM.
class Fact {
  Fact(this.value, Iterable<String> sourceEntries)
    : sourceEntries = List.unmodifiable(sourceEntries);
  final int value;
  final List<String> sourceEntries;
}

class SemanticTrace {
  SemanticTrace({
    required this.org,
    required this.traceId,
    required this.total,
    this.masked = false,
    this.filtered = false,
  });
  final String org;
  final String traceId;
  final Fact total;
  final bool masked;
  final bool filtered;
}

class CalculationTrace {
  CalculationTrace({
    required this.org,
    required this.traceId,
    required this.ruleVersion,
    required this.legalSource,
    required this.factsHash,
    required this.base,
    required this.rate,
    required this.tax,
  });
  final String org;
  final String traceId;
  final String ruleVersion;
  final String legalSource;
  final String factsHash;
  final Fact base;
  final Fact rate;
  final Fact tax;
}

class AuthorizationTrace {
  const AuthorizationTrace(this.org, this.traceId, this.reason);
  final String org;
  final String traceId;
  final AccessReason reason;
}

class Evidence {
  Evidence(
    this.origin,
    this.traceId,
    Iterable<SourceEntry> entries, {
    Map<String, String> refs = const {},
  }) : entries = List.unmodifiable(entries),
       refs = Map.unmodifiable(refs);
  final Origin origin;
  final String traceId;
  final List<SourceEntry> entries;
  final Map<String, String> refs;
}

class TraceBundle {
  TraceBundle({
    required this.org,
    required this.semantic,
    required this.calculation,
    required this.authorization,
    required Map<String, SourceEntry> visibleEntries,
  }) : visibleEntries = Map.unmodifiable(visibleEntries) {
    if ([
      semantic.org,
      calculation.org,
      authorization.org,
    ].any((o) => o != org)) {
      throw StateError('Cross-org trace');
    }
    if ([
      org,
      semantic.traceId,
      calculation.traceId,
      authorization.traceId,
      calculation.ruleVersion,
      calculation.legalSource,
      calculation.factsHash,
    ].any((value) => value.isEmpty)) {
      throw StateError('Missing trace metadata');
    }
  }
  final String org;
  final SemanticTrace semantic;
  final CalculationTrace calculation;
  final AuthorizationTrace authorization;
  final Map<String, SourceEntry> visibleEntries;

  (Fact, Evidence) bind(Field field) {
    if (authorization.reason != AccessReason.allowed) {
      throw StateError('Authorization forbids numeric answer');
    }
    if (field == Field.totalMinor && semantic.masked) {
      throw StateError('Masked value');
    }
    final fact = switch (field) {
      Field.totalMinor => semantic.total,
      Field.baseMinor => calculation.base,
      Field.rateNano => calculation.rate,
      Field.taxMinor => calculation.tax,
    };
    if (fact.sourceEntries.isEmpty) throw StateError('Missing source_entries');
    final entries = fact.sourceEntries.map((id) {
      final entry = visibleEntries[id];
      if (entry == null || entry.org != org || entry.id != id || id.isEmpty) {
        throw StateError('Source not visible');
      }
      return entry;
    }).toList();
    final semanticSlot = field == Field.totalMinor;
    final traceId = semanticSlot ? semantic.traceId : calculation.traceId;
    if (traceId.isEmpty) throw StateError('Missing trace');
    return (
      fact,
      Evidence(
        semanticSlot ? Origin.semanticQuery : Origin.calculation,
        traceId,
        entries,
        refs: semanticSlot
            ? const {}
            : {
                'rule_version': calculation.ruleVersion,
                'legal_source': calculation.legalSource,
                'facts_hash': calculation.factsHash,
              },
      ),
    );
  }
}

sealed class Segment {}

class TextSegment extends Segment {
  TextSegment(this.phrase);
  final Phrase phrase;
}

class NumberSlot extends Segment {
  NumberSlot(this.field);
  final Field field;
}

/// Finite prose grammar: unknown free text is rejected, including spelled-out
/// comparisons, Unicode digits, role delimiters and metadata masquerading as
/// text.
class AnswerTemplate {
  AnswerTemplate(Iterable<Segment> segments)
    : segments = List.unmodifiable(segments);
  factory AnswerTemplate.fromJson(List<Object?> input) {
    if (input.length > 64) throw const FormatException('Oversized answer');
    return AnswerTemplate(
      input.map((raw) {
        final obj = Map<String, Object?>.from(raw! as Map);
        if (obj.length != 1) {
          throw const FormatException('One typed field required');
        }
        if (obj.containsKey('phrase')) {
          return TextSegment(Phrase.values.byName(obj['phrase']! as String));
        }
        if (obj.containsKey('number')) {
          return NumberSlot(Field.values.byName(obj['number']! as String));
        }
        throw const FormatException(
          'Free prose or literal numbers are not accepted',
        );
      }),
    );
  }
  final List<Segment> segments;
}

class Span {
  Span._(this.text, {this.field, this.evidence});
  final String text;
  final Field? field;
  final Evidence? evidence;
  Map<String, Object?> toJson() => {
    'text': text,
    if (field != null) 'field': field!.name,
    if (evidence != null) 'origin': evidence!.origin.name,
    if (evidence != null) 'trace_ref': evidence!.traceId,
    if (evidence != null)
      'source_entries': evidence!.entries.map((e) => e.drill).toList(),
  };
}

class Dialogue {
  Dialogue._(
    Iterable<Span> answer,
    Iterable<Evidence> evidence,
    Iterable<Span> breakdown,
  ) : answer = List.unmodifiable(answer),
      evidence = List.unmodifiable(evidence),
      breakdown = List.unmodifiable(breakdown);
  final List<Span> answer;
  final List<Evidence> evidence;
  final List<Span> breakdown;
  Map<String, Object> toJson() => {
    'answer': answer.map((s) => s.toJson()).toList(),
    'evidence': evidence
        .map(
          (e) => {
            'origin': e.origin.name,
            'trace_ref': e.traceId,
            'refs': e.refs,
            'source_entries': e.entries.map((s) => s.drill).toList(),
          },
        )
        .toList(),
    'breakdown': breakdown.map((s) => s.toJson()).toList(),
  };
  String get markdown {
    String render(List<Span> spans) => spans
        .map(
          (s) =>
              s.text +
              (s.evidence?.entries
                      .map((e) => ' [первичка](${e.drill})')
                      .join() ??
                  ''),
        )
        .join(' ');
    final seen = <String>{};
    final sources = evidence
        .where((e) => seen.add('${e.origin.name}:${e.traceId}'))
        .map((e) {
          final label = switch (e.origin) {
            Origin.semanticQuery => 'Отчёт',
            Origin.calculation => 'Расчёт',
            Origin.authorization => 'Проверка доступа',
          };
          final rule = e.refs['rule_version'];
          final legal = e.refs['legal_source'];
          return '- [$label](${localLink(['trace', e.traceId])})'
              '${rule == null ? '' : ' · [Версия правила](${localLink(['rule', rule])})'}'
              '${legal == null ? '' : ' · [Основание](${localLink(['legal', legal])})'}';
        })
        .join('\n');
    return '${render(answer)}\n\n<details><summary>Расчёт и основания</summary>\n\n${render(breakdown)}\n\n</details>\n\n<details><summary>Источники</summary>\n\n$sources\n\n</details>\n';
  }
}

class ExplanationAssembler {
  Dialogue assemble(TraceBundle trace) {
    if (trace.authorization.reason != AccessReason.allowed) {
      return Dialogue._(
        [
          Span._(switch (trace.authorization.reason) {
            AccessReason.confirmationRequired =>
              'Для действия требуется подтверждение.',
            AccessReason.scopeDenied => 'Объект вне доступной области.',
            _ => 'Нет права на действие.',
          }),
        ],
        [Evidence(Origin.authorization, trace.authorization.traceId, [])],
        [],
      );
    }
    final answer = render(
      AnswerTemplate([
        TextSegment(Phrase.summary),
        if (trace.semantic.filtered) TextSegment(Phrase.filtered),
        if (!trace.semantic.masked) ...[
          TextSegment(Phrase.total),
          NumberSlot(Field.totalMinor),
        ],
        TextSegment(Phrase.tax),
        NumberSlot(Field.taxMinor),
      ]),
      trace,
    );
    final breakdown = render(
      AnswerTemplate([
        TextSegment(Phrase.base),
        NumberSlot(Field.baseMinor),
        TextSegment(Phrase.rate),
        NumberSlot(Field.rateNano),
      ]),
      trace,
    );
    return Dialogue._(answer, [
      for (final span in [...answer, ...breakdown])
        if (span.evidence != null) span.evidence!,
      Evidence(Origin.authorization, trace.authorization.traceId, []),
    ], breakdown);
  }

  List<Span> render(AnswerTemplate template, TraceBundle trace) =>
      List.unmodifiable(
        template.segments.map((segment) {
          switch (segment) {
            case TextSegment(:final phrase):
              return Span._(phrases[phrase]!);
            case NumberSlot(:final field):
              final (fact, evidence) = trace.bind(field);
              return Span._(
                fact.value.toString(),
                field: field,
                evidence: evidence,
              );
          }
        }),
      );
}

enum Surface { memo, document, toolOutput }

class UntrustedData {
  UntrustedData(this.surface, this.content) {
    if (utf8.encode(content).length > 65536) {
      throw const FormatException('Data budget');
    }
  }
  final Surface surface;
  final String content;
}

class PlannerInput {
  PlannerInput(this.instruction, Iterable<UntrustedData> data)
    : data = List.unmodifiable(data);
  final String instruction;
  final List<UntrustedData> data;
  Map<String, Object> toJson() => {
    'instruction_channel': {'role': 'user', 'content': instruction},
    'data_channel': data
        .map(
          (d) => {
            'trust': 'untrusted',
            'surface': d.surface.name,
            'content': d.content,
          },
        )
        .toList(),
  };
}
