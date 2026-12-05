import 'dart:convert';
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_regcontent/src/format/content_pack.dart';
import 'package:axioma_regcontent/src/format/manifest.dart';
import 'package:axioma_regcontent/src/ks/ks_rule_ast.dart';
import 'package:axioma_regcontent/src/validate/payload_validator.dart';
import 'package:axioma_regcontent/src/validate/strict_json.dart';
import 'package:axioma_utils/axioma_utils.dart';
import 'package:pub_semver/pub_semver.dart';

/// Strict untrusted `.atcp` v1 / v2 archive parser.
final class ContentPackParser {
  /// Requires explicit resource and compatibility lanes from the host.
  ContentPackParser({
    required this.limits,
    required this.contentSchemaVersion,
    required String sdkVersion,
    PayloadValidator? validator,
  }) : sdkVersion = Version.parse(sdkVersion),
       validator = validator ?? PayloadValidator();

  /// Host-injected resource budget.
  final ParserLimits limits;

  /// Current major lane; only N and positive N-1 are accepted.
  final int contentSchemaVersion;

  /// Current SDK SemVer, including prerelease precedence.
  final Version sdkVersion;

  /// Finite field/type/temporal/v2 artifact validator.
  final PayloadValidator validator;

  /// Parses untrusted data without writes or a signature/trust assertion.
  Future<Result<ParsedPack>> parse(ArchiveReader reader) async {
    try {
      final entries = <String, ArchiveEntry>{};
      var encoded = 0;
      var decoded = 0;
      await for (final entry in reader.read()) {
        if (entry.isSymlink ||
            !_preAllow(entry.name) ||
            entries.containsKey(entry.name)) {
          throw const FormatException('Unsafe or duplicate archive entry');
        }
        if (entry.archiveBytes < 0 ||
            entry.archiveBytes > limits.archiveBytes - encoded ||
            entry.bytes.length > limits.uncompressedBytes - decoded ||
            entries.length >= limits.files) {
          throw const FormatException('Archive resource limit');
        }
        encoded += entry.archiveBytes;
        decoded += entry.bytes.length;
        entries[entry.name] = entry;
      }
      final manifestEntry = entries['manifest.json'];
      if (manifestEntry == null) {
        throw const FormatException('Missing manifest');
      }
      final manifest = ContentManifest.fromJson(
        strictJson(utf8.decode(manifestEntry.bytes), limits.jsonDepth),
      );
      if (manifest.minSdkVersion > sdkVersion) {
        return Result.failure(
          ContentPackRejected(
            message:
                'MinSdkUnsupported: pack requires SDK >= '
                '${manifest.minSdkVersion}, current $sdkVersion',
            packId: manifest.packageId,
            reasonCode: 'MinSdkUnsupported',
          ),
        );
      }
      if (manifest.contentSchemaVersion < 1 ||
          !{
            contentSchemaVersion,
            contentSchemaVersion - 1,
          }.contains(manifest.contentSchemaVersion)) {
        throw const FormatException('Incompatible content or SDK lane');
      }
      final payloads = entries.keys.where((k) => k != 'manifest.json').toSet();
      if (payloads.length != manifest.hashes.length ||
          !payloads.containsAll(manifest.hashes.keys)) {
        throw const FormatException('Manifest file coverage mismatch');
      }

      if (manifest.isV2) {
        final byPath = {for (final f in manifest.fileEntries) f.path: f};
        final maxAstDepth = manifest.maxAstDepth ?? kMaxKsAstDepth;
        for (final path in payloads) {
          final bytes = entries[path]!.bytes;
          final expected = byPath[path];
          if (expected == null ||
              bytes.length != expected.bytes ||
              sha256Hex(bytes) != expected.sha256) {
            throw const FormatException('Payload hash/size mismatch');
          }
          validator.validateV2Bytes(
            path,
            bytes,
            jsonDepth: limits.jsonDepth,
            maxAstDepth: maxAstDepth,
          );
        }
        return Result.ok(ParsedPack(manifest, entries));
      }

      // v1 strict allowlist & JSONL row validation.
      for (final path in payloads) {
        if (!_allowedV1(path)) {
          throw const FormatException('Unsafe or unsupported v1 archive entry');
        }
      }
      final jsonl = payloads.where((p) => p.endsWith('.jsonl')).toSet();
      if (jsonl.length != manifest.itemCounts.length ||
          !jsonl.containsAll(manifest.itemCounts.keys)) {
        throw const FormatException('Manifest count coverage mismatch');
      }
      var totalLines = 0;
      for (final path in payloads) {
        final bytes = entries[path]!.bytes;
        if (sha256Hex(bytes) != manifest.hashes[path]) {
          throw const FormatException('Payload hash mismatch');
        }
        if (!path.endsWith('.jsonl')) {
          utf8.decode(bytes);
          continue;
        }
        final text = utf8.decode(bytes);
        final lines = text.isEmpty ? <String>[] : text.split('\n');
        if (lines.isNotEmpty && lines.last.isEmpty) lines.removeLast();
        if (lines.length > limits.lines - totalLines) {
          throw const FormatException('JSONL row count limit');
        }
        totalLines += lines.length;
        if (lines.length != manifest.itemCounts[path]) {
          throw const FormatException('Payload item count mismatch');
        }
        for (final line in lines) {
          if (utf8.encode(line).length > limits.lineBytes ||
              line.trim().isEmpty) {
            throw const FormatException('JSONL line limit or empty row');
          }
          validator.validate(
            path,
            strictJson(line, limits.jsonDepth),
            jsonDepth: limits.jsonDepth,
          );
        }
      }
      return Result.ok(ParsedPack(manifest, entries));
    } on FormatException catch (e) {
      return Result.failure(
        ContentPackRejected(
          message: e.message,
          packId: 'unparsed',
          reasonCode: 'format_rejected',
        ),
      );
      // Shared content decoders use ArgumentError for invalid value objects.
      // ignore: avoid_catching_errors
    } on ArgumentError catch (e) {
      return Result.failure(
        ContentPackRejected(
          message: e.message.toString(),
          packId: 'unparsed',
          reasonCode: 'payload_rejected',
        ),
      );
      // Untrusted JSON primitive casts are a structural rejection.
      // ignore: avoid_catching_errors
    } on TypeError {
      return Result.failure(
        ContentPackRejected(
          message: 'Invalid payload type',
          packId: 'unparsed',
          reasonCode: 'payload_rejected',
        ),
      );
    } on Exception catch (e) {
      return Result.failure(
        InfraFailure(
          message: 'Archive provider failed',
          retryable: true,
          cause: e,
        ),
      );
    }
  }

  bool _preAllow(String path) {
    if (path.contains(r'\') ||
        path.contains('..') ||
        path.startsWith('/') ||
        path.startsWith('.') ||
        path.contains('/.') ||
        path.contains(':') ||
        path.contains('\u0000') ||
        path == 'tuf' ||
        path.startsWith('tuf/')) {
      return false;
    }
    if (path == 'manifest.json') return true;
    if (_allowedV1(path)) return true;
    return RegExp(
      '^(tax_rules|catalogs|calendars|schemas|forms|ks_rules|'
      'templates/typst|fonts|golden_tests)/'
      r'[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)*\.(json|xsd|typ|ttf|otf)$',
    ).hasMatch(path);
  }

  bool _allowedV1(String path) =>
      const {
        'manifest.json',
        'release-notes.md',
        'provenance.jsonl',
        'dictionaries/jurisdictions-delta.jsonl',
        'dictionaries/activity-sets.jsonl',
        'dictionaries/params.jsonl',
        'dictionaries/currencies.jsonl',
        'dictionaries/identifier-schemes.jsonl',
        'dictionaries/industry-schemes.jsonl',
        'dictionaries/party-status-kinds.jsonl',
        'dictionaries/coa-template.jsonl',
      }.contains(path) ||
      RegExp(r'^rules/(federal|region-[0-9]+)\.jsonl$').hasMatch(path) ||
      RegExp(r'^dictionaries/calendar-[0-9]{4}\.jsonl$').hasMatch(path) ||
      RegExp(r'^golden/[a-z0-9_-]+\.cases\.jsonl$').hasMatch(path);
}

/// Verification evidence is supplied only by the trusted verifier adapter.
abstract interface class VerifiedPack {
  /// Original immutable parsed target bound by verification evidence.
  ParsedPack get pack;

  /// Verifiable digest of the TUF/target evidence, not an empty trust flag.
  String get verificationDigest;
}

/// RC3 orchestration boundary.
abstract interface class ContentPackService {
  /// Verifies the TUF chain and target; never upgrades parsing into trust
  /// alone.
  Future<Result<VerifiedPack>> verify(ParsedPack pack);

  /// Validates references/non-overlap against an authorized local content
  /// state.
  Future<Result<void>> validate(VerifiedPack pack);

  /// Applies content and golden validation atomically.
  Future<Result<void>> apply(VerifiedPack pack);

  /// Reports golden checks on the exact candidate applied state.
  Future<Result<void>> golden(VerifiedPack pack);
}
