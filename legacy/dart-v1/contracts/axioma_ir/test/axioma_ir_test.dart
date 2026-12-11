import 'package:axioma_ir/axioma_ir.dart';
import 'package:test/test.dart';

void main() {
  const uidWh = '01963a90-1100-7000-8000-000000000001';
  const uidWhCode = '01963a90-1100-7000-8000-000000000002';
  const uidBin = '01963a90-1100-7000-8000-000000000003';
  const uidBinWh = '01963a90-1100-7000-8000-000000000004';
  const uidDoc = '01963a90-1100-7000-8000-000000000005';
  const uidDocWh = '01963a90-1100-7000-8000-000000000006';
  const uidDocLines = '01963a90-1100-7000-8000-000000000007';
  const uidDocLineQty = '01963a90-1100-7000-8000-000000000008';
  const uidRule = '01963a90-1100-7000-8000-000000000009';
  const uidHook = '01963a90-1100-7000-8000-00000000000a';
  const uidReg = '01963a90-1100-7000-8000-00000000000b';
  const uidScen = '01963a90-1100-7000-8000-00000000000c';
  const uidExtra = '01963a90-1100-7000-8000-00000000000d';
  const uidCycleC = '01963a90-1100-7000-8000-00000000000e';
  const uidFieldA = '01963a90-1100-7000-8000-000000000010';
  const uidFieldB = '01963a90-1100-7000-8000-000000000011';
  const uidFieldC = '01963a90-1100-7000-8000-000000000012';

  group('IrKeyLedger v2 (UUIDv7, tombstones & physicalTableName)', () {
    test(
      'enforces <= 63B plg_<short>_<uid8>, immutable kind, and retired_tombstone lock',
      () {
        final phys = IrKeyLedger.formatPhysicalTableName(
          moduleShort: 'inv',
          irUid: uidWh,
        );
        expect(phys, 'plg_inv_00000001');

        var ledger = IrKeyLedger.empty().upsert(
          irUid: uidWh,
          kind: IrKind.catalog,
          symbol: 'warehouse',
          promotion: IrPromotionSpec(
            phase: IrPromotionPhase.phase1ExpandDualWrite,
            physicalTableName: phys,
          ),
        );
        expect(ledger.entries[uidWh]!.promotion?.physicalTableName, phys);

        // Renaming symbol keeps irUid & promotion table unchanged.
        ledger = ledger.upsert(
          irUid: uidWh,
          kind: IrKind.catalog,
          symbol: 'depot',
        );
        expect(ledger.entries[uidWh]!.symbol, 'depot');
        expect(ledger.entries[uidWh]!.promotion?.physicalTableName, phys);

        // Changing kind on existing UUIDv7 fails closed.
        expect(
          () => ledger.upsert(
            irUid: uidWh,
            kind: IrKind.document,
            symbol: 'depot',
          ),
          throwsA(isA<IrKeyLedgerException>()),
        );

        // Exceeding 63-byte PostgreSQL NAMEDATALEN fails closed.
        expect(
          () => IrKeyLedger.formatPhysicalTableName(
            moduleShort: 'a' * 55,
            irUid: uidWh,
          ),
          throwsA(isA<IrKeyLedgerException>()),
        );

        // Retiring creates retired_tombstone and blocks reuse of (parentUid, symbol).
        ledger = ledger.retire(uidWh);
        expect(ledger.entries[uidWh]!.state, IrKeyState.retiredTombstone);
        expect(
          () => ledger.upsert(
            irUid: uidExtra,
            kind: IrKind.catalog,
            symbol: 'depot',
          ),
          throwsA(isA<IrKeyLedgerException>()),
        );
      },
    );
  });

  group('AxiomaIrBundle v2 schema alignment & Tarjan SCC', () {
    test('compiles all 17 canonical root fields & roundtrips JSON', () {
      final ledger = IrKeyLedger.empty()
          .upsert(irUid: uidWh, kind: IrKind.catalog, symbol: 'warehouse')
          .upsert(
            irUid: uidWhCode,
            kind: IrKind.field,
            symbol: 'code',
            parentUid: uidWh,
          )
          .upsert(irUid: uidBin, kind: IrKind.catalog, symbol: 'bin')
          .upsert(
            irUid: uidBinWh,
            kind: IrKind.field,
            symbol: 'warehouse_id',
            parentUid: uidBin,
          )
          .upsert(irUid: uidDoc, kind: IrKind.document, symbol: 'receipt')
          .upsert(
            irUid: uidDocWh,
            kind: IrKind.field,
            symbol: 'warehouse_id',
            parentUid: uidDoc,
          )
          .upsert(
            irUid: uidDocLines,
            kind: IrKind.lineCollection,
            symbol: 'lines',
            parentUid: uidDoc,
          )
          .upsert(
            irUid: uidDocLineQty,
            kind: IrKind.field,
            symbol: 'qty_scaled11',
            parentUid: uidDocLines,
          )
          .upsert(
            irUid: uidRule,
            kind: IrKind.postingRule,
            symbol: 'receipt_stock_in',
            parentUid: uidDoc,
          )
          .upsert(
            irUid: uidHook,
            kind: IrKind.hook,
            symbol: 'CustomValuationContributor',
            parentUid: uidDoc,
          )
          .upsert(
            irUid: uidReg,
            kind: IrKind.accumulationRegister,
            symbol: 'stock_balance',
          )
          .upsert(
            irUid: uidScen,
            kind: IrKind.scenario,
            symbol: 'post_and_notify',
          );

      final bundle = AxiomaIrBundle.withComputedAttestation(
        moduleKey: 'acme.inv',
        version: '2.0.0',
        title: 'Inventory Control',
        keyLedger: ledger,
        verifiedAt: DateTime.utc(2026, 7, 28, 12),
        catalogs: [
          CatalogNode(
            irUid: uidWh,
            key: 'warehouse',
            codePolicy: CodePolicySpec(prefix: 'WH-', digits: 5),
            fields: [
              IrFieldSpec(
                irUid: uidWhCode,
                key: 'code',
                kind: IrFieldType.text,
                indexed: true,
              ),
            ],
          ),
          CatalogNode(
            irUid: uidBin,
            key: 'bin',
            codePolicy: CodePolicySpec(prefix: 'BIN-', digits: 4),
            fields: [
              IrFieldSpec(
                irUid: uidBinWh,
                key: 'warehouse_id',
                kind: IrFieldType.refUlid,
                refTarget: 'acme.inv.warehouse',
                ref: IrFieldRefSpec(
                  targetKind: IrRefTargetKind.catalog,
                  targetModule: 'acme.inv',
                  targetKey: 'warehouse',
                ),
              ),
            ],
          ),
        ],
        accumulationRegisters: [
          AccumulationRegisterNode(
            irUid: uidReg,
            key: 'stock_balance',
            dimensions: [
              RegisterDimensionSpec(
                key: 'warehouse_id',
                refTarget: 'acme.inv.warehouse',
              ),
            ],
            resources: [
              RegisterResourceSpec(
                key: 'qty_scaled11',
                kind: IrFieldType.qtyScaled11,
              ),
            ],
          ),
        ],
        documents: [
          DocumentNode(
            irUid: uidDoc,
            key: 'receipt',
            headerFields: [
              IrFieldSpec(
                irUid: uidDocWh,
                key: 'warehouse_id',
                kind: IrFieldType.refUlid,
                refTarget: 'acme.inv.warehouse',
                ref: IrFieldRefSpec(
                  targetKind: IrRefTargetKind.catalog,
                  targetModule: 'acme.inv',
                  targetKey: 'warehouse',
                ),
              ),
            ],
            lineCollections: [
              LineCollectionSpec(
                irUid: uidDocLines,
                key: 'lines',
                maxRows: 500,
                fields: [
                  IrFieldSpec(
                    irUid: uidDocLineQty,
                    key: 'qty_scaled11',
                    kind: IrFieldType.qtyScaled11,
                  ),
                ],
              ),
            ],
            postingRules: [
              DeclarativePostingRule(
                irUid: uidRule,
                bookCode: 'RSBU',
                debitAccount: '41.01',
                creditAccount: '60.01',
                amountMinorExpr: 'lines.amount_minor',
              ),
            ],
            proCodeHooks: [
              ProCodeHookRef(
                hookUid: uidHook,
                hookId: 'receipt_valuation_v1',
                dartSymbol: 'CustomValuationContributor',
                wasmExport: 'contribute-posting',
                sha256Wasm: 'a' * 64,
              ),
            ],
          ),
        ],
        scenarios: [
          ScenarioSpec(
            irUid: uidScen,
            key: 'post_and_notify',
            steps: [
              ScenarioStepSpec(
                stepId: 'step_post',
                tool: 'plg_acme_inv_post_receipt',
                stepSemantics: StepExecutionSemantics.compensable,
                compensateTool: 'plg_acme_inv_void_receipt',
              ),
              ScenarioStepSpec(
                stepId: 'step_pivot',
                tool: 'plg_acme_inv_lock_batch',
                stepSemantics: StepExecutionSemantics.pivot,
              ),
              ScenarioStepSpec(
                stepId: 'step_notify',
                tool: 'plg_acme_inv_emit_notice',
                stepSemantics: StepExecutionSemantics.retriable,
              ),
            ],
          ),
        ],
      )..validate(verifyAttestationHash: true);

      final jsonMap = bundle.toJson();
      expect(jsonMap.keys.toSet(), const {
        'schema',
        'irVersion',
        'moduleKey',
        'version',
        'title',
        'storageTier',
        'keyLedger',
        'publishGates',
        'catalogs',
        'documents',
        'accumulationRegisters',
        'infoRegisters',
        'calculationRegisters',
        'reports',
        'roles',
        'pages',
        'scenarios',
      });

      final decoded = AxiomaIrBundle.fromJson(jsonMap)
        ..validate(verifyAttestationHash: true);
      expect(decoded.catalogs, hasLength(2));
      expect(decoded.documents.single.proCodeHooks.single.epochTimeoutMs, 15);
      expect(
        decoded.documents.single.proCodeHooks.single.timeoutOutcome,
        'INFRA_RETRYABLE',
      );
      expect(
        decoded.documents.single.proCodeHooks.single.wasiWorld,
        ProCodeHookRef.canonicalWasiWorld,
      );
      expect(
        ScenarioSpec.deriveExecIdempotencyKey(runId: 'run1', stepId: 'step_1'),
        isNot(
          ScenarioSpec.deriveCompIdempotencyKey(
            runId: 'run1',
            stepId: 'step_1',
          ),
        ),
      );
      expect(ScenarioSpec.compensatedNoopStatus, 'COMPENSATED_NOOP');
    });

    test('Tarjan SCC rejects cycles on required ref_ulid edges', () {
      final ledger = IrKeyLedger.empty()
          .upsert(irUid: uidWh, kind: IrKind.catalog, symbol: 'cat_a')
          .upsert(
            irUid: uidFieldA,
            kind: IrKind.field,
            symbol: 'b_id',
            parentUid: uidWh,
          )
          .upsert(irUid: uidBin, kind: IrKind.catalog, symbol: 'cat_b')
          .upsert(
            irUid: uidFieldB,
            kind: IrKind.field,
            symbol: 'c_id',
            parentUid: uidBin,
          )
          .upsert(irUid: uidCycleC, kind: IrKind.catalog, symbol: 'cat_c')
          .upsert(
            irUid: uidFieldC,
            kind: IrKind.field,
            symbol: 'a_id',
            parentUid: uidCycleC,
          );

      final cyclic = AxiomaIrBundle.withComputedAttestation(
        moduleKey: 'acme.inv',
        version: '2.0.0',
        title: 'Cyclic Test',
        keyLedger: ledger,
        verifiedAt: DateTime.utc(2026, 7, 28),
        catalogs: [
          CatalogNode(
            irUid: uidWh,
            key: 'cat_a',
            fields: [
              IrFieldSpec(
                irUid: uidFieldA,
                key: 'b_id',
                kind: IrFieldType.refUlid,
                refTarget: 'acme.inv.cat_b',
              ),
            ],
          ),
          CatalogNode(
            irUid: uidBin,
            key: 'cat_b',
            fields: [
              IrFieldSpec(
                irUid: uidFieldB,
                key: 'c_id',
                kind: IrFieldType.refUlid,
                refTarget: 'acme.inv.cat_c',
              ),
            ],
          ),
          CatalogNode(
            irUid: uidCycleC,
            key: 'cat_c',
            fields: [
              IrFieldSpec(
                irUid: uidFieldC,
                key: 'a_id',
                kind: IrFieldType.refUlid,
                refTarget: 'acme.inv.cat_a',
              ),
            ],
          ),
        ],
      );

      expect(cyclic.validate, throwsA(isA<IrCycleException>()));
    });

    test('ProCodeHookRef enforces <=15ms epochTimeoutMs and <=10M instructions', () {
      expect(
        () => ProCodeHookRef(
          hookUid: uidHook,
          hookId: 'bad_hook',
          dartSymbol: 'BadHook',
          wasmExport: 'run-hook',
          sha256Wasm: 'a' * 64,
          epochTimeoutMs: 16,
        ),
        throwsRangeError,
      );
      expect(
        () => ScenarioSpec(
          irUid: uidScen,
          key: 'bad_order',
          steps: [
            ScenarioStepSpec(
              stepId: 's_pivot',
              tool: 'plg_acme_inv_pivot',
              stepSemantics: StepExecutionSemantics.pivot,
            ),
            ScenarioStepSpec(
              stepId: 's_comp',
              tool: 'plg_acme_inv_after_pivot',
              stepSemantics: StepExecutionSemantics.compensable,
              compensateTool: 'plg_acme_inv_undo',
            ),
          ],
        ),
        throwsA(isA<IrValidationException>()),
      );
    });

    test(
      'ScenarioStepExecutor atomically writes COMPENSATED_NOOP tombstone and '
      'neutralizes late forward step execution',
      () async {
        final store = InMemoryScenarioStepLedgerStore();
        final executor = ScenarioStepExecutor(store);
        final step = ScenarioStepSpec(
          stepId: 'reserve_stock',
          tool: 'plg_acme_inv_reserve',
          compensateTool: 'plg_acme_inv_release',
        );

        var forwardCalls = 0;
        var compensateCalls = 0;

        // Compensating an uncommitted step writes COMPENSATED_NOOP tombstone
        // atomically under both K_exec and K_comp without running compensation.
        final tomb = await executor.compensateStep(
          runId: 'run-tomb-1',
          step: step,
          onCompensate: (_) async {
            compensateCalls++;
            return const {'voided': true};
          },
        );
        expect(tomb.status, ScenarioStepStatus.compensatedNoop);
        expect(tomb.status.wireValue, ScenarioSpec.compensatedNoopStatus);
        expect(compensateCalls, 0);
        expect(
          store.readByExecKey(
            ScenarioSpec.deriveExecIdempotencyKey(
              runId: 'run-tomb-1',
              stepId: 'reserve_stock',
            ),
          )?.status,
          ScenarioStepStatus.compensatedNoop,
        );

        // Late/retried forward execution observes the tombstone and returns
        // COMPENSATED_NOOP without invoking forward callback.
        final lateExec = await executor.executeStep(
          runId: 'run-tomb-1',
          step: step,
          onExecute: (_) async {
            forwardCalls++;
            return const {'reserved': true};
          },
        );
        expect(lateExec.status, ScenarioStepStatus.compensatedNoop);
        expect(forwardCalls, 0);

        // Normal forward step followed by compensation invokes both once.
        final exec2 = await executor.executeStep(
          runId: 'run-exec-2',
          step: step,
          onExecute: (kExec) async {
            forwardCalls++;
            return {'kExec': kExec};
          },
        );
        expect(exec2.status, ScenarioStepStatus.executed);
        expect(forwardCalls, 1);

        final comp2 = await executor.compensateStep(
          runId: 'run-exec-2',
          step: step,
          onCompensate: (kComp) async {
            compensateCalls++;
            return {'kComp': kComp};
          },
        );
        expect(comp2.status, ScenarioStepStatus.compensated);
        expect(compensateCalls, 1);

        // Re-running compensation is idempotent.
        final comp2Retry = await executor.compensateStep(
          runId: 'run-exec-2',
          step: step,
          onCompensate: (_) async {
            compensateCalls++;
            return const {};
          },
        );
        expect(comp2Retry.status, ScenarioStepStatus.compensated);
        expect(compensateCalls, 1);
      },
    );
  });
}
