import 'dart:convert';
import 'dart:typed_data';
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_core/axioma_core.dart';
import 'package:axioma_regcontent/src/validate/strict_json.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:cryptography_plus/cryptography_plus.dart';

/// Immutable transport metadata; bootstrap root is injected separately.
final class TufCandidate {
  /// Copies transport bytes; none of these fields grants trust.
  TufCandidate({
    required this.targetPath,
    required List<int> target,
    required Iterable<String> roots,
    required this.timestamp,
    required this.snapshot,
    required this.targets,
  }) : _target = Uint8List.fromList(target),
       roots = List.unmodifiable(roots);

  /// Exact immutable target name in targets metadata.
  final String targetPath;
  final Uint8List _target;

  /// Detached copy of the original ZIP bytes.
  Uint8List get target => Uint8List.fromList(_target);

  /// Sequential root updates after the trusted bootstrap.
  final List<String> roots;

  /// Untrusted original UTF-8 timestamp metadata.
  final String timestamp;

  /// Untrusted original UTF-8 snapshot metadata.
  final String snapshot;

  /// Untrusted original UTF-8 targets metadata.
  final String targets;
}

/// Client-supported four-role TUF profile, without delegated targets.
///
/// Implements [TufVerifierPort] from `axioma_core` so callers such as
/// `axioma_plugins` can verify targets and query security revocations without
/// importing `axioma_regcontent`.
final class TufVerifier implements TufVerifierPort {
  /// Pins host-provisioned trust independently from the candidate.
  TufVerifier({
    required this.jurisdiction,
    required this.channel,
    required this.bootstrapRoot,
    this.metadataBytes = 1048576,
    this.maxRootUpdates = 100,
    Map<String, String> acceptedMetadata = const {},
  }) : _acceptedMetadata = Map.unmodifiable(acceptedMetadata) {
    if (metadataBytes < 1 ||
        maxRootUpdates < 1 ||
        jurisdiction.isEmpty ||
        !{'stable', 'urgent', 'rc', 'law_watch_delta'}.contains(channel)) {
      throw ArgumentError('Invalid TUF host profile');
    }
  }

  /// Country/path identifying this TUF repository.
  final String jurisdiction;

  /// Independent version lane (`stable`, `urgent`, `rc`, `law_watch_delta`).
  final String channel;

  /// Trusted out-of-band root; candidate roots cannot replace it.
  final String bootstrapRoot;

  /// Maximum encoded bytes per metadata envelope.
  final int metadataBytes;

  /// Host limit on sequential root updates in a single candidate.
  final int maxRootUpdates;

  final Map<String, String> _acceptedMetadata;

  @override
  Future<Result<TufVerificationOutcome>> verifyTargetMetadata({
    required String channel,
    required String targetKey,
    required String expectedSha256Hex,
    required int nowEpochMs,
  }) async {
    try {
      if (channel != this.channel) {
        return Result.failure(
          ContentPackRejected(
            message:
                'TUF channel mismatch: expected ${this.channel}, got $channel',
            packId: targetKey,
            reasonCode: 'tuf_channel_mismatch',
          ),
        );
      }
      final targetsRaw = _acceptedMetadata['targets'];
      if (targetsRaw == null) {
        return Result.failure(
          ContentPackRejected(
            message: 'TUF targets metadata unavailable for channel $channel',
            packId: targetKey,
            reasonCode: 'tuf_metadata_missing',
          ),
        );
      }
      final now = DateTime.fromMillisecondsSinceEpoch(nowEpochMs, isUtc: true);
      final root = _meta(_acceptedMetadata['root'] ?? bootstrapRoot, 'root');
      await _threshold(root, root, 'root');
      _fresh(root, now);
      final targetsMeta = _meta(targetsRaw, 'targets');
      _fresh(targetsMeta, now);
      await _threshold(targetsMeta, root, 'targets');
      final targetsMap = _object(targetsMeta.signed['targets']);
      final entryObj = targetsMap[targetKey];
      if (entryObj == null) {
        return Result.failure(
          ContentPackRejected(
            message: 'TUF target not found: $targetKey',
            packId: targetKey,
            reasonCode: 'tuf_target_not_found',
          ),
        );
      }
      final entry = _object(entryObj);
      final hashes = _object(entry['hashes']);
      final actualSha256 = (hashes['sha256'] as String? ?? '').toLowerCase();
      final custom = entry['custom'] is Map<String, Object?>
          ? entry['custom']! as Map<String, Object?>
          : const <String, Object?>{};
      final isRevoked = custom['security_revoked'] == true;
      final revocationReason = custom['revocation_reason'] as String?;
      final matches = actualSha256 == expectedSha256Hex.toLowerCase();
      return Result.ok(
        TufVerificationOutcome(
          isValid: matches && !isRevoked,
          targetSha256Hex: actualSha256,
          targetVersion: targetsMeta.version,
          isSecurityRevoked: isRevoked,
          revocationReason: revocationReason,
          verifiedAtEpochMs: nowEpochMs,
        ),
      );
    } on FormatException catch (e) {
      return Result.failure(
        ContentPackRejected(
          message: e.message,
          packId: targetKey,
          reasonCode: 'tuf_verification_failed',
        ),
      );
    }
  }

  @override
  Future<Result<Set<String>>> listSecurityRevokedTargets({
    required String channel,
  }) async {
    try {
      if (channel != this.channel) {
        return Result.failure(
          ContentPackRejected(
            message:
                'TUF channel mismatch: expected ${this.channel}, got $channel',
            packId: channel,
            reasonCode: 'tuf_channel_mismatch',
          ),
        );
      }
      final targetsRaw = _acceptedMetadata['targets'];
      if (targetsRaw == null) return const Result.ok(<String>{});
      final root = _meta(_acceptedMetadata['root'] ?? bootstrapRoot, 'root');
      await _threshold(root, root, 'root');
      final targetsMeta = _meta(targetsRaw, 'targets');
      await _threshold(targetsMeta, root, 'targets');
      final targetsMap = _object(targetsMeta.signed['targets']);
      final revoked = <String>{};
      for (final e in targetsMap.entries) {
        final entry = _object(e.value);
        final custom = entry['custom'];
        if (custom is Map<String, Object?> &&
            custom['security_revoked'] == true) {
          revoked.add(e.key);
        }
      }
      return Result.ok(Set.unmodifiable(revoked));
    } on FormatException catch (e) {
      return Result.failure(
        ContentPackRejected(
          message: e.message,
          packId: channel,
          reasonCode: 'tuf_revocation_list_failed',
        ),
      );
    }
  }

  /// Reads persisted role floors derived from accepted append-only evidence.
  Future<Map<String, String>> verify(
    TufCandidate candidate,
    Map<String, String> accepted,
    DateTime now,
  ) async {
    if (candidate.roots.length > maxRootUpdates) {
      throw const FormatException('TUF root chain limit');
    }
    var root = _meta(accepted['root'] ?? bootstrapRoot, 'root');
    await _threshold(root, root, 'root');
    for (final raw in candidate.roots) {
      final next = _meta(raw, 'root');
      if (next.version == root.version &&
          tufCanonical(next.signed) == tufCanonical(root.signed)) {
        continue;
      }
      if (next.version != root.version + 1) {
        throw const FormatException('Nonsequential root rotation');
      }
      await _threshold(next, root, 'root');
      await _threshold(next, next, 'root');
      root = next;
    }
    _fresh(root, now);
    final metas = <String, _Metadata>{'root': root};
    for (final (role, raw) in [
      ('timestamp', candidate.timestamp),
      ('snapshot', candidate.snapshot),
      ('targets', candidate.targets),
    ]) {
      final m = _meta(raw, role);
      _fresh(m, now);
      await _threshold(m, root, role);
      if (accepted[role] != null) {
        final old = _meta(accepted[role]!, role);
        if (m.version < old.version ||
            (m.version == old.version &&
                tufCanonical(m.signed) != tufCanonical(old.signed))) {
          throw const FormatException('Metadata rollback/equivocation');
        }
      }
      metas[role] = m;
    }
    _binding(
      metas['timestamp']!.signed['meta'],
      'snapshot.json',
      metas['snapshot']!,
    );
    _binding(
      metas['snapshot']!.signed['meta'],
      'targets.json',
      metas['targets']!,
    );
    if (metas['targets']!.signed.containsKey('delegations')) {
      throw const FormatException('Delegations unsupported');
    }
    final targetMap = _object(metas['targets']!.signed['targets']);
    final target = _object(targetMap[candidate.targetPath]);
    _hashLength(target, candidate.target);
    final custom = _object(target['custom']);
    if (custom['jurisdiction'] != jurisdiction ||
        custom['channel'] != channel ||
        !RegExp(
          r'^\d{4}-\d{2}-\d{2}$',
        ).hasMatch(custom['valid_from'] as String? ?? '') ||
        custom['content_schema_version'] is! int) {
      throw const FormatException('Target repository/custom mismatch');
    }
    return {for (final e in metas.entries) e.key: e.value.raw};
  }

  /// Reads signed target custom fields after caller verification.
  Map<String, Object?> targetCustom(TufCandidate c) => _object(
    _object(
      _object(_meta(c.targets, 'targets').signed['targets'])[c.targetPath],
    )['custom'],
  );

  _Metadata _meta(String raw, String role) {
    if (utf8.encode(raw).length > metadataBytes) {
      throw const FormatException('TUF metadata limit');
    }
    final obj = _object(strictJson(raw, 32));
    final signed = _object(obj['signed']);
    if (signed['_type'] != role ||
        signed['version'] is! int ||
        (signed['version']! as int) < 1 ||
        !RegExp(
          r'^1\.[0-9]+\.[0-9]+$',
        ).hasMatch(signed['spec_version'] as String? ?? '') ||
        !(signed['expires'] as String? ?? '').endsWith('Z')) {
      throw const FormatException('Invalid TUF metadata');
    }
    tufCanonical(signed); // closed canonical primitives, no doubles
    final expires = DateTime.parse(signed['expires']! as String).toUtc();
    return _Metadata(raw, signed, obj['signatures']! as List, expires);
  }

  void _fresh(_Metadata m, DateTime now) {
    if (!m.expires.isAfter(now)) throw const FormatException('TUF expired');
  }

  void _binding(Object? entries, String path, _Metadata m) {
    final binding = _object(_object(entries)[path]);
    if (binding['version'] != m.version) {
      throw const FormatException('TUF mix-match version');
    }
    _hashLength(binding, Uint8List.fromList(utf8.encode(m.raw)));
  }

  void _hashLength(Map<String, Object?> binding, List<int> bytes) {
    if (binding['length'] != bytes.length ||
        _object(binding['hashes'])['sha256'] !=
            sha256Hex(Uint8List.fromList(bytes))) {
      throw const FormatException('TUF hash/length mismatch');
    }
  }

  Future<void> _threshold(_Metadata m, _Metadata root, String role) async {
    final r = _object(_object(root.signed['roles'])[role]);
    final keyIds = (r['keyids']! as List).cast<String>().toSet();
    final threshold = r['threshold'];
    if (threshold is! int || threshold < 1 || threshold > keyIds.length) {
      throw const FormatException('Invalid TUF threshold');
    }
    final keys = _object(root.signed['keys']);
    final signed = utf8.encode(tufCanonical(m.signed));
    final verified = <String>{};
    final seenIds = <String>{};
    for (final item in m.signatures) {
      final sig = _object(item);
      final keyId = sig['keyid']! as String;
      if (!seenIds.add(keyId)) {
        throw const FormatException('Duplicate TUF signature');
      }
      if (!keyIds.contains(keyId)) continue;
      final key = _object(keys[keyId]);
      if (key['keytype'] != 'ed25519' || key['scheme'] != 'ed25519') {
        throw const FormatException('Unsupported TUF key');
      }
      final hex = _object(key['keyval'])['public']! as String;
      final pub = _hex(hex, 32);
      if (await Ed25519().verify(
        signed,
        signature: Signature(
          _hex(sig['sig']! as String, 64),
          publicKey: SimplePublicKey(pub, type: KeyPairType.ed25519),
        ),
      )) {
        verified.add(hex); // aliases for the same key cannot satisfy threshold
      }
    }
    if (verified.length < threshold) {
      throw const FormatException('TUF signature threshold');
    }
  }
}

final class _Metadata {
  _Metadata(this.raw, this.signed, this.signatures, this.expires);
  final String raw;
  final Map<String, Object?> signed;
  final List<dynamic> signatures;
  final DateTime expires;
  int get version => signed['version']! as int;
}

Map<String, Object?> _object(Object? v) {
  if (v is! Map<String, Object?>) {
    throw const FormatException('TUF object required');
  }
  return v;
}

List<int> _hex(String v, int length) {
  if (!RegExp('^[0-9a-f]{${length * 2}}\$').hasMatch(v)) {
    throw const FormatException('Invalid TUF hex');
  }
  return [
    for (var i = 0; i < v.length; i += 2)
      int.parse(v.substring(i, i + 2), radix: 16),
  ];
}

/// TUF canonical JSON (signed integers, sorted keys, UTF-8 strings).
String tufCanonical(Object? value) {
  if (value == null || value is bool || value is int) return jsonEncode(value);
  if (value is String) {
    if (value.runes.any((r) => r < 32)) {
      throw const FormatException('TUF control character');
    }
    if (value.runes.any((r) => r >= 0xd800 && r <= 0xdfff)) {
      throw const FormatException('TUF unpaired surrogate');
    }
    return '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';
  }
  if (value is List) return '[${value.map(tufCanonical).join(',')}]';
  if (value is Map<String, Object?>) {
    final keys = value.keys.toList()
      ..sort((a, b) {
        final x = a.runes.toList();
        final y = b.runes.toList();
        for (var i = 0; i < x.length && i < y.length; i++) {
          if (x[i] != y[i]) return x[i].compareTo(y[i]);
        }
        return x.length.compareTo(y.length);
      });
    final pairs = keys.map(
      (k) => '${tufCanonical(k)}:${tufCanonical(value[k])}',
    );
    return '{${pairs.join(',')}}';
  }
  throw const FormatException('Unsupported TUF canonical primitive');
}
