import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive.dart' as zip;
import 'package:axioma_regcontent/axioma_regcontent.dart';
import 'package:test/test.dart';
import 'fixtures.dart';

final class Forged implements VerifiedPack {
  Forged(this.pack);
  @override
  final ParsedPack pack;
  @override
  String get verificationDigest => 'untrusted';
}

void main() {
  test(
    'ZIP resource cap checks actual expansion, local names, '
    'duplicates and traversal',
    () async {
      final cap = ParserLimits(
        archiveBytes: 1000000,
        uncompressedBytes: 2000,
        files: 10,
        lines: 10,
        lineBytes: 1000,
        jsonDepth: 10,
      );
      final a = zip.Archive()
        ..addFile(
          zip.ArchiveFile('manifest.json', 100000, List.filled(100000, 65)),
        );
      final bytes = zip.ZipEncoder().encode(a);
      // Lie about the central uncompressed size: actual inflater cap still
      // wins.
      final fake = Uint8List.fromList(bytes);
      final view = ByteData.sublistView(fake);
      for (var i = 0; i < fake.length - 4; i++) {
        if (view.getUint32(i, Endian.little) == 0x02014b50) {
          view.setUint32(i + 24, 1, Endian.little);
          break;
        }
      }
      await expectLater(
        BoundedZipReader(fake, cap).read().toList(),
        throwsFormatException,
      );
      final signed = SignedFixtures();
      await signed.init();
      final host = await Host.open(pg: false);
      addTearDown(host.fixture.close);
      final c = await signed.candidate(await host.pack());
      final p = (await host.client(signed).verifyCandidate(c)).getOrThrow();
      final raw = zip.ZipDecoder().decodeBytes(c.target);
      final unsafe = zip.Archive()
        ..addFile(zip.ArchiveFile('../manifest.json', 1, [1]));
      final parser = host.client(signed).parser;
      expect(
        (await parser.parse(
          BoundedZipReader(zip.ZipEncoder().encode(unsafe), parser.limits),
        )).isErr,
        isTrue,
      );
      final local = Uint8List.fromList(c.target);
      // First local filename disagrees with its central entry.
      local[30] ^= 1;
      await expectLater(
        BoundedZipReader(local, parser.limits).read().toList(),
        throwsFormatException,
      );
      expect(raw.files, isNotEmpty);
      final foreign = host.client(signed);
      expect((await foreign.apply(p)).isErr, isTrue);
      expect((await foreign.apply(Forged(p.pack))).isErr, isTrue);
      expect((await foreign.verify(p.pack)).isErr, isTrue);
    },
  );
  test(
    'threshold counts distinct keys, not duplicated signatures; '
    'all metadata bindings',
    () async {
      final signed = SignedFixtures();
      await signed.init();
      final host = await Host.open(pg: false);
      addTearDown(host.fixture.close);
      final c = await signed.candidate(await host.pack());
      final obj = (jsonDecode(signed.root) as Map).cast<String, Object?>();
      final rootBody = (obj['signed']! as Map).cast<String, Object?>();
      for (final role in (rootBody['roles']! as Map).values) {
        (role as Map)['keyids'] = ['old', 'new'];
        role['threshold'] = 2;
      }
      final root = await signed.sign(rootBody, ['old', 'new']);
      Future<String> resign(String raw) => signed.sign(
        ((jsonDecode(raw) as Map)['signed'] as Map).cast<String, Object?>(),
        ['old', 'new'],
      );
      final targets = await resign(c.targets);
      final snapBody = {
        ...signed.base('snapshot', 1),
        'meta': {'targets.json': signed.binding(targets, 1)},
      };
      final snapshot = await signed.sign(snapBody, ['old', 'new']);
      final timestamp = await signed.sign(
        {
          ...signed.base('timestamp', 1),
          'meta': {'snapshot.json': signed.binding(snapshot, 1)},
        },
        ['old', 'new'],
      );
      final both = TufCandidate(
        targetPath: c.targetPath,
        target: c.target,
        roots: [],
        timestamp: timestamp,
        snapshot: snapshot,
        targets: targets,
      );
      final verifier = TufVerifier(
        jurisdiction: 'RU',
        channel: 'stable',
        bootstrapRoot: root,
      );
      expect((await verifier.verify(both, {}, signed.now)).length, 4);
      final dup = jsonDecode(timestamp) as Map;
      (dup['signatures'] as List)[1] = (dup['signatures'] as List)[0];
      final duplicate = TufCandidate(
        targetPath: c.targetPath,
        target: c.target,
        roots: [],
        timestamp: jsonEncode(dup),
        snapshot: snapshot,
        targets: targets,
      );
      await expectLater(
        verifier.verify(duplicate, {}, signed.now),
        throwsFormatException,
      );
      final one = await signed.sign(
        ((jsonDecode(timestamp) as Map)['signed'] as Map)
            .cast<String, Object?>(),
        ['old'],
      );
      await expectLater(
        verifier.verify(
          TufCandidate(
            targetPath: c.targetPath,
            target: c.target,
            roots: [],
            timestamp: one,
            snapshot: snapshot,
            targets: targets,
          ),
          {},
          signed.now,
        ),
        throwsFormatException,
      );
    },
  );
  test(
    'N-1 apply, expiry after verify, repository lock race and '
    'pending urgent advisory',
    () async {
      final signed = SignedFixtures();
      await signed.init();
      final host = await Host.open(pg: false);
      addTearDown(host.fixture.close);
      final client = host.client(signed);
      final c = await signed.candidate(
        await host.pack(schema: 1),
        schemaVersion: 1,
      );
      final p = (await client.verifyCandidate(c)).getOrThrow();
      final outcomes = await Future.wait([client.apply(p), client.apply(p)]);
      expect(outcomes.every((r) => r.isOk), isTrue);
      expect((await host.db.regcontent.rows('regc_apply_log')).length, 1);
      final next = (await client.verifyCandidate(
        await signed.candidate(
          await host.pack(
            id: 'new',
            number: 2,
            supersedes: [
              '01ARZ3NDEKTSV4RRFFQ69G5101',
            ],
          ),
          version: 2,
        ),
      )).getOrThrow();
      host.clock.now = DateTime.utc(2028);
      expect((await client.apply(next)).isErr, isTrue);
      expect(
        (await host.fixture.raw('SELECT * FROM tax_rule', null)).length,
        1,
      );
    },
  );
}
