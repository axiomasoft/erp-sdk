import 'dart:convert';

import 'package:axioma_tax/src/application/ruleset_cache.dart';
import 'package:axioma_tax/src/application/tax_rule_resolver.dart';
import 'package:axioma_tax/src/domain/facts.dart';
import 'package:axioma_tax/src/domain/model/activity_set.dart';
import 'package:axioma_tax/src/domain/model/jurisdiction.dart';
import 'package:axioma_tax/src/domain/model/rate_schedule.dart';
import 'package:axioma_tax/src/domain/model/tax_rule.dart';
import 'package:axioma_tax/src/infrastructure/repositories/content_decoder.dart';
import 'package:axioma_tax/src/infrastructure/repositories/temporal_records.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Data-backed two-time reader; all SQL remains inside axioma_data.
final class TaxRuleReadRepository implements TaxRuleReadPort {
  /// Binds the temporal repository factory and its database snapshot facility.
  const TaxRuleReadRepository(this.repositories);

  /// Shared temporal infrastructure.
  final TaxTemporalRepositories repositories;
  @override
  Future<CandidateSet> read({
    required FactDates dates,
    required String jurisdictionId,
    required Set<String> specialZoneIds,
    required String fingerprint,
    required DateTime observedAt,
    String? regimeCode,
    DateTime? knowledgeAt,
  }) => repositories.database.taxContentSnapshot(() async {
    final content = repositories.database.taxContent();
    final days = {for (final basis in DateBasis.values) dates.byBasis(basis)};
    final rawRules = <String, TaxTemporalRecord>{};
    final jurisdictions = <String, Jurisdiction>{};
    final sets = <String, Map<String, ActivitySet>>{};
    final params = <int, Map<String, TaxParameter>>{};
    final legalSources = <String>{};
    var latest = observedAt.toUtc();
    void observe(TaxTemporalRecord row) {
      final timestamp = DateTime.fromMicrosecondsSinceEpoch(
        row.recordedAt,
        isUtc: true,
      );
      if (timestamp.isAfter(latest)) latest = timestamp;
    }

    Future<void> legal(String id) async {
      if (!legalSources.add(id)) return;
      if (await content.legalSource(id) == null) {
        throw RulesetBuildError('Missing legal source $id');
      }
    }

    Future<List<TaxTemporalRecord>> slice(
      String table,
      BusinessDate date,
    ) async {
      final rows = await repositories
          .table(table)
          .asOf(
            DateTime.utc(date.year, date.month, date.day),
            knowledgeAt: knowledgeAt,
          );
      rows.forEach(observe);
      return rows;
    }

    Jurisdiction jurisdiction(Map<String, Object?> v) => Jurisdiction(
      id: contentString(v, 'id'),
      path: contentString(v, 'path'),
      kind: contentString(v, 'kind'),
      parentId: optionalContent<String>(v, 'parent_id'),
    );
    for (final day in days) {
      for (final row in await slice('tax_rule', day)) {
        rawRules[row.id] = row;
      }
      for (final row in await slice('ref_jurisdiction', day)) {
        jurisdictions[row.id] = jurisdiction(row.values);
      }
      final selected = <String, ActivitySet>{};
      for (final row in await slice('ref_activity_set', day)) {
        final key = contentString(row.values, 'set_key');
        if (selected.containsKey(key)) {
          throw RulesetBuildError('Multiple activity-set versions: $key');
        }
        selected[key] = ActivitySet(
          id: row.id,
          setKey: key,
          items: [
            for (final v in await content.activityItems(row.id))
              ActivitySetItem(
                scheme: contentString(v, 'scheme'),
                codePrefix: contentString(v, 'code_prefix'),
              ),
          ],
        );
      }
      sets[day.toString()] = selected;
    }
    final scheduleCache = <String, RateSchedule>{};
    Future<RateSchedule> schedule(String id) async {
      if (scheduleCache.containsKey(id)) return scheduleCache[id]!;
      final v = await content.schedule(id);
      if (v == null) throw RulesetBuildError('Missing schedule $id');
      final rows = await content.brackets(id);
      if (rows.isEmpty && v['application'] != 'windowed_slice') {
        throw RulesetBuildError('Empty schedule $id');
      }
      final bs = <Bracket>[];
      for (var i = 0; i < rows.length; i++) {
        final b = rows[i];
        final lower = optionalContent<int>(b, 'lower_minor');
        final parameter = optionalContent<String>(b, 'lower_param_ref');
        if ((lower == null) == (parameter == null)) {
          throw const TaxContentError(
            'Exactly one lower bound source required',
          );
        }
        bs.add(
          Bracket(
            id: contentString(b, 'id'),
            seq: contentInt(b, 'seq'),
            fromMinor: lower,
            toMinor: i + 1 < rows.length
                ? optionalContent<int>(rows[i + 1], 'lower_minor')
                : null,
            lowerParamRef: parameter,
            rateNano: contentInt(b, 'rate_nano'),
            fixedMinor: optionalContent<int>(b, 'fixed_minor'),
            minMinor: optionalContent<int>(b, 'min_minor'),
            maxMinor: optionalContent<int>(b, 'max_minor'),
          ),
        );
      }
      final base = contentString(v, 'base_ref');
      final result = switch (v['application']) {
        'marginal' => MarginalSchedule(id: id, baseRef: base, brackets: bs),
        'switch' => SwitchSchedule(id: id, baseRef: base, brackets: bs),
        'split_base' => SplitBaseSchedule(id: id, baseRef: base, brackets: bs),
        'windowed_slice' => WindowedSliceSchedule(
          id: id,
          baseRef: base,
          spec: WindowedSliceSpec.fromJson(
            (jsonDecode(contentString(v, 'window_slice_spec_json')) as Map)
                .cast<String, Object?>(),
          ),
          brackets: bs,
        ),
        _ => throw const TaxContentError('Unknown schedule application'),
      };
      scheduleCache[id] = result;
      return result;
    }

    final rules = <TaxRule>[];
    for (final row in rawRules.values) {
      var rule = decodeTaxRule(row.values);
      if (!rule.visible(dates.byBasis(rule.dateBasis), knowledgeAt) ||
          (rule.regimeCode != null && rule.regimeCode != regimeCode)) {
        continue;
      }
      await legal(rule.legalSourceId);
      final id = optionalContent<String>(row.values, 'schedule_id');
      if (id != null) rule = rule.withSchedule(await schedule(id));
      rules.add(rule);
    }
    for (final id in {
      jurisdictionId,
      ...specialZoneIds,
      ...rules.map((r) => r.jurisdictionId),
    }) {
      if (jurisdictions.containsKey(id)) continue;
      final v = await content.jurisdictionVersion(id);
      if (v == null) throw RulesetBuildError('Missing jurisdiction $id');
      if (knowledgeAt != null &&
          contentInt(v, 'recorded_at') > knowledgeAt.microsecondsSinceEpoch) {
        throw RulesetBuildError('Jurisdiction $id was not known at replay');
      }
      jurisdictions[id] = jurisdiction(v);
    }
    final index = JurisdictionIndex(jurisdictions.values);
    final cascade = index.cascade(jurisdictionId, specialZoneIds);
    final candidates = rules
        .where((r) => cascade.contains(r.jurisdictionId))
        .toList();
    for (final year
        in candidates.map((r) => dates.byBasis(r.dateBasis).year).toSet()) {
      final selected = <String, TaxParameter>{};
      for (final row in await slice(
        'ref_index_coefficient',
        BusinessDate(year, 1, 1),
      )) {
        final v = row.values;
        if (contentInt(v, 'year') != year) continue;
        final key = contentString(v, 'param_key');
        if (selected.containsKey(key)) {
          throw RulesetBuildError('Multiple parameters $key/$year');
        }
        final source = contentString(v, 'legal_source_id');
        await legal(source);
        selected[key] = TaxParameter(
          id: row.id,
          key: key,
          year: year,
          legalSourceId: source,
          valueMinor: optionalContent<int>(v, 'value_minor'),
          valueNano: optionalContent<int>(v, 'value_nano'),
        );
      }
      params[year] = selected;
    }
    return CandidateSet(
      fingerprint: fingerprint,
      knowledgeAt: knowledgeAt ?? latest,
      rules: candidates,
      jurisdictions: index,
      activitySets: sets,
      parameters: params,
    );
  });
}
