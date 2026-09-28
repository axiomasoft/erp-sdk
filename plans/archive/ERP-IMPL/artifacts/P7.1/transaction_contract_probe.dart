// Diagnostic only: actual current resolver cannot execute inside Ledger write.
import 'dart:convert';
import 'dart:io';

import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';

import '../../../../packages/axioma_tax/test/support/storage.dart';

Future<void> main() async {
  final results = <Map<String, Object?>>[];
  for (final postgres in [false, true]) {
    final f = await TaxFixture.open(postgres: postgres);
    try {
      final zone = await f.jurisdiction('diagnostic');
      await f.taxRule(zone.id);
      final outside = await f.resolve(f.resolver(), zone.id);
      String? rejection;
      try {
        await f.db.transaction(() => f.resolve(f.resolver(), zone.id));
      } on StateError catch (e) {
        rejection = e.message;
      }
      if (rejection != 'Content snapshot requires an outer transaction' ||
          outside.rules.isEmpty)
        throw StateError('Contract witness failed');
      const dates = FactDates(docDate: BusinessDate(2026, 1, 5));
      final fingerprint = CanonicalJson.canonicalize({
        'dates': dates.basisDates,
        'jurisdiction': zone.id,
        'special_zones': <String>[],
        'regime': null,
      });
      final pinned = await TaxRuleReadRepository(f.repositories).read(
        dates: dates,
        jurisdictionId: zone.id,
        specialZoneIds: {},
        fingerprint: fingerprint,
        observedAt: f.clock.nowUtc(),
      );
      final offline = TaxRuleResolver(
        port: _PinnedDiagnostic(pinned),
        cache: LruRulesetCache(),
        engineVersion: 'test',
        clock: f.clock,
      );
      final inside = await f.db.transaction(
        () => f.resolve(
          offline,
          zone.id,
          on: dates,
          knowledgeAt: pinned.knowledgeAt,
        ),
      );
      if (inside.rules.isEmpty)
        throw StateError('Pinned candidate witness failed');
      results.add({
        'dialect': postgres ? 'postgres' : 'sqlite',
        'outsideTransaction': 'PASS',
        'insideWriteTransaction': 'REJECT',
        'message': rejection,
        'proposedPinnedCandidateResolveInsideTransaction': 'PASS',
      });
    } finally {
      await f.close();
    }
  }
  final report = {
    'purpose': 'P7.1 prerequisite diagnostic; not acceptance GREEN',
    'checks': results,
  };
  final output = const JsonEncoder.withIndent('  ').convert(report);
  File('plans/ERP-IMPL/artifacts/P7.1/transaction-contract-probe.json')
      .writeAsStringSync('$output\n');
  stdout.writeln(output);
}

// Prototype only, kept in diagnostic artifacts until D58 is accepted.
final class _PinnedDiagnostic implements TaxRuleReadPort {
  _PinnedDiagnostic(this.pinned);
  final CandidateSet pinned;
  @override
  Future<CandidateSet> read({
    required FactDates dates,
    required String jurisdictionId,
    required Set<String> specialZoneIds,
    required String fingerprint,
    required DateTime observedAt,
    String? regimeCode,
    DateTime? knowledgeAt,
  }) async {
    final expected = CanonicalJson.canonicalize({
      'dates': dates.basisDates,
      'jurisdiction': jurisdictionId,
      'special_zones': specialZoneIds.toList()..sort(),
      'regime': regimeCode,
    });
    if (fingerprint != pinned.fingerprint ||
        expected != pinned.fingerprint ||
        knowledgeAt != pinned.knowledgeAt) {
      throw StateError('Pinned content context changed');
    }
    return pinned;
  }
}
