import 'dart:typed_data';
import 'package:axioma_regcontent/src/format/manifest.dart';

/// One named archive entry delivered by a provider adapter; no filesystem path.
final class ArchiveEntry {
  /// Copies bytes immediately; stream adapters own compressed-byte accounting.
  ArchiveEntry(
    this.name,
    List<int> bytes, {
    required this.archiveBytes,
    this.isSymlink = false,
  }) : _bytes = Uint8List.fromList(bytes);

  /// Relative archive name, checked against the exact allowlist.
  final String name;

  /// Actual encoded bytes attributed by the archive adapter.
  final int archiveBytes;

  /// Rejects link entries independently of a normalized target path.
  final bool isSymlink;
  final Uint8List _bytes;

  /// Detached byte copy; consumers cannot modify a parsed archive.
  Uint8List get bytes => Uint8List.fromList(_bytes);
}

/// Provider boundary; P7.6 supplies ZIP decoding, RC1–RC3 does not claim it.
// ignore: one_member_abstracts
abstract interface class ArchiveReader {
  /// Named decompressed entries with actual encoded byte accounting.
  Stream<ArchiveEntry> read();
}

/// Explicit injected resource budget; no unbounded default parser exists.
final class ParserLimits {
  /// Every positive boundary is enforced before retaining decoded content.
  ParserLimits({
    required this.archiveBytes,
    required this.uncompressedBytes,
    required this.files,
    required this.lines,
    required this.lineBytes,
    required this.jsonDepth,
  }) {
    if ([
      archiveBytes,
      uncompressedBytes,
      files,
      lines,
      lineBytes,
      jsonDepth,
    ].any((v) => v <= 0)) {
      throw ArgumentError('Parser limits must be positive');
    }
  }

  /// Maximum encoded archive bytes reported by the provider.
  final int archiveBytes;

  /// Maximum retained uncompressed bytes.
  final int uncompressedBytes;

  /// Maximum number of named entries.
  final int files;

  /// Maximum JSONL rows in the full pack.
  final int lines;

  /// Maximum UTF-8 bytes per JSONL row.
  final int lineBytes;

  /// Maximum nesting before decoding a JSON value.
  final int jsonDepth;
}

/// Parsed data pack; structurally valid does not mean verified or applied.
final class ParsedPack {
  /// Freezes the entry map and immutable byte wrappers.
  ParsedPack(this.manifest, Map<String, ArchiveEntry> entries)
    : entries = Map.unmodifiable(entries);

  /// Strictly validated untrusted manifest.
  final ContentManifest manifest;

  /// Named byte entries retained only within the parser's resource budget.
  final Map<String, ArchiveEntry> entries;
}
