import 'dart:convert';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:pub_semver/pub_semver.dart';

/// Allowed non-executable file extensions in `.atcp` v2 packs (Invariant P9).
const Set<String> kAtcpV2AllowedExtensions = {
  '.json',
  '.xsd',
  '.typ',
  '.ttf',
  '.otf',
};

/// Canonical `.atcp` v2 extension slot identifiers.
const Set<String> kAtcpV2ExtensionSlots = {
  'usn.regional_reduced_rates_art346_20',
  'psn.regional_potential_income',
  'property_tax.regional_cadastre_rates',
  'transport_land.municipal_rates_oktmo',
  'tourist_tax.municipal_rates',
  'catering_art149.rosstat_okved56_monthly_wage',
  'fssp_art99.regional_subsistence_minimum',
  'payroll.regional_rk_sn_coefficients',
};

/// Canonical `.atcp` v2 payload layer names.
const Set<String> kAtcpV2Layers = {
  'L1_TAX_SCHEDULES',
  'L2_CATALOGS_CALENDARS',
  'L3_FORMS_XSD',
  'L4_KS_AST',
  'L5_GOLDEN_TESTS',
  'PRINT_ASSETS',
};

/// Single file entry listed in `.atcp` v2 `manifest.json` `files[]`.
final class AtcpV2FileEntry {
  /// Creates an immutable `.atcp` v2 file descriptor.
  const AtcpV2FileEntry({
    required this.path,
    required this.layer,
    required this.sha256,
    required this.bytes,
  });

  /// Strictly decodes and validates one `packFileEntry`.
  factory AtcpV2FileEntry.fromJson(Map<String, Object?> json) {
    final obj = contentObject(json, const {'path', 'layer', 'sha256', 'bytes'});
    final path = contentString(obj, 'path');
    validateAtcpV2PayloadPath(path);
    final layer = contentString(obj, 'layer');
    if (!kAtcpV2Layers.contains(layer)) {
      throw FormatException('Unknown .atcp v2 layer: $layer');
    }
    final sha256 = contentString(obj, 'sha256');
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256)) {
      throw FormatException('Invalid .atcp v2 sha256: $sha256');
    }
    final bytes = contentInt(obj, 'bytes');
    if (bytes < 1 || bytes > 67108864) {
      throw FormatException('Invalid .atcp v2 file size: $bytes');
    }
    return AtcpV2FileEntry(
      path: path,
      layer: layer,
      sha256: sha256,
      bytes: bytes,
    );
  }

  /// Relative archive path inside the `.atcp` v2 container.
  final String path;

  /// Content layer (`L1_TAX_SCHEDULES`..`PRINT_ASSETS`).
  final String layer;

  /// Lowercase hex SHA-256 of the unpacked entry bytes.
  final String sha256;

  /// Exact unpacked byte length.
  final int bytes;
}

/// Optional revocation advisory attached to an `.atcp` v2 manifest.
final class AtcpRevocationAdvisory {
  /// Freezes revocation fields.
  AtcpRevocationAdvisory({
    required Iterable<String> revokesVersions,
    required this.reasonRu,
    required Iterable<String> affectedSlotOrFormIds,
    required this.remediationAction,
  }) : revokesVersions = List.unmodifiable(revokesVersions),
       affectedSlotOrFormIds = List.unmodifiable(affectedSlotOrFormIds);

  /// Strictly decodes `revocationAdvisory`.
  factory AtcpRevocationAdvisory.fromJson(Map<String, Object?> json) {
    final obj = contentObject(json, const {
      'revokesVersions',
      'reasonRu',
      'affectedSlotOrFormIds',
      'remediationAction',
    });
    final versions = _stringList(obj['revokesVersions'], 'revokesVersions');
    if (versions.isEmpty ||
        versions.toSet().length != versions.length ||
        versions.any((v) => !RegExp(r'^[0-9]{4}\.[0-9]+\.[0-9]+$').hasMatch(v))) {
      throw const FormatException('Invalid revocationAdvisory.revokesVersions');
    }
    final affected = _stringList(
      obj['affectedSlotOrFormIds'],
      'affectedSlotOrFormIds',
    );
    if (affected.isEmpty || affected.toSet().length != affected.length) {
      throw const FormatException(
        'Invalid revocationAdvisory.affectedSlotOrFormIds',
      );
    }
    final action = contentString(obj, 'remediationAction');
    if (!const {
      'RECOMPUTE_OPEN_DRAFTS_ONLY',
      'STAGE_AMENDED_RETURN_AND_ALERT',
      'INFO_PROVENANCE_ONLY',
    }.contains(action)) {
      throw FormatException('Invalid remediationAction: $action');
    }
    return AtcpRevocationAdvisory(
      revokesVersions: versions,
      reasonRu: contentString(obj, 'reasonRu'),
      affectedSlotOrFormIds: affected,
      remediationAction: action,
    );
  }

  /// Prior versions revoked by this release.
  final List<String> revokesVersions;

  /// Human-readable reason.
  final String reasonRu;

  /// Affected extension slots or form identifiers.
  final List<String> affectedSlotOrFormIds;

  /// Recommended remediation action.
  final String remediationAction;
}

/// Validates that [path] complies with `.atcp` v2 acyclic topology (no `tuf/`),
/// path safety (no `..` or hidden segments), and Invariant P9 (non-executable
/// extension allowlist `{.json, .xsd, .typ, .ttf, .otf}`).
void validateAtcpV2PayloadPath(String path) {
  if (path.isEmpty ||
      path.length > 256 ||
      path.contains(r'\') ||
      path.contains('..') ||
      path.startsWith('/') ||
      path.startsWith('.') ||
      path.contains('/.') ||
      path.contains(':') ||
      path.contains('\u0000')) {
    throw FormatException('Unsafe .atcp v2 path: $path');
  }
  if (path == 'tuf' || path.startsWith('tuf/')) {
    throw FormatException('Acyclic .atcp v2 forbids internal tuf/ path: $path');
  }
  final pattern = RegExp(
    '^(tax_rules|catalogs|calendars|schemas|forms|ks_rules|'
    'templates/typst|fonts|golden_tests)/'
    r'[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)*\.(json|xsd|typ|ttf|otf)$',
  );
  if (!pattern.hasMatch(path)) {
    throw FormatException(
      'Path violates .atcp v2 directory or P9 extension allowlist: $path',
    );
  }
}

/// Typed data-pack manifest supporting legacy v1 (`content_schema_version`)
/// and acyclic `.atcp` v2 (`contentPackVersion: 2`), independent from signature
/// verification.
final class ContentManifest {
  ContentManifest._(
    this._json, {
    required this.packageId,
    required this.version,
    required this.channel,
    required this.createdAt,
    required this.contentSchemaVersion,
    required this.minSdkVersion,
    required this.supersedes,
    required this.scope,
    required this.itemCounts,
    required this.hashes,
    this.contentPackVersion = 1,
    this.packKind,
    this.jurisdiction,
    this.parentBasePackId,
    this.parentBaseVersionRange,
    this.testedParentManifestSha256,
    this.targetRegionCode,
    this.extensionSlots = const [],
    this.populatedSlots = const [],
    this.relocationQuarantineYears,
    this.effectiveValidFrom,
    this.effectiveValidTo,
    this.maxAstDepth,
    this.revocationAdvisory,
    this.fileEntries = const [],
  });

  /// Strictly decodes either a v1 or `.atcp` v2 manifest before payload
  /// processing or writes.
  factory ContentManifest.fromJson(Object? input) {
    final raw = input is String ? jsonDecode(input) : input;
    if (raw is! Map) {
      throw const FormatException('Manifest must be a JSON object');
    }
    final map = raw.cast<String, Object?>();
    if (map.containsKey('tufRoleDigests') || map.containsKey('tuf')) {
      throw const FormatException(
        'Acyclic .atcp v2 forbids tufRoleDigests inside manifest',
      );
    }
    if (map.containsKey('contentPackVersion')) {
      return ContentManifest._fromV2(map);
    }
    return ContentManifest._fromV1(map);
  }

  factory ContentManifest._fromV1(Map<String, Object?> input) {
    final m = contentObject(input, const {
      'package_id',
      'version',
      'channel',
      'created_at',
      'content_schema_version',
      'min_sdk_version',
      'supersedes',
      'scope',
      'item_counts',
      'sha256',
    });
    final channel = contentString(m, 'channel');
    if (!const {'stable', 'urgent'}.contains(channel)) {
      throw const FormatException('Invalid channel');
    }
    final version = contentString(m, 'version');
    if (!RegExp(r'^\d{4}\.(0[1-9]|1[0-2])\.\d+$').hasMatch(version)) {
      throw const FormatException('Invalid CalVer');
    }
    final counts = (m['item_counts']! as Map).cast<String, int>();
    final hashes = (m['sha256']! as Map).cast<String, String>();
    if (counts.values.any((v) => v < 0) ||
        hashes.values.any((v) => !RegExp(r'^[0-9a-f]{64}$').hasMatch(v))) {
      throw const FormatException('Invalid hashes/counts');
    }
    final scope = contentObject(m['scope'], const {'federal', 'regions'});
    if ((scope['federal'] != null && scope['federal'] is! bool) ||
        (scope['regions'] != null &&
            ((scope['regions']! as List).any((r) => r is! String)))) {
      throw const FormatException('Invalid scope');
    }
    final supersedes = (m['supersedes']! as List).cast<String>();
    if (supersedes.any((v) => v.isEmpty) ||
        supersedes.toSet().length != supersedes.length) {
      throw const FormatException('Invalid supersedes');
    }
    final createdAt = contentString(m, 'created_at');
    if (!RegExp(r'(Z|[+-][0-9]{2}:[0-9]{2})$').hasMatch(createdAt)) {
      throw const FormatException('Publication timezone required');
    }
    return ContentManifest._(
      jsonEncode(m),
      packageId: contentString(m, 'package_id'),
      version: version,
      channel: channel,
      createdAt: DateTime.parse(createdAt).toUtc(),
      contentSchemaVersion: contentInt(m, 'content_schema_version'),
      minSdkVersion: Version.parse(contentString(m, 'min_sdk_version')),
      supersedes: List.unmodifiable(supersedes),
      scope: Map.unmodifiable({
        for (final e in scope.entries)
          e.key: e.value is List
              ? List<Object?>.unmodifiable(e.value! as List)
              : e.value,
      }),
      itemCounts: Map.unmodifiable(counts),
      hashes: Map.unmodifiable(hashes),
    );
  }

  factory ContentManifest._fromV2(Map<String, Object?> input) {
    final m = contentObject(input, const {
      'schema',
      'contentPackVersion',
      'packId',
      'packKind',
      'jurisdiction',
      'channel',
      'version',
      'minSdkVersion',
      'publishedAt',
      'effectiveRange',
      'extensionSlots',
      'parentBasePackId',
      'parentBaseVersionRange',
      'testedParentManifestSha256',
      'targetRegionCode',
      'populatedSlots',
      'relocationQuarantineYears',
      'parserLimits',
      'revocationAdvisory',
      'cleanRoomProvenance',
      'files',
    });
    if (contentString(m, 'schema') != 'axioma.regcontent.atcp.manifest.v2') {
      throw const FormatException('Invalid .atcp v2 manifest schema');
    }
    if (contentInt(m, 'contentPackVersion') != 2) {
      throw const FormatException('contentPackVersion must equal 2');
    }
    final packId = contentString(m, 'packId');
    if (packId.length > 64 ||
        !RegExp(r'^[a-z0-9][a-z0-9_.-]*$').hasMatch(packId)) {
      throw FormatException('Invalid .atcp v2 packId: $packId');
    }
    final packKind = contentString(m, 'packKind');
    if (!const {'federal_base', 'regional_overlay'}.contains(packKind)) {
      throw FormatException('Invalid packKind: $packKind');
    }
    final jurisdiction = contentString(m, 'jurisdiction');
    final channel = contentString(m, 'channel');
    if (!const {
      'stable',
      'rc',
      'law_watch_delta',
      'urgent',
    }.contains(channel)) {
      throw FormatException('Invalid .atcp v2 channel: $channel');
    }
    final version = contentString(m, 'version');
    if (!RegExp(r'^[0-9]{4}\.[0-9]+\.[0-9]+$').hasMatch(version)) {
      throw FormatException('Invalid .atcp v2 version: $version');
    }
    final minSdk = Version.parse(contentString(m, 'minSdkVersion'));
    final publishedAt = contentString(m, 'publishedAt');
    if (!RegExp(r'(Z|[+-][0-9]{2}:[0-9]{2})$').hasMatch(publishedAt)) {
      throw const FormatException('publishedAt timezone required');
    }

    final eff = contentObject(m['effectiveRange'], const {
      'validFrom',
      'validTo',
    });
    final validFrom = contentString(eff, 'validFrom');
    BusinessDate.parse(validFrom);
    final validTo = optionalContent<String>(eff, 'validTo');
    if (validTo != null) {
      final fromD = BusinessDate.parse(validFrom);
      final toD = BusinessDate.parse(validTo);
      if (toD.compareTo(fromD) <= 0) {
        throw const FormatException(
          'effectiveRange validTo must follow validFrom',
        );
      }
    }

    final quarantine = contentInt(m, 'relocationQuarantineYears');
    if (quarantine < 0 || quarantine > 10) {
      throw const FormatException('relocationQuarantineYears out of 0..10');
    }

    final limits = contentObject(m['parserLimits'], const {
      'maxCompressedBytes',
      'maxUnpackedBytes',
      'maxFiles',
      'maxAstDepth',
      'executableCodeForbiddenP9',
    });
    final maxComp = contentInt(limits, 'maxCompressedBytes');
    final maxUnp = contentInt(limits, 'maxUnpackedBytes');
    final maxFiles = contentInt(limits, 'maxFiles');
    final maxAstDepth = contentInt(limits, 'maxAstDepth');
    final p9 = limits['executableCodeForbiddenP9'];
    if (maxComp < 1024 ||
        maxComp > 16777216 ||
        maxUnp < 1024 ||
        maxUnp > 67108864 ||
        maxFiles < 1 ||
        maxFiles > 2048 ||
        maxAstDepth < 1 ||
        maxAstDepth > 24 ||
        p9 != true) {
      throw const FormatException('Invalid .atcp v2 parserLimits');
    }

    var extensionSlots = const <String>[];
    var populatedSlots = const <String>[];
    String? parentBasePackId;
    String? parentBaseVersionRange;
    String? testedParentSha;
    String? targetRegionCode;

    if (packKind == 'federal_base') {
      if (m.containsKey('parentBasePackId') ||
          m.containsKey('parentBaseVersionRange') ||
          m.containsKey('testedParentManifestSha256') ||
          m.containsKey('targetRegionCode') ||
          m.containsKey('populatedSlots')) {
        throw const FormatException(
          'federal_base cannot declare regional_overlay fields',
        );
      }
      extensionSlots = _stringList(m['extensionSlots'], 'extensionSlots');
      if (extensionSlots.isEmpty ||
          extensionSlots.toSet().length != extensionSlots.length ||
          extensionSlots.any((s) => !kAtcpV2ExtensionSlots.contains(s))) {
        throw const FormatException('Invalid federal_base extensionSlots');
      }
    } else {
      if (m.containsKey('extensionSlots')) {
        throw const FormatException(
          'regional_overlay cannot declare extensionSlots',
        );
      }
      parentBasePackId = contentString(m, 'parentBasePackId');
      parentBaseVersionRange = contentString(m, 'parentBaseVersionRange');
      if (!RegExp(
        r'^>=[0-9]{4}\.[0-9]+\.[0-9]+ <[0-9]{4}\.[0-9]+\.[0-9]+$',
      ).hasMatch(parentBaseVersionRange)) {
        throw FormatException(
          'Invalid parentBaseVersionRange: $parentBaseVersionRange',
        );
      }
      // Validate semver constraint syntax eagerly.
      VersionConstraint.parse(parentBaseVersionRange);
      testedParentSha = optionalContent<String>(
        m,
        'testedParentManifestSha256',
      );
      if (testedParentSha != null &&
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(testedParentSha)) {
        throw const FormatException('Invalid testedParentManifestSha256');
      }
      targetRegionCode = contentString(m, 'targetRegionCode');
      if (!RegExp(r'^[0-9]{2,3}$').hasMatch(targetRegionCode)) {
        throw FormatException('Invalid targetRegionCode: $targetRegionCode');
      }
      populatedSlots = _stringList(m['populatedSlots'], 'populatedSlots');
      if (populatedSlots.isEmpty ||
          populatedSlots.toSet().length != populatedSlots.length ||
          populatedSlots.any((s) => !kAtcpV2ExtensionSlots.contains(s))) {
        throw const FormatException('Invalid regional_overlay populatedSlots');
      }
    }

    AtcpRevocationAdvisory? revocation;
    if (m['revocationAdvisory'] != null) {
      revocation = AtcpRevocationAdvisory.fromJson(
        (m['revocationAdvisory']! as Map).cast<String, Object?>(),
      );
    }

    if (m['cleanRoomProvenance'] != null) {
      final prov = contentObject(m['cleanRoomProvenance'], const {
        'govSourcesOnlyArt1259Gk',
        'shadowPolygonProfilesRun',
        'hitlQueueTier',
      });
      if (prov['govSourcesOnlyArt1259Gk'] != true) {
        throw const FormatException('govSourcesOnlyArt1259Gk must be true');
      }
      final profiles = contentInt(prov, 'shadowPolygonProfilesRun');
      if (profiles < 500 || profiles > 100000) {
        throw const FormatException('shadowPolygonProfilesRun out of range');
      }
      final tier = contentString(prov, 'hitlQueueTier');
      if (!const {
        'QUEUE_A_DUAL_AUDITOR',
        'QUEUE_B_SINGLE_AUDITOR',
        'QUEUE_C_METHODOLOGIST',
      }.contains(tier)) {
        throw FormatException('Invalid hitlQueueTier: $tier');
      }
    }

    final rawFiles = m['files'];
    if (rawFiles is! List || rawFiles.isEmpty || rawFiles.length > 2048) {
      throw const FormatException('.atcp v2 files[] must be non-empty');
    }
    final fileEntries = <AtcpV2FileEntry>[];
    final hashes = <String, String>{};
    for (final rawFile in rawFiles) {
      if (rawFile is! Map) {
        throw const FormatException('Invalid file entry in files[]');
      }
      final entry = AtcpV2FileEntry.fromJson(rawFile.cast<String, Object?>());
      if (hashes.containsKey(entry.path)) {
        throw FormatException('Duplicate file path in manifest: ${entry.path}');
      }
      hashes[entry.path] = entry.sha256;
      fileEntries.add(entry);
    }

    return ContentManifest._(
      jsonEncode(m),
      packageId: packId,
      version: version,
      channel: channel,
      createdAt: DateTime.parse(publishedAt).toUtc(),
      contentSchemaVersion: 2,
      minSdkVersion: minSdk,
      supersedes: const [],
      scope: Map.unmodifiable({
        'federal': packKind == 'federal_base',
        'regions': targetRegionCode == null
            ? const <String>[]
            : [targetRegionCode],
      }),
      itemCounts: const {},
      hashes: Map.unmodifiable(hashes),
      contentPackVersion: 2,
      packKind: packKind,
      jurisdiction: jurisdiction,
      parentBasePackId: parentBasePackId,
      parentBaseVersionRange: parentBaseVersionRange,
      testedParentManifestSha256: testedParentSha,
      targetRegionCode: targetRegionCode,
      extensionSlots: List.unmodifiable(extensionSlots),
      populatedSlots: List.unmodifiable(populatedSlots),
      relocationQuarantineYears: quarantine,
      effectiveValidFrom: validFrom,
      effectiveValidTo: validTo,
      maxAstDepth: maxAstDepth,
      revocationAdvisory: revocation,
      fileEntries: List.unmodifiable(fileEntries),
    );
  }

  /// Container format version (`1` for legacy v1, `2` for `.atcp` v2).
  final int contentPackVersion;

  /// True when decoded from an `.atcp` v2 manifest.
  bool get isV2 => contentPackVersion == 2;

  /// Publisher package identity (`package_id` in v1, `packId` in v2).
  final String packageId;

  /// `.atcp` v2 pack kind (`'federal_base' | 'regional_overlay'`).
  final String? packKind;

  /// Jurisdiction code (`'RU'`, etc.) in `.atcp` v2.
  final String? jurisdiction;

  /// Immutable CalVer version.
  final String version;

  /// Distribution channel.
  final String channel;

  /// Explicit publication instant.
  final DateTime createdAt;

  /// Major content schema lane.
  final int contentSchemaVersion;

  /// Minimum supported SDK SemVer.
  final Version minSdkVersion;

  /// Superseded package identities; no UPDATE operation exists.
  final List<String> supersedes;

  /// Declarative geographic scope.
  final Map<String, Object?> scope;

  /// Exact record counts for each JSONL file (v1).
  final Map<String, int> itemCounts;

  /// SHA-256 for every non-manifest file.
  final Map<String, String> hashes;

  /// Parent base pack ID (required on `regional_overlay`).
  final String? parentBasePackId;

  /// Compatible semver range of [parentBasePackId] (required on
  /// `regional_overlay`).
  final String? parentBaseVersionRange;

  /// Optional tested parent manifest SHA-256 digest.
  final String? testedParentManifestSha256;

  /// Target region code (required on `regional_overlay`).
  final String? targetRegionCode;

  /// Open extension slots declared by `federal_base`.
  final List<String> extensionSlots;

  /// Extension slots populated by `regional_overlay`.
  final List<String> populatedSlots;

  /// Relocation anti-migration quarantine window in years (v2).
  final int? relocationQuarantineYears;

  /// Inclusive effective start date (`YYYY-MM-DD`, v2).
  final String? effectiveValidFrom;

  /// Exclusive effective end date (`YYYY-MM-DD`, v2).
  final String? effectiveValidTo;

  /// Manifest-declared `maxAstDepth` (`<= 24`, v2).
  final int? maxAstDepth;

  /// Optional revocation advisory block (v2).
  final AtcpRevocationAdvisory? revocationAdvisory;

  /// Typed file inventory for `.atcp` v2 packs.
  final List<AtcpV2FileEntry> fileEntries;

  final String _json;

  /// Detached manifest JSON suitable for a future verifier.
  Map<String, Object?> toJson() =>
      (jsonDecode(_json) as Map).cast<String, Object?>();
}

/// Alias matching the `.atcp` v2 design spec (`ContentPackManifest`).
typedef ContentPackManifest = ContentManifest;

List<String> _stringList(Object? value, String field) {
  if (value is! List) {
    throw FormatException('Expected list for $field');
  }
  final out = <String>[];
  for (final item in value) {
    if (item is! String || item.isEmpty) {
      throw FormatException('Expected non-empty strings in $field');
    }
    out.add(item);
  }
  return out;
}
