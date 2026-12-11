import 'package:axioma_ir/axioma_ir.dart';
import 'package:axioma_module_api/axioma_module_api.dart';
import 'package:test/test.dart';

const _whUid = '01963a90-1100-7000-8000-000000000001';
const _whCodeUid = '01963a90-1100-7000-8000-000000000002';
const _regUid = '01963a90-1100-7000-8000-000000000003';
const _docUid = '01963a90-1100-7000-8000-000000000004';
const _docWhUid = '01963a90-1100-7000-8000-000000000005';
const _itemsColUid = '01963a90-1100-7000-8000-000000000006';
const _itemsQtyUid = '01963a90-1100-7000-8000-000000000007';
const _feesColUid = '01963a90-1100-7000-8000-000000000008';
const _feesAmtUid = '01963a90-1100-7000-8000-000000000009';
const _ruleUid = '01963a90-1100-7000-8000-00000000000a';

final class _WarehouseCatalog extends CatalogDef {
  const _WarehouseCatalog();

  @override
  String get irUid => _whUid;

  @override
  String get key => 'warehouse';

  @override
  CodePolicySpec get codePolicy => CodePolicySpec(prefix: 'WH-', digits: 5);

  @override
  List<FieldDef> get fields => const [
    FieldDef(
      irUid: _whCodeUid,
      key: 'code',
      kind: IrFieldType.text,
      indexed: true,
    ),
  ];
}

final class _StockRegister extends AccumulationRegisterDef {
  const _StockRegister();

  @override
  String get irUid => _regUid;

  @override
  String get key => 'stock_balance';

  @override
  List<RegisterDimensionSpec> get dimensions => [
    RegisterDimensionSpec(
      key: 'warehouse_id',
      refTarget: 'acme.inv.warehouse',
    ),
  ];

  @override
  List<RegisterResourceSpec> get resources => [
    RegisterResourceSpec(key: 'qty_scaled11', kind: IrFieldType.qtyScaled11),
  ];
}

final class _ItemsLineCollection extends LineCollectionDef {
  const _ItemsLineCollection();

  @override
  String get irUid => _itemsColUid;

  @override
  String get key => 'items';

  @override
  int get maxRows => 500;

  @override
  List<FieldDef> get fields => const [
    FieldDef(
      irUid: _itemsQtyUid,
      key: 'qty_scaled11',
      kind: IrFieldType.qtyScaled11,
    ),
  ];
}

final class _FeesLineCollection extends LineCollectionDef {
  const _FeesLineCollection();

  @override
  String get irUid => _feesColUid;

  @override
  String get key => 'fees';

  @override
  int get maxRows => 50;

  @override
  List<FieldDef> get fields => const [
    FieldDef(
      irUid: _feesAmtUid,
      key: 'fee_minor',
      kind: IrFieldType.moneyMinor,
    ),
  ];
}

final class _ReceiptDoc extends DocumentDef {
  const _ReceiptDoc();

  @override
  String get irUid => _docUid;

  @override
  String get key => 'receipt';

  @override
  List<FieldDef> get headerFields => [
    FieldDef(
      irUid: _docWhUid,
      key: 'warehouse_id',
      kind: IrFieldType.refUlid,
      refTarget: 'acme.inv.warehouse',
      ref: IrFieldRefSpec(
        targetKind: IrRefTargetKind.catalog,
        targetModule: 'acme.inv',
        targetKey: 'warehouse',
      ),
    ),
  ];

  @override
  List<LineCollectionDef> get lineCollections => const [
    _ItemsLineCollection(),
    _FeesLineCollection(),
  ];

  @override
  List<DeclarativePostingRule> get postingRules => [
    DeclarativePostingRule(
      irUid: _ruleUid,
      bookCode: 'RSBU',
      debitAccount: '41.01',
      creditAccount: '60.01',
      amountMinorExpr: 'fees.fee_minor',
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
        registerUid: _regUid,
        action: 'credit',
        dimensions: {'warehouse_id': context.header['warehouse_id']},
        minorResources: {'qty_scaled11': 10 * mul},
      ),
    ];
  }
}

final class _SampleModule extends AxiomaModuleBuilder {
  const _SampleModule();

  @override
  String get moduleKey => 'acme.inv';

  @override
  String get version => '0.1.0';

  @override
  String get title => 'Acme Inventory';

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
    'AxiomaModuleBuilder preserves named LineCollectionSpecs without flattening '
    'and PostingContributor works',
    () async {
      const builder = _SampleModule();
      final bundle = builder.buildIrBundle(
        verifiedAt: DateTime.utc(2026, 7, 28, 12),
      );
      expect(bundle.catalogs, hasLength(1));
      expect(bundle.documents, hasLength(1));
      expect(bundle.accumulationRegisters, hasLength(1));
      expect(bundle.keyLedger.entries.keys, containsAll([_whUid, _itemsColUid, _feesColUid]));
      expect(
        bundle.keyLedger.entries[_itemsColUid]!.kind,
        IrKind.lineCollection,
      );
      expect(bundle.keyLedger.entries[_itemsColUid]!.parentUid, _docUid);

      final collections = bundle.documents.single.lineCollections;
      expect(collections, hasLength(2));
      expect(collections[0].key, 'items');
      expect(collections[0].maxRows, 500);
      expect(collections[0].fields.single.key, 'qty_scaled11');
      expect(collections[1].key, 'fees');
      expect(collections[1].maxRows, 50);
      expect(collections[1].fields.single.key, 'fee_minor');

      final contributor = _SampleContributor();
      final ctx = PostingContext(
        orgId: 'org-1',
        documentUid: _docUid,
        documentId: 'doc-1',
        header: const {'warehouse_id': 'wh-1'},
        lines: const [],
        postingInstantUtc: DateTime.utc(2026, 7, 28),
      );
      final prefetched = await contributor.prefetch(ctx);
      final entries = contributor.contribute(ctx, prefetched);
      expect(entries.single.minorResources['qty_scaled11'], 20);
    },
  );
}
