import 'package:axioma_ir/axioma_ir.dart';
import 'package:meta/meta.dart';

/// Typed field descriptor inside SDK 2.0 metadata builders mapped 1:1 to
/// [IrFieldSpec] (`axioma-ir-v2.schema.json`).
@immutable
final class FieldDef {
  /// Creates a field descriptor with an immutable UUIDv7 [irUid].
  const FieldDef({
    required this.irUid,
    required this.key,
    required this.kind,
    this.refTarget,
    this.ref,
    this.required = true,
    this.readOnly = false,
    this.indexed = false,
    this.isSensitive = false,
    this.defaultAxfExpr,
  });

  /// Stable field UUIDv7 tracked in [IrKeyLedger].
  final String irUid;

  /// Canonical snake_case key.
  final String key;

  /// Zero-float primitive type.
  final IrFieldType kind;

  /// Target FQN (`module.entity`) when `kind == IrFieldType.refUlid`.
  final String? refTarget;

  /// Structured foreign-key target specification.
  final IrFieldRefSpec? ref;

  /// Mandatory field flag.
  final bool required;

  /// Read-only field flag.
  final bool readOnly;

  /// Indexed column flag.
  final bool indexed;

  /// Sensitivity mask gate flag.
  final bool isSensitive;

  /// Optional bounded AXF default expression.
  final String? defaultAxfExpr;

  /// Converts to canonical [IrFieldSpec].
  IrFieldSpec toIrField() => IrFieldSpec(
    irUid: irUid,
    key: key,
    kind: kind,
    refTarget: refTarget,
    ref: ref,
    required: required,
    readOnly: readOnly,
    indexed: indexed,
    isSensitive: isSensitive,
    defaultAxfExpr: defaultAxfExpr,
  );
}

/// Abstract base contract for document tabular line collections preserved
/// intact as [LineCollectionSpec] in `DocumentNode.lineCollections`.
abstract base class LineCollectionDef {
  /// Creates a line collection definition.
  const LineCollectionDef();

  /// Stable UUIDv7 tracked in [IrKeyLedger].
  String get irUid;

  /// Line collection key (e.g. `lines`, `routes`).
  String get key;

  /// Maximum rows allowed per document (`1..100000`).
  int get maxRows => 1000;

  /// Collection fields.
  List<FieldDef> get fields;

  /// Converts this line collection into a canonical [LineCollectionSpec].
  LineCollectionSpec toIrSpec() => LineCollectionSpec(
    irUid: irUid,
    key: key,
    maxRows: maxRows,
    fields: [for (final f in fields) f.toIrField()],
  );
}

/// Abstract base contract for SDK 2.0 reference catalogs.
abstract base class CatalogDef {
  /// Creates a catalog definition.
  const CatalogDef();

  /// Stable catalog UUIDv7.
  String get irUid;

  /// Canonical catalog key.
  String get key;

  /// Temporal tracking mode (`none` vs `effectiveDated`).
  CatalogTemporalMode get temporalMode => CatalogTemporalMode.none;

  /// Hierarchy posture (`flat` vs `groups_and_items`).
  CatalogHierarchyMode get hierarchyMode => CatalogHierarchyMode.flat;

  /// Sequential code policy (`prefix` + `digits` 3..12).
  CodePolicySpec get codePolicy;

  /// Catalog fields (`minItems: 1`).
  List<FieldDef> get fields;

  /// Converts this catalog definition into a [CatalogNode].
  CatalogNode toIrNode() => CatalogNode(
    irUid: irUid,
    key: key,
    temporalMode: temporalMode,
    hierarchyMode: hierarchyMode,
    codePolicy: codePolicy,
    fields: [for (final f in fields) f.toIrField()],
  );
}

/// Abstract base contract for SDK 2.0 accumulation registers.
abstract base class AccumulationRegisterDef {
  /// Creates an accumulation register definition.
  const AccumulationRegisterDef();

  /// Stable register UUIDv7.
  String get irUid;

  /// Register key.
  String get key;

  /// Mode (`balances` vs `turnovers`).
  String get registerKind => 'balances';

  /// Closing snapshot granularity (`month`).
  String get checkpointGrain => 'month';

  /// Register reference dimensions.
  List<RegisterDimensionSpec> get dimensions;

  /// Aggregatable minor/scaled resources (`money_minor` / `qty_scaled11`).
  List<RegisterResourceSpec> get resources;

  /// Converts into [AccumulationRegisterNode].
  AccumulationRegisterNode toIrNode() => AccumulationRegisterNode(
    irUid: irUid,
    key: key,
    registerKind: registerKind,
    checkpointGrain: checkpointGrain,
    dimensions: dimensions,
    resources: resources,
  );
}

/// Abstract base contract for SDK 2.0 information registers.
abstract base class InfoRegisterDef {
  /// Creates an information register definition (`bitemporal` always true).
  const InfoRegisterDef();

  /// Stable register UUIDv7.
  String get irUid;

  /// Register key.
  String get key;

  /// Periodicity (`non_periodic`, `day`, `month`).
  String get periodicity => 'day';

  /// Lookup dimensions.
  List<RegisterDimensionSpec> get dimensions;

  /// Value fields.
  List<FieldDef> get fields;

  /// Converts into [InfoRegisterNode].
  InfoRegisterNode toIrNode() => InfoRegisterNode(
    irUid: irUid,
    key: key,
    periodicity: periodicity,
    dimensions: dimensions,
    fields: [for (final f in fields) f.toIrField()],
  );
}

/// Abstract base contract for SDK 2.0 calculation registers.
abstract base class CalculationRegisterDef {
  /// Creates a calculation register definition.
  const CalculationRegisterDef();

  /// Stable register UUIDv7.
  String get irUid;

  /// Register key.
  String get key;

  /// Predecessor calculation type keys that displace this register.
  List<String> get displacingCalcTypes => const [];

  /// Converts into [CalculationRegisterNode].
  CalculationRegisterNode toIrNode() => CalculationRegisterNode(
    irUid: irUid,
    key: key,
    displacingCalcTypes: displacingCalcTypes,
  );
}

/// Read-only posting snapshot supplied to [PostingContributor].
@immutable
final class PostingContext {
  /// Creates a posting invocation context.
  PostingContext({
    required this.orgId,
    required this.documentUid,
    required this.documentId,
    required Map<String, Object?> header,
    required List<Map<String, Object?>> lines,
    required this.postingInstantUtc,
  }) : header = Map.unmodifiable(header),
       lines = List.unmodifiable([
         for (final line in lines) Map<String, Object?>.unmodifiable(line),
       ]);

  /// Active tenant identifier.
  final String orgId;

  /// IR UUIDv7 of the document being posted.
  final String documentUid;

  /// Concrete document row id.
  final String documentId;

  /// Immutable header values.
  final Map<String, Object?> header;

  /// Immutable line rows.
  final List<Map<String, Object?>> lines;

  /// Authoritative UTC posting timestamp.
  final DateTime postingInstantUtc;
}

/// Single deterministic movement emitted by a [PostingContributor].
@immutable
final class PostingEntry {
  /// Creates a posting entry bound to a register UUIDv7.
  PostingEntry({
    required this.registerUid,
    required this.action,
    required Map<String, Object?> dimensions,
    required Map<String, int> minorResources,
  }) : dimensions = Map.unmodifiable(dimensions),
       minorResources = Map.unmodifiable(minorResources);

  /// Target register node UUIDv7.
  final String registerUid;

  /// Movement action (`credit`, `debit`, `record`).
  final String action;

  /// Dimension key-value pairs.
  final Map<String, Object?> dimensions;

  /// Minor-unit integer resource delta values.
  final Map<String, int> minorResources;
}

/// Two-phase posting escape hatch prohibiting ad-hoc I/O during [contribute].
abstract interface class PostingContributor {
  /// Batch prefetch phase returning read-only snapshot data needed by
  /// [contribute].
  Future<Map<String, Object?>> prefetch(PostingContext context);

  /// Pure synchronous movement computation without DB/network side effects.
  List<PostingEntry> contribute(
    PostingContext context,
    Map<String, Object?> prefetched,
  );
}

/// Abstract base contract for SDK 2.0 transactional documents.
abstract base class DocumentDef {
  /// Creates a document definition.
  const DocumentDef();

  /// Stable document UUIDv7.
  String get irUid;

  /// Document key.
  String get key;

  /// Numerator cadence (`late_bound_gapless_year | late_bound_gapless_month`).
  String get numeratorPolicy => 'late_bound_gapless_year';

  /// Header fields.
  List<FieldDef> get headerFields;

  /// Named tabular line collections.
  List<LineCollectionDef> get lineCollections => const [];

  /// Declarative posting rules.
  List<DeclarativePostingRule> get postingRules => const [];

  /// WASI 0.2 sandboxed posting hooks.
  List<ProCodeHookRef> get proCodeHooks => const [];

  /// Typst print form templates.
  List<PrintTemplateSpec> get printTemplates => const [];

  /// Converts into canonical [DocumentNode] while preserving named
  /// [LineCollectionSpec] structures cleanly without flattening.
  DocumentNode toIrNode() => DocumentNode(
    irUid: irUid,
    key: key,
    numeratorPolicy: numeratorPolicy,
    headerFields: [for (final f in headerFields) f.toIrField()],
    lineCollections: [for (final col in lineCollections) col.toIrSpec()],
    postingRules: postingRules,
    proCodeHooks: proCodeHooks,
    printTemplates: printTemplates,
  );
}

/// Abstract base contract for UI page declarations (`$defs.axfPageSpec`).
abstract base class PageDef {
  /// Creates a page definition.
  const PageDef();

  /// Stable page UUIDv7.
  String get irUid;

  /// Route path (`^/[a-z0-9_/-]+$`).
  String get route;

  /// Layout (`list | detailSplit | dashboard`).
  String get layout => 'list';

  /// Max 2D composition depth (`1..2`).
  int get maxNestingDepth => 2;

  /// Max primary action count (`0..1`).
  int get primaryActionCount => 1;

  /// Declared slots.
  List<String> get slots => const ['#ext_fields'];

  /// Visibility expressions keyed by rule id.
  Map<String, String> get visibleRules => const {};

  /// Converts into [PageNode].
  PageNode toIrNode() => PageNode(
    irUid: irUid,
    route: route,
    layout: layout,
    maxNestingDepth: maxNestingDepth,
    primaryActionCount: primaryActionCount,
    slots: slots,
    visibleRules: visibleRules,
  );
}

/// Immutable action descriptor produced by [ActionBuilder].
@immutable
final class ModuleActionSpec {
  /// Creates an action spec compatible with MCP descriptor synthesis.
  ModuleActionSpec({
    required this.name,
    required this.permission,
    required this.tier,
    required Map<String, Object?> inputSchema,
    this.aiForbidden = false,
    this.requiresConfirmation = false,
  }) : inputSchema = Map.unmodifiable(inputSchema);

  /// Canonical action identifier (`verb_object` or namespaced action).
  final String name;

  /// Required RBAC/ABAC permission key.
  final String permission;

  /// Side-effect classification (`read`, `draft`, `write`, `irreversible`).
  final String tier;

  /// Strict JSON Schema for action inputs.
  final Map<String, Object?> inputSchema;

  /// True for privileged ops forbidden to autonomous AI invocation.
  final bool aiForbidden;

  /// True when confirmation token binding is required.
  final bool requiresConfirmation;
}

/// Builder helper for assembling [ModuleActionSpec] cleanly in SDK 2.0.
// ignore: one_member_abstracts
abstract base class ActionBuilder {
  /// Creates an action builder.
  const ActionBuilder();

  /// Builds a validated [ModuleActionSpec].
  ModuleActionSpec buildAction();
}

/// Abstract base class for SDK 2.0 declarative module compilation into
/// `axioma-ir-v2.schema.json`-compliant [AxiomaIrBundle].
abstract base class AxiomaModuleBuilder {
  /// Creates a module builder.
  const AxiomaModuleBuilder();

  /// Canonical module key (`^[a-z][a-z0-9_.]*[a-z0-9]$`, e.g. `acme.fleet`).
  String get moduleKey;

  /// Semantic version (`x.y.z`).
  String get version;

  /// Human-readable module title.
  String get title;

  /// Physical storage posture (`zero_ddl_cst` default).
  StorageTier get storageTier => StorageTier.zeroDdlCst;

  /// Declared catalogs.
  List<CatalogDef> get catalogs => const [];

  /// Declared documents.
  List<DocumentDef> get documents => const [];

  /// Declared accumulation registers.
  List<AccumulationRegisterDef> get accumulationRegisters => const [];

  /// Declared information registers.
  List<InfoRegisterDef> get infoRegisters => const [];

  /// Declared calculation registers.
  List<CalculationRegisterDef> get calculationRegisters => const [];

  /// Declared analytical reports.
  List<ReportNode> get reports => const [];

  /// Declared roles.
  List<RoleNode> get roles => const [];

  /// Declared UI pages.
  List<PageDef> get pages => const [];

  /// Declared multi-step scenarios.
  List<ScenarioSpec> get scenarios => const [];

  /// Declared module actions.
  List<ActionBuilder> get actions => const [];

  /// Builds, closes [IrKeyLedger] over all entities/fields/collections/rules/
  /// hooks, computes cryptographic `bundleAstSha256`, and validates the
  /// canonical [AxiomaIrBundle].
  AxiomaIrBundle buildIrBundle({
    DateTime? verifiedAt,
    String verifierId = 'axioma_ir_gate_v2',
    String? signatureEd25519,
  }) {
    var ledger = IrKeyLedger.empty();

    void registerFields(List<IrFieldSpec> fields, String parentUid) {
      for (final f in fields) {
        ledger = ledger.upsert(
          irUid: f.irUid,
          kind: IrKind.field,
          symbol: f.key,
          parentUid: parentUid,
        );
      }
    }

    final catalogNodes = <CatalogNode>[];
    for (final c in catalogs) {
      final node = c.toIrNode();
      catalogNodes.add(node);
      ledger = ledger.upsert(
        irUid: node.irUid,
        kind: IrKind.catalog,
        symbol: node.symbol,
      );
      registerFields(node.fields, node.irUid);
    }

    final documentNodes = <DocumentNode>[];
    for (final d in documents) {
      final node = d.toIrNode();
      documentNodes.add(node);
      ledger = ledger.upsert(
        irUid: node.irUid,
        kind: IrKind.document,
        symbol: node.symbol,
      );
      registerFields(node.headerFields, node.irUid);
      for (final lc in node.lineCollections) {
        ledger = ledger.upsert(
          irUid: lc.irUid,
          kind: IrKind.lineCollection,
          symbol: lc.key,
          parentUid: node.irUid,
        );
        registerFields(lc.fields, lc.irUid);
      }
      for (var i = 0; i < node.postingRules.length; i++) {
        final rule = node.postingRules[i];
        ledger = ledger.upsert(
          irUid: rule.irUid,
          kind: IrKind.postingRule,
          symbol: 'rule_${i + 1}_${rule.bookCode}',
          parentUid: node.irUid,
        );
      }
      for (final hook in node.proCodeHooks) {
        ledger = ledger.upsert(
          irUid: hook.hookUid,
          kind: IrKind.hook,
          symbol: hook.dartSymbol,
          parentUid: node.irUid,
        );
      }
    }

    final accumNodes = <AccumulationRegisterNode>[
      for (final r in accumulationRegisters) r.toIrNode(),
    ];
    for (final node in accumNodes) {
      ledger = ledger.upsert(
        irUid: node.irUid,
        kind: IrKind.accumulationRegister,
        symbol: node.symbol,
      );
    }

    final infoNodes = <InfoRegisterNode>[
      for (final r in infoRegisters) r.toIrNode(),
    ];
    for (final node in infoNodes) {
      ledger = ledger.upsert(
        irUid: node.irUid,
        kind: IrKind.infoRegister,
        symbol: node.symbol,
      );
      registerFields(node.fields, node.irUid);
    }

    final calcNodes = <CalculationRegisterNode>[
      for (final r in calculationRegisters) r.toIrNode(),
    ];
    for (final node in calcNodes) {
      ledger = ledger.upsert(
        irUid: node.irUid,
        kind: IrKind.calculationRegister,
        symbol: node.symbol,
      );
    }

    for (final rep in reports) {
      ledger = ledger.upsert(
        irUid: rep.irUid,
        kind: IrKind.report,
        symbol: rep.symbol,
      );
    }
    for (final role in roles) {
      ledger = ledger.upsert(
        irUid: role.irUid,
        kind: IrKind.role,
        symbol: role.symbol,
      );
    }

    final pageNodes = <PageNode>[for (final p in pages) p.toIrNode()];
    for (final node in pageNodes) {
      ledger = ledger.upsert(
        irUid: node.irUid,
        kind: IrKind.page,
        symbol: node.symbol,
      );
    }

    for (final scen in scenarios) {
      ledger = ledger.upsert(
        irUid: scen.irUid,
        kind: IrKind.scenario,
        symbol: scen.symbol,
      );
    }

    final bundle = AxiomaIrBundle.withComputedAttestation(
      moduleKey: moduleKey,
      version: version,
      title: title,
      storageTier: storageTier,
      keyLedger: ledger,
      verifiedAt: verifiedAt ?? DateTime.now().toUtc(),
      verifierId: verifierId,
      signatureEd25519: signatureEd25519,
      catalogs: catalogNodes,
      documents: documentNodes,
      accumulationRegisters: accumNodes,
      infoRegisters: infoNodes,
      calculationRegisters: calcNodes,
      reports: reports,
      roles: roles,
      pages: pageNodes,
      scenarios: scenarios,
    )..validate(verifyAttestationHash: true);
    return bundle;
  }
}
