import 'dart:async';
import 'dart:convert';
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_regcontent/src/application/content_pack_service.dart';
import 'package:axioma_regcontent/src/format/bounded_zip.dart';
import 'package:axioma_regcontent/src/format/content_pack.dart';
import 'package:axioma_regcontent/src/format/rule_change.dart';
import 'package:axioma_regcontent/src/validate/strict_json.dart';
import 'package:axioma_regcontent/src/verify/tuf.dart';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Verified transport -> staged content -> golden -> accepted state,
/// atomically.
/// The host owns trust bootstrap, entitlement and SQLite scheduling.
final class RegulatoryClient implements ContentPackService {
  /// Binds trusted host policy to one content repository.
  RegulatoryClient({
    required this.database,
    required this.parser,
    required this.verifier,
    required this.clock,
    required this.ids,
    required this.cache,
    required this.idle,
    required this.entitled,
    required this.notify,
  });

  /// Database owning atomic content and trust-state persistence.
  final AxiomaDatabase database;

  /// Strict parser and host resource/compatibility budgets.
  final ContentPackParser parser;

  /// Pinned jurisdiction/channel trust verifier.
  final TufVerifier verifier;

  /// Host UTC time boundary for expiry and recording.
  final Clock clock;

  /// Fresh append-only receipt identities.
  final UlidGenerator ids;

  /// Invalidated only after a committed package application.
  final RulesetCache cache;

  /// Host idle-window admission before the writer transaction.
  final Future<bool> Function() idle;

  /// Host billing capability for the entire signed package scope.
  final Future<bool> Function(ContentManifestScope scope) entitled;

  /// Post-commit delivery callback; the host owns durable retry.
  final Future<void> Function(String packageId) notify;
  RegcontentStorage get _storage => database.regcontent;

  /// Raw ZIP and target metadata are bound before exposing VerifiedPack.
  Future<Result<VerifiedPack>> verifyCandidate(TufCandidate c) =>
      _result(() async {
        final raw = c.target;
        if (raw.length > parser.limits.archiveBytes) {
          throw const FormatException('Target limit');
        }
        final metas = await verifier.verify(
          c,
          await _floors(),
          await _verificationTime(),
        );
        final pack = (await parser.parse(
          BoundedZipReader(raw, parser.limits),
        )).getOrThrow();
        final custom = verifier.targetCustom(c);
        if (pack.manifest.channel != verifier.channel ||
            pack.manifest.contentSchemaVersion !=
                custom['content_schema_version']) {
          throw const FormatException('Manifest/target mismatch');
        }
        return _Verified(this, pack, c, metas, sha256Hex(raw));
      });
  @override
  Future<Result<VerifiedPack>> verify(ParsedPack pack) async => Result.failure(
    ContentPackRejected(
      message: 'Original target bytes/TUF evidence required',
      packId: pack.manifest.packageId,
      reasonCode: 'missing_transport_evidence',
    ),
  );

  _Verified _owned(VerifiedPack pack) {
    if (pack is! _Verified || !identical(pack.owner, this)) {
      throw const FormatException('Foreign/forged verification capability');
    }
    return pack;
  }

  Future<Map<String, String>> _floors() async {
    final floors = <String, String>{};
    void consider(String raw, String role) {
      final m = (jsonDecode(raw) as Map)['signed'] as Map;
      final old = floors[role];
      if (old == null ||
          (m['version']! as int) >
              (((jsonDecode(old) as Map)['signed'] as Map)['version']!
                  as int)) {
        floors[role] = raw;
      }
    }

    for (final row in await _storage.rows('regc_tuf_state')) {
      if (row['jurisdiction'] == verifier.jurisdiction &&
          row['channel'] == verifier.channel) {
        consider(row['raw_meta']! as String, row['role']! as String);
      }
    }
    for (final log in await _storage.rows('regc_apply_log')) {
      if (log['status'] != 'applied') continue;
      final meta = (jsonDecode(log['accepted_metadata']! as String) as Map)
          .cast<String, Object?>();
      if (meta['jurisdiction'] != verifier.jurisdiction ||
          meta['channel'] != verifier.channel) {
        continue;
      }
      final roles = (meta['roles']! as Map).cast<String, String>();
      for (final e in roles.entries) {
        consider(e.value, e.key);
      }
    }
    return floors;
  }

  Future<DateTime> _verificationTime() async {
    var now = clock.nowUtc();
    for (final row in await _storage.rows('regc_tuf_state')) {
      if (row['jurisdiction'] == verifier.jurisdiction &&
          row['channel'] == verifier.channel) {
        final seen = DateTime.fromMicrosecondsSinceEpoch(
          row['verified_at']! as int,
          isUtc: true,
        );
        if (seen.isAfter(now)) now = seen;
      }
    }
    for (final row in await _storage.rows('regc_apply_log')) {
      if (row['status'] != 'applied') continue;
      final metadata = jsonDecode(row['accepted_metadata']! as String) as Map;
      if (metadata['jurisdiction'] != verifier.jurisdiction ||
          metadata['channel'] != verifier.channel) {
        continue;
      }
      final seen = DateTime.fromMicrosecondsSinceEpoch(
        row['applied_at']! as int,
        isUtc: true,
      );
      if (seen.isAfter(now)) now = seen;
    }
    return now;
  }

  @override
  Future<Result<void>> validate(VerifiedPack candidate) => _result(() async {
    final p = _owned(candidate);
    try {
      await _storage.transaction(
        verifier.jurisdiction,
        verifier.channel,
        () async {
          await _stage(p);
          throw const _DryRollback();
        },
      );
    } on _DryRollback {
      /* deliberate dry-run rollback */
    }
  });
  @override
  Future<Result<void>> golden(VerifiedPack candidate) => _result(() async {
    final p = _owned(candidate);
    try {
      await _storage.transaction(
        verifier.jurisdiction,
        verifier.channel,
        () async {
          await _stage(p);
          await _golden(p);
          throw const _DryRollback();
        },
      );
    } on _DryRollback {
      /* staged check never persists */
    }
  });
  @override
  Future<Result<void>> apply(VerifiedPack candidate) => _result(() async {
    final p = _owned(candidate);
    if (!await entitled(
      ContentManifestScope(
        verifier.jurisdiction,
        verifier.channel,
        p.pack.manifest.scope,
      ),
    )) {
      throw const FormatException('Subscription does not permit new updates');
    }
    if (!await idle()) {
      throw const FormatException('Apply scheduled: idle window unavailable');
    }
    var applied = false;
    try {
      await _storage.transaction(
        verifier.jurisdiction,
        verifier.channel,
        () async {
          if (!await entitled(
                ContentManifestScope(
                  verifier.jurisdiction,
                  verifier.channel,
                  p.pack.manifest.scope,
                ),
              ) ||
              !await idle()) {
            throw const FormatException(
              'Update admission changed while waiting',
            );
          }
          // Recheck under the repository writer lock; stale verified
          // capabilities
          // cannot race a newer accepted chain or apply after their expiry.
          final roles = await verifier.verify(
            p.candidate,
            await _floors(),
            await _verificationTime(),
          );
          final existing = (await _storage.rows(
            'regc_package',
          )).where((r) => r['id'] == p.pack.manifest.packageId).toList();
          if (existing.isNotEmpty) {
            final evidence =
                jsonDecode(existing.single['signature_meta']! as String) as Map;
            if (evidence['target_digest'] != p.verificationDigest) {
              throw const FormatException(
                'Package identity has different bytes',
              );
            }
            if ((await _storage.rows('regc_apply_log')).any(
              (l) =>
                  l['package_id'] == p.pack.manifest.packageId &&
                  l['status'] == 'applied',
            )) {
              return;
            }
          }
          await _stage(p);
          await _golden(p);
          await _register(p, roles, failed: false);
          final now = clock.nowUtc().microsecondsSinceEpoch;
          for (final e in roles.entries) {
            final signed = (jsonDecode(e.value) as Map)['signed'] as Map;
            await _storage.put('regc_tuf_state', {
              'id': '${verifier.jurisdiction}:${verifier.channel}:${e.key}',
              'created_at': now,
              'jurisdiction': verifier.jurisdiction,
              'channel': verifier.channel,
              'role': e.key,
              'version': signed['version'],
              'raw_meta': e.value,
              'expires_at': DateTime.parse(
                signed['expires']! as String,
              ).microsecondsSinceEpoch,
              'verified_at': now,
            });
          }
          applied = true;
        },
      );
    } on Object catch (error) {
      // A failed receipt is separate from the rolled-back content transaction.
      // Logging failure never replaces the original apply failure.
      try {
        await _storage.transaction(
          verifier.jurisdiction,
          verifier.channel,
          () => _register(p, p.roles, failed: true, error: error.toString()),
        );
      } on Object catch (_) {
        /* original error is the authoritative outcome */
      }
      rethrow;
    }
    if (applied) {
      cache.invalidateByPackage(p.pack.manifest.packageId);
      // Content is already committed. Delivery failure must not label it failed
      // or retry applying; callers may retry their idempotent notification.
      try {
        await notify(p.pack.manifest.packageId);
      } on Object catch (_) {}
    }
  });

  Future<void> _register(
    _Verified p,
    Map<String, String> roles, {
    required bool failed,
    String? error,
  }) async {
    final m = p.pack.manifest;
    final now = clock.nowUtc().microsecondsSinceEpoch;
    await _package(p, roles);
    final previous = (await _storage.rows('regc_apply_log'))
        .where(
          (r) =>
              r['status'] == 'applied' &&
              m.supersedes.contains(r['package_id']),
        )
        .toList();
    await _storage.append('regc_apply_log', {
      'id': ids.next().toString(),
      'created_at': now,
      'package_id': m.packageId,
      'applied_at': now,
      'sdk_version': parser.sdkVersion.toString(),
      'items_applied': failed
          ? 0
          : m.itemCounts.entries
                .where(
                  (e) =>
                      e.key.startsWith('rules/') ||
                      e.key.startsWith('dictionaries/'),
                )
                .fold<int>(0, (n, e) => n + e.value),
      'golden_passed': !failed,
      'status': failed ? 'failed' : 'applied',
      'accepted_metadata': jsonEncode({
        'jurisdiction': verifier.jurisdiction,
        'channel': verifier.channel,
        'roles': roles,
        'target_digest': p.verificationDigest,
      }),
      'error': error,
      'supersedes_log_id': previous.isEmpty ? null : previous.last['id'],
    });
  }

  Future<void> _package(_Verified p, Map<String, String> roles) async {
    final m = p.pack.manifest;
    final now = clock.nowUtc().microsecondsSinceEpoch;
    if (!(await _storage.rows(
      'regc_package',
    )).any((r) => r['id'] == m.packageId)) {
      await _storage.append('regc_package', {
        'id': m.packageId,
        'created_at': now,
        'version': m.version,
        'channel': m.channel,
        'scope': jsonEncode(m.scope),
        'content_schema_version': m.contentSchemaVersion,
        'manifest_hash': sha256Hex(p.pack.entries['manifest.json']!.bytes),
        'signature_meta': jsonEncode({
          'jurisdiction': verifier.jurisdiction,
          'channel': verifier.channel,
          'roles': roles,
          'target_digest': p.verificationDigest,
        }),
      });
    }
  }

  Iterable<Map<String, Object?>> _lines(_Verified p, String path) sync* {
    final text = utf8.decode(p.pack.entries[path]!.bytes);
    for (final line in text.split('\n')) {
      if (line.isEmpty) continue;
      yield (strictJson(line, parser.limits.jsonDepth)! as Map)
          .cast<String, Object?>();
    }
  }

  Future<void> _stage(_Verified p) async {
    await _package(p, p.roles);
    final paths =
        p.pack.entries.keys.where((k) => k.startsWith('dictionaries/')).toList()
          // Parent jurisdictions precede reference dictionaries and rules.
          ..sort(
            (a, b) => a.contains('jurisdictions')
                ? -1
                : b.contains('jurisdictions')
                ? 1
                : a.compareTo(b),
          );
    final custom = verifier.targetCustom(p.candidate);
    for (final path in [
      ...paths,
      ...p.pack.entries.keys.where((k) => k.startsWith('rules/')),
    ]) {
      for (final v in _lines(p, path)) {
        if (path == 'dictionaries/coa-template.jsonl') {
          await _storage.append('regc_coa_template', {
            'id': sha256Hex(
              CanonicalJson.canonicalBytes([
                p.pack.manifest.packageId,
                v['code'],
                v['parent_path'],
              ]),
            ),
            'created_at': clock.nowUtc().microsecondsSinceEpoch,
            'package_id': p.pack.manifest.packageId,
            'code': v['code'],
            'payload': CanonicalJson.canonicalize(v),
          });
          continue;
        }
        final String table;
        final Map<String, Object?> row;
        var supersedes = <String>[];
        if (path.startsWith('rules/')) {
          final c = RuleChange.fromJson(v);
          row = c.payload;
          supersedes = c.supersedes;
          table = row.containsKey('date_basis')
              ? 'tax_rule'
              : 'tax_deadline_rule';
          final legal = await database.taxContent().legalSource(c.legalSource);
          final jurisdiction = await database.taxContent().jurisdictionVersion(
            c.jurisdiction,
          );
          if (legal == null ||
              jurisdiction == null ||
              (jurisdiction['path'] != verifier.jurisdiction &&
                  !(jurisdiction['path']! as String).startsWith(
                    '${verifier.jurisdiction}/',
                  )) ||
              c.validFrom.toString().compareTo(
                    legal['published_at']! as String,
                  ) <
                  0 ||
              c.validFrom.toString().compareTo(
                    custom['valid_from']! as String,
                  ) <
                  0) {
            throw const FormatException(
              'Rule legal/jurisdiction/publication boundary',
            );
          }
        } else {
          row = v;
          table = switch (path) {
            'dictionaries/jurisdictions-delta.jsonl' => 'ref_jurisdiction',
            'dictionaries/activity-sets.jsonl' => 'ref_activity_set',
            'dictionaries/params.jsonl' => 'ref_index_coefficient',
            'dictionaries/currencies.jsonl' => 'ref_currency',
            'dictionaries/identifier-schemes.jsonl' =>
              'party_identifier_scheme',
            'dictionaries/industry-schemes.jsonl' => 'ref_industry_scheme',
            'dictionaries/party-status-kinds.jsonl' => 'ref_party_status_kind',
            _ when path.startsWith('dictionaries/calendar-') =>
              'ref_production_calendar',
            _ => throw const FormatException(
              'Unsupported dictionary adapter',
            ),
          };
        }
        final normalized = {
          for (final e in row.entries)
            e.key: e.value is Map || e.value is List
                ? CanonicalJson.canonicalize(e.value)
                : e.value,
        };
        if (const {
          'tax_rule',
          'tax_deadline_rule',
          'ref_jurisdiction',
          'ref_activity_set',
          'ref_index_coefficient',
          'ref_production_calendar',
        }.contains(table)) {
          if (table == 'ref_jurisdiction') {
            final path = row['path']! as String;
            if (path != verifier.jurisdiction &&
                !path.startsWith('${verifier.jurisdiction}/')) {
              throw const FormatException('Foreign jurisdiction delta');
            }
          }
          final rowId = Ulid.parse(row['id']! as String);
          await database
              .temporal(
                codec: TaxTemporalCodec(table),
                clock: clock,
                ids: _PackId(rowId),
              )
              .supersede(TaxTemporalRecord(normalized), supersedes: supersedes);
        } else {
          final found = (await _storage.rows(
            table,
          )).where((r) => r['id'] == row['id']).toList();
          if (found.isEmpty) {
            await _storage.append(table, normalized);
          } else if (CanonicalJson.canonicalize(found.single) !=
              CanonicalJson.canonicalize(normalized)) {
            throw const FormatException(
              'Immutable dictionary identity collision',
            );
          }
        }
      }
    }
  }

  Future<void> _golden(_Verified p) async {
    final repositories = TaxTemporalRepositories(
      database: database,
      clock: clock,
      ids: ids,
    );
    final resolver = TaxRuleResolver(
      port: TaxRuleReadRepository(repositories),
      cache: LruRulesetCache(),
      engineVersion: parser.sdkVersion.toString(),
      clock: clock,
    );
    var count = 0;
    for (final path in p.pack.entries.keys.where(
      (k) => k.startsWith('golden/'),
    )) {
      for (final row in _lines(p, path)) {
        count++;
        final facts = taxFactsFromSnapshot(
          (row['facts']! as Map).cast<String, Object?>(),
        );
        // knowledge in a fixture cannot bypass freshly staged versions.
        final requestedKnowledge = DateTime.parse(
          row['ruleset_knowledge_at']! as String,
        ).toUtc();
        final stagedKnowledge = clock.nowUtc();
        final knowledge = requestedKnowledge.isAfter(stagedKnowledge)
            ? requestedKnowledge
            : stagedKnowledge;
        final rules = await resolver.resolve(
          dates: facts.dates,
          jurisdictionId: facts.jurisdictionId,
          context: facts,
          regimeCode: facts.regimeCode,
          knowledgeAt: knowledge,
        );
        final result = calculate(ruleset: rules, facts: facts);
        final actual = {
          for (final e in result.amountsPerTax.entries)
            e.key: e.value.amountMinor,
        };
        if (CanonicalJson.canonicalize(actual) !=
            CanonicalJson.canonicalize(row['expected'])) {
          throw const FormatException('Golden mismatch');
        }
      }
    }
    if (count == 0) throw const FormatException('Golden corpus required');
  }

  Future<Result<T>> _result<T>(Future<T> Function() body) async {
    try {
      return Result.ok(await body());
    } on Object catch (error) {
      return Result.failure(
        ContentPackRejected(
          message: error.toString(),
          packId: 'candidate',
          reasonCode: 'content_rejected',
        ),
      );
    }
  }

  /// An authenticated urgent target is due but has not been applied. Advisory
  /// only; the product chooses its dialog and idle scheduling.
  Future<bool> urgentOverdue(VerifiedPack candidate) async {
    final p = _owned(candidate);
    if (verifier.channel != 'urgent') return false;
    final validFrom =
        verifier.targetCustom(p.candidate)['valid_from']! as String;
    if (clock.nowUtc().toIso8601String().substring(0, 10).compareTo(validFrom) <
        0) {
      return false;
    }
    return !(await _storage.rows('regc_apply_log')).any(
      (r) =>
          r['package_id'] == p.pack.manifest.packageId &&
          r['status'] == 'applied',
    );
  }

  /// Advisory freshness only. Existing historical content is never deleted.
  Future<ContentStaleness> staleness({
    Duration warning = const Duration(days: 30),
  }) async {
    final logs = (await _storage.rows(
      'regc_apply_log',
    )).where((r) => r['status'] == 'applied');
    final packages = {
      for (final r in await _storage.rows('regc_package')) r['id']: r,
    };
    final lane =
        logs.where((r) {
          final p = packages[r['package_id']]!;
          final meta = jsonDecode(p['signature_meta']! as String) as Map;
          return meta['jurisdiction'] == verifier.jurisdiction &&
              meta['channel'] == verifier.channel;
        }).toList()..sort(
          (a, b) =>
              (b['applied_at']! as int).compareTo(a['applied_at']! as int),
        );
    final at = lane.isEmpty
        ? null
        : DateTime.fromMicrosecondsSinceEpoch(
            lane.first['applied_at']! as int,
            isUtc: true,
          );
    return ContentStaleness(
      at,
      warning: at == null || clock.nowUtc().difference(at) > warning,
    );
  }
}

/// Repository and geographic scope for update entitlement.
final class ContentManifestScope {
  /// Freezes the parser-owned scope and repository identity.
  ContentManifestScope(this.jurisdiction, this.channel, this.scope);

  /// Pinned repository jurisdiction path.
  final String jurisdiction;

  /// Independent stable or urgent lane.
  final String channel;

  /// Signed federal/region scopes required by this package.
  final Map<String, Object?> scope;
}

/// Advisory freshness of the last successful local application.
final class ContentStaleness {
  /// Captures local age without claiming online freshness.
  ContentStaleness(this.lastAppliedAt, {required this.warning});

  /// Last successful apply instant, or absent bootstrap.
  final DateTime? lastAppliedAt;

  /// Whether the configured advisory age has been exceeded.
  final bool warning;

  /// Offline age cannot prove publisher freshness.
  bool get cryptographicOfflineFreshness => false;
}

final class _Verified implements VerifiedPack {
  _Verified(
    this.owner,
    this.pack,
    this.candidate,
    this.roles,
    this.verificationDigest,
  );
  final RegulatoryClient owner;
  @override
  final ParsedPack pack;
  final TufCandidate candidate;
  final Map<String, String> roles;
  @override
  final String verificationDigest;
}

final class _PackId implements UlidGenerator {
  _PackId(this.id);
  final Ulid id;
  @override
  Ulid next() => id;
}

final class _DryRollback implements Exception {
  const _DryRollback();
}
