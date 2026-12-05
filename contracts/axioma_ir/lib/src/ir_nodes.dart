import 'package:axioma_ir/src/ir_key_ledger.dart';
import 'package:meta/meta.dart';

/// Primitive field types allowed in AxiomaIR v2.0 schemas.
enum IrFieldType {
  /// Variable-length UTF-8 text.
  text('text'),

  /// 64-bit signed integer.
  integer('integer'),

  /// Minor-unit integer money/quantity (never floating-point).
  decimalMinor('decimal_minor'),

  /// Boolean flag.
  boolean('boolean'),

  /// UTC timestamp.
  timestamp('timestamp'),

  /// Foreign-key reference to another IR node ULID.
  ulidRef('ulid_ref'),

  /// Symbolic code from bounded enum set.
  enumCode('enum_code'),

  /// Structured JSON document payload.
  jsonPayload('json_payload');

  const IrFieldType(this.wireValue);

  /// Wire identifier.
  final String wireValue;

  /// Parses [IrFieldType] from wire string.
  static IrFieldType fromWire(String raw) {
    for (final value in values) {
      if (value.wireValue == raw) return value;
    }
    throw FormatException('Unknown IrFieldType: $raw');
  }
}

/// Referential delete action on `ulidRef` fields.
enum RefDeleteBehavior {
  /// Reject delete when referenced.
  restrict('restrict'),

  /// Cascade child row deletion.
  cascade('cascade'),

  /// Clear nullable foreign key on target deletion.
  setNull('set_null');

  const RefDeleteBehavior(this.wireValue);

  /// Wire value.
  final String wireValue;

  /// Parses from wire value.
  static RefDeleteBehavior fromWire(String raw) {
    for (final value in values) {
      if (value.wireValue == raw) return value;
    }
    throw FormatException('Unknown RefDeleteBehavior: $raw');
  }
}

/// Field schema specification within a catalog, document, or register.
@immutable
final class IrFieldSpec {
  /// Creates a field definition.
  IrFieldSpec({
    required this.name,
    required this.type,
    this.nullable = false,
    this.refUlid,
    this.requiredRef = false,
    this.deleteBehavior = RefDeleteBehavior.restrict,
    this.minorScale,
  }) {
    if (!RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(name)) {
      throw FormatException('Invalid IR field name: $name');
    }
    if (requiredRef && refUlid == null) {
      throw FormatException('Field $name has requiredRef=true without refUlid');
    }
    if (refUlid != null && !irUlidPattern.hasMatch(refUlid!)) {
      throw FormatException('Invalid refUlid on field $name: $refUlid');
    }
    if (type == IrFieldType.ulidRef && refUlid == null) {
      throw FormatException('ulid_ref field $name must declare refUlid');
    }
  }

  /// Parses from JSON map.
  factory IrFieldSpec.fromJson(Map<String, Object?> json) => IrFieldSpec(
    name: json['name']! as String,
    type: IrFieldType.fromWire(json['type']! as String),
    nullable: json['nullable'] as bool? ?? false,
    refUlid: json['refUlid'] as String?,
    requiredRef: json['requiredRef'] as bool? ?? false,
    deleteBehavior: json['deleteBehavior'] is String
        ? RefDeleteBehavior.fromWire(json['deleteBehavior']! as String)
        : RefDeleteBehavior.restrict,
    minorScale: json['minorScale'] as int?,
  );

  /// Column/property name.
  final String name;

  /// Primitive storage type.
  final IrFieldType type;

  /// Whether null is allowed.
  final bool nullable;

  /// Optional referenced node ULID.
  final String? refUlid;

  /// True when dependency edge participates in acyclic instantiation DAG.
  final bool requiredRef;

  /// Delete policy for reference edge.
  final RefDeleteBehavior deleteBehavior;

  /// Optional integer scale (digits after decimal point) for
  /// [IrFieldType.decimalMinor].
  final int? minorScale;

  /// Serializes to JSON.
  Map<String, Object?> toJson() => {
    'name': name,
    'type': type.wireValue,
    'nullable': nullable,
    if (refUlid != null) 'refUlid': refUlid,
    'requiredRef': requiredRef,
    'deleteBehavior': deleteBehavior.wireValue,
    if (minorScale != null) 'minorScale': minorScale,
  };
}

/// Declarative posting mutation kind.
enum PostingRuleAction {
  /// Credit accumulation register movement.
  credit('credit'),

  /// Debit accumulation register movement.
  debit('debit'),

  /// Information/calculation register row write.
  record('record');

  const PostingRuleAction(this.wireValue);

  /// Wire identifier.
  final String wireValue;

  /// Parses from wire identifier.
  static PostingRuleAction fromWire(String raw) {
    for (final value in values) {
      if (value.wireValue == raw) return value;
    }
    throw FormatException('Unknown PostingRuleAction: $raw');
  }
}

/// Declarative posting rule compiled deterministically without runtime eval.
@immutable
final class DeclarativePostingRule {
  /// Creates a declarative posting rule.
  DeclarativePostingRule({
    required this.ruleId,
    required this.targetRegisterUlid,
    required this.action,
    required Map<String, String> dimensionBindings,
    required this.amountExpr,
    this.conditionExpr,
  }) : dimensionBindings = Map.unmodifiable(dimensionBindings) {
    if (ruleId.trim().isEmpty) {
      throw const FormatException('ruleId must not be empty');
    }
    if (!irUlidPattern.hasMatch(targetRegisterUlid)) {
      throw FormatException('Invalid targetRegisterUlid: $targetRegisterUlid');
    }
    if (amountExpr.trim().isEmpty) {
      throw const FormatException('amountExpr must not be empty');
    }
  }

  /// Restores from JSON.
  factory DeclarativePostingRule.fromJson(Map<String, Object?> json) =>
      DeclarativePostingRule(
        ruleId: json['ruleId']! as String,
        targetRegisterUlid: json['targetRegisterUlid']! as String,
        action: PostingRuleAction.fromWire(json['action']! as String),
        dimensionBindings: {
          for (final e
              in (json['dimensionBindings']! as Map<String, Object?>).entries)
            e.key: e.value! as String,
        },
        amountExpr: json['amountExpr']! as String,
        conditionExpr: json['conditionExpr'] as String?,
      );

  /// Unique rule identifier within document.
  final String ruleId;

  /// Target register ULID.
  final String targetRegisterUlid;

  /// Posting direction or record insertion.
  final PostingRuleAction action;

  /// Register dimension -> source field path expression.
  final Map<String, String> dimensionBindings;

  /// Deterministic integer expression AST string for amount/resource.
  final String amountExpr;

  /// Optional guard predicate expression.
  final String? conditionExpr;

  /// Serializes to JSON.
  Map<String, Object?> toJson() => {
    'ruleId': ruleId,
    'targetRegisterUlid': targetRegisterUlid,
    'action': action.wireValue,
    'dimensionBindings': dimensionBindings,
    'amountExpr': amountExpr,
    if (conditionExpr != null) 'conditionExpr': conditionExpr,
  };
}

/// Escape-hatch binding for a verified Dart `PostingContributor` hook.
@immutable
final class ProCodeHookRef {
  /// Creates a verified pro-code escape-hatch reference.
  ProCodeHookRef({
    required this.symbolName,
    required this.libraryPath,
    required this.sha256Hex,
    this.timeoutMs = 250,
    this.memoryLimitMb = 32,
  }) {
    if (!RegExp(r'^[A-Z][A-Za-z0-9_]*$').hasMatch(symbolName)) {
      throw FormatException('Invalid Dart contributor class name: $symbolName');
    }
    if (!libraryPath.startsWith('lib/') || libraryPath.contains('..')) {
      throw FormatException(
        'ProCodeHookRef libraryPath must be under lib/: $libraryPath',
      );
    }
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256Hex)) {
      throw FormatException('Invalid SHA-256 hex digest: $sha256Hex');
    }
    if (timeoutMs <= 0 || timeoutMs > 5000) {
      throw FormatException('timeoutMs out of bounded range: $timeoutMs');
    }
    if (memoryLimitMb <= 0 || memoryLimitMb > 256) {
      throw FormatException('memoryLimitMb out of range: $memoryLimitMb');
    }
  }

  /// Restores from JSON.
  factory ProCodeHookRef.fromJson(Map<String, Object?> json) => ProCodeHookRef(
    symbolName: json['symbolName']! as String,
    libraryPath: json['libraryPath']! as String,
    sha256Hex: json['sha256Hex']! as String,
    timeoutMs: json['timeoutMs'] as int? ?? 250,
    memoryLimitMb: json['memoryLimitMb'] as int? ?? 32,
  );

  /// Dart class implementing `PostingContributor`.
  final String symbolName;

  /// Module-relative source file path under `lib/`.
  final String libraryPath;

  /// SHA-256 digest of [libraryPath] verified at review/publish.
  final String sha256Hex;

  /// Execution deadline budget in milliseconds.
  final int timeoutMs;

  /// Sandbox heap bound in megabytes.
  final int memoryLimitMb;

  /// Serializes to JSON.
  Map<String, Object?> toJson() => {
    'symbolName': symbolName,
    'libraryPath': libraryPath,
    'sha256Hex': sha256Hex,
    'timeoutMs': timeoutMs,
    'memoryLimitMb': memoryLimitMb,
  };
}

/// Signed publish attestation block embedded in [PublishGates].
@immutable
final class PublishAttestation {
  /// Creates a signed publish attestation receipt.
  PublishAttestation({
    required this.signedBy,
    required this.signatureAlg,
    required this.signatureBase64,
    required this.artifactSha256,
    required this.sbomSha256,
    required this.signedAtUtc,
  }) {
    if (signedBy.trim().isEmpty || signatureBase64.trim().isEmpty) {
      throw const FormatException('Attestation signer and signature required');
    }
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(artifactSha256) ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(sbomSha256)) {
      throw const FormatException('Attestation digests must be 64-char sha256');
    }
    if (!signedAtUtc.isUtc) {
      throw const FormatException('signedAtUtc must be UTC');
    }
  }

  /// Parses from JSON.
  factory PublishAttestation.fromJson(Map<String, Object?> json) =>
      PublishAttestation(
        signedBy: json['signedBy']! as String,
        signatureAlg: json['signatureAlg']! as String,
        signatureBase64: json['signatureBase64']! as String,
        artifactSha256: json['artifactSha256']! as String,
        sbomSha256: json['sbomSha256']! as String,
        signedAtUtc: DateTime.parse(json['signedAtUtc']! as String).toUtc(),
      );

  /// Identity or key id of signer.
  final String signedBy;

  /// Signature algorithm (`ed25519`).
  final String signatureAlg;

  /// Base64 signature payload.
  final String signatureBase64;

  /// Module artifact SHA-256 digest.
  final String artifactSha256;

  /// SBOM SHA-256 digest.
  final String sbomSha256;

  /// UTC timestamp of attestation signature.
  final DateTime signedAtUtc;

  /// Serializes to JSON.
  Map<String, Object?> toJson() => {
    'signedBy': signedBy,
    'signatureAlg': signatureAlg,
    'signatureBase64': signatureBase64,
    'artifactSha256': artifactSha256,
    'sbomSha256': sbomSha256,
    'signedAtUtc': signedAtUtc.toIso8601String(),
  };
}

/// Publish gates status recorded inside an AxiomaIR v2.0 bundle.
@immutable
final class PublishGates {
  /// Creates publish gate verification evidence.
  const PublishGates({
    required this.testsPassed,
    required this.analyzeClean,
    required this.lintsClean,
    required this.schemaParityVerified,
    this.attestation,
  });

  /// Restores from JSON.
  factory PublishGates.fromJson(Map<String, Object?> json) => PublishGates(
    testsPassed: json['testsPassed'] as bool? ?? false,
    analyzeClean: json['analyzeClean'] as bool? ?? false,
    lintsClean: json['lintsClean'] as bool? ?? false,
    schemaParityVerified: json['schemaParityVerified'] as bool? ?? false,
    attestation: json['attestation'] is Map<String, Object?>
        ? PublishAttestation.fromJson(
            json['attestation']! as Map<String, Object?>,
          )
        : null,
  );

  /// All unit & integration tests passed.
  final bool testsPassed;

  /// Analyzer reported zero errors/warnings/infos.
  final bool analyzeClean;

  /// Custom lints passed with zero errors.
  final bool lintsClean;

  /// Schema parity verified across dialects.
  final bool schemaParityVerified;

  /// Cryptographic publish attestation.
  final PublishAttestation? attestation;

  /// Serializes to JSON.
  Map<String, Object?> toJson() => {
    'testsPassed': testsPassed,
    'analyzeClean': analyzeClean,
    'lintsClean': lintsClean,
    'schemaParityVerified': schemaParityVerified,
    if (attestation != null) 'attestation': attestation!.toJson(),
  };
}

/// Step execution / rollback semantics inside a [ScenarioSpec].
enum StepExecutionSemantics {
  /// Reversible action paired with explicit compensating step.
  compensating('COMPENSATING'),

  /// Safe idempotent replay without external mutation.
  idempotentReplay('IDEMPOTENT_REPLAY'),

  /// Irreversible effect requiring explicit human hold/signoff.
  irreversibleRequiresHold('IRREVERSIBLE_REQUIRES_HOLD');

  const StepExecutionSemantics(this.wireValue);

  /// Canonical uppercase wire token.
  final String wireValue;

  /// Parses from wire token.
  static StepExecutionSemantics fromWire(String raw) {
    for (final value in values) {
      if (value.wireValue == raw) return value;
    }
    throw FormatException('Unknown StepExecutionSemantics: $raw');
  }
}

/// Single deterministic step within a [ScenarioSpec].
@immutable
final class ScenarioStepSpec {
  /// Creates a scenario step definition with strict dual-key discipline.
  ScenarioStepSpec({
    required this.stepId,
    required this.toolName,
    required this.stepSemantics,
    required this.executionIdempotencyKey,
    this.compensationToolName,
    this.compensationIdempotencyKey,
    this.onCompensatedResult = compensatedNoopCode,
  }) {
    if (stepId.trim().isEmpty || toolName.trim().isEmpty) {
      throw const FormatException('stepId and toolName must not be empty');
    }
    if (executionIdempotencyKey.trim().isEmpty) {
      throw const FormatException('K_exec (executionIdempotencyKey) required');
    }
    if (stepSemantics == StepExecutionSemantics.compensating) {
      if (compensationToolName == null ||
          compensationToolName!.trim().isEmpty ||
          compensationIdempotencyKey == null ||
          compensationIdempotencyKey!.trim().isEmpty) {
        throw const FormatException(
          'COMPENSATING step requires compensationToolName and K_comp',
        );
      }
      if (compensationIdempotencyKey == executionIdempotencyKey) {
        throw const FormatException('K_comp must differ from K_exec');
      }
      if (onCompensatedResult != compensatedNoopCode) {
        throw const FormatException(
          'Compensated replay code must equal COMPENSATED_NOOP',
        );
      }
    }
  }

  /// Restores from JSON.
  factory ScenarioStepSpec.fromJson(Map<String, Object?> json) =>
      ScenarioStepSpec(
        stepId: json['stepId']! as String,
        toolName: json['toolName']! as String,
        stepSemantics: StepExecutionSemantics.fromWire(
          json['stepSemantics']! as String,
        ),
        executionIdempotencyKey: json['K_exec']! as String,
        compensationToolName: json['compensationToolName'] as String?,
        compensationIdempotencyKey: json['K_comp'] as String?,
        onCompensatedResult:
            json['onCompensatedResult'] as String? ?? compensatedNoopCode,
      );

  /// Canonical compensated-noop code emitted when a prior step rolled back.
  static const String compensatedNoopCode = 'COMPENSATED_NOOP';

  /// Unique step identifier inside the scenario.
  final String stepId;

  /// Canonical MCP/tool name executed by this step.
  final String toolName;

  /// Execution and rollback semantics.
  final StepExecutionSemantics stepSemantics;

  /// Deterministic execution idempotency key (`K_exec`).
  final String executionIdempotencyKey;

  /// Optional compensating tool name executed on Saga rollback.
  final String? compensationToolName;

  /// Deterministic compensation idempotency key (`K_comp`, `!= K_exec`).
  final String? compensationIdempotencyKey;

  /// Outcome token emitted on compensating rollback (`COMPENSATED_NOOP`).
  final String onCompensatedResult;

  /// Serializes to JSON using normative `K_exec` and `K_comp` field names.
  Map<String, Object?> toJson() => {
    'stepId': stepId,
    'toolName': toolName,
    'stepSemantics': stepSemantics.wireValue,
    'K_exec': executionIdempotencyKey,
    if (compensationToolName != null)
      'compensationToolName': compensationToolName,
    if (compensationIdempotencyKey != null)
      'K_comp': compensationIdempotencyKey,
    'onCompensatedResult': onCompensatedResult,
  };
}

/// Sealed AST base for all 9 AxiomaIR v2.0 primitives.
sealed class AxiomaIrNode {
  /// Base constructor validating ULID and logicalName.
  AxiomaIrNode({required this.ulid, required this.logicalName}) {
    if (!irUlidPattern.hasMatch(ulid)) {
      throw FormatException('Invalid IR node ULID: $ulid');
    }
    if (logicalName.trim().isEmpty) {
      throw const FormatException('logicalName must not be empty');
    }
  }

  /// Deserializes one of the 9 concrete IR nodes by `kind`.
  factory AxiomaIrNode.fromJson(Map<String, Object?> json) {
    final kind = IrKind.fromWire(json['kind']! as String);
    return switch (kind) {
      IrKind.catalog => CatalogNode.fromJson(json),
      IrKind.document => DocumentNode.fromJson(json),
      IrKind.accumulationRegister => AccumulationRegisterNode.fromJson(json),
      IrKind.infoRegister => InfoRegisterNode.fromJson(json),
      IrKind.calculationRegister => CalculationRegisterNode.fromJson(json),
      IrKind.report => ReportNode.fromJson(json),
      IrKind.page => PageNode.fromJson(json),
      IrKind.role => RoleNode.fromJson(json),
      IrKind.scenario => ScenarioSpec.fromJson(json),
    };
  }

  /// Stable node ULID.
  final String ulid;

  /// Logical developer-visible node name.
  final String logicalName;

  /// Node kind discriminator.
  IrKind get kind;

  /// Optional storage tier if the node owns physical persistence.
  StorageTier? get storageTier => null;

  /// All fields whose `requiredRef` contributes to acyclic graph validation.
  Iterable<IrFieldSpec> get allFields => const [];

  /// Serializes this node to JSON.
  Map<String, Object?> toJson();
}

/// 1. Catalog primitive (`CatalogNode`).
@immutable
final class CatalogNode extends AxiomaIrNode {
  /// Creates a catalog IR node.
  CatalogNode({
    required super.ulid,
    required super.logicalName,
    required List<IrFieldSpec> fields,
    this.hierarchical = false,
  }) : storageTier = hierarchical
           ? StorageTier.catalogTree
           : StorageTier.catalogStandard,
       fields = List.unmodifiable(fields);

  /// Parses from JSON.
  factory CatalogNode.fromJson(Map<String, Object?> json) => CatalogNode(
    ulid: json['ulid']! as String,
    logicalName: json['logicalName']! as String,
    hierarchical: json['hierarchical'] as bool? ?? false,
    fields: [
      for (final f in json['fields']! as List<Object?>)
        IrFieldSpec.fromJson(f! as Map<String, Object?>),
    ],
  );

  /// Self-parent hierarchy flag.
  final bool hierarchical;

  /// Catalog fields.
  final List<IrFieldSpec> fields;

  @override
  final StorageTier storageTier;

  @override
  IrKind get kind => IrKind.catalog;

  @override
  Iterable<IrFieldSpec> get allFields => fields;

  @override
  Map<String, Object?> toJson() => {
    'kind': kind.wireValue,
    'ulid': ulid,
    'logicalName': logicalName,
    'storageTier': storageTier.wireValue,
    'hierarchical': hierarchical,
    'fields': [for (final f in fields) f.toJson()],
  };
}

/// 2. Document primitive (`DocumentNode`).
@immutable
final class DocumentNode extends AxiomaIrNode {
  /// Creates a document IR node with optional line collection, rules and hook.
  DocumentNode({
    required super.ulid,
    required super.logicalName,
    required List<IrFieldSpec> fields,
    List<IrFieldSpec> lines = const [],
    List<DeclarativePostingRule> postingRules = const [],
    this.proCodeHook,
    this.storageTier = StorageTier.docLedger,
  }) : fields = List.unmodifiable(fields),
       lines = List.unmodifiable(lines),
       postingRules = List.unmodifiable(postingRules);

  /// Parses from JSON.
  factory DocumentNode.fromJson(Map<String, Object?> json) => DocumentNode(
    ulid: json['ulid']! as String,
    logicalName: json['logicalName']! as String,
    storageTier: json['storageTier'] is String
        ? StorageTier.fromWire(json['storageTier']! as String)
        : StorageTier.docLedger,
    fields: [
      for (final f in json['fields']! as List<Object?>)
        IrFieldSpec.fromJson(f! as Map<String, Object?>),
    ],
    lines: [
      for (final f in json['lines'] as List<Object?>? ?? const [])
        IrFieldSpec.fromJson(f! as Map<String, Object?>),
    ],
    postingRules: [
      for (final r in json['postingRules'] as List<Object?>? ?? const [])
        DeclarativePostingRule.fromJson(r! as Map<String, Object?>),
    ],
    proCodeHook: json['proCodeHook'] is Map<String, Object?>
        ? ProCodeHookRef.fromJson(json['proCodeHook']! as Map<String, Object?>)
        : null,
  );

  /// Header fields.
  final List<IrFieldSpec> fields;

  /// Tabular line fields.
  final List<IrFieldSpec> lines;

  /// Declarative posting rules executed in `document.post`.
  final List<DeclarativePostingRule> postingRules;

  /// Optional signed Dart pro-code posting contributor hook.
  final ProCodeHookRef? proCodeHook;

  @override
  final StorageTier storageTier;

  @override
  IrKind get kind => IrKind.document;

  @override
  Iterable<IrFieldSpec> get allFields => [...fields, ...lines];

  @override
  Map<String, Object?> toJson() => {
    'kind': kind.wireValue,
    'ulid': ulid,
    'logicalName': logicalName,
    'storageTier': storageTier.wireValue,
    'fields': [for (final f in fields) f.toJson()],
    'lines': [for (final f in lines) f.toJson()],
    'postingRules': [for (final r in postingRules) r.toJson()],
    if (proCodeHook != null) 'proCodeHook': proCodeHook!.toJson(),
  };
}

/// 3. Accumulation register primitive (`AccumulationRegisterNode`).
@immutable
final class AccumulationRegisterNode extends AxiomaIrNode {
  /// Creates an accumulation register IR node.
  AccumulationRegisterNode({
    required super.ulid,
    required super.logicalName,
    required List<IrFieldSpec> dimensions,
    required List<IrFieldSpec> resources,
    List<IrFieldSpec> attributes = const [],
    this.balanceSupporting = true,
  }) : dimensions = List.unmodifiable(dimensions),
       resources = List.unmodifiable(resources),
       attributes = List.unmodifiable(attributes),
       storageTier = balanceSupporting
           ? StorageTier.regAccumulationBalance
           : StorageTier.regAccumulationTurnover;

  /// Parses from JSON.
  factory AccumulationRegisterNode.fromJson(Map<String, Object?> json) =>
      AccumulationRegisterNode(
        ulid: json['ulid']! as String,
        logicalName: json['logicalName']! as String,
        balanceSupporting: json['balanceSupporting'] as bool? ?? true,
        dimensions: [
          for (final f in json['dimensions']! as List<Object?>)
            IrFieldSpec.fromJson(f! as Map<String, Object?>),
        ],
        resources: [
          for (final f in json['resources']! as List<Object?>)
            IrFieldSpec.fromJson(f! as Map<String, Object?>),
        ],
        attributes: [
          for (final f in json['attributes'] as List<Object?>? ?? const [])
            IrFieldSpec.fromJson(f! as Map<String, Object?>),
        ],
      );

  /// True for balance+turnover registers; false for turnover-only.
  final bool balanceSupporting;

  /// Register dimension fields.
  final List<IrFieldSpec> dimensions;

  /// Aggregatable numeric resource fields.
  final List<IrFieldSpec> resources;

  /// Extra non-aggregatable attributes.
  final List<IrFieldSpec> attributes;

  @override
  final StorageTier storageTier;

  @override
  IrKind get kind => IrKind.accumulationRegister;

  @override
  Iterable<IrFieldSpec> get allFields => [
    ...dimensions,
    ...resources,
    ...attributes,
  ];

  @override
  Map<String, Object?> toJson() => {
    'kind': kind.wireValue,
    'ulid': ulid,
    'logicalName': logicalName,
    'storageTier': storageTier.wireValue,
    'balanceSupporting': balanceSupporting,
    'dimensions': [for (final f in dimensions) f.toJson()],
    'resources': [for (final f in resources) f.toJson()],
    'attributes': [for (final f in attributes) f.toJson()],
  };
}

/// 4. Information register primitive (`InfoRegisterNode`).
@immutable
final class InfoRegisterNode extends AxiomaIrNode {
  /// Creates an information register IR node.
  InfoRegisterNode({
    required super.ulid,
    required super.logicalName,
    required List<IrFieldSpec> dimensions,
    required List<IrFieldSpec> resources,
    this.periodic = true,
  }) : dimensions = List.unmodifiable(dimensions),
       resources = List.unmodifiable(resources),
       storageTier = periodic
           ? StorageTier.regInformationPeriodic
           : StorageTier.regInformationNonPeriodic;

  /// Parses from JSON.
  factory InfoRegisterNode.fromJson(Map<String, Object?> json) =>
      InfoRegisterNode(
        ulid: json['ulid']! as String,
        logicalName: json['logicalName']! as String,
        periodic: json['periodic'] as bool? ?? true,
        dimensions: [
          for (final f in json['dimensions']! as List<Object?>)
            IrFieldSpec.fromJson(f! as Map<String, Object?>),
        ],
        resources: [
          for (final f in json['resources']! as List<Object?>)
            IrFieldSpec.fromJson(f! as Map<String, Object?>),
        ],
      );

  /// Whether snapshots vary over effective timestamp.
  final bool periodic;

  /// Key dimensions.
  final List<IrFieldSpec> dimensions;

  /// Value fields.
  final List<IrFieldSpec> resources;

  @override
  final StorageTier storageTier;

  @override
  IrKind get kind => IrKind.infoRegister;

  @override
  Iterable<IrFieldSpec> get allFields => [...dimensions, ...resources];

  @override
  Map<String, Object?> toJson() => {
    'kind': kind.wireValue,
    'ulid': ulid,
    'logicalName': logicalName,
    'storageTier': storageTier.wireValue,
    'periodic': periodic,
    'dimensions': [for (final f in dimensions) f.toJson()],
    'resources': [for (final f in resources) f.toJson()],
  };
}

/// 5. Calculation register primitive (`CalculationRegisterNode`).
@immutable
final class CalculationRegisterNode extends AxiomaIrNode {
  /// Creates a calculation register IR node.
  CalculationRegisterNode({
    required super.ulid,
    required super.logicalName,
    required List<IrFieldSpec> dimensions,
    required List<IrFieldSpec> resources,
    this.schedulePeriod = 'month',
  }) : dimensions = List.unmodifiable(dimensions),
       resources = List.unmodifiable(resources);

  /// Parses from JSON.
  factory CalculationRegisterNode.fromJson(Map<String, Object?> json) =>
      CalculationRegisterNode(
        ulid: json['ulid']! as String,
        logicalName: json['logicalName']! as String,
        schedulePeriod: json['schedulePeriod'] as String? ?? 'month',
        dimensions: [
          for (final f in json['dimensions']! as List<Object?>)
            IrFieldSpec.fromJson(f! as Map<String, Object?>),
        ],
        resources: [
          for (final f in json['resources']! as List<Object?>)
            IrFieldSpec.fromJson(f! as Map<String, Object?>),
        ],
      );

  /// Calculation schedule granularity (`month`, `day`, `shift`).
  final String schedulePeriod;

  /// Key dimensions.
  final List<IrFieldSpec> dimensions;

  /// Computed minor-unit outputs.
  final List<IrFieldSpec> resources;

  @override
  StorageTier get storageTier => StorageTier.regCalculationPeriod;

  @override
  IrKind get kind => IrKind.calculationRegister;

  @override
  Iterable<IrFieldSpec> get allFields => [...dimensions, ...resources];

  @override
  Map<String, Object?> toJson() => {
    'kind': kind.wireValue,
    'ulid': ulid,
    'logicalName': logicalName,
    'storageTier': storageTier.wireValue,
    'schedulePeriod': schedulePeriod,
    'dimensions': [for (final f in dimensions) f.toJson()],
    'resources': [for (final f in resources) f.toJson()],
  };
}

/// 6. Analytical report primitive (`ReportNode`).
@immutable
final class ReportNode extends AxiomaIrNode {
  /// Creates a report IR node bound to source nodes.
  ReportNode({
    required super.ulid,
    required super.logicalName,
    required List<String> sourceNodeUlids,
    required Map<String, Object?> querySpec,
  }) : sourceNodeUlids = List.unmodifiable(sourceNodeUlids),
       querySpec = Map.unmodifiable(querySpec);

  /// Parses from JSON.
  factory ReportNode.fromJson(Map<String, Object?> json) => ReportNode(
    ulid: json['ulid']! as String,
    logicalName: json['logicalName']! as String,
    sourceNodeUlids: [
      for (final u in json['sourceNodeUlids']! as List<Object?>) u! as String,
    ],
    querySpec: Map<String, Object?>.from(
      json['querySpec']! as Map<String, Object?>,
    ),
  );

  /// Referenced IR node ULIDs feeding this report.
  final List<String> sourceNodeUlids;

  /// Declarative serialized AST from `SourceQuery`.
  final Map<String, Object?> querySpec;

  @override
  IrKind get kind => IrKind.report;

  @override
  Map<String, Object?> toJson() => {
    'kind': kind.wireValue,
    'ulid': ulid,
    'logicalName': logicalName,
    'sourceNodeUlids': sourceNodeUlids,
    'querySpec': querySpec,
  };
}

/// 7. UI page primitive (`PageNode`).
@immutable
final class PageNode extends AxiomaIrNode {
  /// Creates a UI page IR node.
  PageNode({
    required super.ulid,
    required super.logicalName,
    required this.route,
    required this.titleKey,
    this.boundNodeUlid,
    Map<String, Object?> layoutSpec = const {},
  }) : layoutSpec = Map.unmodifiable(layoutSpec);

  /// Parses from JSON.
  factory PageNode.fromJson(Map<String, Object?> json) => PageNode(
    ulid: json['ulid']! as String,
    logicalName: json['logicalName']! as String,
    route: json['route']! as String,
    titleKey: json['titleKey']! as String,
    boundNodeUlid: json['boundNodeUlid'] as String?,
    layoutSpec: Map<String, Object?>.from(
      json['layoutSpec'] as Map<String, Object?>? ?? const {},
    ),
  );

  /// Relative module route path.
  final String route;

  /// Localization key for title.
  final String titleKey;

  /// Optional catalog/document/report node bound to this page.
  final String? boundNodeUlid;

  /// Declarative widget/grid schema specification.
  final Map<String, Object?> layoutSpec;

  @override
  IrKind get kind => IrKind.page;

  @override
  Map<String, Object?> toJson() => {
    'kind': kind.wireValue,
    'ulid': ulid,
    'logicalName': logicalName,
    'route': route,
    'titleKey': titleKey,
    if (boundNodeUlid != null) 'boundNodeUlid': boundNodeUlid,
    'layoutSpec': layoutSpec,
  };
}

/// 8. Authorization role primitive (`RoleNode`).
@immutable
final class RoleNode extends AxiomaIrNode {
  /// Creates a role IR node defining declared permissions and predicates.
  RoleNode({
    required super.ulid,
    required super.logicalName,
    required List<String> permissions,
    Map<String, String> rlsPredicates = const {},
  }) : permissions = List.unmodifiable(permissions),
       rlsPredicates = Map.unmodifiable(rlsPredicates);

  /// Parses from JSON.
  factory RoleNode.fromJson(Map<String, Object?> json) => RoleNode(
    ulid: json['ulid']! as String,
    logicalName: json['logicalName']! as String,
    permissions: [
      for (final p in json['permissions']! as List<Object?>) p! as String,
    ],
    rlsPredicates: {
      for (final e
          in (json['rlsPredicates'] as Map<String, Object?>? ?? const {})
              .entries)
        e.key: e.value! as String,
    },
  );

  /// Granted capability identifiers.
  final List<String> permissions;

  /// Per-node predicate labels scoped within tenant RLS.
  final Map<String, String> rlsPredicates;

  @override
  IrKind get kind => IrKind.role;

  @override
  Map<String, Object?> toJson() => {
    'kind': kind.wireValue,
    'ulid': ulid,
    'logicalName': logicalName,
    'permissions': permissions,
    'rlsPredicates': rlsPredicates,
  };
}

/// 9. Multi-step scenario primitive (`ScenarioSpec`).
@immutable
final class ScenarioSpec extends AxiomaIrNode {
  /// Creates a scenario IR node enforcing Saga step invariants.
  ScenarioSpec({
    required super.ulid,
    required super.logicalName,
    required List<ScenarioStepSpec> steps,
    this.maxBudgetMinor = 0,
  }) : steps = List.unmodifiable(steps) {
    final seenStepIds = <String>{};
    final seenKeys = <String>{};
    for (final step in this.steps) {
      if (!seenStepIds.add(step.stepId)) {
        throw FormatException('Duplicate stepId in scenario: ${step.stepId}');
      }
      if (!seenKeys.add(step.executionIdempotencyKey)) {
        throw FormatException(
          'Duplicate K_exec across scenario steps: '
          '${step.executionIdempotencyKey}',
        );
      }
      if (step.compensationIdempotencyKey != null &&
          !seenKeys.add(step.compensationIdempotencyKey!)) {
        throw FormatException(
          'Duplicate K_comp colliding with key in scenario: '
          '${step.compensationIdempotencyKey}',
        );
      }
    }
  }

  /// Parses from JSON.
  factory ScenarioSpec.fromJson(Map<String, Object?> json) => ScenarioSpec(
    ulid: json['ulid']! as String,
    logicalName: json['logicalName']! as String,
    maxBudgetMinor: json['maxBudgetMinor'] as int? ?? 0,
    steps: [
      for (final s in json['steps']! as List<Object?>)
        ScenarioStepSpec.fromJson(s! as Map<String, Object?>),
    ],
  );

  /// Ordered scenario steps.
  final List<ScenarioStepSpec> steps;

  /// Minor-unit autonomy budget bound (0 means no autonomous financial spend).
  final int maxBudgetMinor;

  @override
  IrKind get kind => IrKind.scenario;

  @override
  Map<String, Object?> toJson() => {
    'kind': kind.wireValue,
    'ulid': ulid,
    'logicalName': logicalName,
    'maxBudgetMinor': maxBudgetMinor,
    'steps': [for (final s in steps) s.toJson()],
  };
}

/// Validation failure thrown when required `refUlid` references form a cycle.
final class IrCycleException implements Exception {
  /// Creates a cycle exception recording strongly connected component nodes.
  IrCycleException(List<String> cycleUlids)
    : cycleUlids = List.unmodifiable(cycleUlids);

  /// ULIDs participating in the strongly connected cycle.
  final List<String> cycleUlids;

  @override
  String toString() =>
      'IrCycleException: required reference cycle across '
      '${cycleUlids.join(" -> ")}';
}

/// Validation failure thrown for non-cyclic structural errors in
/// [AxiomaIrBundle].
final class IrValidationException implements Exception {
  /// Creates an IR validation exception.
  const IrValidationException(this.message);

  /// Failure detail.
  final String message;

  @override
  String toString() => 'IrValidationException: $message';
}

/// Canonical AxiomaIR v2.0 bundle (`axioma.ir.v2`).
@immutable
final class AxiomaIrBundle {
  /// Creates an [AxiomaIrBundle].
  AxiomaIrBundle({
    required this.moduleId,
    required this.moduleShort,
    required this.moduleVersion,
    required this.ledger,
    required List<AxiomaIrNode> nodes,
    this.publishGates,
    this.schemaVersion = currentSchemaVersion,
  }) : nodes = List.unmodifiable(nodes) {
    if (schemaVersion != currentSchemaVersion) {
      throw FormatException('Unsupported IR schemaVersion: $schemaVersion');
    }
  }

  /// Parses an [AxiomaIrBundle] from decoded JSON.
  factory AxiomaIrBundle.fromJson(Map<String, Object?> json) => AxiomaIrBundle(
    schemaVersion: json['schemaVersion'] as String? ?? '',
    moduleId: json['moduleId']! as String,
    moduleShort: json['moduleShort']! as String,
    moduleVersion: json['moduleVersion']! as String,
    ledger: IrKeyLedger.fromJson(json['ledger']! as Map<String, Object?>),
    nodes: [
      for (final n in json['nodes']! as List<Object?>)
        AxiomaIrNode.fromJson(n! as Map<String, Object?>),
    ],
    publishGates: json['publishGates'] is Map<String, Object?>
        ? PublishGates.fromJson(json['publishGates']! as Map<String, Object?>)
        : null,
  );

  /// Canonical bundle schema version.
  static const String currentSchemaVersion = 'axioma.ir.v2';

  /// IR bundle format version (`axioma.ir.v2`).
  final String schemaVersion;

  /// Reverse-domain module identifier (e.g. `com.acme.billing`).
  final String moduleId;

  /// Short physical table prefix token (`^[a-z][a-z0-9_]*$`).
  final String moduleShort;

  /// Semantic version of module.
  final String moduleVersion;

  /// Stable ULID -> physical key ledger.
  final IrKeyLedger ledger;

  /// All declared IR nodes.
  final List<AxiomaIrNode> nodes;

  /// Optional publish verification gates + attestation.
  final PublishGates? publishGates;

  /// Validates key ledger completeness, reference existence, posting targets,
  /// and acyclicity of `requiredRef` `refUlid` edges via Tarjan SCC.
  void validate() {
    final byUlid = <String, AxiomaIrNode>{};
    for (final node in nodes) {
      if (byUlid.containsKey(node.ulid)) {
        throw IrValidationException('Duplicate node ULID: ${node.ulid}');
      }
      byUlid[node.ulid] = node;
      final ledgerEntry = ledger.entries[node.ulid];
      if (ledgerEntry == null) {
        throw IrValidationException(
          'Node ${node.ulid} missing from IrKeyLedger',
        );
      }
      if (ledgerEntry.kind != node.kind) {
        throw IrValidationException(
          'Node ${node.ulid} kind mismatch with IrKeyLedger',
        );
      }
    }

    // Validate all references & posting targets exist.
    final requiredGraph = <String, List<String>>{
      for (final ulid in byUlid.keys) ulid: <String>[],
    };
    for (final node in nodes) {
      for (final field in node.allFields) {
        final target = field.refUlid;
        if (target != null) {
          if (!byUlid.containsKey(target)) {
            throw IrValidationException(
              'Field ${field.name} on ${node.ulid} references missing node '
              '$target',
            );
          }
          if (field.requiredRef) {
            requiredGraph[node.ulid]!.add(target);
          }
        }
      }
      if (node is DocumentNode) {
        for (final rule in node.postingRules) {
          final target = byUlid[rule.targetRegisterUlid];
          if (target == null ||
              (target is! AccumulationRegisterNode &&
                  target is! InfoRegisterNode &&
                  target is! CalculationRegisterNode)) {
            throw IrValidationException(
              'Posting rule ${rule.ruleId} on ${node.ulid} must target a '
              'declared register node (${rule.targetRegisterUlid})',
            );
          }
        }
      }
    }

    // Tarjan SCC detection on required reference graph.
    var index = 0;
    final indices = <String, int>{};
    final lowlink = <String, int>{};
    final onStack = <String>{};
    final stack = <String>[];

    void strongConnect(String v) {
      indices[v] = index;
      lowlink[v] = index;
      index++;
      stack.add(v);
      onStack.add(v);

      for (final w in requiredGraph[v]!) {
        if (w == v) {
          throw IrCycleException([v, v]);
        }
        if (!indices.containsKey(w)) {
          strongConnect(w);
          if (lowlink[w]! < lowlink[v]!) {
            lowlink[v] = lowlink[w]!;
          }
        } else if (onStack.contains(w)) {
          if (indices[w]! < lowlink[v]!) {
            lowlink[v] = indices[w]!;
          }
        }
      }

      if (lowlink[v] == indices[v]) {
        final scc = <String>[];
        while (true) {
          final w = stack.removeLast();
          onStack.remove(w);
          scc.add(w);
          if (w == v) break;
        }
        if (scc.length > 1) {
          throw IrCycleException(scc.reversed.toList());
        }
      }
    }

    for (final v in requiredGraph.keys) {
      if (!indices.containsKey(v)) {
        strongConnect(v);
      }
    }
  }

  /// Serializes this bundle to JSON.
  Map<String, Object?> toJson() => {
    'schemaVersion': schemaVersion,
    'moduleId': moduleId,
    'moduleShort': moduleShort,
    'moduleVersion': moduleVersion,
    'ledger': ledger.toJson(),
    'nodes': [for (final n in nodes) n.toJson()],
    if (publishGates != null) 'publishGates': publishGates!.toJson(),
  };
}
