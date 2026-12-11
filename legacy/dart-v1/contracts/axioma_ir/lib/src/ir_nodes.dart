import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:axioma_ir/src/ir_key_ledger.dart';
import 'package:crypto/crypto.dart';
import 'package:meta/meta.dart';

/// Validates lowercase identifier keys (`^[a-z][a-z0-9_]{0,62}$`).
final RegExp irIdentKeyPattern = RegExp(r'^[a-z][a-z0-9_]{0,62}$');

/// Validates dotted entity reference targets (`module.entity`).
final RegExp irRefTargetPattern = RegExp(
  r'^[a-z][a-z0-9_.]*\.[a-z][a-z0-9_]*$',
);

/// Validates ledger account codes (`26`, `10.03`, `90.01.1`, etc.).
final RegExp irAccountPattern = RegExp(
  r'^[0-9]{2,3}(?:\.[0-9A-Za-zА-Яа-я]+)*$',
);

/// Primitive field types allowed in `axioma-ir-v2.schema.json` (zero-float).
enum IrFieldType {
  /// UTF-8 text.
  text('text'),

  /// 64-bit signed integer.
  int64('int64'),

  /// Integer minor-unit monetary amount.
  moneyMinor('money_minor'),

  /// Fixed-point quantity scaled by `10^11`.
  qtyScaled11('qty_scaled11'),

  /// Fixed-point rate/percentage scaled by `10^9`.
  rateNano('rate_nano'),

  /// Calendar business date (`YYYY-MM-DD`).
  businessDate('business_date'),

  /// Boolean flag.
  boolean('boolean'),

  /// Referential key to another entity or core record.
  refUlid('ref_ulid');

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

/// Target entity category for [IrFieldRefSpec].
enum IrRefTargetKind {
  /// Catalog entity.
  catalog('catalog'),

  /// Document entity.
  document('document'),

  /// Host core entity.
  coreEntity('core_entity');

  const IrRefTargetKind(this.wireValue);

  /// Wire identifier.
  final String wireValue;

  /// Parses from wire string.
  static IrRefTargetKind fromWire(String raw) {
    for (final value in values) {
      if (value.wireValue == raw) return value;
    }
    throw FormatException('Unknown IrRefTargetKind: $raw');
  }
}

/// Declarative structured reference edge matching `fieldSpec.properties.ref`.
@immutable
final class IrFieldRefSpec {
  /// Creates a referential foreign key target (`onDelete` is always
  /// `'restrict'`).
  IrFieldRefSpec({
    required this.targetKind,
    required this.targetModule,
    required this.targetKey,
    this.onDelete = 'restrict',
  }) {
    if (!RegExp(r'^[a-z][a-z0-9_.]*$').hasMatch(targetModule)) {
      throw FormatException('Invalid ref targetModule: $targetModule');
    }
    if (!irIdentKeyPattern.hasMatch(targetKey)) {
      throw FormatException('Invalid ref targetKey: $targetKey');
    }
    if (onDelete != 'restrict') {
      throw FormatException('Unsupported onDelete policy: $onDelete');
    }
  }

  /// Restores from JSON.
  factory IrFieldRefSpec.fromJson(Map<String, Object?> json) => IrFieldRefSpec(
    targetKind: IrRefTargetKind.fromWire(json['targetKind']! as String),
    targetModule: json['targetModule']! as String,
    targetKey: json['targetKey']! as String,
    onDelete: json['onDelete']! as String,
  );

  /// Referenced entity kind.
  final IrRefTargetKind targetKind;

  /// Module key owning the referenced entity.
  final String targetModule;

  /// Key of the referenced entity.
  final String targetKey;

  /// Always `'restrict'` per ReferenceLock invariants.
  final String onDelete;

  /// Serializes to JSON matching `axioma-ir-v2.schema.json`.
  Map<String, Object?> toJson() => {
    'targetKind': targetKind.wireValue,
    'targetModule': targetModule,
    'targetKey': targetKey,
    'onDelete': onDelete,
  };
}

/// Field schema specification matching `$defs.fieldSpec` in
/// `axioma-ir-v2.schema.json`.
@immutable
final class IrFieldSpec {
  /// Creates a schema-validated IR field definition.
  IrFieldSpec({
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
  }) {
    if (!irUuidV7Pattern.hasMatch(irUid)) {
      throw FormatException('Invalid UUIDv7 irUid on field $key: $irUid');
    }
    if (!irIdentKeyPattern.hasMatch(key)) {
      throw FormatException('Invalid IR field key: $key');
    }
    if (kind == IrFieldType.refUlid) {
      if (refTarget == null ||
          refTarget!.length > 128 ||
          !irRefTargetPattern.hasMatch(refTarget!)) {
        throw FormatException(
          'ref_ulid field $key requires valid refTarget (<module>.<entity>)',
        );
      }
    } else if (refTarget != null) {
      throw FormatException(
        'Non-ref field $key must leave refTarget null',
      );
    }
    if (defaultAxfExpr != null && defaultAxfExpr!.length > 256) {
      throw FormatException('defaultAxfExpr exceeds 256 chars on $key');
    }
  }

  /// Restores from decoded JSON.
  factory IrFieldSpec.fromJson(Map<String, Object?> json) => IrFieldSpec(
    irUid: json['irUid']! as String,
    key: json['key']! as String,
    kind: IrFieldType.fromWire(json['kind']! as String),
    refTarget: json['refTarget'] as String?,
    ref: json['ref'] is Map<String, Object?>
        ? IrFieldRefSpec.fromJson(json['ref']! as Map<String, Object?>)
        : null,
    required: json['required']! as bool,
    readOnly: json['readOnly'] as bool? ?? false,
    indexed: json['indexed']! as bool,
    isSensitive: json['isSensitive']! as bool,
    defaultAxfExpr: json['defaultAxfExpr'] as String?,
  );

  /// Stable field UUIDv7 tracked in [IrKeyLedger].
  final String irUid;

  /// Canonical snake_case field key.
  final String key;

  /// Primitive zero-float storage type.
  final IrFieldType kind;

  /// Dotted reference target (`module.entity`) when `kind == refUlid`.
  final String? refTarget;

  /// Structured reference target (`catalog`/`document`/`core_entity`).
  final IrFieldRefSpec? ref;

  /// Whether field value is mandatory (participates in acyclic DAG check when
  /// `kind == refUlid`).
  final bool required;

  /// Whether field is read-only (e.g. `deprecated_readonly`).
  final bool readOnly;

  /// Whether an index is provisioned for equality/range filtering.
  final bool indexed;

  /// Marks sensitive columns gated by two-leg authorization.
  final bool isSensitive;

  /// Optional bounded AXF default expression.
  final String? defaultAxfExpr;

  /// Serializes to JSON matching `axioma-ir-v2.schema.json`.
  Map<String, Object?> toJson() => {
    'irUid': irUid,
    'key': key,
    'kind': kind.wireValue,
    'refTarget': refTarget,
    if (ref != null) 'ref': ref!.toJson(),
    'required': required,
    'readOnly': readOnly,
    'indexed': indexed,
    'isSensitive': isSensitive,
    'defaultAxfExpr': defaultAxfExpr,
  };
}

/// Catalog temporal posture (`catalogSpec.properties.temporalMode`).
enum CatalogTemporalMode {
  /// Non-temporal catalog.
  none('none'),

  /// Effective-dated history catalog.
  effectiveDated('effectiveDated');

  const CatalogTemporalMode(this.wireValue);

  /// Wire identifier.
  final String wireValue;

  /// Parses from wire string.
  static CatalogTemporalMode fromWire(String raw) {
    for (final v in values) {
      if (v.wireValue == raw) return v;
    }
    throw FormatException('Unknown CatalogTemporalMode: $raw');
  }
}

/// Catalog hierarchy layout (`catalogSpec.properties.hierarchyMode`).
enum CatalogHierarchyMode {
  /// Flat table rows.
  flat('flat'),

  /// Hierarchical groups and leaf items.
  groupsAndItems('groups_and_items');

  const CatalogHierarchyMode(this.wireValue);

  /// Wire identifier.
  final String wireValue;

  /// Parses from wire string.
  static CatalogHierarchyMode fromWire(String raw) {
    for (final v in values) {
      if (v.wireValue == raw) return v;
    }
    throw FormatException('Unknown CatalogHierarchyMode: $raw');
  }
}

/// Sequential code numbering policy for catalogs (`catalogSpec.codePolicy`).
@immutable
final class CodePolicySpec {
  /// Creates a code numbering policy (`digits` in `3..12`).
  CodePolicySpec({required this.prefix, required this.digits}) {
    if (prefix.length > 16) {
      throw const FormatException('codePolicy.prefix exceeds 16 chars');
    }
    if (digits < 3 || digits > 12) {
      throw const FormatException('codePolicy.digits must be in 3..12');
    }
  }

  /// Restores from JSON.
  factory CodePolicySpec.fromJson(Map<String, Object?> json) => CodePolicySpec(
    prefix: json['prefix']! as String,
    digits: json['digits']! as int,
  );

  /// Prefix string (e.g. `VEH-`).
  final String prefix;

  /// Zero-padded numeric width (`3..12`).
  final int digits;

  /// Serializes to JSON.
  Map<String, Object?> toJson() => {
    'prefix': prefix,
    'digits': digits,
  };
}

/// Document tabular line collection matching `$defs.lineCollectionSpec`.
@immutable
final class LineCollectionSpec {
  /// Creates a named tabular line collection (`maxRows` in `1..100000`).
  LineCollectionSpec({
    required this.irUid,
    required this.key,
    required List<IrFieldSpec> fields,
    this.maxRows = 1000,
  }) : fields = List.unmodifiable(fields) {
    if (!irUuidV7Pattern.hasMatch(irUid)) {
      throw FormatException('Invalid UUIDv7 irUid on lineCollection: $irUid');
    }
    if (!irIdentKeyPattern.hasMatch(key)) {
      throw FormatException('Invalid lineCollection key: $key');
    }
    if (maxRows < 1 || maxRows > 100000) {
      throw RangeError.range(maxRows, 1, 100000, 'maxRows');
    }
    if (fields.isEmpty) {
      throw const FormatException('lineCollection fields must not be empty');
    }
  }

  /// Restores from JSON.
  factory LineCollectionSpec.fromJson(Map<String, Object?> json) =>
      LineCollectionSpec(
        irUid: json['irUid']! as String,
        key: json['key']! as String,
        maxRows: json['maxRows']! as int,
        fields: [
          for (final f in json['fields']! as List<Object?>)
            IrFieldSpec.fromJson(f! as Map<String, Object?>),
        ],
      );

  /// Stable UUIDv7 tracked in [IrKeyLedger].
  final String irUid;

  /// Line collection key (e.g. `lines`, `routes`).
  final String key;

  /// Upper row bound (`1..100000`).
  final int maxRows;

  /// Line schema fields (`minItems: 1`).
  final List<IrFieldSpec> fields;

  /// Serializes to JSON.
  Map<String, Object?> toJson() => {
    'irUid': irUid,
    'key': key,
    'maxRows': maxRows,
    'fields': [for (final f in fields) f.toJson()],
  };
}

/// Analytical dimension expressions attached to [DeclarativePostingRule].
@immutable
final class PostingDimensions {
  /// Creates analytical dimension expression bindings.
  PostingDimensions({
    this.partyExpr,
    this.contractExpr,
    this.directionExpr,
    this.articleExpr,
  }) {
    for (final expr in [
      partyExpr,
      contractExpr,
      directionExpr,
      articleExpr,
    ]) {
      if (expr != null && expr.length > 128) {
        throw const FormatException(
          'Posting dimension expression exceeds 128 chars',
        );
      }
    }
  }

  /// Restores from JSON.
  factory PostingDimensions.fromJson(Map<String, Object?> json) =>
      PostingDimensions(
        partyExpr: json['partyExpr'] as String?,
        contractExpr: json['contractExpr'] as String?,
        directionExpr: json['directionExpr'] as String?,
        articleExpr: json['articleExpr'] as String?,
      );

  /// Counterparty AXF expression.
  final String? partyExpr;

  /// Contract AXF expression.
  final String? contractExpr;

  /// Activity direction AXF expression.
  final String? directionExpr;

  /// Cashflow / cost article AXF expression.
  final String? articleExpr;

  /// Serializes to JSON.
  Map<String, Object?> toJson() => {
    'partyExpr': partyExpr,
    'contractExpr': contractExpr,
    'directionExpr': directionExpr,
    'articleExpr': articleExpr,
  };
}

/// Declarative posting rule matching `$defs.declarativePostingRule` in
/// `axioma-ir-v2.schema.json`.
@immutable
final class DeclarativePostingRule {
  /// Creates a validated declarative GL posting rule.
  DeclarativePostingRule({
    required this.irUid,
    required this.bookCode,
    required this.debitAccount,
    required this.creditAccount,
    required this.amountMinorExpr,
    this.whenAxfExpr,
    this.nuPolicy = 'same_as_bu',
    this.nuAmountMinorExpr,
    this.roundingMode = 'halfUp',
    this.reconBridgeCode = 'IDENTICAL',
    this.taxDiffCode,
    this.dimensions,
  }) {
    if (!irUuidV7Pattern.hasMatch(irUid)) {
      throw FormatException('Invalid UUIDv7 irUid on postingRule: $irUid');
    }
    if (!const {'RSBU', 'MGMT', 'MGMT_ELIM'}.contains(bookCode)) {
      throw FormatException('Unsupported bookCode: $bookCode');
    }
    if (!irAccountPattern.hasMatch(debitAccount)) {
      throw FormatException('Invalid debitAccount: $debitAccount');
    }
    if (!irAccountPattern.hasMatch(creditAccount)) {
      throw FormatException('Invalid creditAccount: $creditAccount');
    }
    if (amountMinorExpr.isEmpty || amountMinorExpr.length > 256) {
      throw const FormatException('amountMinorExpr must be 1..256 chars');
    }
    if (whenAxfExpr != null && whenAxfExpr!.length > 256) {
      throw const FormatException('whenAxfExpr exceeds 256 chars');
    }
    if (!const {
      'same_as_bu',
      'explicit_expr',
      'non_deductible_perm',
      'temporary_diff',
    }.contains(nuPolicy)) {
      throw FormatException('Unsupported nuPolicy: $nuPolicy');
    }
    if (nuAmountMinorExpr != null && nuAmountMinorExpr!.length > 256) {
      throw const FormatException('nuAmountMinorExpr exceeds 256 chars');
    }
    if (!const {'halfUp', 'halfEven', 'floor'}.contains(roundingMode)) {
      throw FormatException('Unsupported roundingMode: $roundingMode');
    }
    if (!const {
      'IDENTICAL',
      'VAT_EXTRACTION_BRIDGE',
      'TIMING_ACCRUAL_DIFF',
      'VALUATION_POLICY_DIFF',
      'SCOPE_MGMT_ONLY',
      'TAX_NON_DEDUCTIBLE_PERM',
      'CURRENT_PROFIT_TAX',
      'TAX_TEMPORARY_DIFF',
      'INTERCOMPANY_ELIMINATION',
      'PRIOR_PERIOD_RESTATEMENT_84',
    }.contains(reconBridgeCode)) {
      throw FormatException('Unsupported reconBridgeCode: $reconBridgeCode');
    }
    if (taxDiffCode != null &&
        !const {
          'PERM_ART270_NONDED',
          'PERM_ART264_CAP_EXCESS',
          'PERM_ART54_PRIOR_YEAR_RATE',
          'PERM_ART251_EXEMPT',
          'PERM_ART251_INCOME_EXEMPT_NEG',
          'STRUCT_VAT_EXTRACTION',
          'TEMP_CARRYING_DIFF',
          'TEMP_LOSS_283',
          'RATE_CHANGE_REMEASURE',
        }.contains(taxDiffCode)) {
      throw FormatException('Unsupported taxDiffCode: $taxDiffCode');
    }
  }

  /// Restores from JSON.
  factory DeclarativePostingRule.fromJson(Map<String, Object?> json) =>
      DeclarativePostingRule(
        irUid: json['irUid']! as String,
        whenAxfExpr: json['whenAxfExpr'] as String?,
        bookCode: json['bookCode']! as String,
        debitAccount: json['debitAccount']! as String,
        creditAccount: json['creditAccount']! as String,
        amountMinorExpr: json['amountMinorExpr']! as String,
        nuPolicy: json['nuPolicy'] as String? ?? 'same_as_bu',
        nuAmountMinorExpr: json['nuAmountMinorExpr'] as String?,
        roundingMode: json['roundingMode'] as String? ?? 'halfUp',
        reconBridgeCode: json['reconBridgeCode'] as String? ?? 'IDENTICAL',
        taxDiffCode: json['taxDiffCode'] as String?,
        dimensions: json['dimensions'] is Map<String, Object?>
            ? PostingDimensions.fromJson(
                json['dimensions']! as Map<String, Object?>,
              )
            : null,
      );

  /// Stable UUIDv7 tracked in [IrKeyLedger].
  final String irUid;

  /// Optional AXF condition guarding posting evaluation.
  final String? whenAxfExpr;

  /// Accounting book (`RSBU`, `MGMT`, `MGMT_ELIM`).
  final String bookCode;

  /// Debit chart account code (`26`, `62.01`, etc.).
  final String debitAccount;

  /// Credit chart account code (`10.03`, `90.01`, etc.).
  final String creditAccount;

  /// Non-floating minor-unit AXF expression (`1..256` chars).
  final String amountMinorExpr;

  /// Tax accounting divergence policy (`same_as_bu`, etc.).
  final String nuPolicy;

  /// Optional explicit tax minor-unit expression.
  final String? nuAmountMinorExpr;

  /// Deterministic rounding mode (`halfUp`, `halfEven`, `floor`).
  final String roundingMode;

  /// Reconciliation bridge classification code.
  final String reconBridgeCode;

  /// Optional PBU 18 tax difference code.
  final String? taxDiffCode;

  /// Optional analytical dimensions mapping.
  final PostingDimensions? dimensions;

  /// Serializes to JSON matching `axioma-ir-v2.schema.json`.
  Map<String, Object?> toJson() => {
    'irUid': irUid,
    'whenAxfExpr': whenAxfExpr,
    'bookCode': bookCode,
    'debitAccount': debitAccount,
    'creditAccount': creditAccount,
    'amountMinorExpr': amountMinorExpr,
    'nuPolicy': nuPolicy,
    if (nuAmountMinorExpr != null) 'nuAmountMinorExpr': nuAmountMinorExpr,
    'roundingMode': roundingMode,
    'reconBridgeCode': reconBridgeCode,
    if (taxDiffCode != null) 'taxDiffCode': taxDiffCode,
    if (dimensions != null) 'dimensions': dimensions!.toJson(),
  };
}

/// WASI 0.2 pro-code hook reference matching `$defs.proCodeHookRef` in
/// `axioma-ir-v2.schema.json`.
@immutable
final class ProCodeHookRef {
  /// Creates a sandbox-bounded pro-code hook binding.
  ProCodeHookRef({
    required this.hookUid,
    required this.hookId,
    required this.dartSymbol,
    required this.wasmExport,
    required this.sha256Wasm,
    this.wasiWorld = canonicalWasiWorld,
    this.maxInstructions = maxAllowedInstructions,
    this.maxLinearMemoryBytes = maxAllowedLinearMemoryBytes,
    this.epochTimeoutMs = maxAllowedEpochTimeoutMs,
    this.timeoutOutcome = 'INFRA_RETRYABLE',
    this.savepointRequired = true,
  }) {
    if (!irUuidV7Pattern.hasMatch(hookUid)) {
      throw FormatException('Invalid UUIDv7 hookUid: $hookUid');
    }
    if (!irIdentKeyPattern.hasMatch(hookId)) {
      throw FormatException('Invalid hookId: $hookId');
    }
    if (!RegExp(r'^[A-Z][A-Za-z0-9_]{1,63}$').hasMatch(dartSymbol)) {
      throw FormatException('Invalid dartSymbol: $dartSymbol');
    }
    if (!RegExp(r'^[a-z][a-z0-9_-]{1,63}$').hasMatch(wasmExport)) {
      throw FormatException('Invalid wasmExport: $wasmExport');
    }
    if (wasiWorld != canonicalWasiWorld) {
      throw FormatException('Unsupported wasiWorld: $wasiWorld');
    }
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256Wasm)) {
      throw const FormatException('sha256Wasm must be 64 lowercase hex chars');
    }
    if (maxInstructions < 1000 || maxInstructions > maxAllowedInstructions) {
      throw RangeError.range(
        maxInstructions,
        1000,
        maxAllowedInstructions,
        'maxInstructions',
      );
    }
    if (maxLinearMemoryBytes < 65536 ||
        maxLinearMemoryBytes > maxAllowedLinearMemoryBytes) {
      throw RangeError.range(
        maxLinearMemoryBytes,
        65536,
        maxAllowedLinearMemoryBytes,
        'maxLinearMemoryBytes',
      );
    }
    if (epochTimeoutMs < 1 || epochTimeoutMs > maxAllowedEpochTimeoutMs) {
      throw RangeError.range(
        epochTimeoutMs,
        1,
        maxAllowedEpochTimeoutMs,
        'epochTimeoutMs',
      );
    }
    if (timeoutOutcome != 'INFRA_RETRYABLE' &&
        timeoutOutcome != 'DOMAIN_REJECT') {
      throw FormatException('Invalid timeoutOutcome: $timeoutOutcome');
    }
    if (!savepointRequired) {
      throw const FormatException('savepointRequired must be true');
    }
  }

  /// Restores from JSON.
  factory ProCodeHookRef.fromJson(Map<String, Object?> json) => ProCodeHookRef(
    hookUid: json['hookUid']! as String,
    hookId: json['hookId']! as String,
    dartSymbol: json['dartSymbol']! as String,
    wasmExport: json['wasmExport']! as String,
    wasiWorld: json['wasiWorld']! as String,
    sha256Wasm: json['sha256Wasm']! as String,
    maxInstructions: json['maxInstructions']! as int,
    maxLinearMemoryBytes: json['maxLinearMemoryBytes']! as int,
    epochTimeoutMs: json['epochTimeoutMs']! as int,
    timeoutOutcome: json['timeoutOutcome'] as String? ?? 'INFRA_RETRYABLE',
    savepointRequired: json['savepointRequired']! as bool,
  );

  /// Canonical WASI 0.2 WIT world identifier.
  static const String canonicalWasiWorld =
      'axioma:hooks/posting-contributor-sandbox@2.0.0';

  /// Hard fuel ceiling (`10,000,000` instructions).
  static const int maxAllowedInstructions = 10000000;

  /// Hard WASM linear memory ceiling (`16 MiB`).
  static const int maxAllowedLinearMemoryBytes = 16777216;

  /// Hard wall-clock epoch interruption budget (`15 ms`).
  static const int maxAllowedEpochTimeoutMs = 15;

  /// Stable UUIDv7 hook identity registered in [IrKeyLedger] (`kind: hook`).
  final String hookUid;

  /// Hook identifier key.
  final String hookId;

  /// Dart contributor symbol name (PascalCase).
  final String dartSymbol;

  /// WASM export name inside `module_hooks.wasm`.
  final String wasmExport;

  /// WASI 0.2 sandbox world (`axioma:hooks/posting-contributor-sandbox@2.0.0`).
  final String wasiWorld;

  /// Lowercase SHA-256 hex digest of compiled `module_hooks.wasm`.
  final String sha256Wasm;

  /// Instruction fuel cap (`1000..10000000`).
  final int maxInstructions;

  /// Linear memory cap (`65536..16777216`).
  final int maxLinearMemoryBytes;

  /// Wall-clock epoch timeout (`1..15` ms).
  final int epochTimeoutMs;

  /// Outcome mapped on epoch interruption (`INFRA_RETRYABLE` default).
  final String timeoutOutcome;

  /// Always `true`: host wraps WASM hook execution in PostgreSQL `SAVEPOINT`.
  final bool savepointRequired;

  /// Serializes to JSON matching `axioma-ir-v2.schema.json`.
  Map<String, Object?> toJson() => {
    'hookUid': hookUid,
    'hookId': hookId,
    'dartSymbol': dartSymbol,
    'wasmExport': wasmExport,
    'wasiWorld': wasiWorld,
    'sha256Wasm': sha256Wasm,
    'maxInstructions': maxInstructions,
    'maxLinearMemoryBytes': maxLinearMemoryBytes,
    'epochTimeoutMs': epochTimeoutMs,
    'timeoutOutcome': timeoutOutcome,
    'savepointRequired': savepointRequired,
  };
}

/// Typst print form template specification matching `$defs.printTemplateSpec`.
@immutable
final class PrintTemplateSpec {
  /// Creates a validated Typst print template reference.
  PrintTemplateSpec({
    required this.key,
    required this.typstSourcePath,
    this.pdfProfile = 'PDF_A_2U',
  }) {
    if (!irIdentKeyPattern.hasMatch(key)) {
      throw FormatException('Invalid printTemplate key: $key');
    }
    if (!RegExp(r'^templates/[A-Za-z0-9_/-]+\.typ$').hasMatch(typstSourcePath)) {
      throw FormatException('Invalid typstSourcePath: $typstSourcePath');
    }
    if (pdfProfile != 'PDF_A_2U' && pdfProfile != 'PDF_A_3U_WITH_XML') {
      throw FormatException('Unsupported pdfProfile: $pdfProfile');
    }
  }

  /// Restores from JSON.
  factory PrintTemplateSpec.fromJson(Map<String, Object?> json) =>
      PrintTemplateSpec(
        key: json['key']! as String,
        typstSourcePath: json['typstSourcePath']! as String,
        pdfProfile: json['pdfProfile']! as String,
      );

  /// Template identifier key.
  final String key;

  /// Relative path under `templates/*.typ`.
  final String typstSourcePath;

  /// Output archival PDF profile (`PDF_A_2U` or `PDF_A_3U_WITH_XML`).
  final String pdfProfile;

  /// Serializes to JSON.
  Map<String, Object?> toJson() => {
    'key': key,
    'typstSourcePath': typstSourcePath,
    'pdfProfile': pdfProfile,
  };
}

/// Publish gate cryptographic attestation matching
/// `publishGates.properties.attestation`.
@immutable
final class PublishAttestation {
  /// Creates a publish gate attestation record.
  PublishAttestation({
    required this.verifierId,
    required this.bundleAstSha256,
    required this.verifiedAt,
    this.signatureEd25519,
  }) {
    if (verifierId != 'axioma_ir_gate_v2' &&
        verifierId != 'reghub_notary_v2') {
      throw FormatException('Unsupported attestation verifierId: $verifierId');
    }
    if (!RegExp(r'^sha256:[0-9a-f]{64}$').hasMatch(bundleAstSha256)) {
      throw FormatException('Invalid bundleAstSha256: $bundleAstSha256');
    }
    if (signatureEd25519 != null &&
        !RegExp(r'^[A-Za-z0-9+/]{86}==$').hasMatch(signatureEd25519!)) {
      throw const FormatException(
        'signatureEd25519 must be base64-encoded 64-byte signature',
      );
    }
  }

  /// Restores from JSON.
  factory PublishAttestation.fromJson(Map<String, Object?> json) =>
      PublishAttestation(
        verifierId: json['verifierId']! as String,
        bundleAstSha256: json['bundleAstSha256']! as String,
        verifiedAt: DateTime.parse(json['verifiedAt']! as String).toUtc(),
        signatureEd25519: json['signatureEd25519'] as String?,
      );

  /// Verifier identity (`axioma_ir_gate_v2` or `reghub_notary_v2`).
  final String verifierId;

  /// `sha256:<hex64>` over RFC 8785 JCS bundle JSON excluding `attestation`.
  final String bundleAstSha256;

  /// UTC timestamp when verification occurred.
  final DateTime verifiedAt;

  /// Optional Ed25519 base64 signature.
  final String? signatureEd25519;

  /// Serializes to JSON matching `axioma-ir-v2.schema.json`.
  Map<String, Object?> toJson() => {
    'verifierId': verifierId,
    'bundleAstSha256': bundleAstSha256,
    'verifiedAt': verifiedAt.toUtc().toIso8601String(),
    'signatureEd25519': signatureEd25519,
  };
}

/// Mandatory publish verification gates matching `publishGates` in
/// `axioma-ir-v2.schema.json`.
@immutable
final class PublishGates {
  /// Creates publish gates (all four boolean verification flags must be `true`).
  PublishGates({
    required this.attestation,
    this.axf2dBudgetVerified = true,
    this.referenceLockChecked = true,
    this.glBalanceZeroDeltaVerified = true,
    this.queryCostLeadingOrgIndexVerified = true,
  }) {
    if (!axf2dBudgetVerified ||
        !referenceLockChecked ||
        !glBalanceZeroDeltaVerified ||
        !queryCostLeadingOrgIndexVerified) {
      throw const IrValidationException(
        'All publishGates verification flags must be true',
      );
    }
  }

  /// Restores from JSON.
  factory PublishGates.fromJson(Map<String, Object?> json) => PublishGates(
    axf2dBudgetVerified: json['axf2dBudgetVerified']! as bool,
    referenceLockChecked: json['referenceLockChecked']! as bool,
    glBalanceZeroDeltaVerified: json['glBalanceZeroDeltaVerified']! as bool,
    queryCostLeadingOrgIndexVerified:
        json['queryCostLeadingOrgIndexVerified']! as bool,
    attestation: PublishAttestation.fromJson(
      json['attestation']! as Map<String, Object?>,
    ),
  );

  /// Whether AXF 2D composition budget passed.
  final bool axf2dBudgetVerified;

  /// Whether ReferenceLock cycle & FK restrictions passed.
  final bool referenceLockChecked;

  /// Whether GL trial balance zero-delta checks passed.
  final bool glBalanceZeroDeltaVerified;

  /// Whether leading `org_id` index query-cost checks passed.
  final bool queryCostLeadingOrgIndexVerified;

  /// Bound CI/Notary cryptographic AST hash attestation.
  final PublishAttestation attestation;

  /// Serializes to JSON matching `axioma-ir-v2.schema.json`.
  Map<String, Object?> toJson() => {
    'axf2dBudgetVerified': axf2dBudgetVerified,
    'referenceLockChecked': referenceLockChecked,
    'glBalanceZeroDeltaVerified': glBalanceZeroDeltaVerified,
    'queryCostLeadingOrgIndexVerified': queryCostLeadingOrgIndexVerified,
    'attestation': attestation.toJson(),
  };
}

/// Reference dimension inside an accumulation or information register.
@immutable
final class RegisterDimensionSpec {
  /// Creates a dimension bound to a catalog/document/core entity target.
  RegisterDimensionSpec({required this.key, required this.refTarget}) {
    if (!irIdentKeyPattern.hasMatch(key)) {
      throw FormatException('Invalid dimension key: $key');
    }
    if (refTarget.length < 3 ||
        refTarget.length > 128 ||
        !irRefTargetPattern.hasMatch(refTarget)) {
      throw FormatException('Invalid dimension refTarget: $refTarget');
    }
  }

  /// Restores from JSON.
  factory RegisterDimensionSpec.fromJson(Map<String, Object?> json) =>
      RegisterDimensionSpec(
        key: json['key']! as String,
        refTarget: json['refTarget']! as String,
      );

  /// Dimension column key.
  final String key;

  /// Dotted target entity (`module.entity`).
  final String refTarget;

  /// Serializes to JSON.
  Map<String, Object?> toJson() => {
    'key': key,
    'refTarget': refTarget,
  };
}

/// Numeric resource inside an accumulation register (`money_minor | qty_scaled11`).
@immutable
final class RegisterResourceSpec {
  /// Creates an aggregatable minor/scaled resource specification.
  RegisterResourceSpec({required this.key, required this.kind}) {
    if (!irIdentKeyPattern.hasMatch(key)) {
      throw FormatException('Invalid resource key: $key');
    }
    if (kind != IrFieldType.moneyMinor && kind != IrFieldType.qtyScaled11) {
      throw FormatException(
        'Accumulation register resource kind must be money_minor or '
        'qty_scaled11, got ${kind.wireValue}',
      );
    }
  }

  /// Restores from JSON.
  factory RegisterResourceSpec.fromJson(Map<String, Object?> json) =>
      RegisterResourceSpec(
        key: json['key']! as String,
        kind: IrFieldType.fromWire(json['kind']! as String),
      );

  /// Resource column key.
  final String key;

  /// Fixed-point kind (`money_minor` or `qty_scaled11`).
  final IrFieldType kind;

  /// Serializes to JSON.
  Map<String, Object?> toJson() => {
    'key': key,
    'kind': kind.wireValue,
  };
}

/// Execution semantics classification for steps in a multi-step saga scenario.
enum StepExecutionSemantics {
  /// Reversible pre-pivot step; MUST define [ScenarioStepSpec.compensateTool].
  compensable('compensable'),

  /// Point-of-no-return transaction barrier (at most one per scenario).
  pivot('pivot'),

  /// Post-pivot idempotent step retried forward until completion.
  retriable('retriable');

  const StepExecutionSemantics(this.wireValue);

  /// Wire identifier.
  final String wireValue;

  /// Parses from wire value.
  static StepExecutionSemantics fromWire(String raw) {
    for (final v in values) {
      if (v.wireValue == raw) return v;
    }
    throw FormatException('Unknown StepExecutionSemantics: $raw');
  }
}

/// Compensation window policy (`scenarioSpec.compensationPeriodPolicy`).
enum CompensationPeriodPolicy {
  /// Post reversal in original period if open, else next open period.
  sameOrNextOpenPeriod('same_or_next_open_period'),

  /// Require original period to be open for reversal.
  requireOpenOriginalPeriod('require_open_original_period');

  const CompensationPeriodPolicy(this.wireValue);

  /// Wire identifier.
  final String wireValue;

  /// Parses from wire string.
  static CompensationPeriodPolicy fromWire(String raw) {
    for (final v in values) {
      if (v.wireValue == raw) return v;
    }
    throw FormatException('Unknown CompensationPeriodPolicy: $raw');
  }
}

/// Deterministic single step within [ScenarioSpec].
@immutable
final class ScenarioStepSpec {
  /// Creates a scenario step definition conforming to `$defs.scenarioSpec`.
  ScenarioStepSpec({
    required this.stepId,
    required this.tool,
    this.stepSemantics = StepExecutionSemantics.compensable,
    this.whenExpr,
    this.compensateTool,
  }) {
    if (!irIdentKeyPattern.hasMatch(stepId)) {
      throw FormatException('Invalid scenario stepId: $stepId');
    }
    if (tool.length > 64 || !RegExp(r'^[a-z][a-z0-9]*(_[a-z0-9]+)+$').hasMatch(tool)) {
      throw FormatException('Invalid scenario tool name: $tool');
    }
    if (whenExpr != null && whenExpr!.length > 256) {
      throw const FormatException('whenExpr exceeds 256 chars');
    }
    if (compensateTool != null &&
        (compensateTool!.length > 64 ||
            !RegExp(
              r'^[a-z][a-z0-9]*(_[a-z0-9]+)+$',
            ).hasMatch(compensateTool!))) {
      throw FormatException('Invalid compensateTool name: $compensateTool');
    }
    if (stepSemantics == StepExecutionSemantics.compensable &&
        (compensateTool == null || compensateTool!.isEmpty)) {
      throw FormatException(
        'Compensable step $stepId must declare compensateTool',
      );
    }
  }

  /// Restores from JSON.
  factory ScenarioStepSpec.fromJson(Map<String, Object?> json) =>
      ScenarioStepSpec(
        stepId: json['stepId']! as String,
        stepSemantics: json['stepSemantics'] is String
            ? StepExecutionSemantics.fromWire(json['stepSemantics']! as String)
            : StepExecutionSemantics.compensable,
        tool: json['tool']! as String,
        whenExpr: json['whenExpr'] as String?,
        compensateTool: json['compensateTool'] as String?,
      );

  /// Unique step identifier within the scenario.
  final String stepId;

  /// Saga execution semantics (`compensable`, `pivot`, `retriable`).
  final StepExecutionSemantics stepSemantics;

  /// Canonical MCP/host tool invoked on forward execution.
  final String tool;

  /// Optional conditional guard AXF expression.
  final String? whenExpr;

  /// Deterministic compensating action tool for pre-pivot `compensable` steps.
  final String? compensateTool;

  /// Serializes to JSON matching `axioma-ir-v2.schema.json`.
  Map<String, Object?> toJson() => {
    'stepId': stepId,
    'stepSemantics': stepSemantics.wireValue,
    'tool': tool,
    'whenExpr': whenExpr,
    'compensateTool': compensateTool,
  };
}

/// Common contract across AxiomaIR v2.0 primitive AST nodes.
sealed class AxiomaIrNode {
  const AxiomaIrNode({required this.irUid});

  /// Stable UUIDv7 bound permanently in [IrKeyLedger].
  final String irUid;

  /// Canonical IR primitive kind.
  IrKind get kind;

  /// Developer-facing symbol tracked inside [IrKeyLedger].
  String get symbol;

  /// All typed schema fields declared on this node for reference validation.
  Iterable<IrFieldSpec> get allFields => const [];

  /// Serializes this node to schema-compliant JSON.
  Map<String, Object?> toJson();
}

/// Reference master-data catalog node matching `$defs.catalogSpec`.
@immutable
final class CatalogNode extends AxiomaIrNode {
  /// Creates a catalog node.
  CatalogNode({
    required super.irUid,
    required this.key,
    required List<IrFieldSpec> fields,
    this.temporalMode = CatalogTemporalMode.none,
    this.hierarchyMode = CatalogHierarchyMode.flat,
    CodePolicySpec? codePolicy,
  }) : fields = List.unmodifiable(fields),
       codePolicy = codePolicy ?? CodePolicySpec(prefix: 'CAT-', digits: 5) {
    if (!irUuidV7Pattern.hasMatch(irUid)) {
      throw FormatException('Invalid UUIDv7 irUid on CatalogNode: $irUid');
    }
    if (!irIdentKeyPattern.hasMatch(key)) {
      throw FormatException('Invalid CatalogNode key: $key');
    }
    if (fields.isEmpty) {
      throw const FormatException('CatalogNode fields must not be empty');
    }
  }

  /// Restores from JSON.
  factory CatalogNode.fromJson(Map<String, Object?> json) => CatalogNode(
    irUid: json['irUid']! as String,
    key: json['key']! as String,
    temporalMode: CatalogTemporalMode.fromWire(json['temporalMode']! as String),
    hierarchyMode: CatalogHierarchyMode.fromWire(
      json['hierarchyMode']! as String,
    ),
    codePolicy: CodePolicySpec.fromJson(
      json['codePolicy']! as Map<String, Object?>,
    ),
    fields: [
      for (final f in json['fields']! as List<Object?>)
        IrFieldSpec.fromJson(f! as Map<String, Object?>),
    ],
  );

  /// Catalog key identifier.
  final String key;

  /// Temporal behavior (`none` vs `effectiveDated`).
  final CatalogTemporalMode temporalMode;

  /// Hierarchy posture (`flat` vs `groups_and_items`).
  final CatalogHierarchyMode hierarchyMode;

  /// Auto-numbering policy.
  final CodePolicySpec codePolicy;

  /// Schema attributes (`minItems: 1`).
  final List<IrFieldSpec> fields;

  @override
  IrKind get kind => IrKind.catalog;

  @override
  String get symbol => key;

  @override
  Iterable<IrFieldSpec> get allFields => fields;

  @override
  Map<String, Object?> toJson() => {
    'irUid': irUid,
    'key': key,
    'temporalMode': temporalMode.wireValue,
    'hierarchyMode': hierarchyMode.wireValue,
    'codePolicy': codePolicy.toJson(),
    'fields': [for (final f in fields) f.toJson()],
  };
}

/// Transactional document node matching `$defs.documentSpec`.
@immutable
final class DocumentNode extends AxiomaIrNode {
  /// Creates a transactional document node preserving header fields, named
  /// tabular line collections, posting rules, WASI hooks, and print templates.
  DocumentNode({
    required super.irUid,
    required this.key,
    required List<IrFieldSpec> headerFields,
    List<LineCollectionSpec> lineCollections = const [],
    List<DeclarativePostingRule> postingRules = const [],
    List<ProCodeHookRef> proCodeHooks = const [],
    List<PrintTemplateSpec> printTemplates = const [],
    this.numeratorPolicy = 'late_bound_gapless_year',
  }) : headerFields = List.unmodifiable(headerFields),
       lineCollections = List.unmodifiable(lineCollections),
       postingRules = List.unmodifiable(postingRules),
       proCodeHooks = List.unmodifiable(proCodeHooks),
       printTemplates = List.unmodifiable(printTemplates) {
    if (!irUuidV7Pattern.hasMatch(irUid)) {
      throw FormatException('Invalid UUIDv7 irUid on DocumentNode: $irUid');
    }
    if (!irIdentKeyPattern.hasMatch(key)) {
      throw FormatException('Invalid DocumentNode key: $key');
    }
    if (numeratorPolicy != 'late_bound_gapless_year' &&
        numeratorPolicy != 'late_bound_gapless_month') {
      throw FormatException('Unsupported numeratorPolicy: $numeratorPolicy');
    }
  }

  /// Restores from JSON.
  factory DocumentNode.fromJson(Map<String, Object?> json) => DocumentNode(
    irUid: json['irUid']! as String,
    key: json['key']! as String,
    numeratorPolicy: json['numeratorPolicy']! as String,
    headerFields: [
      for (final f in json['headerFields']! as List<Object?>)
        IrFieldSpec.fromJson(f! as Map<String, Object?>),
    ],
    lineCollections: [
      for (final lc in json['lineCollections']! as List<Object?>)
        LineCollectionSpec.fromJson(lc! as Map<String, Object?>),
    ],
    postingRules: [
      for (final r in json['postingRules']! as List<Object?>)
        DeclarativePostingRule.fromJson(r! as Map<String, Object?>),
    ],
    proCodeHooks: [
      for (final h in json['proCodeHooks']! as List<Object?>)
        ProCodeHookRef.fromJson(h! as Map<String, Object?>),
    ],
    printTemplates: [
      for (final p in json['printTemplates']! as List<Object?>)
        PrintTemplateSpec.fromJson(p! as Map<String, Object?>),
    ],
  );

  /// Document key identifier.
  final String key;

  /// Late-bound numerator cadence (`late_bound_gapless_year|month`).
  final String numeratorPolicy;

  /// Header fields.
  final List<IrFieldSpec> headerFields;

  /// Named tabular line collections (`routes`, `lines`, etc.).
  final List<LineCollectionSpec> lineCollections;

  /// Declarative double-entry posting rules.
  final List<DeclarativePostingRule> postingRules;

  /// WASI 0.2 sandboxed posting hooks (`module_hooks.wasm`).
  final List<ProCodeHookRef> proCodeHooks;

  /// Associated Typst PDF/A print templates.
  final List<PrintTemplateSpec> printTemplates;

  @override
  IrKind get kind => IrKind.document;

  @override
  String get symbol => key;

  @override
  Iterable<IrFieldSpec> get allFields => [
    ...headerFields,
    for (final lc in lineCollections) ...lc.fields,
  ];

  @override
  Map<String, Object?> toJson() => {
    'irUid': irUid,
    'key': key,
    'numeratorPolicy': numeratorPolicy,
    'headerFields': [for (final f in headerFields) f.toJson()],
    'lineCollections': [for (final lc in lineCollections) lc.toJson()],
    'postingRules': [for (final r in postingRules) r.toJson()],
    'proCodeHooks': [for (final h in proCodeHooks) h.toJson()],
    'printTemplates': [for (final p in printTemplates) p.toJson()],
  };
}

/// Accumulation register node matching `$defs.accumulationRegisterSpec`.
@immutable
final class AccumulationRegisterNode extends AxiomaIrNode {
  /// Creates an accumulation register node.
  AccumulationRegisterNode({
    required super.irUid,
    required this.key,
    required List<RegisterDimensionSpec> dimensions,
    required List<RegisterResourceSpec> resources,
    this.registerKind = 'balances',
    this.checkpointGrain = 'month',
  }) : dimensions = List.unmodifiable(dimensions),
       resources = List.unmodifiable(resources) {
    if (!irUuidV7Pattern.hasMatch(irUid)) {
      throw FormatException(
        'Invalid UUIDv7 irUid on AccumulationRegisterNode: $irUid',
      );
    }
    if (!irIdentKeyPattern.hasMatch(key)) {
      throw FormatException('Invalid AccumulationRegisterNode key: $key');
    }
    if (registerKind != 'balances' && registerKind != 'turnovers') {
      throw FormatException('Unsupported registerKind: $registerKind');
    }
    if (checkpointGrain != 'month') {
      throw FormatException('Unsupported checkpointGrain: $checkpointGrain');
    }
    if (dimensions.isEmpty || resources.isEmpty) {
      throw const FormatException(
        'AccumulationRegisterNode requires at least 1 dimension and 1 resource',
      );
    }
  }

  /// Restores from JSON.
  factory AccumulationRegisterNode.fromJson(Map<String, Object?> json) =>
      AccumulationRegisterNode(
        irUid: json['irUid']! as String,
        key: json['key']! as String,
        registerKind: json['registerKind']! as String,
        checkpointGrain: json['checkpointGrain']! as String,
        dimensions: [
          for (final d in json['dimensions']! as List<Object?>)
            RegisterDimensionSpec.fromJson(d! as Map<String, Object?>),
        ],
        resources: [
          for (final r in json['resources']! as List<Object?>)
            RegisterResourceSpec.fromJson(r! as Map<String, Object?>),
        ],
      );

  /// Register key.
  final String key;

  /// Mode (`balances` vs `turnovers`).
  final String registerKind;

  /// Closing snapshot granularity (`'month'`).
  final String checkpointGrain;

  /// Reference dimensions (`minItems: 1`).
  final List<RegisterDimensionSpec> dimensions;

  /// Fixed-point numeric resources (`minItems: 1`).
  final List<RegisterResourceSpec> resources;

  @override
  IrKind get kind => IrKind.accumulationRegister;

  @override
  String get symbol => key;

  @override
  Map<String, Object?> toJson() => {
    'irUid': irUid,
    'key': key,
    'registerKind': registerKind,
    'checkpointGrain': checkpointGrain,
    'dimensions': [for (final d in dimensions) d.toJson()],
    'resources': [for (final r in resources) r.toJson()],
  };
}

/// Bitemporal information register matching `$defs.infoRegisterSpec`.
@immutable
final class InfoRegisterNode extends AxiomaIrNode {
  /// Creates an information register node (`bitemporal` is always `true`).
  InfoRegisterNode({
    required super.irUid,
    required this.key,
    required List<RegisterDimensionSpec> dimensions,
    required List<IrFieldSpec> fields,
    this.periodicity = 'day',
    this.bitemporal = true,
  }) : dimensions = List.unmodifiable(dimensions),
       fields = List.unmodifiable(fields) {
    if (!irUuidV7Pattern.hasMatch(irUid)) {
      throw FormatException(
        'Invalid UUIDv7 irUid on InfoRegisterNode: $irUid',
      );
    }
    if (!irIdentKeyPattern.hasMatch(key)) {
      throw FormatException('Invalid InfoRegisterNode key: $key');
    }
    if (!const {'non_periodic', 'day', 'month'}.contains(periodicity)) {
      throw FormatException('Unsupported periodicity: $periodicity');
    }
    if (!bitemporal) {
      throw const FormatException('InfoRegisterNode must be bitemporal=true');
    }
    if (dimensions.isEmpty || fields.isEmpty) {
      throw const FormatException(
        'InfoRegisterNode requires >= 1 dimension and >= 1 field',
      );
    }
  }

  /// Restores from JSON.
  factory InfoRegisterNode.fromJson(Map<String, Object?> json) =>
      InfoRegisterNode(
        irUid: json['irUid']! as String,
        key: json['key']! as String,
        periodicity: json['periodicity']! as String,
        bitemporal: json['bitemporal']! as bool,
        dimensions: [
          for (final d in json['dimensions']! as List<Object?>)
            RegisterDimensionSpec.fromJson(d! as Map<String, Object?>),
        ],
        fields: [
          for (final f in json['fields']! as List<Object?>)
            IrFieldSpec.fromJson(f! as Map<String, Object?>),
        ],
      );

  /// Register key.
  final String key;

  /// Periodicity (`non_periodic`, `day`, `month`).
  final String periodicity;

  /// Always `true`: `[valid_from, valid_to) x [tx_from, tx_to)`.
  final bool bitemporal;

  /// Key lookup dimensions.
  final List<RegisterDimensionSpec> dimensions;

  /// Resource/value fields.
  final List<IrFieldSpec> fields;

  @override
  IrKind get kind => IrKind.infoRegister;

  @override
  String get symbol => key;

  @override
  Iterable<IrFieldSpec> get allFields => fields;

  @override
  Map<String, Object?> toJson() => {
    'irUid': irUid,
    'key': key,
    'periodicity': periodicity,
    'bitemporal': bitemporal,
    'dimensions': [for (final d in dimensions) d.toJson()],
    'fields': [for (final f in fields) f.toJson()],
  };
}

/// Calculation register node matching `$defs.calculationRegisterSpec`.
@immutable
final class CalculationRegisterNode extends AxiomaIrNode {
  /// Creates a calculation register node.
  CalculationRegisterNode({
    required super.irUid,
    required this.key,
    this.dualPeriodActionRegistration = true,
    List<String> displacingCalcTypes = const [],
  }) : displacingCalcTypes = List.unmodifiable(displacingCalcTypes) {
    if (!irUuidV7Pattern.hasMatch(irUid)) {
      throw FormatException(
        'Invalid UUIDv7 irUid on CalculationRegisterNode: $irUid',
      );
    }
    if (!irIdentKeyPattern.hasMatch(key)) {
      throw FormatException('Invalid CalculationRegisterNode key: $key');
    }
    if (!dualPeriodActionRegistration) {
      throw const FormatException(
        'CalculationRegisterNode requires dualPeriodActionRegistration=true',
      );
    }
    for (final calcType in displacingCalcTypes) {
      if (!irIdentKeyPattern.hasMatch(calcType)) {
        throw FormatException('Invalid displacingCalcType key: $calcType');
      }
    }
  }

  /// Restores from JSON.
  factory CalculationRegisterNode.fromJson(Map<String, Object?> json) =>
      CalculationRegisterNode(
        irUid: json['irUid']! as String,
        key: json['key']! as String,
        dualPeriodActionRegistration:
            json['dualPeriodActionRegistration']! as bool,
        displacingCalcTypes: [
          for (final t in json['displacingCalcTypes']! as List<Object?>)
            t! as String,
        ],
      );

  /// Register key.
  final String key;

  /// Always `true`: stores both action period and registration period.
  final bool dualPeriodActionRegistration;

  /// Predecessor calculation type keys that displace this register.
  final List<String> displacingCalcTypes;

  @override
  IrKind get kind => IrKind.calculationRegister;

  @override
  String get symbol => key;

  @override
  Map<String, Object?> toJson() => {
    'irUid': irUid,
    'key': key,
    'dualPeriodActionRegistration': dualPeriodActionRegistration,
    'displacingCalcTypes': displacingCalcTypes,
  };
}

/// Semantic analytical report node matching `$defs.semanticReportSpec`.
@immutable
final class ReportNode extends AxiomaIrNode {
  /// Creates a semantic report node banning transitive child fan-out.
  ReportNode({
    required super.irUid,
    required this.key,
    required this.rootEntity,
    required List<String> childAggregateBranches,
    required List<String> measures,
    this.mandatoryTwoLegSensitiveMask = true,
  }) : childAggregateBranches = List.unmodifiable(childAggregateBranches),
       measures = List.unmodifiable(measures) {
    if (!irUuidV7Pattern.hasMatch(irUid)) {
      throw FormatException('Invalid UUIDv7 irUid on ReportNode: $irUid');
    }
    if (!irIdentKeyPattern.hasMatch(key)) {
      throw FormatException('Invalid ReportNode key: $key');
    }
    if (rootEntity.isEmpty || rootEntity.length > 128) {
      throw const FormatException('rootEntity must be 1..128 chars');
    }
    for (final branch in childAggregateBranches) {
      if (branch.isEmpty ||
          branch.length > 64 ||
          branch.contains('.') ||
          branch.contains('/')) {
        throw FormatException(
          'Fan-out nested childAggregateBranches banned: $branch',
        );
      }
    }
    if (measures.isEmpty) {
      throw const FormatException('ReportNode requires >= 1 measure');
    }
    for (final m in measures) {
      if (!irIdentKeyPattern.hasMatch(m)) {
        throw FormatException('Invalid measure key on ReportNode: $m');
      }
    }
    if (!mandatoryTwoLegSensitiveMask) {
      throw const FormatException(
        'ReportNode requires mandatoryTwoLegSensitiveMask=true',
      );
    }
  }

  /// Restores from JSON.
  factory ReportNode.fromJson(Map<String, Object?> json) => ReportNode(
    irUid: json['irUid']! as String,
    key: json['key']! as String,
    rootEntity: json['rootEntity']! as String,
    childAggregateBranches: [
      for (final b in json['childAggregateBranches']! as List<Object?>)
        b! as String,
    ],
    measures: [
      for (final m in json['measures']! as List<Object?>) m! as String,
    ],
    mandatoryTwoLegSensitiveMask: json['mandatoryTwoLegSensitiveMask']! as bool,
  );

  /// Report key identifier.
  final String key;

  /// Root entity FQN (`module.entity`).
  final String rootEntity;

  /// Single-level child aggregate branches (`withChildAggregates` cap).
  final List<String> childAggregateBranches;

  /// Measure keys (`minItems: 1`).
  final List<String> measures;

  /// Always `true`: host two-leg authorization mask enforced on sensitive data.
  final bool mandatoryTwoLegSensitiveMask;

  @override
  IrKind get kind => IrKind.report;

  @override
  String get symbol => key;

  @override
  Map<String, Object?> toJson() => {
    'irUid': irUid,
    'key': key,
    'rootEntity': rootEntity,
    'childAggregateBranches': childAggregateBranches,
    'measures': measures,
    'mandatoryTwoLegSensitiveMask': mandatoryTwoLegSensitiveMask,
  };
}

/// AXF UI page node matching `$defs.axfPageSpec`.
@immutable
final class PageNode extends AxiomaIrNode {
  /// Creates an AXF 2D-budget-enforced UI page definition.
  PageNode({
    required super.irUid,
    required this.route,
    this.layout = 'list',
    this.maxNestingDepth = 2,
    this.primaryActionCount = 1,
    List<String> slots = const ['#ext_fields'],
    Map<String, String> visibleRules = const {},
  }) : slots = List.unmodifiable(slots),
       visibleRules = Map.unmodifiable(visibleRules) {
    if (!irUuidV7Pattern.hasMatch(irUid)) {
      throw FormatException('Invalid UUIDv7 irUid on PageNode: $irUid');
    }
    if (!RegExp(r'^/[a-z0-9_/-]+$').hasMatch(route)) {
      throw FormatException('Invalid AXF page route: $route');
    }
    if (!const {'list', 'detailSplit', 'dashboard'}.contains(layout)) {
      throw FormatException('Unsupported AXF page layout: $layout');
    }
    if (maxNestingDepth < 1 || maxNestingDepth > 2) {
      throw const IrValidationException(
        'AXF 2D composition budget limits maxNestingDepth to 1..2',
      );
    }
    if (primaryActionCount < 0 || primaryActionCount > 1) {
      throw const IrValidationException(
        'AXF budget allows at most 1 primaryActionCount (0..1)',
      );
    }
    for (final slot in slots) {
      if (!const {
        '#ext_fields',
        '#plugin_tabs',
        'header.actions',
      }.contains(slot)) {
        throw FormatException('Unsupported AXF slot: $slot');
      }
    }
    for (final entry in visibleRules.entries) {
      if (!irIdentKeyPattern.hasMatch(entry.key) || entry.value.length > 256) {
        throw FormatException('Invalid visibleRule entry: ${entry.key}');
      }
    }
  }

  /// Restores from JSON.
  factory PageNode.fromJson(Map<String, Object?> json) => PageNode(
    irUid: json['irUid']! as String,
    route: json['route']! as String,
    layout: json['layout']! as String,
    maxNestingDepth: json['maxNestingDepth']! as int,
    primaryActionCount: json['primaryActionCount']! as int,
    slots: [
      for (final s in json['slots']! as List<Object?>) s! as String,
    ],
    visibleRules: {
      for (final e in (json['visibleRules']! as Map<String, Object?>).entries)
        e.key: e.value! as String,
    },
  );

  /// Route path (`^/[a-z0-9_/-]+$`).
  final String route;

  /// Layout shell (`list`, `detailSplit`, `dashboard`).
  final String layout;

  /// AXF 2D nesting depth (`1..2`).
  final int maxNestingDepth;

  /// Primary CTA cap (`0..1`).
  final int primaryActionCount;

  /// Declared extension slots.
  final List<String> slots;

  /// Visibility expressions keyed by rule id.
  final Map<String, String> visibleRules;

  @override
  IrKind get kind => IrKind.page;

  @override
  String get symbol => route
      .replaceFirst(RegExp('^/+'), '')
      .replaceAll('/', '_')
      .replaceAll('-', '_');

  @override
  Map<String, Object?> toJson() => {
    'irUid': irUid,
    'route': route,
    'layout': layout,
    'maxNestingDepth': maxNestingDepth,
    'primaryActionCount': primaryActionCount,
    'slots': slots,
    'visibleRules': visibleRules,
  };
}

/// Role capability and SoD declaration matching `$defs.roleSpec`.
@immutable
final class RoleNode extends AxiomaIrNode {
  /// Creates a role specification bound to a host persona.
  RoleNode({
    required super.irUid,
    required this.key,
    required this.personaBinding,
    required List<String> abilities,
    this.sodMode = 'advisory',
  }) : abilities = List.unmodifiable(abilities) {
    if (!irUuidV7Pattern.hasMatch(irUid)) {
      throw FormatException('Invalid UUIDv7 irUid on RoleNode: $irUid');
    }
    if (!irIdentKeyPattern.hasMatch(key)) {
      throw FormatException('Invalid RoleNode key: $key');
    }
    if (!const {
      'owner',
      'chief_accountant',
      'accountant_primary',
      'treasurer',
      'hr_payroll',
      'warehouse_manager',
      'sales_manager',
      'external_auditor',
    }.contains(personaBinding)) {
      throw FormatException('Unsupported personaBinding: $personaBinding');
    }
    if (abilities.isEmpty) {
      throw const FormatException('RoleNode requires >= 1 ability');
    }
    if (sodMode != 'advisory' && sodMode != 'strict') {
      throw FormatException('Unsupported sodMode: $sodMode');
    }
  }

  /// Restores from JSON.
  factory RoleNode.fromJson(Map<String, Object?> json) => RoleNode(
    irUid: json['irUid']! as String,
    key: json['key']! as String,
    personaBinding: json['personaBinding']! as String,
    abilities: [
      for (final a in json['abilities']! as List<Object?>) a! as String,
    ],
    sodMode: json['sodMode']! as String,
  );

  /// Role key identifier.
  final String key;

  /// Bound host ERP persona.
  final String personaBinding;

  /// Non-empty permission abilities granted.
  final List<String> abilities;

  /// Separation-of-duties posture (`advisory` or `strict`).
  final String sodMode;

  @override
  IrKind get kind => IrKind.role;

  @override
  String get symbol => key;

  @override
  Map<String, Object?> toJson() => {
    'irUid': irUid,
    'key': key,
    'personaBinding': personaBinding,
    'abilities': abilities,
    'sodMode': sodMode,
  };
}

/// Multi-step compensating scenario specification matching `$defs.scenarioSpec`.
@immutable
final class ScenarioSpec extends AxiomaIrNode {
  /// Creates a scenario saga verifying ordering of
  /// `compensable* -> pivot? -> retriable*`.
  ScenarioSpec({
    required super.irUid,
    required this.key,
    required List<ScenarioStepSpec> steps,
    this.specRev = 'v1',
    this.compensationPeriodPolicy =
        CompensationPeriodPolicy.sameOrNextOpenPeriod,
  }) : steps = List.unmodifiable(steps) {
    if (!irUuidV7Pattern.hasMatch(irUid)) {
      throw FormatException('Invalid UUIDv7 irUid on ScenarioSpec: $irUid');
    }
    if (!irIdentKeyPattern.hasMatch(key)) {
      throw FormatException('Invalid ScenarioSpec key: $key');
    }
    if (specRev != 'v1') {
      throw FormatException('Unsupported scenario specRev: $specRev');
    }
    if (steps.isEmpty || steps.length > 64) {
      throw const FormatException('ScenarioSpec steps must have 1..64 items');
    }
    var seenPivotOrRetriable = false;
    var pivotCount = 0;
    for (final step in steps) {
      if (step.stepSemantics == StepExecutionSemantics.compensable &&
          seenPivotOrRetriable) {
        throw const IrValidationException(
          'Compensable step cannot follow a pivot or retriable step',
        );
      }
      if (step.stepSemantics == StepExecutionSemantics.pivot) {
        pivotCount++;
        if (pivotCount > 1) {
          throw const IrValidationException(
            'Scenario may contain at most one pivot step',
          );
        }
        seenPivotOrRetriable = true;
      }
      if (step.stepSemantics == StepExecutionSemantics.retriable) {
        seenPivotOrRetriable = true;
      }
    }
  }

  /// Restores from JSON.
  factory ScenarioSpec.fromJson(Map<String, Object?> json) => ScenarioSpec(
    irUid: json['irUid']! as String,
    key: json['key']! as String,
    specRev: json['specRev']! as String,
    compensationPeriodPolicy: json['compensationPeriodPolicy'] is String
        ? CompensationPeriodPolicy.fromWire(
            json['compensationPeriodPolicy']! as String,
          )
        : CompensationPeriodPolicy.sameOrNextOpenPeriod,
    steps: [
      for (final s in json['steps']! as List<Object?>)
        ScenarioStepSpec.fromJson(s! as Map<String, Object?>),
    ],
  );

  /// Terminal outcome status recorded when a saga step was skipped/neutralized
  /// via deterministic compensation before commit (`COMPENSATED_NOOP`).
  static const String compensatedNoopStatus = 'COMPENSATED_NOOP';

  /// Derives deterministic forward-execution idempotency key (`K_exec`).
  static String deriveExecIdempotencyKey({
    required String runId,
    required String stepId,
  }) => 'scn:${_sha256Short('$runId\x1f$stepId\x1fexec')}';

  /// Derives deterministic backward-compensation idempotency key (`K_comp`).
  static String deriveCompIdempotencyKey({
    required String runId,
    required String stepId,
  }) => 'scn:${_sha256Short('$runId\x1f$stepId\x1fcomp')}';

  static String _sha256Short(String input) {
    final digest = sha256.convert(utf8.encode(input));
    return digest.toString().substring(0, 32);
  }

  /// Scenario key identifier.
  final String key;

  /// Protocol spec revision (`'v1'`).
  final String specRev;

  /// Period reversal policy when compensating in a later closing period.
  final CompensationPeriodPolicy compensationPeriodPolicy;

  /// Ordered steps (`1..64`).
  final List<ScenarioStepSpec> steps;

  @override
  IrKind get kind => IrKind.scenario;

  @override
  String get symbol => key;

  @override
  Map<String, Object?> toJson() => {
    'irUid': irUid,
    'key': key,
    'specRev': specRev,
    'compensationPeriodPolicy': compensationPeriodPolicy.wireValue,
    'steps': [for (final s in steps) s.toJson()],
  };
}

/// Persistent execution/compensation state of a single scenario step.
enum ScenarioStepStatus {
  /// Step forward action executed and committed under `K_exec`.
  executed('EXECUTED'),

  /// Step forward action was reversed via `K_comp`.
  compensated('COMPENSATED'),

  /// Step was neutralized prior to forward commit via an atomic
  /// `COMPENSATED_NOOP` tombstone so late/retried forward execution is skipped.
  compensatedNoop(ScenarioSpec.compensatedNoopStatus);

  const ScenarioStepStatus(this.wireValue);

  /// Wire status identifier.
  final String wireValue;

  /// Parses from wire status string.
  static ScenarioStepStatus fromWire(String raw) {
    for (final v in values) {
      if (v.wireValue == raw) return v;
    }
    throw FormatException('Unknown ScenarioStepStatus: $raw');
  }
}

/// Immutable ledger record binding `K_exec` and `K_comp` for one step.
@immutable
final class ScenarioStepLedgerRecord {
  /// Creates a step ledger record.
  ScenarioStepLedgerRecord({
    required this.runId,
    required this.stepId,
    required this.execKey,
    required this.compKey,
    required this.status,
    Map<String, Object?> result = const {},
  }) : result = Map.unmodifiable(result);

  /// Scenario run identifier.
  final String runId;

  /// Step identifier within the scenario.
  final String stepId;

  /// Deterministic forward-execution idempotency key (`K_exec`).
  final String execKey;

  /// Deterministic backward-compensation idempotency key (`K_comp`).
  final String compKey;

  /// Recorded terminal/current step status.
  final ScenarioStepStatus status;

  /// Optional structured step payload/tombstone metadata.
  final Map<String, Object?> result;
}

/// Transactional handle for atomic scenario step & `COMPENSATED_NOOP` tombstone
/// reads/writes.
abstract interface class ScenarioStepLedgerTx {
  /// Reads record indexed by forward key `K_exec`.
  ScenarioStepLedgerRecord? getByExecKey(String execKey);

  /// Reads record indexed by compensation key `K_comp`.
  ScenarioStepLedgerRecord? getByCompKey(String compKey);

  /// Atomically writes [record] under both `K_exec` and `K_comp`.
  void putAtomic(ScenarioStepLedgerRecord record);
}

/// Transactional store port backing [ScenarioStepExecutor].
abstract interface class ScenarioStepLedgerStore {
  /// Runs [body] atomically (rolling back all writes on exception).
  Future<T> runAtomic<T>(Future<T> Function(ScenarioStepLedgerTx tx) body);
}

/// In-memory atomic [ScenarioStepLedgerStore] with rollback on error.
final class InMemoryScenarioStepLedgerStore implements ScenarioStepLedgerStore {
  final Map<String, ScenarioStepLedgerRecord> _byExecKey = {};
  final Map<String, ScenarioStepLedgerRecord> _byCompKey = {};
  Future<void> _tail = Future<void>.value();

  /// Reads current committed state for [execKey].
  ScenarioStepLedgerRecord? readByExecKey(String execKey) => _byExecKey[execKey];

  /// Reads current committed state for [compKey].
  ScenarioStepLedgerRecord? readByCompKey(String compKey) => _byCompKey[compKey];

  @override
  Future<T> runAtomic<T>(Future<T> Function(ScenarioStepLedgerTx tx) body) {
    final completer = Completer<T>();
    _tail = _tail.catchError((Object _) {}).then((_) async {
      final stagedExec = Map<String, ScenarioStepLedgerRecord>.of(_byExecKey);
      final stagedComp = Map<String, ScenarioStepLedgerRecord>.of(_byCompKey);
      final tx = _InMemoryScenarioStepLedgerTx(stagedExec, stagedComp);
      try {
        final result = await body(tx);
        _byExecKey
          ..clear()
          ..addAll(stagedExec);
        _byCompKey
          ..clear()
          ..addAll(stagedComp);
        completer.complete(result);
      } on Object catch (err, st) {
        completer.completeError(err, st);
      }
    });
    return completer.future;
  }
}

final class _InMemoryScenarioStepLedgerTx implements ScenarioStepLedgerTx {
  _InMemoryScenarioStepLedgerTx(this._byExec, this._byComp);

  final Map<String, ScenarioStepLedgerRecord> _byExec;
  final Map<String, ScenarioStepLedgerRecord> _byComp;

  @override
  ScenarioStepLedgerRecord? getByExecKey(String execKey) => _byExec[execKey];

  @override
  ScenarioStepLedgerRecord? getByCompKey(String compKey) => _byComp[compKey];

  @override
  void putAtomic(ScenarioStepLedgerRecord record) {
    _byExec[record.execKey] = record;
    if (record.status != ScenarioStepStatus.executed) {
      _byComp[record.compKey] = record;
    }
  }
}

/// Deterministic saga step executor enforcing atomic `COMPENSATED_NOOP`
/// tombstones and short-circuiting late/re-executed forward steps.
final class ScenarioStepExecutor {
  /// Creates an executor backed by an atomic [store].
  const ScenarioStepExecutor(this.store);

  /// Atomic step ledger & tombstone store.
  final ScenarioStepLedgerStore store;

  /// Executes [step] forward under `K_exec` unless already executed or
  /// neutralized by a `COMPENSATED_NOOP` tombstone.
  Future<ScenarioStepLedgerRecord> executeStep({
    required String runId,
    required ScenarioStepSpec step,
    required Future<Map<String, Object?>> Function(String execIdempotencyKey)
    onExecute,
  }) => store.runAtomic((tx) async {
    final execKey = ScenarioSpec.deriveExecIdempotencyKey(
      runId: runId,
      stepId: step.stepId,
    );
    final compKey = ScenarioSpec.deriveCompIdempotencyKey(
      runId: runId,
      stepId: step.stepId,
    );
    final existing = tx.getByExecKey(execKey);
    if (existing != null) {
      return existing;
    }
    final result = await onExecute(execKey);
    final record = ScenarioStepLedgerRecord(
      runId: runId,
      stepId: step.stepId,
      execKey: execKey,
      compKey: compKey,
      status: ScenarioStepStatus.executed,
      result: result,
    );
    tx.putAtomic(record);
    return record;
  });

  /// Compensates [step] under `K_comp`. If forward execution never committed,
  /// atomically writes a `COMPENSATED_NOOP` tombstone under both `K_exec` and
  /// `K_comp` so any later forward re-execution returns `COMPENSATED_NOOP`
  /// without invoking `onExecute`.
  Future<ScenarioStepLedgerRecord> compensateStep({
    required String runId,
    required ScenarioStepSpec step,
    Future<Map<String, Object?>> Function(String compIdempotencyKey)?
    onCompensate,
  }) => store.runAtomic((tx) async {
    final execKey = ScenarioSpec.deriveExecIdempotencyKey(
      runId: runId,
      stepId: step.stepId,
    );
    final compKey = ScenarioSpec.deriveCompIdempotencyKey(
      runId: runId,
      stepId: step.stepId,
    );
    final existingComp = tx.getByCompKey(compKey);
    if (existingComp != null) {
      return existingComp;
    }
    final existingExec = tx.getByExecKey(execKey);
    if (existingExec == null) {
      final tombstone = ScenarioStepLedgerRecord(
        runId: runId,
        stepId: step.stepId,
        execKey: execKey,
        compKey: compKey,
        status: ScenarioStepStatus.compensatedNoop,
        result: const {
          'status': ScenarioSpec.compensatedNoopStatus,
          'tombstone': true,
        },
      );
      tx.putAtomic(tombstone);
      return tombstone;
    }
    if (existingExec.status == ScenarioStepStatus.compensatedNoop ||
        existingExec.status == ScenarioStepStatus.compensated) {
      return existingExec;
    }
    if (step.stepSemantics != StepExecutionSemantics.compensable) {
      throw IrValidationException(
        'Cannot compensate non-compensable step ${step.stepId}',
      );
    }
    final compResult = onCompensate != null
        ? await onCompensate(compKey)
        : const <String, Object?>{};
    final compensated = ScenarioStepLedgerRecord(
      runId: runId,
      stepId: step.stepId,
      execKey: execKey,
      compKey: compKey,
      status: ScenarioStepStatus.compensated,
      result: compResult,
    );
    tx.putAtomic(compensated);
    return compensated;
  });
}

/// Exception thrown when [AxiomaIrBundle.validate] finds a `required`
/// reference cycle via Tarjan SCC.
final class IrCycleException implements Exception {
  /// Creates a cycle exception listing nodes participating in the cycle.
  IrCycleException(List<String> cyclePath)
    : cyclePath = List.unmodifiable(cyclePath);

  /// Cycle path of node keys/UUIDv7s.
  final List<String> cyclePath;

  @override
  String toString() => 'IrCycleException: cycle in ${cyclePath.join(' -> ')}';
}

/// Exception thrown when structural or publish-gate validation fails.
final class IrValidationException implements Exception {
  /// Creates an IR validation exception.
  const IrValidationException(this.message);

  /// Failure reason.
  final String message;

  @override
  String toString() => 'IrValidationException: $message';
}

/// Canonical AxiomaIR v2.0 bidirectional application bundle matching
/// `axioma-ir-v2.schema.json`.
@immutable
final class AxiomaIrBundle {
  /// Creates a validated [AxiomaIrBundle] carrying all 17 canonical root
  /// properties (`axioma.ir.bundle.v2`, `irVersion: '2.0'`).
  AxiomaIrBundle({
    required this.moduleKey,
    required this.version,
    required this.title,
    required this.keyLedger,
    required this.publishGates,
    this.schema = currentSchema,
    this.irVersion = currentIrVersion,
    this.storageTier = StorageTier.zeroDdlCst,
    List<CatalogNode> catalogs = const [],
    List<DocumentNode> documents = const [],
    List<AccumulationRegisterNode> accumulationRegisters = const [],
    List<InfoRegisterNode> infoRegisters = const [],
    List<CalculationRegisterNode> calculationRegisters = const [],
    List<ReportNode> reports = const [],
    List<RoleNode> roles = const [],
    List<PageNode> pages = const [],
    List<ScenarioSpec> scenarios = const [],
  }) : catalogs = List.unmodifiable(catalogs),
       documents = List.unmodifiable(documents),
       accumulationRegisters = List.unmodifiable(accumulationRegisters),
       infoRegisters = List.unmodifiable(infoRegisters),
       calculationRegisters = List.unmodifiable(calculationRegisters),
       reports = List.unmodifiable(reports),
       roles = List.unmodifiable(roles),
       pages = List.unmodifiable(pages),
       scenarios = List.unmodifiable(scenarios) {
    if (schema != currentSchema) {
      throw FormatException('Unsupported IR bundle schema: $schema');
    }
    if (irVersion != currentIrVersion) {
      throw FormatException('Unsupported irVersion: $irVersion');
    }
    if (moduleKey.length > 64 ||
        !RegExp(r'^[a-z][a-z0-9_.]*[a-z0-9]$').hasMatch(moduleKey)) {
      throw FormatException('Invalid moduleKey: $moduleKey');
    }
    if (!RegExp(r'^[0-9]+\.[0-9]+\.[0-9]+$').hasMatch(version)) {
      throw FormatException('Invalid semver version: $version');
    }
    if (title.isEmpty || title.length > 200) {
      throw const FormatException('title must be 1..200 chars');
    }
  }

  /// Builds an [AxiomaIrBundle] with an automatically computed
  /// `publishGates.attestation.bundleAstSha256` hash over the JCS bundle body.
  factory AxiomaIrBundle.withComputedAttestation({
    required String moduleKey,
    required String version,
    required String title,
    required IrKeyLedger keyLedger,
    required DateTime verifiedAt,
    String verifierId = 'axioma_ir_gate_v2',
    String? signatureEd25519,
    StorageTier storageTier = StorageTier.zeroDdlCst,
    List<CatalogNode> catalogs = const [],
    List<DocumentNode> documents = const [],
    List<AccumulationRegisterNode> accumulationRegisters = const [],
    List<InfoRegisterNode> infoRegisters = const [],
    List<CalculationRegisterNode> calculationRegisters = const [],
    List<ReportNode> reports = const [],
    List<RoleNode> roles = const [],
    List<PageNode> pages = const [],
    List<ScenarioSpec> scenarios = const [],
  }) {
    final stub = AxiomaIrBundle(
      moduleKey: moduleKey,
      version: version,
      title: title,
      storageTier: storageTier,
      keyLedger: keyLedger,
      publishGates: PublishGates(
        attestation: PublishAttestation(
          verifierId: verifierId,
          bundleAstSha256: 'sha256:${'0' * 64}',
          verifiedAt: verifiedAt,
          signatureEd25519: signatureEd25519,
        ),
      ),
      catalogs: catalogs,
      documents: documents,
      accumulationRegisters: accumulationRegisters,
      infoRegisters: infoRegisters,
      calculationRegisters: calculationRegisters,
      reports: reports,
      roles: roles,
      pages: pages,
      scenarios: scenarios,
    );
    final hash = computeBundleAstSha256(stub.toJson());
    return AxiomaIrBundle(
      moduleKey: moduleKey,
      version: version,
      title: title,
      storageTier: storageTier,
      keyLedger: keyLedger,
      publishGates: PublishGates(
        attestation: PublishAttestation(
          verifierId: verifierId,
          bundleAstSha256: hash,
          verifiedAt: verifiedAt,
          signatureEd25519: signatureEd25519,
        ),
      ),
      catalogs: catalogs,
      documents: documents,
      accumulationRegisters: accumulationRegisters,
      infoRegisters: infoRegisters,
      calculationRegisters: calculationRegisters,
      reports: reports,
      roles: roles,
      pages: pages,
      scenarios: scenarios,
    );
  }

  /// Restores an [AxiomaIrBundle] from decoded JSON matching
  /// `axioma-ir-v2.schema.json`.
  factory AxiomaIrBundle.fromJson(Map<String, Object?> json) => AxiomaIrBundle(
    schema: json['schema']! as String,
    irVersion: json['irVersion']! as String,
    moduleKey: json['moduleKey']! as String,
    version: json['version']! as String,
    title: json['title']! as String,
    storageTier: StorageTier.fromWire(json['storageTier']! as String),
    keyLedger: IrKeyLedger.fromJson(
      json['keyLedger']! as Map<String, Object?>,
    ),
    publishGates: PublishGates.fromJson(
      json['publishGates']! as Map<String, Object?>,
    ),
    catalogs: [
      for (final c in json['catalogs']! as List<Object?>)
        CatalogNode.fromJson(c! as Map<String, Object?>),
    ],
    documents: [
      for (final d in json['documents']! as List<Object?>)
        DocumentNode.fromJson(d! as Map<String, Object?>),
    ],
    accumulationRegisters: [
      for (final r in json['accumulationRegisters']! as List<Object?>)
        AccumulationRegisterNode.fromJson(r! as Map<String, Object?>),
    ],
    infoRegisters: [
      for (final r in json['infoRegisters']! as List<Object?>)
        InfoRegisterNode.fromJson(r! as Map<String, Object?>),
    ],
    calculationRegisters: [
      for (final r in json['calculationRegisters']! as List<Object?>)
        CalculationRegisterNode.fromJson(r! as Map<String, Object?>),
    ],
    reports: [
      for (final r in json['reports']! as List<Object?>)
        ReportNode.fromJson(r! as Map<String, Object?>),
    ],
    roles: [
      for (final r in json['roles']! as List<Object?>)
        RoleNode.fromJson(r! as Map<String, Object?>),
    ],
    pages: [
      for (final p in json['pages']! as List<Object?>)
        PageNode.fromJson(p! as Map<String, Object?>),
    ],
    scenarios: [
      for (final s in json['scenarios']! as List<Object?>)
        ScenarioSpec.fromJson(s! as Map<String, Object?>),
    ],
  );

  /// Computes `sha256:<hex64>` over RFC 8785 canonical JSON of [bundleJson]
  /// excluding `publishGates.attestation`.
  static String computeBundleAstSha256(Map<String, Object?> bundleJson) {
    final copy = Map<String, Object?>.from(bundleJson);
    final gatesRaw = copy['publishGates'];
    if (gatesRaw is Map<String, Object?>) {
      final gatesCopy = Map<String, Object?>.from(gatesRaw)
        ..remove('attestation');
      copy['publishGates'] = gatesCopy;
    }
    final canonical = _canonicalizeJson(copy);
    final digest = sha256.convert(Uint8List.fromList(utf8.encode(canonical)));
    return 'sha256:$digest';
  }

  static String _canonicalizeJson(Object? value) {
    if (value == null || value is bool || value is num || value is String) {
      return jsonEncode(value);
    }
    if (value is List<Object?>) {
      return '[${[for (final v in value) _canonicalizeJson(v)].join(',')}]';
    }
    if (value is Map<Object?, Object?>) {
      final keys = value.keys.map((k) => k.toString()).toList()..sort();
      final parts = [
        for (final k in keys) '${jsonEncode(k)}:${_canonicalizeJson(value[k])}',
      ];
      return '{${parts.join(',')}}';
    }
    throw ArgumentError('Unsupported JSON value in IR AST hash: $value');
  }

  /// Canonical root bundle schema constant (`axioma.ir.bundle.v2`).
  static const String currentSchema = 'axioma.ir.bundle.v2';

  /// Canonical IR version constant (`2.0`).
  static const String currentIrVersion = '2.0';

  /// Bundle schema identifier (`axioma.ir.bundle.v2`).
  final String schema;

  /// IR version (`2.0`).
  final String irVersion;

  /// Module key (`^[a-z][a-z0-9_.]*[a-z0-9]$`).
  final String moduleKey;

  /// Module semantic version (`x.y.z`).
  final String version;

  /// Human-readable module title.
  final String title;

  /// Storage tier (`zero_ddl_cst | dual_write_promoting | plugin_physical`).
  final StorageTier storageTier;

  /// Key ledger closing all UUIDv7s in this bundle.
  final IrKeyLedger keyLedger;

  /// Publish verification gates and AST hash attestation.
  final PublishGates publishGates;

  /// Declared catalogs.
  final List<CatalogNode> catalogs;

  /// Declared documents.
  final List<DocumentNode> documents;

  /// Declared accumulation registers.
  final List<AccumulationRegisterNode> accumulationRegisters;

  /// Declared information registers.
  final List<InfoRegisterNode> infoRegisters;

  /// Declared calculation registers.
  final List<CalculationRegisterNode> calculationRegisters;

  /// Declared analytical reports.
  final List<ReportNode> reports;

  /// Declared permission roles.
  final List<RoleNode> roles;

  /// Declared AXF UI pages.
  final List<PageNode> pages;

  /// Declared compensating saga scenarios.
  final List<ScenarioSpec> scenarios;

  /// All top-level primitive nodes across the 9 node collections.
  List<AxiomaIrNode> get allNodes => [
    ...catalogs,
    ...documents,
    ...accumulationRegisters,
    ...infoRegisters,
    ...calculationRegisters,
    ...reports,
    ...roles,
    ...pages,
    ...scenarios,
  ];

  /// Validates key ledger bijective closure, reference existence, Tarjan SCC
  /// cycle freedom across required `ref_ulid` edges, and optionally
  /// `publishGates.attestation.bundleAstSha256`.
  void validate({bool verifyAttestationHash = false}) {
    if (keyLedger.entries.isEmpty) {
      throw const IrValidationException('keyLedger.entries must not be empty');
    }

    final byUid = <String, AxiomaIrNode>{};
    final byEntityKey = <String, String>{};
    void registerTop(AxiomaIrNode node, String entityFqnSuffix) {
      if (byUid.containsKey(node.irUid)) {
        throw IrValidationException('Duplicate irUid: ${node.irUid}');
      }
      byUid[node.irUid] = node;
      byEntityKey['$moduleKey.$entityFqnSuffix'] = node.irUid;
      final entry = keyLedger.entries[node.irUid];
      if (entry == null) {
        throw IrValidationException(
          'Node ${node.irUid} missing from keyLedger',
        );
      }
      if (entry.kind != node.kind) {
        throw IrValidationException(
          'Node ${node.irUid} kind mismatch with keyLedger',
        );
      }
    }

    void checkSubEntry(String irUid, IrKind kind, String expectedParentUid) {
      final entry = keyLedger.entries[irUid];
      if (entry == null) {
        throw IrValidationException(
          'IR element $irUid (${kind.wireValue}) missing from keyLedger',
        );
      }
      if (entry.kind != kind) {
        throw IrValidationException(
          'IR element $irUid kind mismatch with keyLedger',
        );
      }
      if (entry.parentUid != null && entry.parentUid != expectedParentUid) {
        throw IrValidationException(
          'IR element $irUid parentUid ${entry.parentUid} != '
          '$expectedParentUid',
        );
      }
    }

    for (final c in catalogs) {
      registerTop(c, c.key);
      for (final f in c.fields) {
        checkSubEntry(f.irUid, IrKind.field, c.irUid);
      }
    }
    for (final d in documents) {
      registerTop(d, d.key);
      for (final f in d.headerFields) {
        checkSubEntry(f.irUid, IrKind.field, d.irUid);
      }
      for (final lc in d.lineCollections) {
        checkSubEntry(lc.irUid, IrKind.lineCollection, d.irUid);
        for (final f in lc.fields) {
          checkSubEntry(f.irUid, IrKind.field, lc.irUid);
        }
      }
      for (final r in d.postingRules) {
        checkSubEntry(r.irUid, IrKind.postingRule, d.irUid);
      }
      for (final h in d.proCodeHooks) {
        checkSubEntry(h.hookUid, IrKind.hook, d.irUid);
      }
    }
    for (final r in accumulationRegisters) {
      registerTop(r, r.key);
    }
    for (final r in infoRegisters) {
      registerTop(r, r.key);
      for (final f in r.fields) {
        checkSubEntry(f.irUid, IrKind.field, r.irUid);
      }
    }
    for (final r in calculationRegisters) {
      registerTop(r, r.key);
    }
    for (final rep in reports) {
      registerTop(rep, rep.key);
    }
    for (final role in roles) {
      registerTop(role, role.key);
    }
    for (final page in pages) {
      registerTop(page, page.symbol);
    }
    for (final scen in scenarios) {
      registerTop(scen, scen.key);
    }

    // Build required-reference dependency graph for intra-module ref_ulid edges.
    final requiredGraph = <String, List<String>>{
      for (final uid in byUid.keys) uid: <String>[],
    };
    for (final node in allNodes) {
      for (final field in node.allFields) {
        if (field.kind == IrFieldType.refUlid) {
          final targetFqn = field.refTarget!;
          final targetUid = byEntityKey[targetFqn];
          final refModule = field.ref?.targetModule ?? targetFqn.split('.').first;
          if (refModule == moduleKey && targetUid == null) {
            throw IrValidationException(
              'Field ${field.key} on ${node.irUid} references unknown local '
              'entity $targetFqn',
            );
          }
          if (targetUid != null && field.required) {
            requiredGraph[node.irUid]!.add(targetUid);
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

    if (verifyAttestationHash) {
      final expectedHash = computeBundleAstSha256(toJson());
      if (publishGates.attestation.bundleAstSha256 != expectedHash) {
        throw IrValidationException(
          'Attestation bundleAstSha256 mismatch: expected $expectedHash, '
          'got ${publishGates.attestation.bundleAstSha256}',
        );
      }
    }
  }

  /// Serializes all 17 canonical root fields matching
  /// `axioma-ir-v2.schema.json`.
  Map<String, Object?> toJson() => {
    'schema': schema,
    'irVersion': irVersion,
    'moduleKey': moduleKey,
    'version': version,
    'title': title,
    'storageTier': storageTier.wireValue,
    'keyLedger': keyLedger.toJson(),
    'publishGates': publishGates.toJson(),
    'catalogs': [for (final c in catalogs) c.toJson()],
    'documents': [for (final d in documents) d.toJson()],
    'accumulationRegisters': [
      for (final r in accumulationRegisters) r.toJson(),
    ],
    'infoRegisters': [for (final r in infoRegisters) r.toJson()],
    'calculationRegisters': [
      for (final r in calculationRegisters) r.toJson(),
    ],
    'reports': [for (final r in reports) r.toJson()],
    'roles': [for (final r in roles) r.toJson()],
    'pages': [for (final p in pages) p.toJson()],
    'scenarios': [for (final s in scenarios) s.toJson()],
  };
}
