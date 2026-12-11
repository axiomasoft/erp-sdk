import 'dart:convert';
import 'dart:typed_data';

import 'package:axioma_utils/axioma_utils.dart';

/// Encoding is chosen by an enrolled device profile, never guessed from a port.
enum ReceiptCharset {
  /// An explicitly UTF-8-capable enrolled printer.
  utf8,

  /// CP866 with the exact vendor code-page initialization supplied by the host.
  cp866,

  /// Strict ASCII-only endpoints.
  ascii,
}

/// Default verified single-cell repertoire: printable ASCII, Latin-1 and
/// Cyrillic. Other scripts require an explicitly enrolled width profile;
/// UTF-8 encoding alone does not prove printer display-cell width.
Iterable<(String, int)> singleCellReceiptGlyphs(String text) sync* {
  for (final rune in text.runes) {
    if (!((rune >= 32 && rune <= 126) ||
        (rune >= 160 && rune <= 255 && rune != 0xad) ||
        (rune >= 0x400 &&
            rune <= 0x4ff &&
            !(rune >= 0x483 && rune <= 0x489)))) {
      throw ArgumentError('Receipt glyph width requires an enrolled profile');
    }
    yield (String.fromCharCode(rune), 1);
  }
}

/// Host-owned device rendering profile; its revision is frozen into each job.
final class ReceiptPrinterProfile {
  /// Initialization bytes are trusted configuration, not receipt content.
  ReceiptPrinterProfile({
    required this.deviceId,
    required this.revision,
    required this.columns,
    required this.charset,
    required Iterable<int> initialize,
    this.cut = false,
    this.glyphs = singleCellReceiptGlyphs,
  }) : initialize = List.unmodifiable(initialize) {
    Ulid.parse(deviceId);
    if (revision.isEmpty ||
        columns < 16 ||
        columns > 80 ||
        this.initialize.length > 64 ||
        this.initialize.any((v) => v < 0 || v > 255)) {
      throw ArgumentError('Invalid receipt printer profile');
    }
  }

  /// Enrolled device identity.
  final String deviceId;

  /// Pinned configuration revision.
  final String revision;

  /// Printable column count, independent of screen layout.
  final int columns;

  /// Host-pinned display segmentation/width profile. It may supply verified
  /// grapheme clusters for wide scripts; its revision is frozen with job bytes.
  final Iterable<(String, int)> Function(String text) glyphs;

  /// Explicit codec support from the device profile.
  final ReceiptCharset charset;

  /// Trusted vendor initialization sequence.
  final List<int> initialize;

  /// Whether this printer/profile supports an automatic cut.
  final bool cut;
}

/// Finite structural receipt row; content is always data, never ESC/POS
/// commands.
final class ReceiptRow {
  /// One or two safe text columns; left wrapping never truncates the right
  /// amount.
  const ReceiptRow(this.left, {this.right = ''});

  /// Description; controls and line breaks are neutralized before encoding.
  final String left;

  /// Optional right-aligned already-formatted display cell.
  final String right;
}

/// Immutable printable document, independent of fiscal and acquiring state.
final class PrintableReceipt {
  /// Rejects unbounded documents before renderer/storage allocation.
  PrintableReceipt(Iterable<ReceiptRow> rows) : rows = List.unmodifiable(rows) {
    if (this.rows.isEmpty ||
        this.rows.length > 500 ||
        this.rows.any((r) => r.left.length > 4096 || r.right.length > 80)) {
      throw ArgumentError('Receipt exceeds rendering budget');
    }
  }

  /// Rendered in explicit order, without I/O.
  final List<ReceiptRow> rows;
}

/// Exact receipt display formatting based on the resolved currency minor scale.
String receiptMoney(Money amount, {required int minorPerMajor}) {
  if (minorPerMajor <= 0) throw ArgumentError('Currency scale is required');
  var divisor = minorPerMajor;
  var digits = 0;
  while (divisor > 1 && divisor % 10 == 0) {
    divisor ~/= 10;
    digits++;
  }
  if (divisor != 1 || digits > 9) {
    throw ArgumentError('Unsupported currency scale');
  }
  final absolute = BigInt.from(amount.amountMinor).abs();
  final major = absolute ~/ BigInt.from(minorPerMajor);
  final fraction = absolute
      .remainder(BigInt.from(minorPerMajor))
      .toString()
      .padLeft(digits, '0');
  final sign = amount.amountMinor < 0 ? '-' : '';
  final decimal = digits == 0 ? '' : '.$fraction';
  return '$sign$major$decimal ${amount.currencyCode}';
}

/// Bounded ESC/POS renderer with neutralized control sequences and explicit
/// codec.
final class EscPosRenderer {
  /// Uses the enrolled profile; no external printer discovery occurs here.
  const EscPosRenderer(this.profile);

  /// Frozen device/profile binding.
  final ReceiptPrinterProfile profile;

  /// Produces detached immutable bytes. No driver or domain side effect occurs.
  Uint8List render(PrintableReceipt document) {
    final lines = <String>[];
    for (final row in document.rows) {
      final left = _safe(row.left);
      final right = _safe(row.right);
      List<(String, int)> layout(String text) {
        final glyphs = profile.glyphs(text).toList();
        if (glyphs.length > 4096 ||
            glyphs.map((g) => g.$1).join() != text ||
            glyphs.any(
              (g) => g.$1.isEmpty || g.$2 < 0 || g.$2 > profile.columns,
            )) {
          throw ArgumentError('Invalid enrolled glyph profile');
        }
        return glyphs;
      }

      final rightWidth = layout(right).fold<int>(0, (sum, g) => sum + g.$2);
      if (rightWidth >= profile.columns - 1) {
        throw ArgumentError('Right cell exceeds receipt width');
      }
      final available = profile.columns - (right.isEmpty ? 0 : rightWidth + 1);
      final chunks = <(String, int)>[];
      final chunk = StringBuffer();
      var width = 0;
      for (final glyph in layout(left)) {
        if (glyph.$2 > available) {
          throw ArgumentError('Glyph exceeds left cell');
        }
        if (width + glyph.$2 > available) {
          chunks.add((chunk.toString(), width));
          chunk.clear();
          width = 0;
        }
        chunk.write(glyph.$1);
        width += glyph.$2;
      }
      chunks.add((chunk.toString(), width));
      for (final (i, segment) in chunks.indexed) {
        final (text, cells) = segment;
        final padding = ' ' * (profile.columns - cells - rightWidth);
        lines.add(
          i == chunks.length - 1 && right.isNotEmpty
              ? '$text$padding$right'
              : text,
        );
      }
    }
    final text = '${lines.join('\n')}\n\n\n';
    final encoded = switch (profile.charset) {
      ReceiptCharset.utf8 => utf8.encode(text),
      ReceiptCharset.ascii => ascii.encode(text),
      ReceiptCharset.cp866 => text.runes.map(_cp866).toList(),
    };
    final bytes = [
      0x1b,
      0x40,
      ...profile.initialize,
      ...encoded,
      if (profile.cut) ...[0x1d, 0x56, 0x00],
    ];
    if (bytes.length > 65536) {
      throw ArgumentError('Receipt exceeds byte budget');
    }
    return Uint8List.fromList(bytes).asUnmodifiableView();
  }

  String _safe(String text) => String.fromCharCodes(
    text.runes.map((r) => r < 32 || (r >= 127 && r <= 159) ? 32 : r),
  );
  int _cp866(int rune) {
    if (rune < 128) return rune;
    if (rune >= 0x410 && rune <= 0x43f) return 128 + rune - 0x410;
    if (rune >= 0x440 && rune <= 0x44f) return 224 + rune - 0x440;
    if (rune == 0x401) return 240;
    if (rune == 0x451) return 241;
    throw ArgumentError('Receipt character is not supported by CP866 profile');
  }
}
