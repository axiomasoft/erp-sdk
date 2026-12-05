import 'dart:convert';
import 'dart:typed_data';

import 'package:axioma_core/src/licensing/license_verifier.dart';
import 'package:axioma_utils/axioma_utils.dart';

const int _maxSafeInt53 = 9007199254740991;

final RegExp _keyIdPattern = RegExp(
  r'^axioma-lic-ed25519-[0-9]{4}-q[1-4]$',
);
final RegExp _ulidPattern = RegExp(r'^[0-9A-HJKMNP-TV-Z]{26}$');
final RegExp _instanceIdPattern = RegExp(r'^inst_[0-9A-HJKMNP-TV-Z]{26}$');
final RegExp _assignmentRevisionPattern = RegExp(
  r'^trf_rev_[0-9A-HJKMNP-TV-Z]{26}$',
);
final RegExp _periodPattern = RegExp(r'^[0-9]{4}-(0[1-9]|1[0-2])$');
final RegExp _installSaltPattern = RegExp(r'^[0-9a-f]{32}$');
final RegExp _traitDigestPattern = RegExp(
  '^(os_machine_id|smbios_uuid|cpu_topology|boot_volume_uuid|'
  r'primary_nic_pcie):sha256:[0-9a-f]{64}$',
);
final RegExp _channelPattern = RegExp(r'^[a-z0-9][a-z0-9_+-]{1,63}$');
final RegExp _slotPattern = RegExp(
  '^(app:accounting|conf:(trade_warehouse|marketplace_sellers|payroll_zup|'
  'construction|holding_vgo|resto)|addon:(ai_autopilot|local_ai_airgap)|'
  r'reghub:plg_[a-z0-9_]+)$',
);
final RegExp _completableSlotPattern = RegExp(
  '^(app:accounting|conf:(trade_warehouse|marketplace_sellers|payroll_zup|'
  r'construction|holding_vgo|resto)|reghub:plg_[a-z0-9_]+)$',
);
final RegExp _ed25519PubBase64Pattern = RegExp(r'^[A-Za-z0-9+/]{43}=$');
final RegExp _ed25519SigBase64Pattern = RegExp(r'^[A-Za-z0-9+/]{86}==$');
final RegExp _positiveStoragePattern = RegExp(r'^[1-9][0-9]{0,18}$');
final RegExp _nonNegativeCreditsPattern = RegExp(r'^(0|[1-9][0-9]{0,18})$');

const Set<String> _validContours = {
  'standalone_solo',
  'smb_team',
  'corp_holding',
  'partner_b2b2c',
  'onprem_enterprise',
};

const Set<String> _hwRequiredContours = {
  'standalone_solo',
  'onprem_enterprise',
};

const Set<String> _validLeaseModes = {
  'perpetual',
  'annual_subscription',
  'monthly_cloud_slice',
  'partner_wholesale_pool',
};

const Set<String> _validTksProviders = {
  'astral_oem_primary',
  'kontur_extern_failover',
  'offline_xml_pdf417_only',
};

const Set<String> _validFundingModes = {
  'direct',
  'self_pay',
  'hybrid_partner_sponsored',
};

/// K-of-N hardware binding specification (`K = 3` of `N = 5`) for Plane A.
final class HardwareBindingSpec {
  /// Validates and constructs an immutable [HardwareBindingSpec].
  HardwareBindingSpec({
    required this.installSaltHex,
    required List<String> traitDigests,
    this.thresholdK = 3,
    this.totalN = 5,
  }) : traitDigests = List.unmodifiable(traitDigests) {
    if (!_installSaltPattern.hasMatch(installSaltHex)) {
      throw FormatException('Invalid installSaltHex', installSaltHex);
    }
    if (thresholdK != 3) {
      throw FormatException('thresholdK must be 3', thresholdK);
    }
    if (totalN != 5) {
      throw FormatException('totalN must be 5', totalN);
    }
    if (this.traitDigests.length != totalN ||
        this.traitDigests.toSet().length != totalN) {
      throw const FormatException('traitDigests must contain 5 unique entries');
    }
    for (final digest in this.traitDigests) {
      if (!_traitDigestPattern.hasMatch(digest)) {
        throw FormatException('Invalid traitDigest format', digest);
      }
    }
  }

  /// Parses [HardwareBindingSpec] from a JSON object.
  factory HardwareBindingSpec.fromJson(Map<String, Object?> json) {
    final rawTraits = _requireList(json, 'traitDigests');
    return HardwareBindingSpec(
      installSaltHex: _requireString(json, 'installSaltHex'),
      thresholdK: _requireInt(json, 'thresholdK'),
      totalN: _requireInt(json, 'totalN'),
      traitDigests: [
        for (final item in rawTraits)
          if (item is String)
            item
          else
            throw const FormatException('traitDigests items must be strings'),
      ],
    );
  }

  /// 32-char lowercase hex per-installation salt.
  final String installSaltHex;

  /// Required matching trait threshold (`3`).
  final int thresholdK;

  /// Total hardware traits (`5`).
  final int totalN;

  /// Five unique `<trait>:sha256:<64-hex>` digests.
  final List<String> traitDigests;

  /// Serializes to the canonical JSON representation.
  Map<String, Object?> toJson() => {
    'installSaltHex': installSaltHex,
    'thresholdK': thresholdK,
    'totalN': totalN,
    'traitDigests': traitDigests,
  };
}

/// Plane A entitlement: deployment contour, lease lifecycle, and 3/5 HW quorum.
final class PlaneAInstanceEntitlement {
  /// Validates and constructs an immutable [PlaneAInstanceEntitlement].
  PlaneAInstanceEntitlement({
    required this.contour,
    required this.instanceId,
    required this.leaseMode,
    required this.expiresAtIso,
    required this.graceDays,
    required this.warnBeforeDays,
    required this.monotonicClockAnchorEpochSec,
    required this.hwBinding,
    this.paidThroughPeriod,
  }) {
    if (!_validContours.contains(contour)) {
      throw FormatException('Invalid Plane A contour', contour);
    }
    if (instanceId != null && !_instanceIdPattern.hasMatch(instanceId!)) {
      throw FormatException('Invalid Plane A instanceId', instanceId);
    }
    if (!_validLeaseModes.contains(leaseMode)) {
      throw FormatException('Invalid Plane A leaseMode', leaseMode);
    }
    if (expiresAtIso != null) {
      DateTime.parse(expiresAtIso!);
    }
    if (paidThroughPeriod != null &&
        !_periodPattern.hasMatch(paidThroughPeriod!)) {
      throw FormatException('Invalid paidThroughPeriod', paidThroughPeriod);
    }
    if (graceDays < 14 || graceDays > 30) {
      throw FormatException('graceDays must be in 14..30', graceDays);
    }
    if (warnBeforeDays < 7 || warnBeforeDays > 30) {
      throw FormatException('warnBeforeDays must be in 7..30', warnBeforeDays);
    }
    if (monotonicClockAnchorEpochSec < 0 ||
        monotonicClockAnchorEpochSec > _maxSafeInt53) {
      throw FormatException(
        'monotonicClockAnchorEpochSec out of safe range',
        monotonicClockAnchorEpochSec,
      );
    }
    if (_hwRequiredContours.contains(contour) &&
        (instanceId == null || hwBinding == null)) {
      throw FormatException(
        'Contour $contour requires non-null instanceId and hwBinding',
      );
    }
  }

  /// Parses [PlaneAInstanceEntitlement] from a JSON object.
  factory PlaneAInstanceEntitlement.fromJson(Map<String, Object?> json) {
    final rawHw = json['hwBinding'];
    if (rawHw != null && rawHw is! Map<Object?, Object?>) {
      throw const FormatException('hwBinding must be an object or null');
    }
    return PlaneAInstanceEntitlement(
      contour: _requireString(json, 'contour'),
      instanceId: _optionalString(json, 'instanceId'),
      leaseMode: _requireString(json, 'leaseMode'),
      expiresAtIso: _optionalString(json, 'expiresAt'),
      paidThroughPeriod: _optionalString(json, 'paidThroughPeriod'),
      graceDays: _requireInt(json, 'graceDays'),
      warnBeforeDays: _requireInt(json, 'warnBeforeDays'),
      monotonicClockAnchorEpochSec: _requireInt(
        json,
        'monotonicClockAnchorEpochSec',
      ),
      hwBinding: rawHw is Map<Object?, Object?>
          ? HardwareBindingSpec.fromJson(_stringKeyedMap(rawHw, 'hwBinding'))
          : null,
    );
  }

  /// Deployment contour identifier.
  final String contour;

  /// Bound instance identifier (`inst_<ULID>`), or null for pooled SaaS.
  final String? instanceId;

  /// Lease model identifier.
  final String leaseMode;

  /// Optional ISO-8601 UTC expiry timestamp (`null` for perpetual).
  final String? expiresAtIso;

  /// Parsed UTC expiry timestamp when [expiresAtIso] is non-null.
  DateTime? get expiresAtUtc =>
      expiresAtIso == null ? null : DateTime.parse(expiresAtIso!).toUtc();

  /// Optional `YYYY-MM` statutory completion horizon.
  final String? paidThroughPeriod;

  /// Post-expiry full-RW grace duration in days (`14..30`).
  final int graceDays;

  /// Pre-expiry warning window in days (`7..30`).
  final int warnBeforeDays;

  /// Signed monotonic clock floor in UTC epoch seconds.
  final int monotonicClockAnchorEpochSec;

  /// Optional 3-of-5 hardware binding specification.
  final HardwareBindingSpec? hwBinding;

  /// Serializes to the canonical JSON representation.
  Map<String, Object?> toJson() => {
    'contour': contour,
    'expiresAt': expiresAtIso,
    'graceDays': graceDays,
    'hwBinding': hwBinding?.toJson(),
    'instanceId': instanceId,
    'leaseMode': leaseMode,
    'monotonicClockAnchorEpochSec': monotonicClockAnchorEpochSec,
    if (paidThroughPeriod != null) 'paidThroughPeriod': paidThroughPeriod,
    'warnBeforeDays': warnBeforeDays,
  };
}

/// Plane B entitlement: regulatory content channels, `.atcp`, and TKS quotas.
final class PlaneBRegcontentEntitlement {
  /// Validates and constructs an immutable [PlaneBRegcontentEntitlement].
  PlaneBRegcontentEntitlement({
    required List<String> channels,
    required this.updatesUntilIso,
    required this.lawWatchDeltasEnabled,
    required this.tksSubmissionProvider,
    required this.tksSubmissionOrgsQuota,
    required this.stalePackReadWriteAllowed,
  }) : channels = List.unmodifiable(channels) {
    if (this.channels.isEmpty ||
        this.channels.toSet().length != this.channels.length) {
      throw const FormatException('channels must be non-empty and unique');
    }
    for (final channel in this.channels) {
      if (!_channelPattern.hasMatch(channel)) {
        throw FormatException('Invalid Plane B channel', channel);
      }
    }
    DateTime.parse(updatesUntilIso);
    if (!_validTksProviders.contains(tksSubmissionProvider)) {
      throw FormatException(
        'Invalid tksSubmissionProvider',
        tksSubmissionProvider,
      );
    }
    if (tksSubmissionOrgsQuota < 0 || tksSubmissionOrgsQuota > 100000) {
      throw FormatException(
        'tksSubmissionOrgsQuota out of range',
        tksSubmissionOrgsQuota,
      );
    }
    if (!stalePackReadWriteAllowed) {
      throw const FormatException(
        'INV-REGC-9 requires stalePackReadWriteAllowed == true',
      );
    }
  }

  /// Parses [PlaneBRegcontentEntitlement] from a JSON object.
  factory PlaneBRegcontentEntitlement.fromJson(Map<String, Object?> json) {
    final rawChannels = _requireList(json, 'channels');
    return PlaneBRegcontentEntitlement(
      channels: [
        for (final item in rawChannels)
          if (item is String)
            item
          else
            throw const FormatException('channels items must be strings'),
      ],
      updatesUntilIso: _requireString(json, 'updatesUntil'),
      lawWatchDeltasEnabled: _requireBool(json, 'lawWatchDeltasEnabled'),
      tksSubmissionProvider: _requireString(json, 'tksSubmissionProvider'),
      tksSubmissionOrgsQuota: _requireInt(json, 'tksSubmissionOrgsQuota'),
      stalePackReadWriteAllowed: _requireBool(
        json,
        'stalePackReadWriteAllowed',
      ),
    );
  }

  /// Subscribed `.atcp` regulatory channels.
  final List<String> channels;

  /// ISO-8601 UTC timestamp bounding new `.atcp` pack downloads.
  final String updatesUntilIso;

  /// Parsed UTC timestamp for [updatesUntilIso].
  DateTime get updatesUntilUtc => DateTime.parse(updatesUntilIso).toUtc();

  /// Whether urgent operational regulatory deltas are enabled.
  final bool lawWatchDeltasEnabled;

  /// Submission provider identifier.
  final String tksSubmissionProvider;

  /// Maximum organizations allowed for TKS submission (`0..100000`).
  final int tksSubmissionOrgsQuota;

  /// `INV-REGC-9`: installed `.atcp` packs always remain readable/writable.
  final bool stalePackReadWriteAllowed;

  /// Serializes to the canonical JSON representation.
  Map<String, Object?> toJson() => {
    'channels': channels,
    'lawWatchDeltasEnabled': lawWatchDeltasEnabled,
    'stalePackReadWriteAllowed': stalePackReadWriteAllowed,
    'tksSubmissionOrgsQuota': tksSubmissionOrgsQuota,
    'tksSubmissionProvider': tksSubmissionProvider,
    'updatesUntil': updatesUntilIso,
  };
}

/// Plane C quotas with decimal-string serialization for 64-bit bounds.
final class EntitlementQuotas {
  /// Validates and constructs an immutable [EntitlementQuotas].
  EntitlementQuotas({
    required this.maxActiveOrgs,
    required this.maxConcurrentSeats,
    required this.maxStorageBytes,
    required this.monthlyAiCreditsMinor,
  }) {
    if (maxActiveOrgs < 1 || maxActiveOrgs > 100000) {
      throw FormatException('maxActiveOrgs out of range', maxActiveOrgs);
    }
    if (maxConcurrentSeats < 1 || maxConcurrentSeats > 100000) {
      throw FormatException(
        'maxConcurrentSeats out of range',
        maxConcurrentSeats,
      );
    }
    if (maxStorageBytes <= BigInt.zero ||
        !_positiveStoragePattern.hasMatch(maxStorageBytes.toString())) {
      throw FormatException('Invalid maxStorageBytes', maxStorageBytes);
    }
    if (monthlyAiCreditsMinor < BigInt.zero ||
        !_nonNegativeCreditsPattern.hasMatch(
          monthlyAiCreditsMinor.toString(),
        )) {
      throw FormatException(
        'Invalid monthlyAiCreditsMinor',
        monthlyAiCreditsMinor,
      );
    }
  }

  /// Parses [EntitlementQuotas] from a JSON object.
  factory EntitlementQuotas.fromJson(Map<String, Object?> json) {
    final storageStr = _requireString(json, 'maxStorageBytes');
    if (!_positiveStoragePattern.hasMatch(storageStr)) {
      throw FormatException('Invalid maxStorageBytes string', storageStr);
    }
    final creditsStr = _requireString(json, 'monthlyAiCreditsMinor');
    if (!_nonNegativeCreditsPattern.hasMatch(creditsStr)) {
      throw FormatException('Invalid monthlyAiCreditsMinor string', creditsStr);
    }
    return EntitlementQuotas(
      maxActiveOrgs: _requireInt(json, 'maxActiveOrgs'),
      maxConcurrentSeats: _requireInt(json, 'maxConcurrentSeats'),
      maxStorageBytes: BigInt.parse(storageStr),
      monthlyAiCreditsMinor: BigInt.parse(creditsStr),
    );
  }

  /// Maximum concurrent active organizations (`1..100000`).
  final int maxActiveOrgs;

  /// Maximum concurrent user seats (`1..100000`).
  final int maxConcurrentSeats;

  /// Maximum storage quota in bytes (serialized as string per ADR-003).
  final BigInt maxStorageBytes;

  /// Monthly AI credits in minor units (serialized as string per ADR-003).
  final BigInt monthlyAiCreditsMinor;

  /// Serializes to the canonical JSON representation.
  Map<String, Object?> toJson() => {
    'maxActiveOrgs': maxActiveOrgs,
    'maxConcurrentSeats': maxConcurrentSeats,
    'maxStorageBytes': maxStorageBytes.toString(),
    'monthlyAiCreditsMinor': monthlyAiCreditsMinor.toString(),
  };
}

/// Plane C entitlement: commercial slots, policy epoch, and quotas.
final class PlaneCTarifflerEntitlement {
  /// Validates and constructs an immutable [PlaneCTarifflerEntitlement].
  PlaneCTarifflerEntitlement({
    required this.assignmentRevisionId,
    required this.tarifflerPolicyEpoch,
    required this.fundingMode,
    required List<String> activeSlots,
    required this.quotas,
    this.airgapLocalAiEd25519Pub,
    Map<String, String>? slotPaidThrough,
  }) : activeSlots = List.unmodifiable(activeSlots),
       slotPaidThrough = slotPaidThrough == null
           ? null
           : Map.unmodifiable(slotPaidThrough) {
    if (!_assignmentRevisionPattern.hasMatch(assignmentRevisionId)) {
      throw FormatException(
        'Invalid assignmentRevisionId',
        assignmentRevisionId,
      );
    }
    if (tarifflerPolicyEpoch < 0 || tarifflerPolicyEpoch > _maxSafeInt53) {
      throw FormatException(
        'tarifflerPolicyEpoch out of safe range',
        tarifflerPolicyEpoch,
      );
    }
    if (!_validFundingModes.contains(fundingMode)) {
      throw FormatException('Invalid fundingMode', fundingMode);
    }
    if (this.activeSlots.isEmpty ||
        this.activeSlots.toSet().length != this.activeSlots.length) {
      throw const FormatException('activeSlots must be non-empty and unique');
    }
    for (final slot in this.activeSlots) {
      if (!_slotPattern.hasMatch(slot)) {
        throw FormatException('Invalid slot identifier', slot);
      }
    }
    if (this.slotPaidThrough case final paidMap?) {
      for (final entry in paidMap.entries) {
        if (!_completableSlotPattern.hasMatch(entry.key)) {
          throw FormatException('Invalid slotPaidThrough key', entry.key);
        }
        if (!_periodPattern.hasMatch(entry.value)) {
          throw FormatException(
            'Invalid slotPaidThrough period',
            entry.value,
          );
        }
      }
    }
    if (airgapLocalAiEd25519Pub != null &&
        !_ed25519PubBase64Pattern.hasMatch(airgapLocalAiEd25519Pub!)) {
      throw FormatException(
        'Invalid airgapLocalAiEd25519Pub',
        airgapLocalAiEd25519Pub,
      );
    }
  }

  /// Parses [PlaneCTarifflerEntitlement] from a JSON object.
  factory PlaneCTarifflerEntitlement.fromJson(Map<String, Object?> json) {
    final rawSlots = _requireList(json, 'activeSlots');
    final rawSlotPaid = json['slotPaidThrough'];
    Map<String, String>? slotPaid;
    if (rawSlotPaid != null) {
      if (rawSlotPaid is! Map<Object?, Object?>) {
        throw const FormatException('slotPaidThrough must be an object');
      }
      slotPaid = <String, String>{};
      for (final entry in rawSlotPaid.entries) {
        if (entry.key is! String || entry.value is! String) {
          throw const FormatException(
            'slotPaidThrough entries must be string pairs',
          );
        }
        slotPaid[entry.key! as String] = entry.value! as String;
      }
    }
    final rawQuotas = json['quotas'];
    if (rawQuotas is! Map<Object?, Object?>) {
      throw const FormatException('quotas must be an object');
    }
    return PlaneCTarifflerEntitlement(
      assignmentRevisionId: _requireString(json, 'assignmentRevisionId'),
      tarifflerPolicyEpoch: _requireInt(json, 'tarifflerPolicyEpoch'),
      fundingMode: _requireString(json, 'fundingMode'),
      activeSlots: [
        for (final item in rawSlots)
          if (item is String)
            item
          else
            throw const FormatException('activeSlots items must be strings'),
      ],
      slotPaidThrough: slotPaid,
      airgapLocalAiEd25519Pub: _optionalString(json, 'airgapLocalAiEd25519Pub'),
      quotas: EntitlementQuotas.fromJson(_stringKeyedMap(rawQuotas, 'quotas')),
    );
  }

  /// Assignment revision ULID prefixed with `trf_rev_`.
  final String assignmentRevisionId;

  /// Monotonic commercial policy epoch from the entitlement snapshot
  /// exporter.
  final int tarifflerPolicyEpoch;

  /// Commercial funding mode (`direct`, `self_pay`,
  /// `hybrid_partner_sponsored`).
  final String fundingMode;

  /// Currently licensed commercial slots.
  final List<String> activeSlots;

  /// Optional per-slot `YYYY-MM` statutory completion horizon.
  final Map<String, String>? slotPaidThrough;

  /// Optional Base64 Ed25519 key for local air-gapped AI lease verification.
  final String? airgapLocalAiEd25519Pub;

  /// Numeric/64-bit resource quotas.
  final EntitlementQuotas quotas;

  /// Serializes to the canonical JSON representation.
  Map<String, Object?> toJson() => {
    'activeSlots': activeSlots,
    'airgapLocalAiEd25519Pub': airgapLocalAiEd25519Pub,
    'assignmentRevisionId': assignmentRevisionId,
    'fundingMode': fundingMode,
    'quotas': quotas.toJson(),
    if (slotPaidThrough != null) 'slotPaidThrough': slotPaidThrough,
    'tarifflerPolicyEpoch': tarifflerPolicyEpoch,
  };
}

/// 3-Plane cryptographic `.axlic` entitlement envelope (`v1`).
final class AxiomaEntitlementEnvelope {
  /// Validates and constructs an immutable [AxiomaEntitlementEnvelope].
  AxiomaEntitlementEnvelope({
    required this.envelopeVersion,
    required this.keyId,
    required this.schema,
    required this.envelopeId,
    required this.envelopeSeq,
    required this.accountId,
    required this.issuedAtIso,
    required this.planeAInstance,
    required this.planeBRegcontent,
    required this.planeCTariffler,
    required this.signatureEd25519,
    Map<String, Object?>? rawPayload,
  }) : _rawPayload = rawPayload == null ? null : _freezeJsonMap(rawPayload) {
    if (envelopeVersion != 1) {
      throw FormatException('Unsupported envelopeVersion', envelopeVersion);
    }
    if (!_keyIdPattern.hasMatch(keyId)) {
      throw FormatException('Invalid keyId', keyId);
    }
    if (schema != expectedSchema) {
      throw FormatException('Invalid envelope schema', schema);
    }
    if (!_ulidPattern.hasMatch(envelopeId)) {
      throw FormatException('Invalid envelopeId', envelopeId);
    }
    if (envelopeSeq < 1 || envelopeSeq > _maxSafeInt53) {
      throw FormatException('envelopeSeq out of safe range', envelopeSeq);
    }
    if (!_ulidPattern.hasMatch(accountId)) {
      throw FormatException('Invalid accountId', accountId);
    }
    DateTime.parse(issuedAtIso);
    if (!_ed25519SigBase64Pattern.hasMatch(signatureEd25519)) {
      throw FormatException('Invalid signatureEd25519', signatureEd25519);
    }
  }

  /// Parses an [AxiomaEntitlementEnvelope] from decoded `.axlic` JSON.
  factory AxiomaEntitlementEnvelope.fromJson(Map<String, Object?> json) {
    final rawPayloadObj = json['payload'];
    if (rawPayloadObj is! Map<Object?, Object?>) {
      throw const FormatException('Expected payload JSON object');
    }
    final payload = _stringKeyedMap(rawPayloadObj, 'payload');
    final rawPlaneA = payload['planeAInstance'];
    final rawPlaneB = payload['planeBRegcontent'];
    final rawPlaneC = payload['planeCTariffler'];
    if (rawPlaneA is! Map<Object?, Object?> ||
        rawPlaneB is! Map<Object?, Object?> ||
        rawPlaneC is! Map<Object?, Object?>) {
      throw const FormatException('Missing plane objects in payload');
    }
    return AxiomaEntitlementEnvelope(
      envelopeVersion: _requireInt(json, 'envelopeVersion'),
      keyId: _requireString(json, 'keyId'),
      schema: _requireString(payload, 'schema'),
      envelopeId: _requireString(payload, 'envelopeId'),
      envelopeSeq: _requireInt(payload, 'envelopeSeq'),
      accountId: _requireString(payload, 'accountId'),
      issuedAtIso: _requireString(payload, 'issuedAt'),
      planeAInstance: PlaneAInstanceEntitlement.fromJson(
        _stringKeyedMap(rawPlaneA, 'planeAInstance'),
      ),
      planeBRegcontent: PlaneBRegcontentEntitlement.fromJson(
        _stringKeyedMap(rawPlaneB, 'planeBRegcontent'),
      ),
      planeCTariffler: PlaneCTarifflerEntitlement.fromJson(
        _stringKeyedMap(rawPlaneC, 'planeCTariffler'),
      ),
      signatureEd25519: _requireString(json, 'signatureEd25519'),
      rawPayload: payload,
    );
  }

  /// Parses an [AxiomaEntitlementEnvelope] from raw UTF-8 JSON text.
  factory AxiomaEntitlementEnvelope.fromJsonString(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<Object?, Object?>) {
      throw const FormatException('Envelope root must be a JSON object');
    }
    return AxiomaEntitlementEnvelope.fromJson(_stringKeyedMap(decoded, 'root'));
  }

  /// Normative schema identifier for v1 `.axlic` payloads.
  static const String expectedSchema = 'axioma.entitlement.envelope.v1';

  /// Envelope format version (`1`).
  final int envelopeVersion;

  /// Signing key identifier used for key rotation lookup.
  final String keyId;

  /// Payload schema constant (`axioma.entitlement.envelope.v1`).
  final String schema;

  /// Unique ULID of this envelope.
  final String envelopeId;

  /// Strictly monotonic per-`(accountId, instanceId)` sequence (`>= 1`).
  final int envelopeSeq;

  /// Account ULID.
  final String accountId;

  /// ISO-8601 UTC issuance timestamp.
  final String issuedAtIso;

  /// Parsed UTC issuance timestamp.
  DateTime get issuedAtUtc => DateTime.parse(issuedAtIso).toUtc();

  /// Plane A instance entitlement.
  final PlaneAInstanceEntitlement planeAInstance;

  /// Plane B regulatory content entitlement.
  final PlaneBRegcontentEntitlement planeBRegcontent;

  /// Plane C commercial slot & quota entitlement.
  final PlaneCTarifflerEntitlement planeCTariffler;

  /// Base64-encoded 64-byte PureEdDSA Ed25519 signature over JCS(`payload`).
  final String signatureEd25519;

  final Map<String, Object?>? _rawPayload;

  /// Returns the payload map covered by [signatureEd25519].
  Map<String, Object?> toPayloadMap() =>
      _rawPayload ??
      {
        'accountId': accountId,
        'envelopeId': envelopeId,
        'envelopeSeq': envelopeSeq,
        'issuedAt': issuedAtIso,
        'planeAInstance': planeAInstance.toJson(),
        'planeBRegcontent': planeBRegcontent.toJson(),
        'planeCTariffler': planeCTariffler.toJson(),
        'schema': schema,
      };

  /// Exact UTF-8 bytes of RFC 8785 JCS canonicalization of `payload`.
  Uint8List canonicalPayloadBytes() => Rfc8785Jcs.encodeUtf8(toPayloadMap());

  /// Lowercase SHA-256 hex digest of [canonicalPayloadBytes].
  String payloadSha256Hex() => sha256Hex(canonicalPayloadBytes());

  /// Serializes the full `.axlic` envelope to JSON.
  Map<String, Object?> toJson() => {
    'envelopeVersion': envelopeVersion,
    'keyId': keyId,
    'payload': toPayloadMap(),
    'signatureEd25519': signatureEd25519,
  };
}

/// Result of K-of-N hardware quorum evaluation.
final class HardwareQuorumResult {
  /// Constructs an immutable [HardwareQuorumResult].
  HardwareQuorumResult({
    required this.matchedCount,
    required this.thresholdK,
    required this.totalN,
    required List<String> matchedTraits,
    required List<String> missingTraits,
  }) : matchedTraits = List.unmodifiable(matchedTraits),
       missingTraits = List.unmodifiable(missingTraits);

  /// Number of expected trait digests matched by the host.
  final int matchedCount;

  /// Quorum threshold (`3`).
  final int thresholdK;

  /// Total traits (`5`).
  final int totalN;

  /// Matched expected trait digests.
  final List<String> matchedTraits;

  /// Missing expected trait digests.
  final List<String> missingTraits;

  /// Whether at least [thresholdK] of [totalN] traits matched.
  bool get isQuorumMet => matchedCount >= thresholdK;
}

/// Evaluates K-of-N hardware binding quorums without floating point.
abstract final class HardwareQuorumEvaluator {
  /// Checks whether [observedTraitDigests] meets `expected.thresholdK` of
  /// `expected.totalN` (`3/5`).
  static HardwareQuorumResult verifyKOfN({
    required HardwareBindingSpec expected,
    required Iterable<String> observedTraitDigests,
  }) {
    final observed = observedTraitDigests.toSet();
    final matched = <String>[];
    final missing = <String>[];
    for (final digest in expected.traitDigests) {
      if (observed.contains(digest)) {
        matched.add(digest);
      } else {
        missing.add(digest);
      }
    }
    return HardwareQuorumResult(
      matchedCount: matched.length,
      thresholdK: expected.thresholdK,
      totalN: expected.totalN,
      matchedTraits: matched,
      missingTraits: missing,
    );
  }
}

/// Verification and lifecycle evaluation statuses for `.axlic` and clocks.
enum EnvelopeVerificationStatus {
  /// Signature, sequence, hardware quorum, and clock checks all passed.
  active('ACTIVE'),

  /// Valid license approaching expiry within `warnBeforeDays`.
  warnExpiring('WARN_EXPIRING'),

  /// Expired license inside signed `graceDays` window (full RW).
  grace('GRACE'),

  /// Expired past grace, but `activePeriod <= paidThroughPeriod`.
  legacyStatutoryCompletion('LEGACY_STATUTORY_COMPLETION'),

  /// Re-import of identical envelope at the same `envelopeSeq`.
  idempotentNoop('NOOP'),

  /// Validly signed envelope with `envelopeSeq < stored` (409 anti-rollback).
  staleEnvelopeSeqRejected('STALE_ENVELOPE_SEQ'),

  /// Validly signed conflicting payload at equal `envelopeSeq`.
  envelopeConflictQuarantine('ENVELOPE_CONFLICT_QUARANTINE'),

  /// Hardware quorum `< K/N` (`< 3/5`): read/export remains open.
  driftReadOnly('DRIFT_READ_ONLY'),

  /// Expiry past paid horizon or clock rollback > skew: read/export open.
  readOnlyDeterministic('READ_ONLY_DETERMINISTIC'),

  /// Unknown key or invalid Ed25519 signature: fail closed.
  tamperFailClosed('TAMPER_FAIL_CLOSED');

  const EnvelopeVerificationStatus(this.code);

  /// Wire/diagnostic status code.
  final String code;
}

/// Outcome of verifying an [AxiomaEntitlementEnvelope].
final class EnvelopeVerificationResult {
  /// Creates an immutable verification outcome.
  const EnvelopeVerificationResult({
    required this.status,
    required this.envelopeSeq,
    required this.payloadSha256Hex,
    this.quorumResult,
    this.clockResult,
    this.reason,
  });

  /// Evaluated entitlement status.
  final EnvelopeVerificationStatus status;

  /// Sequence number carried by the candidate envelope.
  final int envelopeSeq;

  /// SHA-256 hex digest of `Rfc8785Jcs(payload)`.
  final String payloadSha256Hex;

  /// Hardware quorum result when `hwBinding` and observed traits were checked.
  final HardwareQuorumResult? quorumResult;

  /// Monotonic clock evaluation result when a clock guard was supplied.
  final ClockCheckResult? clockResult;

  /// Optional diagnostic reason.
  final String? reason;

  /// Whether the envelope is accepted for normal active/warn/grace operation.
  bool get isOperational =>
      status == EnvelopeVerificationStatus.active ||
      status == EnvelopeVerificationStatus.warnExpiring ||
      status == EnvelopeVerificationStatus.grace;
}

/// Outcome of evaluating wall time against [MonotonicClockGuard].
final class ClockCheckResult {
  /// Creates an immutable [ClockCheckResult].
  const ClockCheckResult({
    required this.isValid,
    required this.isRollbackDetected,
    required this.effectiveNowUtcEpochSec,
    required this.maxObservedUtcEpochSec,
    required this.skewSec,
    this.status,
  });

  /// True when no clock rollback was detected.
  final bool isValid;

  /// True when wall clock regressed beyond `maxSkewSec` (`300s`).
  final bool isRollbackDetected;

  /// Effective monotonic UTC timestamp in epoch seconds.
  final int effectiveNowUtcEpochSec;

  /// Persistent high-water mark UTC epoch seconds.
  final int maxObservedUtcEpochSec;

  /// Detected backward skew in seconds (`0` when wall clock >= floor).
  final int skewSec;

  /// Resulting deterministic status (`READ_ONLY_DETERMINISTIC` on rollback).
  final EnvelopeVerificationStatus? status;
}

/// Immutable WORM audit event emitted by `reanchorAfterVerifiedRollback`.
final class ClockReanchorAuditEvent {
  /// Creates an immutable [ClockReanchorAuditEvent].
  const ClockReanchorAuditEvent({
    required this.adminActorId,
    required this.previousMaxObservedUtcEpochSec,
    required this.newAnchorUtcEpochSec,
    required this.reanchoredAtUtcEpochSec,
    required this.reason,
    required this.proofSha256Hex,
  });

  /// Identifier of the confirming administrator.
  final String adminActorId;

  /// Previous high-water mark before recovery.
  final int previousMaxObservedUtcEpochSec;

  /// Verified UTC timestamp established by the recovery proof.
  final int newAnchorUtcEpochSec;

  /// UTC timestamp recorded for the recovery audit event.
  final int reanchoredAtUtcEpochSec;

  /// Administrative reason (e.g., CMOS battery failure or NTP step).
  final String reason;

  /// SHA-256 hex digest of the signed canonical re-anchor proof payload.
  final String proofSha256Hex;
}

/// Persistent high-water mark and session monotonic clock guard (`300s` skew).
final class MonotonicClockGuard {
  /// Creates a [MonotonicClockGuard] anchored at
  /// [initialMaxObservedUtcEpochSec].
  MonotonicClockGuard({
    int initialMaxObservedUtcEpochSec = 0,
    this.maxSkewSec = defaultMaxSkewSec,
    int Function()? nowWallUtcEpochSec,
    int Function()? monotonicElapsedSec,
    this.onAuditEvent,
  }) : _maxObservedUtcEpochSec = initialMaxObservedUtcEpochSec,
       _nowWallUtcEpochSec =
           nowWallUtcEpochSec ??
           (() => DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000),
       _monotonicElapsedSec =
           monotonicElapsedSec ?? _defaultMonotonicProvider() {
    if (initialMaxObservedUtcEpochSec < 0) {
      throw ArgumentError.value(
        initialMaxObservedUtcEpochSec,
        'initialMaxObservedUtcEpochSec',
        'Must be non-negative',
      );
    }
    if (maxSkewSec < 0) {
      throw ArgumentError.value(maxSkewSec, 'maxSkewSec', 'Must be >= 0');
    }
    _bootWallUtcEpochSec = _nowWallUtcEpochSec();
    _bootMonotonicOffsetSec = _monotonicElapsedSec();
    if (_bootWallUtcEpochSec > _maxObservedUtcEpochSec) {
      _maxObservedUtcEpochSec = _bootWallUtcEpochSec;
    }
  }

  /// Default tolerance (`300s`) before entering `READ_ONLY_DETERMINISTIC`.
  static const int defaultMaxSkewSec = 300;

  static int Function() _defaultMonotonicProvider() {
    final stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsed.inSeconds;
  }

  /// Allowed clock jitter/skew in seconds before failing closed (`300`).
  final int maxSkewSec;

  final int Function() _nowWallUtcEpochSec;
  final int Function() _monotonicElapsedSec;

  /// Optional WORM audit callback invoked on clock recovery.
  final void Function(ClockReanchorAuditEvent event)? onAuditEvent;

  int _maxObservedUtcEpochSec;
  late int _bootWallUtcEpochSec;
  late int _bootMonotonicOffsetSec;
  bool _isRollbackDetected = false;

  /// Persistent high-water mark `max_observed_utc` in epoch seconds.
  int get maxObservedUtcEpochSec => _maxObservedUtcEpochSec;

  /// Whether a rollback beyond [maxSkewSec] has locked writes into
  /// `READ_ONLY_DETERMINISTIC`.
  bool get isRollbackDetected => _isRollbackDetected;

  /// Session-monotonic effective UTC time (`bootWallUtc + monotonicElapsed`).
  int get sessionEffectiveNowUtcEpochSec {
    final delta = _monotonicElapsedSec() - _bootMonotonicOffsetSec;
    return _bootWallUtcEpochSec + (delta < 0 ? 0 : delta);
  }

  /// Advances `max_observed_utc` monotonically from a signed `.axlic` or TUF
  /// timestamp without resetting any active rollback flag.
  void observeSignedTimestamp(int signedUtcEpochSec) {
    if (signedUtcEpochSec > _maxObservedUtcEpochSec) {
      _maxObservedUtcEpochSec = signedUtcEpochSec;
    }
  }

  /// Evaluates current wall clock against both persistent `max_observed_utc`
  /// and session monotonic elapsed time.
  ClockCheckResult evaluate({
    int? wallUtcEpochSec,
    int? signedAnchorEpochSec,
  }) {
    if (signedAnchorEpochSec != null) {
      observeSignedTimestamp(signedAnchorEpochSec);
    }
    final observedWall = wallUtcEpochSec ?? _nowWallUtcEpochSec();
    final sessionNow = sessionEffectiveNowUtcEpochSec;
    final floor = _maxObservedUtcEpochSec > sessionNow
        ? _maxObservedUtcEpochSec
        : sessionNow;

    if (_isRollbackDetected || observedWall < floor - maxSkewSec) {
      _isRollbackDetected = true;
      final skew = floor > observedWall ? floor - observedWall : 0;
      return ClockCheckResult(
        isValid: false,
        isRollbackDetected: true,
        effectiveNowUtcEpochSec: floor,
        maxObservedUtcEpochSec: _maxObservedUtcEpochSec,
        skewSec: skew,
        status: EnvelopeVerificationStatus.readOnlyDeterministic,
      );
    }

    final effectiveNow = observedWall > floor ? observedWall : floor;
    if (effectiveNow > _maxObservedUtcEpochSec) {
      _maxObservedUtcEpochSec = effectiveNow;
    }
    return ClockCheckResult(
      isValid: true,
      isRollbackDetected: false,
      effectiveNowUtcEpochSec: effectiveNow,
      maxObservedUtcEpochSec: _maxObservedUtcEpochSec,
      skewSec: 0,
    );
  }

  /// Auditable administrative recovery after a verified CMOS/NTP rollback.
  ///
  /// Requires explicit administrator confirmation (`adminConfirmed == true`)
  /// and a valid Ed25519 signature over the canonical JCS re-anchor payload,
  /// emitting an immutable [ClockReanchorAuditEvent] to the WORM audit sink.
  Future<ClockReanchorAuditEvent> reanchorAfterVerifiedRollback({
    required String adminActorId,
    required bool adminConfirmed,
    required int verifiedUtcEpochSec,
    required Uint8List cryptographicProofSignature,
    required Uint8List authorityPublicKey,
    required String reason,
    LicenseVerifier? verifier,
  }) async {
    if (!adminConfirmed) {
      throw ArgumentError.value(
        adminConfirmed,
        'adminConfirmed',
        'Administrator confirmation is required to re-anchor clock',
      );
    }
    if (adminActorId.trim().isEmpty) {
      throw ArgumentError.value(adminActorId, 'adminActorId', 'Must be set');
    }
    if (reason.trim().isEmpty) {
      throw ArgumentError.value(reason, 'reason', 'Must be non-empty');
    }
    if (verifiedUtcEpochSec < 0 || verifiedUtcEpochSec > _maxSafeInt53) {
      throw ArgumentError.value(
        verifiedUtcEpochSec,
        'verifiedUtcEpochSec',
        'Out of safe range',
      );
    }
    final canonicalProof = Rfc8785Jcs.encodeUtf8({
      'adminActorId': adminActorId,
      'previousMaxObservedUtcEpochSec': _maxObservedUtcEpochSec,
      'reason': reason,
      'verifiedUtcEpochSec': verifiedUtcEpochSec,
    });
    final sigVerifier = verifier ?? Ed25519LicenseVerifier();
    final valid = await sigVerifier.verify(
      canonicalPayload: canonicalProof,
      signature: cryptographicProofSignature,
      publisherKey: authorityPublicKey,
    );
    if (!valid) {
      throw StateError('Invalid cryptographic reanchor proof');
    }

    final previousMax = _maxObservedUtcEpochSec;
    _isRollbackDetected = false;
    _maxObservedUtcEpochSec = verifiedUtcEpochSec;
    _bootWallUtcEpochSec = verifiedUtcEpochSec;
    _bootMonotonicOffsetSec = _monotonicElapsedSec();

    final event = ClockReanchorAuditEvent(
      adminActorId: adminActorId,
      previousMaxObservedUtcEpochSec: previousMax,
      newAnchorUtcEpochSec: verifiedUtcEpochSec,
      reanchoredAtUtcEpochSec: verifiedUtcEpochSec,
      reason: reason,
      proofSha256Hex: sha256Hex(canonicalProof),
    );
    onAuditEvent?.call(event);
    return event;
  }
}

/// Unified trusted-time facade over [MonotonicClockGuard] for `.axlic` and
/// `.atcp-bundle` verification in connected and air-gapped deployments.
final class TrustedImportClock {
  /// Wraps [guard] as the single source of trusted monotonic UTC time.
  TrustedImportClock(this.guard);

  /// Underlying persistent + session monotonic guard.
  final MonotonicClockGuard guard;

  /// Current persistent high-water mark `max_observed_utc`.
  int get maxObservedUtcEpochSec => guard.maxObservedUtcEpochSec;

  /// Whether a clock rollback forced `READ_ONLY_DETERMINISTIC`.
  bool get isReadOnlyDeterministic => guard.isRollbackDetected;

  /// Evaluates current trusted UTC time.
  ClockCheckResult currentTrustedTime({int? wallUtcEpochSec}) =>
      guard.evaluate(wallUtcEpochSec: wallUtcEpochSec);

  /// Updates `max_observed_utc` from a verified `.axlic` envelope.
  void recordSignedAxlicAnchor(AxiomaEntitlementEnvelope envelope) {
    final anchor = envelope.planeAInstance.monotonicClockAnchorEpochSec;
    final issuedSec = envelope.issuedAtUtc.millisecondsSinceEpoch ~/ 1000;
    guard
      ..observeSignedTimestamp(anchor)
      ..observeSignedTimestamp(issuedSec);
  }

  /// Updates `max_observed_utc` from a verified TUF `.atcp-bundle` timestamp.
  void recordSignedTufTimestamp(int tufVerifiedAtEpochSec) {
    guard.observeSignedTimestamp(tufVerifiedAtEpochSec);
  }

  /// Checks whether a signed `.atcp-bundle` exported at
  /// [bundleExportedAtEpochSec] is within the [maxAgeDays] (`90`) offline
  /// transfer window.
  bool isWithinBundleWindow({
    required int bundleExportedAtEpochSec,
    int maxAgeDays = 90,
    int? wallUtcEpochSec,
  }) {
    final check = currentTrustedTime(wallUtcEpochSec: wallUtcEpochSec);
    if (!check.isValid) return false;
    final ageSec = check.effectiveNowUtcEpochSec - bundleExportedAtEpochSec;
    return ageSec >= -guard.maxSkewSec && ageSec <= maxAgeDays * 86400;
  }

  /// Delegates auditable administrative clock recovery to [guard].
  Future<ClockReanchorAuditEvent> reanchorAfterVerifiedRollback({
    required String adminActorId,
    required bool adminConfirmed,
    required int verifiedUtcEpochSec,
    required Uint8List cryptographicProofSignature,
    required Uint8List authorityPublicKey,
    required String reason,
    LicenseVerifier? verifier,
  }) => guard.reanchorAfterVerifiedRollback(
    adminActorId: adminActorId,
    adminConfirmed: adminConfirmed,
    verifiedUtcEpochSec: verifiedUtcEpochSec,
    cryptographicProofSignature: cryptographicProofSignature,
    authorityPublicKey: authorityPublicKey,
    reason: reason,
    verifier: verifier,
  );
}

/// Verifies `.axlic` envelopes via PureEdDSA Ed25519 over `Rfc8785Jcs`,
/// enforcing key rotation, `envelopeSeq` monotonicity, `K=3/5` hardware
/// quorum, and [TrustedImportClock].
final class Ed25519EnvelopeVerifier {
  /// Constructs a verifier with rotated public keys keyed by `keyId`.
  Ed25519EnvelopeVerifier({
    required Map<String, Uint8List> publicKeysById,
    LicenseVerifier? licenseVerifier,
  }) : _publicKeysById = Map.unmodifiable({
         for (final e in publicKeysById.entries)
           e.key: Uint8List.fromList(e.value),
       }),
       _licenseVerifier = licenseVerifier ?? Ed25519LicenseVerifier();

  /// Constructs a verifier from Base64-encoded 32-byte Ed25519 public keys.
  factory Ed25519EnvelopeVerifier.fromBase64Keys(
    Map<String, String> base64KeysById, {
    LicenseVerifier? licenseVerifier,
  }) => Ed25519EnvelopeVerifier(
    publicKeysById: {
      for (final e in base64KeysById.entries) e.key: base64Decode(e.value),
    },
    licenseVerifier: licenseVerifier,
  );

  final Map<String, Uint8List> _publicKeysById;
  final LicenseVerifier _licenseVerifier;

  /// Verifies signature, sequence monotonicity, clock guard, hardware quorum,
  /// and lifecycle window for [envelope].
  Future<EnvelopeVerificationResult> verify({
    required AxiomaEntitlementEnvelope envelope,
    int? storedEnvelopeSeq,
    String? storedPayloadSha256Hex,
    String? expectedInstanceId,
    Iterable<String>? observedTraitDigests,
    TrustedImportClock? clock,
    int? wallUtcEpochSec,
    String? activePeriod,
  }) async {
    final canonicalBytes = envelope.canonicalPayloadBytes();
    final payloadHash = sha256Hex(canonicalBytes);

    final publisherKey = _publicKeysById[envelope.keyId];
    if (publisherKey == null) {
      return EnvelopeVerificationResult(
        status: EnvelopeVerificationStatus.tamperFailClosed,
        envelopeSeq: envelope.envelopeSeq,
        payloadSha256Hex: payloadHash,
        reason: 'Unknown keyId: ${envelope.keyId}',
      );
    }

    late final Uint8List sigBytes;
    try {
      sigBytes = base64Decode(envelope.signatureEd25519);
    } on FormatException {
      return EnvelopeVerificationResult(
        status: EnvelopeVerificationStatus.tamperFailClosed,
        envelopeSeq: envelope.envelopeSeq,
        payloadSha256Hex: payloadHash,
        reason: 'Malformed Base64 signature',
      );
    }

    final signatureValid = await _licenseVerifier.verify(
      canonicalPayload: canonicalBytes,
      signature: sigBytes,
      publisherKey: publisherKey,
    );
    if (!signatureValid) {
      return EnvelopeVerificationResult(
        status: EnvelopeVerificationStatus.tamperFailClosed,
        envelopeSeq: envelope.envelopeSeq,
        payloadSha256Hex: payloadHash,
        reason: 'Ed25519 signature verification failed',
      );
    }

    if (expectedInstanceId != null &&
        envelope.planeAInstance.instanceId != expectedInstanceId) {
      return EnvelopeVerificationResult(
        status: EnvelopeVerificationStatus.readOnlyDeterministic,
        envelopeSeq: envelope.envelopeSeq,
        payloadSha256Hex: payloadHash,
        reason: 'Instance ID mismatch',
      );
    }

    if (storedEnvelopeSeq != null) {
      if (envelope.envelopeSeq < storedEnvelopeSeq) {
        return EnvelopeVerificationResult(
          status: EnvelopeVerificationStatus.staleEnvelopeSeqRejected,
          envelopeSeq: envelope.envelopeSeq,
          payloadSha256Hex: payloadHash,
          reason:
              'Stale envelopeSeq ${envelope.envelopeSeq} < $storedEnvelopeSeq',
        );
      }
      if (envelope.envelopeSeq == storedEnvelopeSeq) {
        if (storedPayloadSha256Hex != null &&
            payloadHash == storedPayloadSha256Hex) {
          return EnvelopeVerificationResult(
            status: EnvelopeVerificationStatus.idempotentNoop,
            envelopeSeq: envelope.envelopeSeq,
            payloadSha256Hex: payloadHash,
          );
        }
        return EnvelopeVerificationResult(
          status: EnvelopeVerificationStatus.envelopeConflictQuarantine,
          envelopeSeq: envelope.envelopeSeq,
          payloadSha256Hex: payloadHash,
          reason: 'Conflicting signed payload at seq ${envelope.envelopeSeq}',
        );
      }
    }

    ClockCheckResult? clockResult;
    if (clock != null) {
      clockResult = clock.currentTrustedTime(wallUtcEpochSec: wallUtcEpochSec);
      if (!clockResult.isValid) {
        return EnvelopeVerificationResult(
          status: EnvelopeVerificationStatus.readOnlyDeterministic,
          envelopeSeq: envelope.envelopeSeq,
          payloadSha256Hex: payloadHash,
          clockResult: clockResult,
          reason: 'Clock rollback detected (${clockResult.skewSec}s)',
        );
      }
      clock.recordSignedAxlicAnchor(envelope);
    }

    HardwareQuorumResult? quorumResult;
    if (envelope.planeAInstance.hwBinding case final hwBinding?
        when observedTraitDigests != null) {
      quorumResult = HardwareQuorumEvaluator.verifyKOfN(
        expected: hwBinding,
        observedTraitDigests: observedTraitDigests,
      );
      if (!quorumResult.isQuorumMet) {
        return EnvelopeVerificationResult(
          status: EnvelopeVerificationStatus.driftReadOnly,
          envelopeSeq: envelope.envelopeSeq,
          payloadSha256Hex: payloadHash,
          quorumResult: quorumResult,
          clockResult: clockResult,
          reason:
              'Hardware quorum ${quorumResult.matchedCount}/'
              '${quorumResult.totalN} < ${quorumResult.thresholdK}',
        );
      }
    }

    final expiresAt = envelope.planeAInstance.expiresAtUtc;
    if (expiresAt != null && clockResult != null) {
      final nowUtc = DateTime.fromMillisecondsSinceEpoch(
        clockResult.effectiveNowUtcEpochSec * 1000,
        isUtc: true,
      );
      if (!nowUtc.isAfter(expiresAt)) {
        final warnStart = expiresAt.subtract(
          Duration(days: envelope.planeAInstance.warnBeforeDays),
        );
        return EnvelopeVerificationResult(
          status: !nowUtc.isBefore(warnStart)
              ? EnvelopeVerificationStatus.warnExpiring
              : EnvelopeVerificationStatus.active,
          envelopeSeq: envelope.envelopeSeq,
          payloadSha256Hex: payloadHash,
          quorumResult: quorumResult,
          clockResult: clockResult,
        );
      }
      final graceEnd = expiresAt.add(
        Duration(days: envelope.planeAInstance.graceDays),
      );
      if (!nowUtc.isAfter(graceEnd)) {
        return EnvelopeVerificationResult(
          status: EnvelopeVerificationStatus.grace,
          envelopeSeq: envelope.envelopeSeq,
          payloadSha256Hex: payloadHash,
          quorumResult: quorumResult,
          clockResult: clockResult,
        );
      }
      final paidThrough = envelope.planeAInstance.paidThroughPeriod;
      if (paidThrough != null &&
          activePeriod != null &&
          activePeriod.compareTo(paidThrough) <= 0) {
        return EnvelopeVerificationResult(
          status: EnvelopeVerificationStatus.legacyStatutoryCompletion,
          envelopeSeq: envelope.envelopeSeq,
          payloadSha256Hex: payloadHash,
          quorumResult: quorumResult,
          clockResult: clockResult,
        );
      }
      return EnvelopeVerificationResult(
        status: EnvelopeVerificationStatus.readOnlyDeterministic,
        envelopeSeq: envelope.envelopeSeq,
        payloadSha256Hex: payloadHash,
        quorumResult: quorumResult,
        clockResult: clockResult,
        reason: 'Subscription and grace expired',
      );
    }

    return EnvelopeVerificationResult(
      status: EnvelopeVerificationStatus.active,
      envelopeSeq: envelope.envelopeSeq,
      payloadSha256Hex: payloadHash,
      quorumResult: quorumResult,
      clockResult: clockResult,
    );
  }
}

String _requireString(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! String || value.isEmpty) {
    throw FormatException('Expected non-empty string for $key', value);
  }
  return value;
}

String? _optionalString(Map<String, Object?> json, String key) {
  if (!json.containsKey(key) || json[key] == null) return null;
  final value = json[key];
  if (value is! String || value.isEmpty) {
    throw FormatException('Expected string or null for $key', value);
  }
  return value;
}

int _requireInt(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! int) {
    throw FormatException('Expected integer for $key', value);
  }
  return value;
}

bool _requireBool(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! bool) {
    throw FormatException('Expected bool for $key', value);
  }
  return value;
}

List<Object?> _requireList(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! List<Object?>) {
    throw FormatException('Expected list for $key', value);
  }
  return value;
}

Map<String, Object?> _stringKeyedMap(
  Map<Object?, Object?> raw,
  String context,
) {
  final result = <String, Object?>{};
  for (final entry in raw.entries) {
    if (entry.key is! String) {
      throw FormatException('Expected string key in $context', entry.key);
    }
    result[entry.key! as String] = entry.value;
  }
  return result;
}

Object? _freezeJsonValue(Object? value) {
  if (value is Map<Object?, Object?>) {
    return _freezeJsonMap(value);
  }
  if (value is List<Object?>) {
    return List<Object?>.unmodifiable([
      for (final item in value) _freezeJsonValue(item),
    ]);
  }
  return value;
}

Map<String, Object?> _freezeJsonMap(Map<Object?, Object?> map) =>
    Map<String, Object?>.unmodifiable({
      for (final entry in map.entries)
        entry.key! as String: _freezeJsonValue(entry.value),
    });
