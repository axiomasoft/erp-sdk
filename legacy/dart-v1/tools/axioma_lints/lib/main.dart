import 'package:analysis_server_plugin/plugin.dart';
import 'package:analysis_server_plugin/registry.dart';
import 'package:axioma_lints/src/contracts_isolated.dart';
import 'package:axioma_lints/src/dep_matrix.dart';
import 'package:axioma_lints/src/no_autoincrement.dart';
import 'package:axioma_lints/src/no_direct_trina_grid.dart';
import 'package:axioma_lints/src/no_double_money.dart';
import 'package:axioma_lints/src/no_dynamic_public.dart';
import 'package:axioma_lints/src/no_flutter_in_domain.dart';
import 'package:axioma_lints/src/no_raw_sql.dart';
import 'package:axioma_lints/src/no_src_import.dart';
import 'package:axioma_lints/src/no_tax_literals.dart';
import 'package:axioma_lints/src/no_temporal_update.dart';

/// Entry point loaded by the native analysis server.
final plugin = _AxiomaPlugin();

class _AxiomaPlugin extends Plugin {
  @override
  String get name => 'axioma_lints';

  @override
  void register(PluginRegistry registry) {
    registry
      ..registerWarningRule(AxiomaNoDoubleMoney())
      ..registerWarningRule(AxiomaNoRawSql())
      ..registerWarningRule(AxiomaNoAutoincrement())
      ..registerWarningRule(AxiomaNoTemporalUpdate())
      ..registerWarningRule(AxiomaNoSrcImport())
      ..registerWarningRule(AxiomaNoTaxLiterals())
      ..registerWarningRule(AxiomaNoDynamicPublic())
      ..registerWarningRule(AxiomaContractsIsolated())
      ..registerWarningRule(AxiomaNoFlutterInDomain())
      ..registerWarningRule(AxiomaDepMatrix())
      ..registerWarningRule(AxiomaNoDirectTrinaGrid());
  }
}
