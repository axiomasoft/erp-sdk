import 'dart:convert';
import 'package:axioma_tax/axioma_tax.dart';
import 'package:pub_semver/pub_semver.dart';

/// Typed data-pack manifest, independent from signature verification.
final class ContentManifest {
  ContentManifest._(
    this.packageId,
    this.version,
    this.channel,
    this.createdAt,
    this.contentSchemaVersion,
    this.minSdkVersion,
    this.supersedes,
    this.scope,
    this.itemCounts,
    this.hashes,
    this._json,
  );

  /// Strictly decodes the v1 manifest keys, before payload processing or
  /// writes.
  factory ContentManifest.fromJson(Object? input) {
    final m = contentObject(input, {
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
    final scope = contentObject(m['scope'], {'federal', 'regions'});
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
      contentString(m, 'package_id'),
      version,
      channel,
      DateTime.parse(createdAt).toUtc(),
      contentInt(m, 'content_schema_version'),
      Version.parse(contentString(m, 'min_sdk_version')),
      List.unmodifiable(supersedes),
      Map.unmodifiable({
        for (final e in scope.entries)
          e.key: e.value is List
              ? List<Object?>.unmodifiable(e.value! as List)
              : e.value,
      }),
      Map.unmodifiable(counts),
      Map.unmodifiable(hashes),
      jsonEncode(m),
    );
  }

  /// Publisher package identity.
  final String packageId;

  /// Immutable CalVer version.
  final String version;

  /// stable/urgent distribution policy.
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

  /// Exact record counts for each JSONL file.
  final Map<String, int> itemCounts;

  /// SHA-256 for every non-manifest file.
  final Map<String, String> hashes;
  final String _json;

  /// Detached manifest JSON suitable for a future verifier.
  Map<String, Object?> toJson() =>
      (jsonDecode(_json) as Map).cast<String, Object?>();
}
