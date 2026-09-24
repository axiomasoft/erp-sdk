import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'database.dart';

class GenConfig {
  const GenConfig({
    this.rows = 100000,
    this.seed = 42,
    this.orgs = 2,
    this.branches = 3,
  });

  /// Exact lines PER organization. Includes a second tenant, not a tiny fixture.
  final int rows, seed, orgs, branches;
  Map<String, Object> toJson() => {
    'rows_per_org': rows,
    'seed': seed,
    'orgs': orgs,
    'branches': branches,
  };
}

/// Money is integer throughout; a skewed integer mixture models small/large
/// transactions without ever converting financial values to double.
Future<Map<String, Object?>> generate(
  PerfDb db,
  GenConfig c, {
  bool append = false,
  bool checksum = true,
}) async {
  if (c.rows < 2 || c.rows.isOdd || c.orgs < 1 || c.branches < 2)
    throw ArgumentError('Even positive rows, orgs>=1, branches>=2 required');
  final rng = Random(c.seed);
  var entry = append
      ? await db.scalar('SELECT COALESCE(MAX(id),0) FROM fin_journal_entry')
      : 0;
  var line = append
      ? await db.scalar('SELECT COALESCE(MAX(id),0) FROM fin_journal_line')
      : 0;
  if (!append) {
    await db.initialize();
    await db.customStatement(
      'INSERT INTO ref_org VALUES ${[for (var i = 1; i <= c.orgs; i++) '($i)'].join(',')}',
    );
    await db.customStatement(
      'INSERT INTO ref_branch VALUES ${[for (var i = 1; i <= c.orgs; i++)
        for (var b = 1; b <= c.branches; b++) '($i,$b)'].join(',')}',
    );
    await db.customStatement(
      "INSERT INTO ref_account_group VALUES (1,'assets'),(2,'liabilities'),(3,'income'),(4,'expense'),(5,'equity')",
    );
    await db.customStatement(
      'INSERT INTO ref_account VALUES ${[for (var i = 1; i <= 200; i++) '($i,${1 + (i - 1) ~/ 40})'].join(',')}',
    );
  }
  int account() =>
      rng.nextInt(10) < 8 ? 1 + rng.nextInt(40) : 41 + rng.nextInt(160);
  for (var org = 1; org <= c.orgs; org++) {
    var remaining = c.rows;
    while (remaining > 0) {
      final entries = <String>[], lines = <String>[];
      for (var batch = 0; batch < 500 && remaining > 0; batch++) {
        entry++;
        final count = min(1 + rng.nextInt(3), remaining ~/ 2);
        final branch = 1 + rng.nextInt(c.branches);
        final day = DateTime.utc(2025)
            .add(Duration(days: rng.nextInt(365)))
            .toIso8601String()
            .substring(0, 10);
        entries.add("($entry,$org,$branch,'$day')");
        for (var p = 0; p < count; p++) {
          final amount =
              100 + rng.nextInt(rng.nextInt(10) < 8 ? 50000 : 5000000);
          lines.add("(${++line},$entry,${account()},'D',$amount)");
          lines.add("(${++line},$entry,${account()},'C',$amount)");
        }
        remaining -= count * 2;
      }
      await db.transaction(() async {
        await db.customStatement(
          'INSERT INTO fin_journal_entry VALUES ${entries.join(',')}',
        );
        await db.customStatement(
          'INSERT INTO fin_journal_line VALUES ${lines.join(',')}',
        );
      });
    }
  }
  if (!append) {
    await db.indexes();
    await db.customStatement(
      'INSERT INTO perf_meta VALUES (${db.p(1)},${db.p(2)})',
      ['config', jsonEncode(c.toJson())],
    );
  }
  if (!checksum) return {...c.toJson(), 'lines': line, 'entries': entry};
  final totals = (await db.rows(
    '''SELECT COUNT(*) AS lines, CAST(SUM(base_amount_minor) AS BIGINT) AS amount,
    CAST(SUM(account_id*id) AS BIGINT) AS weighted FROM fin_journal_line''',
  )).single;
  return {
    ...c.toJson(),
    ...totals,
    'entries': entry,
    'checksum_sha256': sha256
        .convert(utf8.encode(jsonEncode(totals)))
        .toString(),
  };
}
