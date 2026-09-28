import 'dart:typed_data';
import 'package:archive/archive.dart' as zip;
import 'package:axioma_regcontent/src/format/content_pack.dart';

/// ZIP reader with bounded *actual* inflation, duplicate/local-header checks,
/// no extraction, and independent CRC/size verification.
final class BoundedZipReader implements ArchiveReader {
  /// Copies encoded ZIP bytes and enforces the host resource budget.
  factory BoundedZipReader(List<int> bytes, ParserLimits limits) {
    if (bytes.length > limits.archiveBytes) {
      throw const FormatException('ZIP encoded limit');
    }
    return BoundedZipReader._(Uint8List.fromList(bytes), limits);
  }
  BoundedZipReader._(this._bytes, this.limits);
  final Uint8List _bytes;

  /// Encoded, decoded and entry count limits from the strict parser.
  final ParserLimits limits;
  @override
  Stream<ArchiveEntry> read() async* {
    if (_bytes.length > limits.archiveBytes) {
      throw const FormatException('ZIP encoded limit');
    }
    final dir = zip.ZipDirectory()..read(zip.InputMemoryStream(_bytes));
    if (dir.numberOfThisDisk != 0 ||
        dir.diskWithTheStartOfTheCentralDirectory != 0 ||
        dir.totalCentralDirectoryEntries != dir.fileHeaders.length ||
        dir.fileHeaders.length > limits.files) {
      throw const FormatException('ZIP directory/count/disk rejected');
    }
    final names = <String>{};
    var remaining = limits.uncompressedBytes;
    for (final h in dir.fileHeaders) {
      final kind = (h.externalFileAttributes >> 16) & 0xf000;
      if (!names.add(h.filename) ||
          h.filename.endsWith('/') ||
          kind == 0xa000 ||
          h.diskNumberStart != 0 ||
          (h.generalPurposeBitFlag & 1) != 0 ||
          !{0, 8}.contains(h.compressionMethod) ||
          h.uncompressedSize < 0 ||
          h.uncompressedSize > remaining ||
          h.compressedSize < 0 ||
          h.compressedSize > _bytes.length ||
          h.file == null ||
          h.file!.filename != h.filename ||
          h.file!.flags != h.generalPurposeBitFlag ||
          h.file!.compressionMethod !=
              (h.compressionMethod == 0
                  ? zip.CompressionType.none
                  : zip.CompressionType.deflate)) {
        throw const FormatException('ZIP unsafe entry');
      }
      final out = _LimitedOutput(h.uncompressedSize);
      final raw = zip.InputMemoryStream(h.file!.getRawContent());
      if (h.compressionMethod == 8) {
        // Native archive decodeStream buffers all chunks until close; using
        // its public pure-Dart inflater writes into the cap during expansion.
        zip.Inflate.stream(raw, output: out);
      } else {
        out.writeStream(raw);
      }
      final bytes = out.getBytes();
      if (bytes.length != h.uncompressedSize ||
          zip.getCrc32(bytes) != h.crc32) {
        throw const FormatException('ZIP CRC/size mismatch');
      }
      remaining -= bytes.length;
      yield ArchiveEntry(
        h.filename,
        bytes,
        archiveBytes: names.length == 1 ? _bytes.length : 0,
      );
    }
  }
}

final class _LimitedOutput extends zip.OutputMemoryStream {
  _LimitedOutput(this.cap) : super(size: cap < 1024 ? cap : 1024);
  final int cap;
  void _check(int count) {
    if (count < 0 || count > cap - length) {
      throw const FormatException('ZIP inflation limit');
    }
  }

  @override
  void writeByte(int value) {
    _check(1);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    _check(length ?? bytes.length);
    super.writeBytes(bytes, length: length);
  }

  @override
  void writeStream(zip.InputStream stream) {
    _check(stream.length);
    super.writeStream(stream);
  }

  @override
  void writeBackReference(int distance, int count) {
    _check(count);
    if (distance <= 0 || distance > length) {
      throw const FormatException('ZIP invalid back reference');
    }
    super.writeBackReference(distance, count);
  }
}
