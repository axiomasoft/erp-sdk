import 'dart:async';
import 'dart:convert';
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_regcontent/src/application/content_pack_service.dart';
import 'package:axioma_regcontent/src/format/bounded_zip.dart';
import 'package:axioma_regcontent/src/format/content_pack.dart';
import 'package:axioma_regcontent/src/format/manifest.dart';
import 'package:axioma_regcontent/src/format/rule_change.dart';
import 'package:axioma_regcontent/src/ks/ks_ast_evaluator.dart';
import 'package:axioma_regcontent/src/ks/ks_rule_ast.dart';
import 'package:axioma_regcontent/src/validate/strict_json.dart';
import 'package:axioma_regcontent/src/verify/tuf.dart';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:pub_semver/pub_semver.dart';

/// Explicit outcome of [RegulatoryClient.applyWithOutcome].
enum ApplyOutcome {
  /// New higher version was staged, passed golden tests, and committed.
  applied,

  /// Identical version and digest was already applied; zero DB mutations.
  noopAlreadyInstalled,
}

/// Verified transport -> staged content -> SAVEPOINT golden -> accepted state,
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
        final trust = await _trust();
        final metas = await verifier.verify(c, trust.floors, trust.time);
        final parsed = await parser.parse(BoundedZipReader(raw, parser.limits));
        if (parsed.isErr) {
          final fail = parsed.failureOrNull!;
          if (fail is ContentPackRejected) {
            throw _ApplyRejected(
              fail.reasonCode ?? 'content_pack_rejected',
              fail.message,
              fail.packId,
            );
          }
          throw FormatException(fail.message);
        }
        final pack = parsed.getOrThrow();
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

  String _storagePackageId(ContentManifest m) =>
      m.isV2 ? '${m.packageId}@${m.version}' : m.packageId;

  Version _parseComparableVersion(String raw) {
    final parts = raw.split('.');
    if (parts.length != 3) {
      throw FormatException('Unsupported pack version format: $raw');
    }
    return Version(
      int.parse(parts[0]),
      int.parse(parts[1]),
      int.parse(parts[2]),
    );
  }

  Future<({Map<String, String> floors, DateTime time})> _trust() async {
    final evidence = await _storage.trustEvidence(
      verifier.jurisdiction,
      verifier.channel,
    );
    final floors = <String, String>{};
    var now = clock.nowUtc();
    void seenAt(Object? value) {
      final seen = DateTime.fromMicrosecondsSinceEpoch(
        value! as int,
        isUtc: true,
      );
      if (seen.isAfter(now)) now = seen;
    }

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

    for (final row in evidence.states) {
      consider(row['raw_meta']! as String, row['role']! as String);
      seenAt(row['verified_at']);
    }
    for (final log in evidence.accepted) {
      final meta = (jsonDecode(log['accepted_metadata']! as String) as Map)
          .cast<String, Object?>();
      final roles = (meta['roles']! as Map).cast<String, String>();
      for (final e in roles.entries) {
        consider(e.value, e.key);
      }
      seenAt(log['applied_at']);
    }
    return (floors: floors, time: now);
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
  Future<Result<void>> apply(VerifiedPack candidate) async {
    final res = await applyWithOutcome(candidate);
    if (res.isErr) return Result.failure(res.failureOrNull!);
    return const Result.ok(null);
  }

  /// Applies [candidate] enforcing the deterministic 4-case version matrix,
  /// `regional_overlay` `parentBaseVersionRange` compatibility, and
  /// transactional `SAVEPOINT sp_atcp_golden` dry-run rollback on golden
  /// failures.
  Future<Result<ApplyOutcome>> applyWithOutcome(
    VerifiedPack candidate,
  ) => _result(() async {
    final p = _owned(candidate);
    final manifest = p.pack.manifest;
    if (manifest.minSdkVersion > parser.sdkVersion) {
      throw _ApplyRejected(
        'MinSdkUnsupported',
        'Pack requires SDK >= ${manifest.minSdkVersion}, '
            'current ${parser.sdkVersion}',
        manifest.packageId,
      );
    }
    if (!await entitled(
      ContentManifestScope(
        verifier.jurisdiction,
        verifier.channel,
        manifest.scope,
      ),
    )) {
      throw const FormatException('Subscription does not permit new updates');
    }
    if (!await idle()) {
      throw const FormatException('Apply scheduled: idle window unavailable');
    }
    var outcome = ApplyOutcome.applied;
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
                  manifest.scope,
                ),
              ) ||
              !await idle()) {
            throw const FormatException(
              'Update admission changed while waiting',
            );
          }
          // Recheck under the repository writer lock.
          final trust = await _trust();
          final roles = await verifier.verify(
            p.candidate,
            trust.floors,
            trust.time,
          );

          final storagePkgId = _storagePackageId(manifest);
          final incomingManifestHash = sha256Hex(
            p.pack.entries['manifest.json']!.bytes,
          );

          // 4-case deterministic version matrix over applied packages for this
          // logical (packId, channel).
          final allPackages = await _storage.rows('regc_package');
          final appliedLogs = (await _storage.rows(
            'regc_apply_log',
          )).where((r) => r['status'] == 'applied').toList();
          final appliedIds = {
            for (final log in appliedLogs) log['package_id']! as String,
          };

          Map<String, Object?>? currentInstalled;
          Version? currentVersion;
          for (final pkg in allPackages) {
            final pkgStorageId = pkg['id']! as String;
            if (!appliedIds.contains(pkgStorageId)) continue;
            if (pkg['channel'] != manifest.channel) continue;
            final meta = (jsonDecode(pkg['signature_meta']! as String) as Map)
                .cast<String, Object?>();
            final logicalId = (meta['pack_id'] as String?) ?? pkgStorageId;
            if (logicalId != manifest.packageId) continue;
            final v = _parseComparableVersion(pkg['version']! as String);
            if (currentVersion == null || v > currentVersion) {
              currentVersion = v;
              currentInstalled = pkg;
            }
          }

          if (currentInstalled != null && currentVersion != null) {
            final incomingVersion = _parseComparableVersion(manifest.version);
            if (incomingVersion < currentVersion) {
              throw _ApplyRejected(
                'DowngradeForbidden',
                'Incoming version ${manifest.version} < installed '
                    '${currentInstalled['version']}',
                manifest.packageId,
              );
            }
            if (incomingVersion == currentVersion) {
              final existingMeta =
                  (jsonDecode(currentInstalled['signature_meta']! as String)
                          as Map)
                      .cast<String, Object?>();
              final sameManifestHash =
                  currentInstalled['manifest_hash'] == incomingManifestHash;
              final sameTargetDigest =
                  existingMeta['target_digest'] == p.verificationDigest;
              if (sameManifestHash && sameTargetDigest) {
                outcome = ApplyOutcome.noopAlreadyInstalled;
                return;
              }
              throw _ApplyRejected(
                'ManifestDigestConflict',
                'Version ${manifest.version} already installed with a '
                    'different manifest/target SHA-256',
                manifest.packageId,
              );
            }
          }

          // Also check exact storage ID collision (e.g. v1 package re-issued
          // with different bytes or failed prior attempt).
          final existing = await _storage.packageById(storagePkgId);
          if (existing != null) {
            final evidence =
                jsonDecode(existing['signature_meta']! as String) as Map;
            if (evidence['target_digest'] != p.verificationDigest ||
                existing['manifest_hash'] != incomingManifestHash) {
              throw _ApplyRejected(
                'ManifestDigestConflict',
                'Package identity $storagePkgId has different bytes',
                manifest.packageId,
              );
            }
            if ((await _storage.appliedPackages([storagePkgId])).isNotEmpty) {
              outcome = ApplyOutcome.noopAlreadyInstalled;
              return;
            }
          }

          // Validate `regional_overlay` against installed `parentBasePackId`
          // and `parentBaseVersionRange`.
          if (manifest.isV2 && manifest.packKind == 'regional_overlay') {
            _verifyOverlayParentCompatibility(
              manifest: manifest,
              allPackages: allPackages,
              appliedIds: appliedIds,
            );
          }

          // Stage content and run golden verification inside a transactional
          // SAVEPOINT (`sp_atcp_golden`). Any golden failure rolls back to
          // `sp_atcp_golden` leaving previously active `tax_rule` rows intact.
          await _storage.withSavepoint('sp_atcp_golden', () async {
            await _stage(p);
            await _golden(p);
          });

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
          outcome = ApplyOutcome.applied;
        },
      );
    } on Object catch (error) {
      // A failed receipt is separate from the rolled-back content transaction.
      // Logging failure never replaces the original apply failure.
      final shouldLogFailure =
          error is! _ApplyRejected ||
          (error.reasonCode != 'ManifestDigestConflict' &&
              error.reasonCode != 'DowngradeForbidden' &&
              error.reasonCode != 'MinSdkUnsupported');
      if (shouldLogFailure) {
        try {
          await _storage.transaction(
            verifier.jurisdiction,
            verifier.channel,
            () => _register(p, p.roles, failed: true, error: error.toString()),
          );
        } on Object catch (_) {
          /* original error is the authoritative outcome */
        }
      }
      rethrow;
    }
    if (applied) {
      cache.invalidateByPackage(manifest.packageId);
      try {
        await notify(manifest.packageId);
      } on Object catch (_) {}
    }
    return outcome;
  });

  void _verifyOverlayParentCompatibility({
    required ContentManifest manifest,
    required List<Map<String, Object?>> allPackages,
    required Set<String> appliedIds,
  }) {
    final parentId = manifest.parentBasePackId!;
    final constraint = VersionConstraint.parse(
      manifest.parentBaseVersionRange!,
    );
    Map<String, Object?>? bestBase;
    Version? bestVersion;
    for (final pkg in allPackages) {
      final pkgStorageId = pkg['id']! as String;
      if (!appliedIds.contains(pkgStorageId)) continue;
      final meta = (jsonDecode(pkg['signature_meta']! as String) as Map)
          .cast<String, Object?>();
      final logicalId = (meta['pack_id'] as String?) ?? pkgStorageId;
      if (logicalId != parentId) continue;
      final v = _parseComparableVersion(pkg['version']! as String);
      if (bestVersion == null || v > bestVersion) {
        bestVersion = v;
        bestBase = pkg;
      }
    }
    if (bestBase == null || bestVersion == null) {
      throw _ApplyRejected(
        'ParentBaseVersionIncompatible',
        'Required federal_base pack $parentId is not installed',
        manifest.packageId,
      );
    }
    if (!constraint.allows(bestVersion)) {
      throw _ApplyRejected(
        'ParentBaseVersionIncompatible',
        'Installed base $parentId@$bestVersion does not satisfy '
            '${manifest.parentBaseVersionRange}',
        manifest.packageId,
      );
    }
    final meta = (jsonDecode(bestBase['signature_meta']! as String) as Map)
        .cast<String, Object?>();
    final allowedSlots = ((meta['extension_slots'] as List?) ?? const [])
        .cast<String>()
        .toSet();
    if (allowedSlots.isNotEmpty) {
      for (final slot in manifest.populatedSlots) {
        if (!allowedSlots.contains(slot)) {
          throw _ApplyRejected(
            'ParentBaseVersionIncompatible',
            'Overlay populates slot $slot not declared in base $parentId',
            manifest.packageId,
          );
        }
      }
    }
  }

  Future<void> _register(
    _Verified p,
    Map<String, String> roles, {
    required bool failed,
    String? error,
  }) async {
    final m = p.pack.manifest;
    final storagePkgId = _storagePackageId(m);
    final now = clock.nowUtc().microsecondsSinceEpoch;
    await _package(p, roles);
    final previous = await _storage.appliedPackages(m.supersedes);
    final itemsApplied = failed
        ? 0
        : m.isV2
        ? m.fileEntries.length
        : m.itemCounts.entries
              .where(
                (e) =>
                    e.key.startsWith('rules/') ||
                    e.key.startsWith('dictionaries/'),
              )
              .fold<int>(0, (n, e) => n + e.value);
    await _storage.append('regc_apply_log', {
      'id': ids.next().toString(),
      'created_at': now,
      'package_id': storagePkgId,
      'applied_at': now,
      'sdk_version': parser.sdkVersion.toString(),
      'items_applied': itemsApplied,
      'golden_passed': !failed,
      'status': failed ? 'failed' : 'applied',
      'accepted_metadata': jsonEncode({
        'jurisdiction': verifier.jurisdiction,
        'channel': verifier.channel,
        'pack_id': m.packageId,
        'version': m.version,
        'roles': roles,
        'target_digest': p.verificationDigest,
      }),
      'error': error,
      'supersedes_log_id': previous.isEmpty ? null : previous.last['id'],
    });
  }

  Future<void> _package(_Verified p, Map<String, String> roles) async {
    final m = p.pack.manifest;
    final storagePkgId = _storagePackageId(m);
    final now = clock.nowUtc().microsecondsSinceEpoch;
    if (await _storage.packageById(storagePkgId) == null) {
      await _storage.append('regc_package', {
        'id': storagePkgId,
        'created_at': now,
        'version': m.version,
        'channel': m.channel,
        'scope': jsonEncode(m.scope),
        'content_schema_version': m.contentSchemaVersion,
        'manifest_hash': sha256Hex(p.pack.entries['manifest.json']!.bytes),
        'signature_meta': jsonEncode({
          'jurisdiction': verifier.jurisdiction,
          'channel': verifier.channel,
          'pack_id': m.packageId,
          if (m.packKind != null) 'pack_kind': m.packKind,
          if (m.extensionSlots.isNotEmpty) 'extension_slots': m.extensionSlots,
          if (m.parentBasePackId != null)
            'parent_base_pack_id': m.parentBasePackId,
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
    if (p.pack.manifest.isV2) {
      await _stageV2(p);
      return;
    }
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

  Future<void> _stageV2(_Verified p) async {
    final storagePkgId = _storagePackageId(p.pack.manifest);
    final ruleFiles =
        p.pack.entries.keys
            .where((k) => k.startsWith('tax_rules/') && k.endsWith('.json'))
            .toList()
          ..sort();
    for (final path in ruleFiles) {
      final decoded =
          strictJson(
                utf8.decode(p.pack.entries[path]!.bytes),
                parser.limits.jsonDepth,
              )!
              as Map<String, Object?>;
      final rules = decoded['rules'];
      if (rules is! List) continue;
      for (final raw in rules) {
        final c = RuleChange.fromJson(raw);
        final row = Map<String, Object?>.of(c.payload);
        if (row.containsKey('content_package_id')) {
          row['content_package_id'] = storagePkgId;
        }
        final table = row.containsKey('date_basis')
            ? 'tax_rule'
            : 'tax_deadline_rule';
        final normalized = {
          for (final e in row.entries)
            e.key: e.value is Map || e.value is List
                ? CanonicalJson.canonicalize(e.value)
                : e.value,
        };
        final rowId = Ulid.parse(row['id']! as String);
        await database
            .temporal(
              codec: TaxTemporalCodec(table),
              clock: clock,
              ids: _PackId(rowId),
            )
            .supersede(TaxTemporalRecord(normalized), supersedes: c.supersedes);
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

    Future<void> runTaxGoldenCase(Map<String, Object?> row) async {
      count++;
      final facts = taxFactsFromSnapshot(
        (row['facts']! as Map).cast<String, Object?>(),
      );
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
        throw _ApplyRejected(
          'GoldenTestFailed',
          'Golden mismatch on case ${row['id']}: actual=$actual != '
              'expected=${row['expected']}',
          p.pack.manifest.packageId,
        );
      }
    }

    if (p.pack.manifest.isV2) {
      final packKsRules = <({String formKnd, KsRule rule})>[];
      final ksPaths =
          p.pack.entries.keys
              .where((k) => k.startsWith('ks_rules/') && k.endsWith('.json'))
              .toList()
            ..sort();
      for (final ksPath in ksPaths) {
        final decoded =
            strictJson(
                  utf8.decode(p.pack.entries[ksPath]!.bytes),
                  parser.limits.jsonDepth,
                )!
                as Map<String, Object?>;
        final ruleSet = KsRuleSet.fromJson(decoded);
        for (final rule in ruleSet.rules) {
          packKsRules.add((formKnd: ruleSet.formKnd, rule: rule));
        }
      }
      final formPaths =
          p.pack.entries.keys
              .where(
                (k) => RegExp(
                  r'^forms/(fns|sfr|rosstat|cbr)/[A-Za-z0-9_.-]+/mapping\.json$',
                ).hasMatch(k),
              )
              .toList()
            ..sort();
      for (final formPath in formPaths) {
        final decoded =
            strictJson(
                  utf8.decode(p.pack.entries[formPath]!.bytes),
                  parser.limits.jsonDepth,
                )!
                as Map<String, Object?>;
        final formKnd = decoded['formKnd']! as String;
        final rawKs = decoded['ksRules'];
        if (rawKs is List) {
          for (final rawRule in rawKs) {
            packKsRules.add((
              formKnd: formKnd,
              rule: KsRule.fromJson((rawRule as Map).cast<String, Object?>()),
            ));
          }
        }
      }
      const ksEvaluator = KsAstEvaluator();

      final goldenPaths =
          p.pack.entries.keys
              .where((k) => k.startsWith('golden_tests/') && k.endsWith('.json'))
              .toList()
            ..sort();
      for (final path in goldenPaths) {
        final decoded =
            strictJson(
                  utf8.decode(p.pack.entries[path]!.bytes),
                  parser.limits.jsonDepth,
                )!
                as Map<String, Object?>;
        final cases = decoded['cases']! as List;
        for (final raw in cases) {
          final row = (raw as Map).cast<String, Object?>();
          if (row.containsKey('facts')) {
            await runTaxGoldenCase(row);
          } else {
            count++;
            final expectedPass = row['expectedPass'];
            final rawContext = row['context'];
            if (expectedPass is! bool || rawContext is! Map) {
              throw _ApplyRejected(
                'GoldenTestFailed',
                'Golden v2 KS case ${row['id']} requires bool expectedPass and '
                    'context object',
                p.pack.manifest.packageId,
              );
            }
            final ksId = row['ksId'] as String?;
            final formKnd = row['formKnd'] as String?;
            final targetRules = <KsRule>[
              for (final entry in packKsRules)
                if ((ksId == null || entry.rule.ksId == ksId) &&
                    (formKnd == null || entry.formKnd == formKnd))
                  entry.rule,
            ];
            if (targetRules.isEmpty) {
              throw _ApplyRejected(
                'GoldenTestFailed',
                'Golden v2 KS case ${row['id']} matched no KS rules in pack '
                    '(ksId=$ksId, formKnd=$formKnd)',
                p.pack.manifest.packageId,
              );
            }
            final ksContext = _GoldenKsContext.fromJson(
              rawContext.cast<String, Object?>(),
            );
            final List<KsFinding> findings;
            try {
              findings = ksEvaluator.evaluateRules(targetRules, ksContext);
            } on Object catch (error) {
              throw _ApplyRejected(
                'GoldenTestFailed',
                'Golden v2 KS evaluation error on case ${row['id']}: $error',
                p.pack.manifest.packageId,
              );
            }
            final actualPass = findings.every((f) => f.passed);
            if (actualPass != expectedPass) {
              final failedIds = findings
                  .where((f) => !f.passed)
                  .map((f) => f.ksId)
                  .toSet()
                  .toList()
                ..sort();
              throw _ApplyRejected(
                'GoldenTestFailed',
                'Golden v2 KS mismatch on case ${row['id']}: '
                    'actualPass=$actualPass != expectedPass=$expectedPass '
                    '(failed=$failedIds)',
                p.pack.manifest.packageId,
              );
            }
            final expectedFailed = row['expectedFailedKsIds'];
            if (expectedFailed is List) {
              final expectedSet = expectedFailed.cast<String>().toList()
                ..sort();
              final actualFailed = findings
                  .where((f) => !f.passed)
                  .map((f) => f.ksId)
                  .toSet()
                  .toList()
                ..sort();
              if (CanonicalJson.canonicalize(actualFailed) !=
                  CanonicalJson.canonicalize(expectedSet)) {
                throw _ApplyRejected(
                  'GoldenTestFailed',
                  'Golden v2 KS failed-rule mismatch on case ${row['id']}: '
                      'actual=$actualFailed != expected=$expectedSet',
                  p.pack.manifest.packageId,
                );
              }
            }
          }
        }
      }
      if (count == 0) {
        throw _ApplyRejected(
          'GoldenTestFailed',
          'Golden corpus required in golden_tests/*.json',
          p.pack.manifest.packageId,
        );
      }
      return;
    }

    for (final path in p.pack.entries.keys.where(
      (k) => k.startsWith('golden/'),
    )) {
      for (final row in _lines(p, path)) {
        await runTaxGoldenCase(row);
      }
    }
    if (count == 0) throw const FormatException('Golden corpus required');
  }

  Future<Result<T>> _result<T>(Future<T> Function() body) async {
    try {
      return Result.ok(await body());
    } on _ApplyRejected catch (e) {
      return Result.failure(
        ContentPackRejected(
          message: e.message,
          packId: e.packId,
          reasonCode: e.reasonCode,
        ),
      );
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
    return (await _storage.appliedPackages([
      _storagePackageId(p.pack.manifest),
    ])).isEmpty;
  }

  /// Advisory freshness only. Existing historical content is never deleted.
  Future<ContentStaleness> staleness({
    Duration warning = const Duration(days: 30),
  }) async {
    final latest = await _storage.latestAppliedAt(
      verifier.jurisdiction,
      verifier.channel,
    );
    final at = latest == null
        ? null
        : DateTime.fromMicrosecondsSinceEpoch(latest, isUtc: true);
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

  /// Independent version lane.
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

final class _ApplyRejected implements Exception {
  const _ApplyRejected(this.reasonCode, this.message, this.packId);
  final String reasonCode;
  final String message;
  final String packId;
  @override
  String toString() => '$reasonCode: $message';
}

final class _GoldenKsContext implements KsEvaluationContextPort {
  _GoldenKsContext({
    required this.cells,
    required this.baseCells,
    required this.rowsByCollection,
    required this.baseRowsByCollection,
    required this.priznSvedByCollection,
    required this.baseSnapshotId,
    required this.peerCells,
    required this.shiftedCells,
    required this.docflows,
    required this.catalog,
    required this.periodMaps,
  });

  factory _GoldenKsContext.fromJson(Map<String, Object?> json) {
    Map<String, KsCellValue> parseCells(Object? raw) {
      if (raw == null) return const {};
      if (raw is! Map) throw const FormatException('Golden KS cells map');
      return {
        for (final e in raw.entries)
          e.key as String: _parseCellValue(e.value),
      };
    }

    Map<String, List<KsRow>> parseRows(Object? raw) {
      if (raw == null) return const {};
      if (raw is! Map) throw const FormatException('Golden KS rows map');
      final out = <String, List<KsRow>>{};
      for (final e in raw.entries) {
        final list = e.value;
        if (list is! List) throw const FormatException('Golden KS rows list');
        final parsed = <KsRow>[];
        for (var i = 0; i < list.length; i++) {
          final item = (list[i] as Map).cast<String, Object?>();
          final rawFields =
              (item['fields'] as Map?)?.cast<String, Object?>() ?? const {};
          parsed.add(
            KsRow(
              subjectKey: item['subjectKey'] as String? ?? '${e.key}#$i',
              fields: {
                for (final f in rawFields.entries)
                  f.key: _parseScalar(f.value),
              },
              kvoCode: item['kvoCode'] as String?,
              rateCode: item['rateCode'] as String?,
            ),
          );
        }
        out[e.key as String] = parsed;
      }
      return out;
    }

    Map<String, String> parseStringMap(Object? raw) {
      if (raw == null) return const {};
      if (raw is! Map) throw const FormatException('Golden KS string map');
      return {
        for (final e in raw.entries) e.key as String: e.value! as String,
      };
    }

    final rawCatalog = json['catalog'];
    final catalog = <String, KsScalar>{};
    if (rawCatalog is Map) {
      for (final e in rawCatalog.entries) {
        catalog[e.key as String] = _parseScalar(e.value);
      }
    }

    final rawDocflows = json['docflows'];
    final docflows = <String>{
      if (rawDocflows is List)
        for (final d in rawDocflows) d! as String,
    };

    return _GoldenKsContext(
      cells: parseCells(json['cells']),
      baseCells: parseCells(json['baseCells']),
      rowsByCollection: parseRows(json['rows']),
      baseRowsByCollection: parseRows(json['baseRows']),
      priznSvedByCollection: parseStringMap(json['priznSved']),
      baseSnapshotId: json['baseSnapshotId'] as String?,
      peerCells: parseCells(json['peerCells']),
      shiftedCells: parseCells(json['shiftedCells']),
      docflows: docflows,
      catalog: catalog,
      periodMaps: parseStringMap(json['periodMaps']),
    );
  }

  static KsScalar _parseScalar(Object? raw) {
    if (raw is int) return KsMinorScalar(BigInt.from(raw));
    if (raw is String) return KsStringScalar(raw);
    if (raw is Map) {
      final m = raw.cast<String, Object?>();
      if (m.containsKey('minor')) {
        final v = m['minor'];
        return KsMinorScalar(
          v is int ? BigInt.from(v) : BigInt.parse(v! as String),
        );
      }
      if (m.containsKey('string')) {
        return KsStringScalar(m['string']! as String);
      }
    }
    throw FormatException('Unsupported Golden KS scalar: $raw');
  }

  static KsCellValue _parseCellValue(Object? raw) {
    if (raw is int) return KsCellValue.minor(raw);
    if (raw is String) return KsCellValue.string(raw);
    if (raw is Map) {
      final m = raw.cast<String, Object?>();
      final scaleStr = m['unitScale'] as String?;
      final scale = scaleStr == null
          ? KsUnitScale.kopecksDec2
          : KsUnitScale.parse(scaleStr);
      final value = m.containsKey('minor')
          ? KsMinorScalar(
              m['minor'] is int
                  ? BigInt.from(m['minor']! as int)
                  : BigInt.parse(m['minor']! as String),
            )
          : m.containsKey('string')
          ? KsStringScalar(m['string']! as String)
          : _parseScalar(m['value']);
      return KsCellValue(scalar: value, unitScale: scale);
    }
    throw FormatException('Unsupported Golden KS cell: $raw');
  }

  final Map<String, KsCellValue> cells;
  final Map<String, KsCellValue> baseCells;
  final Map<String, List<KsRow>> rowsByCollection;
  final Map<String, List<KsRow>> baseRowsByCollection;
  final Map<String, String> priznSvedByCollection;
  @override
  final String? baseSnapshotId;
  final Map<String, KsCellValue> peerCells;
  final Map<String, KsCellValue> shiftedCells;
  final Set<String> docflows;
  final Map<String, KsScalar> catalog;
  final Map<String, String> periodMaps;

  @override
  String? sectionPriznSved(String sectionOrCollection) =>
      priznSvedByCollection[sectionOrCollection];

  @override
  KsCellValue readCell(String section, String line, {String? snapshotId}) {
    if (snapshotId != null) {
      if (baseSnapshotId == null ||
          baseSnapshotId!.isEmpty ||
          snapshotId != baseSnapshotId) {
        throw StateError(
          'Unknown snapshotId "$snapshotId" for $section:$line '
          '(baseSnapshotId=$baseSnapshotId)',
        );
      }
      return baseCells['$section:$line'] ?? KsCellValue.minor(0);
    }
    if (sectionPriznSved(section) == '0') {
      throw StateError(
        'Suppressed section "$section" (priznSved == "0") '
        'cannot read current cells without baseSnapshotId',
      );
    }
    return cells['$section:$line'] ?? KsCellValue.minor(0);
  }

  @override
  Iterable<KsRow> iterRows(String collection, {String? snapshotId}) {
    if (snapshotId != null) {
      if (baseSnapshotId == null ||
          baseSnapshotId!.isEmpty ||
          snapshotId != baseSnapshotId) {
        throw StateError(
          'Unknown snapshotId "$snapshotId" for collection "$collection" '
          '(baseSnapshotId=$baseSnapshotId)',
        );
      }
      return baseRowsByCollection[collection] ?? const [];
    }
    if (sectionPriznSved(collection) == '0') {
      throw StateError(
        'Suppressed collection "$collection" (priznSved == "0") '
        'cannot read current rows without baseSnapshotId',
      );
    }
    return rowsByCollection[collection] ?? const [];
  }

  @override
  BigInt sumRows(
    String collection,
    String field, {
    List<String>? whereKvoIn,
    List<String>? whereRateCodeIn,
    String? snapshotId,
  }) {
    var total = BigInt.zero;
    for (final row in iterRows(collection, snapshotId: snapshotId)) {
      if (whereKvoIn != null) {
        final kvo = row.kvoCode ??
            (row.fields['kvo'] is KsStringScalar
                ? (row.fields['kvo']! as KsStringScalar).value
                : null);
        if (kvo == null || !whereKvoIn.contains(kvo)) continue;
      }
      if (whereRateCodeIn != null) {
        final rc = row.rateCode ??
            (row.fields['rate_code'] is KsStringScalar
                ? (row.fields['rate_code']! as KsStringScalar).value
                : null);
        if (rc == null || !whereRateCodeIn.contains(rc)) continue;
      }
      final val = row.fields[field];
      if (val is KsMinorScalar) total += val.minor;
    }
    return total;
  }

  @override
  KsCellValue readShiftedPeriodCell({
    required KsPeriodGrain grain,
    required int offset,
    required String section,
    required String line,
  }) =>
      shiftedCells['${grain.wireName}:$offset:$section:$line'] ??
      KsCellValue.minor(0);

  @override
  String mapPeriodKey(String mapping, String input) =>
      periodMaps['$mapping:$input'] ?? input;

  @override
  KsCellValue readPeerCell({
    required String knd,
    required String periodKey,
    required String section,
    required String line,
  }) =>
      peerCells['$knd:$periodKey:$section:$line'] ?? KsCellValue.minor(0);

  @override
  bool checkDocflowExists({
    required String knd,
    required String periodKey,
    required List<String> states,
  }) => states.any((s) => docflows.contains('$knd:$periodKey:$s'));

  @override
  KsScalar lookupCatalogAttr(String catalog, String key, String attr) =>
      this.catalog['$catalog:$key:$attr'] ?? const KsStringScalar('');
}
