import 'dart:io';

import 'package:axioma_agentools/axioma_agentools.dart';
import 'package:axioma_authz/axioma_authz.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_finance/axioma_finance.dart';
import 'package:axioma_fiscal/axioma_fiscal.dart';
import 'package:axioma_receipt/axioma_receipt.dart';
import 'package:axioma_regcontent/axioma_regcontent.dart';
import 'package:axioma_sync/axioma_sync.dart';
import 'package:axioma_tax/axioma_tax.dart';

/// Installs the full SDK profile into the two disposable export databases.
Future<void> main(List<String> args) async {
  final [sqlitePath, databaseName] = args;
  final env = Platform.environment;
  if (!RegExp(r'^axioma_schema_[0-9a-f]{32}$').hasMatch(databaseName)) {
    throw ArgumentError('Expected a fresh schema export database');
  }
  final connections = [
    SqliteFileConnection(sqlitePath),
    PostgresConnection(
      host: '127.0.0.1',
      port: int.parse(env['PGPORT']!),
      database: databaseName,
      username: env['PGUSER']!,
      password: env['PGPASSWORD']!,
      requireTls: false,
      manageSchema: true,
      runtimeRole: '${databaseName}_runtime',
    ),
  ];
  for (final connection in connections) {
    final db = await AxiomaDatabase.compose(
      connection: connection,
      modules: [
        RefTaxSchemaModule(),
        CoreSchemaModule(),
        DocSchemaModule(),
        SysSchemaModule(),
        ExtSchemaModule(),
        ImpSchemaModule(),
        RptSchemaModule(),
        CommandSchemaModule(),
        RuntimeAuthoritySchemaModule(),
        const ModeMigrationSchemaModule(),
        const CstSchemaModule(),
        TaxSchemaModule(),
        FinSchemaModule(),
        AuthzSchemaModule(),
        RegcSchemaModule(),
        SyncSchemaModule(),
        FiscalSchemaModule(),
        ReceiptSchemaModule(),
        const AgtSchemaModule(),
        const PlgEpochSchemaModule(),
      ],
    );
    await db.close();
  }
}
