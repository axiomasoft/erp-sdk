import 'package:axioma_tax/src/domain/facts.dart';
import 'package:axioma_tax/src/domain/model/activity_set.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:decimal/decimal.dart';

/// Immutable explanatory step, with the ten normative hash fields.
final class TraceStep {
  /// Captures one diagnostic step or authoritative rounding emission.
  const TraceStep({
    required this.seq,
    required this.taxCode,
    required this.ruleVersionId,
    required this.stepKind,
    required this.baseMinor,
    required this.resultMinor,
    required this.legalSourceId,
    this.rateNano,
    this.bracketId,
    this.note,
  });

  /// Global emission order.
  final int seq;

  /// Content tax identity.
  final String taxCode;

  /// Exact historical rule version.
  final String ruleVersionId;

  /// Closed engine step kind.
  final String stepKind;

  /// Floored diagnostic representation of the base.
  final int baseMinor;

  /// Optional content rate.
  final int? rateNano;

  /// Only rounding steps contribute to the authoritative tax totals.
  final Money resultMinor;

  /// Versioned bracket identity.
  final String? bracketId;

  /// Deterministic branch notation.
  final String? note;

  /// Denormalized legal provenance.
  final String legalSourceId;

  /// Full fixed schema, retaining every null key.
  Map<String, Object?> toJson() => {
    'seq': seq,
    'taxCode': taxCode,
    'ruleVersionId': ruleVersionId,
    'stepKind': stepKind,
    'baseMinor': baseMinor,
    'rateNano': rateNano,
    'resultMinor': resultMinor.amountMinor,
    'bracketId': bracketId,
    'note': note,
    'legalSourceId': legalSourceId,
  };
}

/// Reproducible trace with separately checked provenance.
final class EvaluationTrace {
  /// Freezes the emitted order and normalizes the knowledge instant.
  EvaluationTrace({
    required Iterable<TraceStep> steps,
    required this.engineVersion,
    required DateTime rulesetKnowledgeAt,
    required this.factsHash,
  }) : steps = List.unmodifiable(steps),
       rulesetKnowledgeAt = rulesetKnowledgeAt.toUtc();

  /// Steps are never sorted after emission.
  final List<TraceStep> steps;

  /// Engine build provenance; excluded from traceHash.
  final String engineVersion;

  /// Knowledge instant used for historical resolution.
  final DateTime rulesetKnowledgeAt;

  /// Full fact snapshot digest.
  final String factsHash;

  /// Hash of only the normative ten-field step maps.
  String get traceHash => sha256Hex(
    CanonicalJson.canonicalBytes(
      steps.map((s) => s.toJson()).toList(),
    ),
  );
}

/// Canonical byte ordering, including non-BMP characters.
int compareTaxKeys(String a, String b) {
  // JSON's UTF-8 key sorting also defines ordering of set-like fact arrays.
  // Unicode scalar order equals UTF-8 byte order for valid Unicode strings.
  final x = a.runes.toList();
  final y = b.runes.toList();
  for (var i = 0; i < x.length && i < y.length; i++) {
    final c = x[i].compareTo(y[i]);
    if (c != 0) return c;
  }
  return x.length.compareTo(y.length);
}

/// Full versioned replay input (D54); no projection needs to be reconstructed.
Map<String, Object?> factsSnapshot(TaxFacts facts) {
  List<String> sorted(Iterable<String> values) =>
      values.toList()..sort(compareTaxKeys);
  final codes =
      facts.activityCodes
          .map((c) => {'scheme': c.scheme, 'code': c.code})
          .toList()
        ..sort(
          (a, b) => compareTaxKeys(
            CanonicalJson.canonicalize(a),
            CanonicalJson.canonicalize(b),
          ),
        );
  return {
    'snapshotVersion': 1,
    'orgId': facts.orgId,
    'regimeCode': facts.regimeCode,
    'payerKind': facts.payerKind,
    'jurisdictionId': facts.jurisdictionId,
    'objectKind': facts.objectKind,
    'dates': {
      'doc': facts.dates.docDate.toString(),
      'shipment': facts.dates.shipmentDate?.toString(),
      'payment': facts.dates.paymentDate?.toString(),
      'paymentDue': facts.dates.paymentDueDate?.toString(),
      'registration': facts.dates.registrationDate?.toString(),
    },
    'statuses': sorted(facts.statuses),
    'activityCodes': codes,
    'specialZoneIds': sorted(facts.specialZoneIds),
    'firstRegisteredPeriods': facts.firstRegisteredPeriods,
    'registeredYears': facts.registeredYears,
    'incomeShares': {
      for (final e in facts.incomeShares.entries)
        e.key: {
          'partMinor': e.value.partMinor,
          'totalMinor': e.value.totalMinor,
        },
    },
    'activitySets': {
      for (final e in facts.activitySets.entries)
        e.key: activitySetSnapshot(e.value),
    },
    'lines': [
      for (final line in facts.lines)
        {
          'lineId': line.lineId,
          'amountMinor': line.amount.amountMinor,
          'currency': line.amount.currencyCode,
          'quantity': line.quantity?.toString(),
          'objectKind': line.objectKind,
          'partyId': line.partyId,
        },
    ],
    'accumulators': {
      for (final e in facts.accumulators.entries)
        e.key: {
          'metricKey': e.value.metricKey,
          'partyId': e.value.partyId,
          'valueMinor': e.value.valueMinor,
          'sourceWatermark': e.value.sourceWatermark,
          'rawDecimal': e.value.rawDecimal == null
              ? null
              : Decimal.parse(e.value.rawDecimal!).toString(),
        },
    },
    'requiredWatermark': facts.requiredWatermark,
    'minorPerMajor': facts.minorPerMajor,
  };
}

/// Canonical version-bound content set, shared by facts and ruleset hashes.
Map<String, Object?> activitySetSnapshot(ActivitySet set) => {
  'id': set.id,
  'setKey': set.setKey,
  'items':
      set.items
          .map((i) => {'scheme': i.scheme, 'codePrefix': i.codePrefix})
          .toList()
        ..sort(
          (a, b) => compareTaxKeys(
            CanonicalJson.canonicalize(a),
            CanonicalJson.canonicalize(b),
          ),
        ),
};

/// Hashes the exact map persisted as the replay snapshot.
String canonicalFactsHash(TaxFacts facts) =>
    sha256Hex(CanonicalJson.canonicalBytes(factsSnapshot(facts)));

/// Restores a versioned snapshot; malformed input fails without IO.
TaxFacts taxFactsFromSnapshot(Map<String, Object?> snapshot) {
  try {
    CanonicalJson.canonicalize(snapshot);
    if (snapshot['snapshotVersion'] != 1) {
      throw const FormatException('Unsupported facts snapshot version');
    }
    Map<String, Object?> map(Object? o) => (o! as Map).cast<String, Object?>();
    List<Object?> list(Object? o) => (o! as List).cast<Object?>();
    final d = map(snapshot['dates']);
    BusinessDate? date(String key) =>
        d[key] == null ? null : BusinessDate.parse(d[key]! as String);
    final facts = TaxFacts(
      orgId: snapshot['orgId']! as String,
      payerKind: snapshot['payerKind']! as String,
      jurisdictionId: snapshot['jurisdictionId']! as String,
      regimeCode: snapshot['regimeCode'] as String?,
      objectKind: snapshot['objectKind'] as String?,
      dates: FactDates(
        docDate: date('doc')!,
        shipmentDate: date('shipment'),
        paymentDate: date('payment'),
        paymentDueDate: date('paymentDue'),
        registrationDate: date('registration'),
      ),
      statuses: list(snapshot['statuses']).cast<String>(),
      specialZoneIds: list(snapshot['specialZoneIds']).cast<String>(),
      firstRegisteredPeriods: snapshot['firstRegisteredPeriods'] as int?,
      registeredYears: map(snapshot['registeredYears']).cast<String, int>(),
      incomeShares: {
        for (final e in map(snapshot['incomeShares']).entries)
          e.key: IncomeShare(
            partMinor: map(e.value)['partMinor']! as int,
            totalMinor: map(e.value)['totalMinor']! as int,
          ),
      },
      activityCodes: [
        for (final c in list(snapshot['activityCodes']))
          IndustryCode(
            scheme: map(c)['scheme']! as String,
            code: map(c)['code']! as String,
          ),
      ],
      activitySets: {
        for (final e in map(snapshot['activitySets']).entries)
          e.key: ActivitySet(
            id: map(e.value)['id']! as String,
            setKey: map(e.value)['setKey']! as String,
            items: [
              for (final i in list(map(e.value)['items']))
                ActivitySetItem(
                  scheme: map(i)['scheme']! as String,
                  codePrefix: map(i)['codePrefix']! as String,
                ),
            ],
          ),
      },
      lines: [
        for (final l in list(snapshot['lines']))
          LineFacts(
            lineId: map(l)['lineId']! as String,
            amount: Money(
              map(l)['amountMinor']! as int,
              map(l)['currency']! as String,
            ),
            quantity: map(l)['quantity'] == null
                ? null
                : Decimal.parse(map(l)['quantity']! as String),
            objectKind: map(l)['objectKind'] as String?,
            partyId: map(l)['partyId'] as String?,
          ),
      ],
      accumulators: {
        for (final e in map(snapshot['accumulators']).entries)
          e.key: AccumulatorFact(
            metricKey: map(e.value)['metricKey']! as String,
            partyId: map(e.value)['partyId'] as String?,
            valueMinor: map(e.value)['valueMinor']! as int,
            sourceWatermark: map(e.value)['sourceWatermark']! as int,
            rawDecimal: map(e.value)['rawDecimal'] as String?,
          ),
      },
      requiredWatermark: snapshot['requiredWatermark']! as int,
      minorPerMajor: snapshot['minorPerMajor'] as int?,
    );
    // Reject omitted/extra fields and noncanonical numeric encodings.
    if (CanonicalJson.canonicalize(factsSnapshot(facts)) !=
        CanonicalJson.canonicalize(snapshot)) {
      throw const FormatException('Noncanonical facts snapshot');
    }
    return facts;
    // A JSON boundary converts structural cast failures to a format error.
    // ignore: avoid_catching_errors
  } on TypeError {
    throw const FormatException('Malformed facts snapshot');
  }
}
