import 'package:axioma_ir/axioma_ir.dart';
import 'package:meta/meta.dart';

/// Typed field descriptor inside SDK 2.0 metadata builders.
@immutable
final class FieldDef {
  /// Creates a field descriptor mapped to [IrFieldSpec].
  const FieldDef({
    required this.name,
    required this.type,
    this.nullable = false,
    this.refUlid,
    this.requiredRef = false,
    this.minorScale,
  });

  /// Field name.
  final String name;

  /// Primitive storage type.
  final IrFieldType type;

  /// Nullability flag.
  final bool nullable;

  /// Optional target IR node ULID.
  final String? refUlid;

  /// True when edge joins the acyclic DAG check.
  final bool requiredRef;

  /// Optional scale for [IrFieldType.decimalMinor].
  final int? minorScale;

  /// Converts to canonical [IrFieldSpec].
  IrFieldSpec toIrField() => IrFieldSpec(
    name: name,
    type: type,
    nullable: nullable,
    refUlid: refUlid,
    requiredRef: requiredRef,
    minorScale: minorScale,
  );
}

/// Abstract base contract for document tabular line collections.
abstract base class LineCollectionDef {
  /// Creates a line collection definition.
  const LineCollectionDef();

  /// Collection field name.
  String get name;

  /// Line fields.
  List<FieldDef> get fields;
}

/// Abstract base contract for SDK 2.0 reference catalogs.
abstract base class CatalogDef {
  /// Creates a catalog definition.
  const CatalogDef();

  /// Stable node ULID.
  String get ulid;

  /// Developer-facing name.
  String get logicalName;

  /// Hierarchical parent-child structure flag.
  bool get hierarchical => false;

  /// Catalog fields.
  List<FieldDef> get fields;

  /// Converts this catalog definition into a [CatalogNode].
  CatalogNode toIrNode() => CatalogNode(
    ulid: ulid,
    logicalName: logicalName,
    hierarchical: hierarchical,
    fields: [for (final f in fields) f.toIrField()],
  );
}

/// Abstract base contract for SDK 2.0 accumulation registers.
abstract base class AccumulationRegisterDef {
  /// Creates an accumulation register definition.
  const AccumulationRegisterDef();

  /// Stable node ULID.
  String get ulid;

  /// Logical register name.
  String get logicalName;

  /// Balance + turnover vs turnover-only mode.
  bool get balanceSupporting => true;

  /// Register dimensions.
  List<FieldDef> get dimensions;

  /// Aggregatable numeric resources.
  List<FieldDef> get resources;

  /// Converts into [AccumulationRegisterNode].
  AccumulationRegisterNode toIrNode() => AccumulationRegisterNode(
    ulid: ulid,
    logicalName: logicalName,
    balanceSupporting: balanceSupporting,
    dimensions: [for (final d in dimensions) d.toIrField()],
    resources: [for (final r in resources) r.toIrField()],
  );
}

/// Abstract base contract for SDK 2.0 information registers.
abstract base class InfoRegisterDef {
  /// Creates an information register definition.
  const InfoRegisterDef();

  /// Stable node ULID.
  String get ulid;

  /// Logical register name.
  String get logicalName;

  /// Periodic time-sliced vs non-periodic.
  bool get periodic => true;

  /// Dimensions.
  List<FieldDef> get dimensions;

  /// Values.
  List<FieldDef> get resources;

  /// Converts into [InfoRegisterNode].
  InfoRegisterNode toIrNode() => InfoRegisterNode(
    ulid: ulid,
    logicalName: logicalName,
    periodic: periodic,
    dimensions: [for (final d in dimensions) d.toIrField()],
    resources: [for (final r in resources) r.toIrField()],
  );
}

/// Abstract base contract for SDK 2.0 calculation registers.
abstract base class CalculationRegisterDef {
  /// Creates a calculation register definition.
  const CalculationRegisterDef();

  /// Stable node ULID.
  String get ulid;

  /// Logical name.
  String get logicalName;

  /// Period granularity (`month`, `day`, `shift`).
  String get schedulePeriod => 'month';

  /// Dimensions.
  List<FieldDef> get dimensions;

  /// Computed minor-unit resources.
  List<FieldDef> get resources;

  /// Converts into [CalculationRegisterNode].
  CalculationRegisterNode toIrNode() => CalculationRegisterNode(
    ulid: ulid,
    logicalName: logicalName,
    schedulePeriod: schedulePeriod,
    dimensions: [for (final d in dimensions) d.toIrField()],
    resources: [for (final r in resources) r.toIrField()],
  );
}

/// Read-only posting snapshot supplied to [PostingContributor].
@immutable
final class PostingContext {
  /// Creates a posting invocation context.
  PostingContext({
    required this.orgId,
    required this.documentUlid,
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

  /// IR ULID of the document being posted.
  final String documentUlid;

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
  /// Creates a posting entry bound to a register ULID.
  PostingEntry({
    required this.registerUlid,
    required this.action,
    required Map<String, Object?> dimensions,
    required Map<String, int> minorResources,
  }) : dimensions = Map.unmodifiable(dimensions),
       minorResources = Map.unmodifiable(minorResources);

  /// Target register node ULID.
  final String registerUlid;

  /// Movement action (`credit`, `debit`, `record`).
  final PostingRuleAction action;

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

  /// Stable node ULID.
  String get ulid;

  /// Developer-facing document name.
  String get logicalName;

  /// Header fields.
  List<FieldDef> get fields;

  /// Optional line collection definitions.
  List<LineCollectionDef> get lineCollections => const [];

  /// Declarative posting rules.
  List<DeclarativePostingRule> get postingRules => const [];

  /// Optional signed pro-code escape-hatch contributor reference.
  ProCodeHookRef? get proCodeHook => null;

  /// Converts into canonical [DocumentNode].
  DocumentNode toIrNode() => DocumentNode(
    ulid: ulid,
    logicalName: logicalName,
    fields: [for (final f in fields) f.toIrField()],
    lines: [
      for (final col in lineCollections)
        for (final f in col.fields) f.toIrField(),
    ],
    postingRules: postingRules,
    proCodeHook: proCodeHook,
  );
}

/// Abstract base contract for UI page declarations.
abstract base class PageDef {
  /// Creates a page definition.
  const PageDef();

  /// Stable node ULID.
  String get ulid;

  /// Logical page name.
  String get logicalName;

  /// Route segment inside module namespace.
  String get route;

  /// Localization title key.
  String get titleKey;

  /// Optional bound IR node ULID.
  String? get boundNodeUlid => null;

  /// Converts into [PageNode].
  PageNode toIrNode() => PageNode(
    ulid: ulid,
    logicalName: logicalName,
    route: route,
    titleKey: titleKey,
    boundNodeUlid: boundNodeUlid,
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

  /// Side-effect classification (`read`, `draft`, `commit`, `irreversible`).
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

/// Abstract base class for SDK 2.0 declarative module compilation into IR.
abstract base class AxiomaModuleBuilder {
  /// Creates a module builder.
  const AxiomaModuleBuilder();

  /// Reverse-domain module id.
  String get moduleId;

  /// Short SQL prefix token (`^[a-z][a-z0-9_]*$`).
  String get moduleShort;

  /// Semantic version.
  String get moduleVersion;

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

  /// Declared pages.
  List<PageDef> get pages => const [];

  /// Declared module actions.
  List<ActionBuilder> get actions => const [];

  /// Builds and validates the canonical [AxiomaIrBundle].
  AxiomaIrBundle buildIrBundle() {
    var ledger = IrKeyLedger.empty();
    final nodes = <AxiomaIrNode>[];

    void addNode(AxiomaIrNode node) {
      ledger = ledger.upsert(
        ulid: node.ulid,
        moduleShort: moduleShort,
        kind: node.kind,
        logicalName: node.logicalName,
      );
      nodes.add(node);
    }

    for (final c in catalogs) {
      addNode(c.toIrNode());
    }
    for (final d in documents) {
      addNode(d.toIrNode());
    }
    for (final r in accumulationRegisters) {
      addNode(r.toIrNode());
    }
    for (final r in infoRegisters) {
      addNode(r.toIrNode());
    }
    for (final r in calculationRegisters) {
      addNode(r.toIrNode());
    }
    for (final p in pages) {
      addNode(p.toIrNode());
    }

    final bundle = AxiomaIrBundle(
      moduleId: moduleId,
      moduleShort: moduleShort,
      moduleVersion: moduleVersion,
      ledger: ledger,
      nodes: nodes,
    )..validate();
    return bundle;
  }
}
