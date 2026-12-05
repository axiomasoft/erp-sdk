import 'package:axioma_ir/axioma_ir.dart';
import 'package:test/test.dart';

void main() {
  const ulidCatalogA = '01J0000000000000000000000A';
  const ulidCatalogB = '01J0000000000000000000000B';
  const ulidCatalogC = '01J0000000000000000000000C';
  const ulidReg = '01J0000000000000000000000R';
  const ulidDoc = '01J0000000000000000000000D';
  const ulidScen = '01J0000000000000000000000S';

  group('IrKeyLedger', () {
    test('enforces <= 63 bytes plg_<short>_<uid8> and immutable kind', () {
      var ledger = IrKeyLedger.empty().upsert(
        ulid: ulidCatalogA,
        moduleShort: 'inv',
        kind: IrKind.catalog,
        logicalName: 'Items',
      );
      expect(ledger.entries[ulidCatalogA]!.key, 'plg_inv_0000000a');

      // Renaming logicalName preserves stable physical key.
      ledger = ledger.upsert(
        ulid: ulidCatalogA,
        moduleShort: 'inv',
        kind: IrKind.catalog,
        logicalName: 'Products',
      );
      expect(ledger.entries[ulidCatalogA]!.key, 'plg_inv_0000000a');
      expect(ledger.entries[ulidCatalogA]!.logicalName, 'Products');

      // Changing kind on an existing ULID is rejected.
      expect(
        () => ledger.upsert(
          ulid: ulidCatalogA,
          moduleShort: 'inv',
          kind: IrKind.document,
          logicalName: 'Products',
        ),
        throwsA(isA<IrKeyLedgerException>()),
      );

      // Keys exceeding PostgreSQL 63-byte NAMEDATALEN fail closed.
      expect(
        () => IrKeyLedger.formatPhysicalKey(
          moduleShort: 'a' * 55,
          ulid: ulidCatalogA,
        ),
        throwsA(isA<IrKeyLedgerException>()),
      );
    });
  });

  group('AxiomaIrBundle & Tarjan cycle validation', () {
    test('accepts valid 9-primitive DAG and roundtrips JSON', () {
      final ledger = IrKeyLedger.empty()
          .upsert(
            ulid: ulidCatalogA,
            moduleShort: 'inv',
            kind: IrKind.catalog,
            logicalName: 'Warehouse',
          )
          .upsert(
            ulid: ulidCatalogB,
            moduleShort: 'inv',
            kind: IrKind.catalog,
            logicalName: 'Bin',
          )
          .upsert(
            ulid: ulidReg,
            moduleShort: 'inv',
            kind: IrKind.accumulationRegister,
            logicalName: 'Stock',
          )
          .upsert(
            ulid: ulidDoc,
            moduleShort: 'inv',
            kind: IrKind.document,
            logicalName: 'Receipt',
          )
          .upsert(
            ulid: ulidScen,
            moduleShort: 'inv',
            kind: IrKind.scenario,
            logicalName: 'PostAndNotify',
          );

      final bundle = AxiomaIrBundle(
        moduleId: 'com.acme.inv',
        moduleShort: 'inv',
        moduleVersion: '1.0.0',
        ledger: ledger,
        nodes: [
          CatalogNode(
            ulid: ulidCatalogA,
            logicalName: 'Warehouse',
            fields: [IrFieldSpec(name: 'code', type: IrFieldType.text)],
          ),
          CatalogNode(
            ulid: ulidCatalogB,
            logicalName: 'Bin',
            fields: [
              IrFieldSpec(
                name: 'warehouse_id',
                type: IrFieldType.ulidRef,
                refUlid: ulidCatalogA,
                requiredRef: true,
              ),
            ],
          ),
          AccumulationRegisterNode(
            ulid: ulidReg,
            logicalName: 'Stock',
            dimensions: [
              IrFieldSpec(
                name: 'warehouse_id',
                type: IrFieldType.ulidRef,
                refUlid: ulidCatalogA,
              ),
            ],
            resources: [
              IrFieldSpec(
                name: 'qty_minor',
                type: IrFieldType.decimalMinor,
                minorScale: 2,
              ),
            ],
          ),
          DocumentNode(
            ulid: ulidDoc,
            logicalName: 'Receipt',
            fields: [
              IrFieldSpec(
                name: 'warehouse_id',
                type: IrFieldType.ulidRef,
                refUlid: ulidCatalogA,
                requiredRef: true,
              ),
            ],
            postingRules: [
              DeclarativePostingRule(
                ruleId: 'credit_stock',
                targetRegisterUlid: ulidReg,
                action: PostingRuleAction.credit,
                dimensionBindings: const {
                  'warehouse_id': 'header.warehouse_id',
                },
                amountExpr: 'lines.qty_minor',
              ),
            ],
            proCodeHook: ProCodeHookRef(
              symbolName: 'CustomValuationContributor',
              libraryPath: 'lib/src/posting.dart',
              sha256Hex: 'a' * 64,
            ),
          ),
          ScenarioSpec(
            ulid: ulidScen,
            logicalName: 'PostAndNotify',
            steps: [
              ScenarioStepSpec(
                stepId: 'step_post',
                toolName: 'plg_acme__inv__post_receipt',
                stepSemantics: StepExecutionSemantics.compensating,
                executionIdempotencyKey: 'exec_1',
                compensationToolName: 'plg_acme__inv__void_receipt',
                compensationIdempotencyKey: 'comp_1',
              ),
            ],
          ),
        ],
        publishGates: PublishGates(
          testsPassed: true,
          analyzeClean: true,
          lintsClean: true,
          schemaParityVerified: true,
          attestation: PublishAttestation(
            signedBy: 'ci-key-1',
            signatureAlg: 'ed25519',
            signatureBase64: 'c2ln',
            artifactSha256: 'b' * 64,
            sbomSha256: 'c' * 64,
            signedAtUtc: DateTime.utc(2026, 7),
          ),
        ),
      )..validate();

      final decoded = AxiomaIrBundle.fromJson(bundle.toJson())..validate();
      expect(decoded.nodes, hasLength(5));
      expect(decoded.publishGates?.attestation?.signatureAlg, 'ed25519');
    });

    test('Tarjan SCC rejects cycles on required ref_ulid edges', () {
      final ledger = IrKeyLedger.empty()
          .upsert(
            ulid: ulidCatalogA,
            moduleShort: 'inv',
            kind: IrKind.catalog,
            logicalName: 'A',
          )
          .upsert(
            ulid: ulidCatalogB,
            moduleShort: 'inv',
            kind: IrKind.catalog,
            logicalName: 'B',
          )
          .upsert(
            ulid: ulidCatalogC,
            moduleShort: 'inv',
            kind: IrKind.catalog,
            logicalName: 'C',
          );

      final cyclic = AxiomaIrBundle(
        moduleId: 'com.acme.inv',
        moduleShort: 'inv',
        moduleVersion: '1.0.0',
        ledger: ledger,
        nodes: [
          CatalogNode(
            ulid: ulidCatalogA,
            logicalName: 'A',
            fields: [
              IrFieldSpec(
                name: 'b_id',
                type: IrFieldType.ulidRef,
                refUlid: ulidCatalogB,
                requiredRef: true,
              ),
            ],
          ),
          CatalogNode(
            ulid: ulidCatalogB,
            logicalName: 'B',
            fields: [
              IrFieldSpec(
                name: 'c_id',
                type: IrFieldType.ulidRef,
                refUlid: ulidCatalogC,
                requiredRef: true,
              ),
            ],
          ),
          CatalogNode(
            ulid: ulidCatalogC,
            logicalName: 'C',
            fields: [
              IrFieldSpec(
                name: 'a_id',
                type: IrFieldType.ulidRef,
                refUlid: ulidCatalogA,
                requiredRef: true,
              ),
            ],
          ),
        ],
      );

      expect(cyclic.validate, throwsA(isA<IrCycleException>()));
    });

    test('ScenarioStepSpec rejects matching K_exec and K_comp', () {
      expect(
        () => ScenarioStepSpec(
          stepId: 's1',
          toolName: 't1',
          stepSemantics: StepExecutionSemantics.compensating,
          executionIdempotencyKey: 'same',
          compensationToolName: 't2',
          compensationIdempotencyKey: 'same',
        ),
        throwsFormatException,
      );
    });
  });
}
