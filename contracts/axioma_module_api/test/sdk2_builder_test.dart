import 'package:axioma_ir/axioma_ir.dart';
import 'package:axioma_module_api/axioma_module_api.dart';
import 'package:test/test.dart';

const _whUlid = '01J0000000000000000000000W';
const _regUlid = '01J0000000000000000000000R';
const _docUlid = '01J0000000000000000000000D';

final class _WarehouseCatalog extends CatalogDef {
  const _WarehouseCatalog();

  @override
  String get ulid => _whUlid;

  @override
  String get logicalName => 'Warehouse';

  @override
  List<FieldDef> get fields => const [
    FieldDef(name: 'code', type: IrFieldType.text),
  ];
}

final class _StockRegister extends AccumulationRegisterDef {
  const _StockRegister();

  @override
  String get ulid => _regUlid;

  @override
  String get logicalName => 'Stock';

  @override
  List<FieldDef> get dimensions => const [
    FieldDef(
      name: 'warehouse_id',
      type: IrFieldType.ulidRef,
      refUlid: _whUlid,
      requiredRef: true,
    ),
  ];

  @override
  List<FieldDef> get resources => const [
    FieldDef(name: 'qty_minor', type: IrFieldType.decimalMinor, minorScale: 2),
  ];
}

final class _ReceiptDoc extends DocumentDef {
  const _ReceiptDoc();

  @override
  String get ulid => _docUlid;

  @override
  String get logicalName => 'Receipt';

  @override
  List<FieldDef> get fields => const [
    FieldDef(
      name: 'warehouse_id',
      type: IrFieldType.ulidRef,
      refUlid: _whUlid,
      requiredRef: true,
    ),
  ];

  @override
  List<DeclarativePostingRule> get postingRules => [
    DeclarativePostingRule(
      ruleId: 'post_stock',
      targetRegisterUlid: _regUlid,
      action: PostingRuleAction.credit,
      dimensionBindings: const {'warehouse_id': 'header.warehouse_id'},
      amountExpr: 'lines.qty_minor',
    ),
  ];
}

final class _SampleContributor implements PostingContributor {
  @override
  Future<Map<String, Object?>> prefetch(PostingContext context) async => {
    'multiplier': 2,
  };

  @override
  List<PostingEntry> contribute(
    PostingContext context,
    Map<String, Object?> prefetched,
  ) {
    final mul = prefetched['multiplier']! as int;
    return [
      PostingEntry(
        registerUlid: _regUlid,
        action: PostingRuleAction.credit,
        dimensions: {'warehouse_id': context.header['warehouse_id']},
        minorResources: {'qty_minor': 10 * mul},
      ),
    ];
  }
}

final class _SampleModule extends AxiomaModuleBuilder {
  const _SampleModule();

  @override
  String get moduleId => 'com.acme.inv';

  @override
  String get moduleShort => 'inv';

  @override
  String get moduleVersion => '0.1.0';

  @override
  List<CatalogDef> get catalogs => const [_WarehouseCatalog()];

  @override
  List<AccumulationRegisterDef> get accumulationRegisters => const [
    _StockRegister(),
  ];

  @override
  List<DocumentDef> get documents => const [_ReceiptDoc()];
}

void main() {
  test(
    'AxiomaModuleBuilder compiles valid AxiomaIR bundle and PostingContributor '
    'works',
    () async {
      const builder = _SampleModule();
      final bundle = builder.buildIrBundle();
      expect(bundle.nodes, hasLength(3));
      expect(bundle.ledger.entries[_whUlid]?.key, startsWith('plg_inv_'));

      final contributor = _SampleContributor();
      final ctx = PostingContext(
        orgId: 'org-1',
        documentUlid: _docUlid,
        documentId: 'doc-1',
        header: const {'warehouse_id': 'wh-1'},
        lines: const [],
        postingInstantUtc: DateTime.utc(2026, 7, 28),
      );
      final prefetched = await contributor.prefetch(ctx);
      final entries = contributor.contribute(ctx, prefetched);
      expect(entries.single.minorResources['qty_minor'], 20);
    },
  );
}
