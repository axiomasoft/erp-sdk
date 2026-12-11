import 'dart:async';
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

const Set<String> _requiredHardwareTraitKinds = {
  'os_machine_id',
  'smbios_uuid',
  'cpu_topology',
  'boot_volume_uuid',
  'primary_nic_pcie',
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
    if (this.traitDigests.length != totalN) {
      throw const FormatException('traitDigests must contain 5 entries');
    }
    final seenKinds = <String>{};
    for (final digest in this.traitDigests) {
      if (!_traitDigestPattern.hasMatch(digest)) {
        throw FormatException('Invalid traitDigest format', digest);
      }
      final kind = digest.split(':').first;
      if (!seenKinds.add(kind)) {
        throw FormatException('Duplicate hardware trait kind', kind);
      }
    }
    if (seenKinds.length != _requiredHardwareTraitKinds.length ||
        !seenKinds.containsAll(_requiredHardwareTraitKinds)) {
      throw const FormatException(
        'traitDigests must contain all 5 distinct hardware trait kinds',
      );
    }
  }

  /// Parses [HardwareBindingSpec] from a JSON object.
  factory HardwareBindingSpec.fromJson(Map<String, Object?> json) {
    _rejectUnknownKeys(json, const {
      'installSaltHex',
      'thresholdK',
      'totalN',
      'traitDigests',
    }, 'hwBinding');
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
    required String contour,
    required String? instanceId,
    required String leaseMode,
    required String? expiresAtIso,
    required int graceDays,
    required int warnBeforeDays,
    required int monotonicClockAnchorEpochSec,
    required HardwareBindingSpec? hwBinding,
    String? paidThroughPeriod,
  }) : this._(
         contour: contour,
         instanceId: instanceId,
         leaseMode: leaseMode,
         expiresAtIso: expiresAtIso,
         graceDays: graceDays,
         warnBeforeDays: warnBeforeDays,
         monotonicClockAnchorEpochSec: monotonicClockAnchorEpochSec,
         hwBinding: hwBinding,
         paidThroughPeriod: paidThroughPeriod,
       );

  PlaneAInstanceEntitlement._({
    required this.contour,
    required this.instanceId,
    required this.leaseMode,
    required this.expiresAtIso,
    required this.graceDays,
    required this.warnBeforeDays,
    required this.monotonicClockAnchorEpochSec,
    required this.hwBinding,
    this.paidThroughPeriod,
    this._emitNullPaidThroughPeriod = false,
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
    _rejectUnknownKeys(json, const {
      'contour',
      'instanceId',
      'leaseMode',
      'expiresAt',
      'paidThroughPeriod',
      'graceDays',
      'warnBeforeDays',
      'monotonicClockAnchorEpochSec',
      'hwBinding',
    }, 'planeAInstance');
    if (!json.containsKey('hwBinding')) {
      throw const FormatException('Missing required key hwBinding');
    }
    final rawHw = json['hwBinding'];
    if (rawHw != null && rawHw is! Map<Object?, Object?>) {
      throw const FormatException('hwBinding must be an object or null');
    }
    final hasPaidThrough = json.containsKey('paidThroughPeriod');
    final paidThrough = _optionalNullableString(json, 'paidThroughPeriod');
    return PlaneAInstanceEntitlement._(
      contour: _requireString(json, 'contour'),
      instanceId: _requireNullableString(json, 'instanceId'),
      leaseMode: _requireString(json, 'leaseMode'),
      expiresAtIso: _requireNullableString(json, 'expiresAt'),
      paidThroughPeriod: paidThrough,
      emitNullPaidThroughPeriod: hasPaidThrough && paidThrough == null,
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

  final bool _emitNullPaidThroughPeriod;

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
    if (paidThroughPeriod != null || _emitNullPaidThroughPeriod)
      'paidThroughPeriod': paidThroughPeriod,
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
    _rejectUnknownKeys(json, const {
      'channels',
      'updatesUntil',
      'lawWatchDeltasEnabled',
      'tksSubmissionProvider',
      'tksSubmissionOrgsQuota',
      'stalePackReadWriteAllowed',
    }, 'planeBRegcontent');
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
    _rejectUnknownKeys(json, const {
      'maxActiveOrgs',
      'maxConcurrentSeats',
      'maxStorageBytes',
      'monthlyAiCreditsMinor',
    }, 'quotas');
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
    _rejectUnknownKeys(json, const {
      'assignmentRevisionId',
      'tarifflerPolicyEpoch',
      'fundingMode',
      'activeSlots',
      'slotPaidThrough',
      'airgapLocalAiEd25519Pub',
      'quotas',
    }, 'planeCTariffler');
    final rawSlots = _requireList(json, 'activeSlots');
    Map<String, String>? slotPaid;
    if (json.containsKey('slotPaidThrough')) {
      final rawSlotPaid = json['slotPaidThrough'];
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
      airgapLocalAiEd25519Pub: _requireNullableString(
        json,
        'airgapLocalAiEd25519Pub',
      ),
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
  }) {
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
    _rejectUnknownKeys(json, const {
      'envelopeVersion',
      'keyId',
      'payload',
      'signatureEd25519',
    }, 'root');
    final rawPayloadObj = json['payload'];
    if (rawPayloadObj is! Map<Object?, Object?>) {
      throw const FormatException('Expected payload JSON object');
    }
    final payload = _stringKeyedMap(rawPayloadObj, 'payload');
    _rejectUnknownKeys(payload, const {
      'schema',
      'envelopeId',
      'envelopeSeq',
      'accountId',
      'issuedAt',
      'planeAInstance',
      'planeBRegcontent',
      'planeCTariffler',
    }, 'payload');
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

  /// Returns the canonical payload map covered by [signatureEd25519].
  Map<String, Object?> toPayloadMap() => {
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
  /// `expected.totalN` (`3/5`) across distinct hardware trait types.
  static HardwareQuorumResult verifyKOfN({
    required HardwareBindingSpec expected,
    required Iterable<String> observedTraitDigests,
  }) {
    final observedByKind = <String, String>{};
    for (final digest in observedTraitDigests) {
      if (!_traitDigestPattern.hasMatch(digest)) {
        throw FormatException('Invalid observed traitDigest format', digest);
      }
      final kind = digest.split(':').first;
      final existing = observedByKind[kind];
      if (existing != null && existing != digest) {
        throw FormatException(
          'Conflicting observed digests for hardware trait $kind',
          digest,
        );
      }
      observedByKind[kind] = digest;
    }
    final matched = <String>[];
    final missing = <String>[];
    for (final digest in expected.traitDigests) {
      final kind = digest.split(':').first;
      if (observedByKind[kind] == digest) {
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
    this.completableSlots = const [],
  });

  /// Evaluated entitlement status.
  final EnvelopeVerificationStatus status;

  /// Sequence number carried by the candidate envelope.
  final int envelopeSeq;

  /// SHA-256 hex digest of `Rfc8785Jcs(payload)`.
  final String payloadSha256Hex;

  /// Hardware quorum result when `hwBinding` was evaluated.
  final HardwareQuorumResult? quorumResult;

  /// Monotonic clock evaluation result.
  final ClockCheckResult? clockResult;

  /// Optional diagnostic reason.
  final String? reason;

  /// Slots eligible for `LEGACY_STATUTORY_COMPLETION` when applicable.
  final List<String> completableSlots;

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

/// Persisted monotonic clock guard state (`max_observed_utc`, rollback lock,
/// and administrative re-anchor generation).
final class ClockGuardState {
  /// Creates an immutable [ClockGuardState] snapshot.
  const ClockGuardState({
    required this.maxObservedUtcEpochSec,
    required this.isRollbackDetected,
    this.anchorGeneration = 0,
  });

  /// Persistent high-water mark UTC epoch seconds (`max_observed_utc`).
  final int maxObservedUtcEpochSec;

  /// Whether a clock rollback beyond `maxSkewSec` locked writes fail-closed.
  final bool isRollbackDetected;

  /// Monotonic re-anchor generation incremented on every verified
  /// `reanchorAfterVerifiedRollback` so sibling instances sync recovery state.
  final int anchorGeneration;

  /// Returns `true` when [other] has identical persisted field values.
  bool matches(ClockGuardState? other) =>
      other != null &&
      other.maxObservedUtcEpochSec == maxObservedUtcEpochSec &&
      other.isRollbackDetected == isRollbackDetected &&
      other.anchorGeneration == anchorGeneration;
}

bool _sameClockState(ClockGuardState? a, ClockGuardState? b) =>
    a == null ? b == null : a.matches(b);

/// Persistent storage port for [MonotonicClockGuard] state across restarts.
abstract interface class ClockStateStore {
  /// Reads the persisted clock state, or `null` on a fresh installation.
  Future<ClockGuardState?> read();

  /// Atomically updates persisted clock state from [expected] to [next].
  ///
  /// Returns `true` when [expected] matched the current persisted snapshot and
  /// [next] was stored; returns `false` if another writer modified state first.
  Future<bool> compareAndSet({
    required ClockGuardState? expected,
    required ClockGuardState next,
  });
}

/// In-memory [ClockStateStore] for unit tests and ephemeral callers.
final class InMemoryClockStateStore implements ClockStateStore {
  /// Creates an [InMemoryClockStateStore] with optional [initialState].
  InMemoryClockStateStore({ClockGuardState? initialState})
    : _state = initialState;

  ClockGuardState? _state;

  @override
  Future<ClockGuardState?> read() async => _state;

  @override
  Future<bool> compareAndSet({
    required ClockGuardState? expected,
    required ClockGuardState next,
  }) async {
    if (!_sameClockState(_state, expected)) return false;
    _state = next;
    return true;
  }
}

final class _AsyncMutex {
  Future<void> _tail = Future<void>.value();

  Future<T> run<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    final previous = _tail;
    _tail = completer.future.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    unawaited(
      previous.whenComplete(() async {
        try {
          completer.complete(await action());
        } on Object catch (error, stackTrace) {
          completer.completeError(error, stackTrace);
        }
      }),
    );
    return completer.future;
  }
}

/// Persistent high-water mark and session monotonic clock guard (`300s` skew).
final class MonotonicClockGuard {
  MonotonicClockGuard._({
    required this._stateStore,
    required this._recoveryAuthorityKeysById,
    required this._onAuditEvent,
    required this.maxSkewSec,
    required this._nowWallUtcEpochSec,
    required this._monotonicElapsedSec,
    required this._licenseVerifier,
    required this._maxObservedUtcEpochSec,
    required this._isRollbackDetected,
    required this._anchorGeneration,
    required this._bootWallUtcEpochSec,
    required this._bootMonotonicOffsetSec,
  });

  /// Opens a persistent [MonotonicClockGuard], loading `max_observed_utc`
  /// and any persisted rollback lock from [stateStore] before evaluating
  /// boot-time wall clock integrity.
  static Future<MonotonicClockGuard> open({
    required ClockStateStore stateStore,
    required Map<String, Uint8List> recoveryAuthorityKeysById,
    required Future<void> Function(ClockReanchorAuditEvent event) onAuditEvent,
    int maxSkewSec = defaultMaxSkewSec,
    int Function()? nowWallUtcEpochSec,
    int Function()? monotonicElapsedSec,
    LicenseVerifier? licenseVerifier,
  }) async {
    if (maxSkewSec < 0) {
      throw ArgumentError.value(maxSkewSec, 'maxSkewSec', 'Must be >= 0');
    }
    if (recoveryAuthorityKeysById.isEmpty) {
      throw ArgumentError.value(
        recoveryAuthorityKeysById,
        'recoveryAuthorityKeysById',
        'At least one recovery authority public key is required',
      );
    }
    final copiedKeys = <String, Uint8List>{};
    for (final entry in recoveryAuthorityKeysById.entries) {
      if (entry.key.trim().isEmpty || entry.value.length != 32) {
        throw ArgumentError.value(
          entry.key,
          'recoveryAuthorityKeysById',
          'Recovery authority keys must have non-empty keyId and 32 bytes',
        );
      }
      copiedKeys[entry.key] = Uint8List.fromList(entry.value);
    }

    final wallFn =
        nowWallUtcEpochSec ??
        (() => DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000);
    final monoFn = monotonicElapsedSec ?? _defaultMonotonicProvider();

    while (true) {
      final persisted = await stateStore.read();
      if (persisted != null &&
          (persisted.maxObservedUtcEpochSec < 0 ||
              persisted.maxObservedUtcEpochSec > _maxSafeInt53)) {
        throw StateError('Invalid persisted maxObservedUtcEpochSec');
      }
      if (persisted != null && persisted.anchorGeneration < 0) {
        throw StateError('Invalid persisted anchorGeneration');
      }

      final bootWall = wallFn();
      if (bootWall < 0 || bootWall > _maxSafeInt53) {
        throw StateError('Wall clock epoch seconds out of safe range');
      }
      final bootMono = monoFn();

      var maxObserved = persisted?.maxObservedUtcEpochSec ?? 0;
      var rollbackDetected = persisted?.isRollbackDetected ?? false;
      final anchorGeneration = persisted?.anchorGeneration ?? 0;
      var needsPersist = persisted == null;

      if (!rollbackDetected &&
          persisted != null &&
          bootWall < maxObserved - maxSkewSec) {
        rollbackDetected = true;
        needsPersist = true;
      } else if (!rollbackDetected && bootWall > maxObserved) {
        maxObserved = bootWall;
        needsPersist = true;
      }

      if (needsPersist) {
        final committed = await stateStore.compareAndSet(
          expected: persisted,
          next: ClockGuardState(
            maxObservedUtcEpochSec: maxObserved,
            isRollbackDetected: rollbackDetected,
            anchorGeneration: anchorGeneration,
          ),
        );
        if (!committed) continue;
      }

      return MonotonicClockGuard._(
        stateStore: stateStore,
        recoveryAuthorityKeysById: Map.unmodifiable(copiedKeys),
        onAuditEvent: onAuditEvent,
        maxSkewSec: maxSkewSec,
        nowWallUtcEpochSec: wallFn,
        monotonicElapsedSec: monoFn,
        licenseVerifier: licenseVerifier ?? Ed25519LicenseVerifier(),
        maxObservedUtcEpochSec: maxObserved,
        isRollbackDetected: rollbackDetected,
        anchorGeneration: anchorGeneration,
        bootWallUtcEpochSec: bootWall,
        bootMonotonicOffsetSec: bootMono,
      );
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

  final ClockStateStore _stateStore;
  final Map<String, Uint8List> _recoveryAuthorityKeysById;
  final Future<void> Function(ClockReanchorAuditEvent event) _onAuditEvent;
  final int Function() _nowWallUtcEpochSec;
  final int Function() _monotonicElapsedSec;
  final LicenseVerifier _licenseVerifier;
  final _AsyncMutex _mutex = _AsyncMutex();

  int _maxObservedUtcEpochSec;
  int _bootWallUtcEpochSec;
  int _bootMonotonicOffsetSec;
  bool _isRollbackDetected;
  int _anchorGeneration;

  void _syncFromPersisted(ClockGuardState? persisted) {
    if (persisted == null) return;
    if (persisted.anchorGeneration < 0) {
      throw StateError('Invalid persisted anchorGeneration');
    }
    if (persisted.anchorGeneration > _anchorGeneration) {
      // A sibling instance re-anchored the shared clock; reset local state so
      // stale rollback locks or superseded HWM/session baselines cannot stick.
      _anchorGeneration = persisted.anchorGeneration;
      _maxObservedUtcEpochSec = persisted.maxObservedUtcEpochSec;
      _isRollbackDetected = persisted.isRollbackDetected;
      _bootWallUtcEpochSec = persisted.maxObservedUtcEpochSec;
      _bootMonotonicOffsetSec = _monotonicElapsedSec();
      return;
    }
    if (persisted.maxObservedUtcEpochSec > _maxObservedUtcEpochSec) {
      _maxObservedUtcEpochSec = persisted.maxObservedUtcEpochSec;
    }
    if (persisted.isRollbackDetected) {
      _isRollbackDetected = true;
    }
  }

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

  /// Advances and persists `max_observed_utc` monotonically from a signed
  /// `.axlic` or TUF timestamp without resetting any active rollback flag.
  Future<void> observeSignedTimestamp(int signedUtcEpochSec) =>
      _mutex.run(() => _observeSignedTimestampLocked(signedUtcEpochSec));

  Future<void> _observeSignedTimestampLocked(int signedUtcEpochSec) async {
    if (signedUtcEpochSec < 0 || signedUtcEpochSec > _maxSafeInt53) {
      throw ArgumentError.value(
        signedUtcEpochSec,
        'signedUtcEpochSec',
        'Out of safe range',
      );
    }
    while (true) {
      final persisted = await _stateStore.read();
      _syncFromPersisted(persisted);

      final nextMax = signedUtcEpochSec > _maxObservedUtcEpochSec
          ? signedUtcEpochSec
          : _maxObservedUtcEpochSec;
      final nextState = ClockGuardState(
        maxObservedUtcEpochSec: nextMax,
        isRollbackDetected: _isRollbackDetected,
        anchorGeneration: _anchorGeneration,
      );
      if (_sameClockState(persisted, nextState)) {
        _maxObservedUtcEpochSec = nextMax;
        return;
      }
      final committed = await _stateStore.compareAndSet(
        expected: persisted,
        next: nextState,
      );
      if (committed) {
        _maxObservedUtcEpochSec = nextMax;
        return;
      }
    }
  }

  /// Evaluates current wall clock against both persistent `max_observed_utc`
  /// and session monotonic elapsed time, persisting state transitions.
  Future<ClockCheckResult> evaluate({
    int? wallUtcEpochSec,
    int? signedAnchorEpochSec,
  }) => _mutex.run(() async {
    if (signedAnchorEpochSec != null) {
      await _observeSignedTimestampLocked(signedAnchorEpochSec);
    }
    while (true) {
      final persisted = await _stateStore.read();
      _syncFromPersisted(persisted);

      final observedWall = wallUtcEpochSec ?? _nowWallUtcEpochSec();
      final sessionNow = sessionEffectiveNowUtcEpochSec;
      final floor = _maxObservedUtcEpochSec > sessionNow
          ? _maxObservedUtcEpochSec
          : sessionNow;

      if (_isRollbackDetected || observedWall < floor - maxSkewSec) {
        final targetState = ClockGuardState(
          maxObservedUtcEpochSec: _maxObservedUtcEpochSec,
          isRollbackDetected: true,
          anchorGeneration: _anchorGeneration,
        );
        if (!_sameClockState(persisted, targetState)) {
          final committed = await _stateStore.compareAndSet(
            expected: persisted,
            next: targetState,
          );
          if (!committed) continue;
        }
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
      final nextMax = effectiveNow > _maxObservedUtcEpochSec
          ? effectiveNow
          : _maxObservedUtcEpochSec;
      final targetState = ClockGuardState(
        maxObservedUtcEpochSec: nextMax,
        isRollbackDetected: false,
        anchorGeneration: _anchorGeneration,
      );
      if (effectiveNow > _maxObservedUtcEpochSec ||
          !_sameClockState(persisted, targetState)) {
        final committed = await _stateStore.compareAndSet(
          expected: persisted,
          next: targetState,
        );
        if (!committed) continue;
        _maxObservedUtcEpochSec = nextMax;
      }
      return ClockCheckResult(
        isValid: true,
        isRollbackDetected: false,
        effectiveNowUtcEpochSec: effectiveNow,
        maxObservedUtcEpochSec: _maxObservedUtcEpochSec,
        skewSec: 0,
      );
    }
  });

  /// Auditable administrative recovery after a verified CMOS/NTP rollback.
  ///
  /// Verifies the proof signature against the configured recovery authority
  /// key for [authorityKeyId], appends the WORM [ClockReanchorAuditEvent]
  /// BEFORE persisting or clearing the rollback lock, and only unlocks once
  /// both audit and persistent state updates succeed.
  Future<ClockReanchorAuditEvent> reanchorAfterVerifiedRollback({
    required String adminActorId,
    required bool adminConfirmed,
    required int verifiedUtcEpochSec,
    required String authorityKeyId,
    required Uint8List cryptographicProofSignature,
    required String reason,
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
    final authorityPublicKey = _recoveryAuthorityKeysById[authorityKeyId];
    if (authorityPublicKey == null) {
      throw StateError('Unknown recovery authority keyId: $authorityKeyId');
    }

    return _mutex.run(() async {
      final persisted = await _stateStore.read();
      _syncFromPersisted(persisted);
      final previousMax = _maxObservedUtcEpochSec;
      final canonicalProof = Rfc8785Jcs.encodeUtf8({
        'adminActorId': adminActorId,
        'authorityKeyId': authorityKeyId,
        'previousMaxObservedUtcEpochSec': previousMax,
        'reason': reason,
        'verifiedUtcEpochSec': verifiedUtcEpochSec,
      });
      final valid = await _licenseVerifier.verify(
        canonicalPayload: canonicalProof,
        signature: cryptographicProofSignature,
        publisherKey: authorityPublicKey,
      );
      if (!valid) {
        throw StateError('Invalid cryptographic reanchor proof');
      }

      final event = ClockReanchorAuditEvent(
        adminActorId: adminActorId,
        previousMaxObservedUtcEpochSec: previousMax,
        newAnchorUtcEpochSec: verifiedUtcEpochSec,
        reanchoredAtUtcEpochSec: verifiedUtcEpochSec,
        reason: reason,
        proofSha256Hex: sha256Hex(canonicalProof),
      );
      // WORM audit must succeed before clearing the rollback lock.
      await _onAuditEvent(event);
      final nextGeneration = _anchorGeneration + 1;
      final committed = await _stateStore.compareAndSet(
        expected: persisted,
        next: ClockGuardState(
          maxObservedUtcEpochSec: verifiedUtcEpochSec,
          isRollbackDetected: false,
          anchorGeneration: nextGeneration,
        ),
      );
      if (!committed) {
        throw StateError(
          'Concurrent clock state modification during re-anchor',
        );
      }

      _anchorGeneration = nextGeneration;
      _isRollbackDetected = false;
      _maxObservedUtcEpochSec = verifiedUtcEpochSec;
      _bootWallUtcEpochSec = verifiedUtcEpochSec;
      _bootMonotonicOffsetSec = _monotonicElapsedSec();
      return event;
    });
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
  Future<ClockCheckResult> currentTrustedTime({int? wallUtcEpochSec}) =>
      guard.evaluate(wallUtcEpochSec: wallUtcEpochSec);

  /// Updates `max_observed_utc` from a verified `.axlic` envelope.
  Future<void> recordSignedAxlicAnchor(
    AxiomaEntitlementEnvelope envelope,
  ) async {
    final anchor = envelope.planeAInstance.monotonicClockAnchorEpochSec;
    final issuedSec = envelope.issuedAtUtc.millisecondsSinceEpoch ~/ 1000;
    final higher = anchor > issuedSec ? anchor : issuedSec;
    await guard.observeSignedTimestamp(higher);
  }

  /// Updates `max_observed_utc` from a verified TUF `.atcp-bundle` timestamp.
  Future<void> recordSignedTufTimestamp(int tufVerifiedAtEpochSec) =>
      guard.observeSignedTimestamp(tufVerifiedAtEpochSec);

  /// Checks whether a signed `.atcp-bundle` exported at
  /// [bundleExportedAtEpochSec] is within the [maxAgeDays] (`90`) offline
  /// transfer window.
  Future<bool> isWithinBundleWindow({
    required int bundleExportedAtEpochSec,
    int maxAgeDays = 90,
    int? wallUtcEpochSec,
  }) async {
    final check = await currentTrustedTime(wallUtcEpochSec: wallUtcEpochSec);
    if (!check.isValid) return false;
    final ageSec = check.effectiveNowUtcEpochSec - bundleExportedAtEpochSec;
    return ageSec >= -guard.maxSkewSec && ageSec <= maxAgeDays * 86400;
  }

  /// Delegates auditable administrative clock recovery to [guard].
  Future<ClockReanchorAuditEvent> reanchorAfterVerifiedRollback({
    required String adminActorId,
    required bool adminConfirmed,
    required int verifiedUtcEpochSec,
    required String authorityKeyId,
    required Uint8List cryptographicProofSignature,
    required String reason,
  }) => guard.reanchorAfterVerifiedRollback(
    adminActorId: adminActorId,
    adminConfirmed: adminConfirmed,
    verifiedUtcEpochSec: verifiedUtcEpochSec,
    authorityKeyId: authorityKeyId,
    cryptographicProofSignature: cryptographicProofSignature,
    reason: reason,
  );
}

/// Persistent anti-rollback state bound to `(accountId, instanceId)`.
final class AccountEntitlementRecord {
  /// Creates an immutable [AccountEntitlementRecord].
  const AccountEntitlementRecord({
    required this.accountId,
    required this.instanceId,
    required this.envelopeSeq,
    required this.payloadSha256Hex,
    required this.tarifflerPolicyEpoch,
    this.isConflictQuarantined = false,
  });

  /// Account ULID owning this entitlement state.
  final String accountId;

  /// Bound instance identifier, or `null` for pooled SaaS contours.
  final String? instanceId;

  /// Highest accepted `envelopeSeq` for `(accountId, instanceId)`.
  final int envelopeSeq;

  /// SHA-256 hex digest of `Rfc8785Jcs(payload)` at [envelopeSeq].
  final String payloadSha256Hex;

  /// Highest accepted `planeCTariffler.tarifflerPolicyEpoch`.
  final int tarifflerPolicyEpoch;

  /// Whether a signed conflicting payload was seen at [envelopeSeq].
  final bool isConflictQuarantined;

  /// Returns a copy of this record with [isConflictQuarantined] updated.
  AccountEntitlementRecord copyWith({bool? isConflictQuarantined}) =>
      AccountEntitlementRecord(
        accountId: accountId,
        instanceId: instanceId,
        envelopeSeq: envelopeSeq,
        payloadSha256Hex: payloadSha256Hex,
        tarifflerPolicyEpoch: tarifflerPolicyEpoch,
        isConflictQuarantined:
            isConflictQuarantined ?? this.isConflictQuarantined,
      );

  /// Returns `true` when [other] has identical persisted field values.
  bool matches(AccountEntitlementRecord? other) =>
      other != null &&
      other.accountId == accountId &&
      other.instanceId == instanceId &&
      other.envelopeSeq == envelopeSeq &&
      other.payloadSha256Hex == payloadSha256Hex &&
      other.tarifflerPolicyEpoch == tarifflerPolicyEpoch &&
      other.isConflictQuarantined == isConflictQuarantined;
}

bool _sameEntitlementRecord(
  AccountEntitlementRecord? a,
  AccountEntitlementRecord? b,
) => a == null ? b == null : a.matches(b);

/// Persistent state store for `.axlic` anti-rollback enforcement keyed by
/// `(accountId, instanceId)`.
abstract interface class EnvelopeStateStore {
  /// Reads the last accepted record for `(accountId, instanceId)`, or `null`.
  Future<AccountEntitlementRecord?> read({
    required String accountId,
    required String? instanceId,
  });

  /// Atomically compares the stored record against [expected] and replaces it
  /// with [next] if equal and non-regressing.
  ///
  /// Returns `true` when [next] was committed, or `false` on concurrent
  /// modification or monotonic regression.
  Future<bool> compareAndSet({
    required AccountEntitlementRecord? expected,
    required AccountEntitlementRecord next,
  });
}

/// In-memory [EnvelopeStateStore] keyed by `(accountId, instanceId)`.
final class InMemoryEnvelopeStateStore implements EnvelopeStateStore {
  /// Creates an [InMemoryEnvelopeStateStore] seeded with [initialRecords].
  InMemoryEnvelopeStateStore({
    Iterable<AccountEntitlementRecord> initialRecords = const [],
  }) {
    for (final record in initialRecords) {
      _records[(accountId: record.accountId, instanceId: record.instanceId)] =
          record;
    }
  }

  final Map<({String accountId, String? instanceId}), AccountEntitlementRecord>
  _records = {};

  @override
  Future<AccountEntitlementRecord?> read({
    required String accountId,
    required String? instanceId,
  }) async => _records[(accountId: accountId, instanceId: instanceId)];

  @override
  Future<bool> compareAndSet({
    required AccountEntitlementRecord? expected,
    required AccountEntitlementRecord next,
  }) async {
    final key = (accountId: next.accountId, instanceId: next.instanceId);
    final current = _records[key];
    if (!_sameEntitlementRecord(current, expected)) return false;
    if (current != null) {
      if (next.envelopeSeq < current.envelopeSeq) return false;
      if (next.tarifflerPolicyEpoch < current.tarifflerPolicyEpoch) {
        return false;
      }
      if (next.envelopeSeq == current.envelopeSeq &&
          (!next.isConflictQuarantined ||
              next.payloadSha256Hex != current.payloadSha256Hex ||
              next.tarifflerPolicyEpoch != current.tarifflerPolicyEpoch)) {
        return false;
      }
    }
    _records[key] = next;
    return true;
  }
}

/// Verifies `.axlic` envelopes via PureEdDSA Ed25519 over `Rfc8785Jcs`,
/// enforcing key rotation, `(accountId, instanceId)`-scoped anti-rollback
/// (`envelopeSeq` and `tarifflerPolicyEpoch`), `K=3/5` hardware quorum, and
/// [TrustedImportClock].
final class Ed25519EnvelopeVerifier {
  /// Constructs a verifier with rotated public keys keyed by `keyId` and a
  /// mandatory persistent [stateStore].
  Ed25519EnvelopeVerifier({
    required Map<String, Uint8List> publicKeysById,
    required this.stateStore,
    LicenseVerifier? licenseVerifier,
  }) : _publicKeysById = Map.unmodifiable({
         for (final e in publicKeysById.entries)
           e.key: Uint8List.fromList(e.value),
       }),
       _licenseVerifier = licenseVerifier ?? Ed25519LicenseVerifier();

  /// Constructs a verifier from Base64-encoded 32-byte Ed25519 public keys and
  /// a mandatory persistent [stateStore].
  factory Ed25519EnvelopeVerifier.fromBase64Keys(
    Map<String, String> base64KeysById, {
    required EnvelopeStateStore stateStore,
    LicenseVerifier? licenseVerifier,
  }) => Ed25519EnvelopeVerifier(
    publicKeysById: {
      for (final e in base64KeysById.entries) e.key: base64Decode(e.value),
    },
    stateStore: stateStore,
    licenseVerifier: licenseVerifier,
  );

  final Map<String, Uint8List> _publicKeysById;

  /// Persistent anti-rollback state store keyed by `(accountId, instanceId)`.
  final EnvelopeStateStore stateStore;
  final LicenseVerifier _licenseVerifier;
  final Map<({String accountId, String? instanceId}), _AsyncMutex>
  _scopeMutexes = {};

  _AsyncMutex _mutexFor(String accountId, String? instanceId) =>
      _scopeMutexes.putIfAbsent(
        (accountId: accountId, instanceId: instanceId),
        _AsyncMutex.new,
      );

  /// Verifies and imports [envelope] (when [isImport] is `true`), enforcing
  /// Ed25519 signature, `(accountId, instanceId)` sequence & policy epoch
  /// monotonicity, signed clock anchor & rollback guard, hardware quorum, and
  /// lifecycle / statutory completion window.
  ///
  /// When [isImport] is `true` (default), re-verifying the identical already
  /// accepted envelope at equal `envelopeSeq` returns
  /// [EnvelopeVerificationStatus.idempotentNoop] after all runtime checks pass.
  /// When [isImport] is `false` (or via [evaluateActive]), only the already
  /// accepted stored envelope is re-evaluated without accepting new revisions.
  Future<EnvelopeVerificationResult> verify({
    required AxiomaEntitlementEnvelope envelope,
    required TrustedImportClock clock,
    String? expectedInstanceId,
    Iterable<String>? observedTraitDigests,
    int? wallUtcEpochSec,
    String? activePeriod,
    String? targetSlot,
    bool isImport = true,
  }) async {
    if (activePeriod != null && !_periodPattern.hasMatch(activePeriod)) {
      throw FormatException('Invalid activePeriod', activePeriod);
    }
    if (targetSlot != null && !_slotPattern.hasMatch(targetSlot)) {
      throw FormatException('Invalid targetSlot', targetSlot);
    }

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

    final mutex = _mutexFor(
      envelope.accountId,
      envelope.planeAInstance.instanceId,
    );
    return mutex.run(
      () => _verifyWithinScope(
        envelope: envelope,
        payloadHash: payloadHash,
        clock: clock,
        observedTraitDigests: observedTraitDigests,
        wallUtcEpochSec: wallUtcEpochSec,
        activePeriod: activePeriod,
        targetSlot: targetSlot,
        isImport: isImport,
      ),
    );
  }

  Future<AccountEntitlementRecord> _persistConflictQuarantine(
    AccountEntitlementRecord initial,
  ) async {
    var current = initial;
    while (!current.isConflictQuarantined) {
      final quarantined = current.copyWith(isConflictQuarantined: true);
      final committed = await stateStore.compareAndSet(
        expected: current,
        next: quarantined,
      );
      if (committed) return quarantined;
      final refreshed = await stateStore.read(
        accountId: current.accountId,
        instanceId: current.instanceId,
      );
      if (refreshed == null) {
        throw StateError('Stored entitlement record disappeared during CAS');
      }
      if (refreshed.envelopeSeq != current.envelopeSeq ||
          refreshed.isConflictQuarantined) {
        return refreshed;
      }
      current = refreshed;
    }
    return current;
  }

  Future<EnvelopeVerificationResult> _verifyWithinScope({
    required AxiomaEntitlementEnvelope envelope,
    required String payloadHash,
    required TrustedImportClock clock,
    required Iterable<String>? observedTraitDigests,
    required int? wallUtcEpochSec,
    required String? activePeriod,
    required String? targetSlot,
    required bool isImport,
  }) async {
    _RuntimeEvaluation? cachedEvaluation;

    while (true) {
      final stored = await stateStore.read(
        accountId: envelope.accountId,
        instanceId: envelope.planeAInstance.instanceId,
      );
      if (stored != null) {
        if (stored.accountId != envelope.accountId ||
            stored.instanceId != envelope.planeAInstance.instanceId) {
          return EnvelopeVerificationResult(
            status: EnvelopeVerificationStatus.tamperFailClosed,
            envelopeSeq: envelope.envelopeSeq,
            payloadSha256Hex: payloadHash,
            reason: 'Stored entitlement state bound to a different scope',
          );
        }
        if (envelope.envelopeSeq < stored.envelopeSeq) {
          return EnvelopeVerificationResult(
            status: EnvelopeVerificationStatus.staleEnvelopeSeqRejected,
            envelopeSeq: envelope.envelopeSeq,
            payloadSha256Hex: payloadHash,
            reason:
                'Stale envelopeSeq ${envelope.envelopeSeq} < '
                '${stored.envelopeSeq}',
          );
        }
        if (envelope.envelopeSeq == stored.envelopeSeq) {
          if (stored.isConflictQuarantined) {
            return EnvelopeVerificationResult(
              status: EnvelopeVerificationStatus.envelopeConflictQuarantine,
              envelopeSeq: envelope.envelopeSeq,
              payloadSha256Hex: payloadHash,
              reason:
                  'Entitlement scope quarantined at '
                  'seq ${envelope.envelopeSeq}',
            );
          }
          if (payloadHash != stored.payloadSha256Hex ||
              envelope.planeCTariffler.tarifflerPolicyEpoch !=
                  stored.tarifflerPolicyEpoch) {
            if (isImport) {
              final latest = await _persistConflictQuarantine(stored);
              if (latest.envelopeSeq > envelope.envelopeSeq) {
                return EnvelopeVerificationResult(
                  status: EnvelopeVerificationStatus.staleEnvelopeSeqRejected,
                  envelopeSeq: envelope.envelopeSeq,
                  payloadSha256Hex: payloadHash,
                  reason:
                      'Stale envelopeSeq ${envelope.envelopeSeq} < '
                      '${latest.envelopeSeq}',
                );
              }
            }
            return EnvelopeVerificationResult(
              status: EnvelopeVerificationStatus.envelopeConflictQuarantine,
              envelopeSeq: envelope.envelopeSeq,
              payloadSha256Hex: payloadHash,
              reason: payloadHash != stored.payloadSha256Hex
                  ? 'Conflicting signed payload at seq ${envelope.envelopeSeq}'
                  : 'Conflicting tarifflerPolicyEpoch at equal seq',
            );
          }
        } else {
          if (!isImport) {
            return EnvelopeVerificationResult(
              status: EnvelopeVerificationStatus.readOnlyDeterministic,
              envelopeSeq: envelope.envelopeSeq,
              payloadSha256Hex: payloadHash,
              reason:
                  'Envelope seq ${envelope.envelopeSeq} has not been imported '
                  '(stored: ${stored.envelopeSeq})',
            );
          }
          if (envelope.planeCTariffler.tarifflerPolicyEpoch <
              stored.tarifflerPolicyEpoch) {
            return EnvelopeVerificationResult(
              status: EnvelopeVerificationStatus.staleEnvelopeSeqRejected,
              envelopeSeq: envelope.envelopeSeq,
              payloadSha256Hex: payloadHash,
              reason:
                  'Stale tarifflerPolicyEpoch '
                  '${envelope.planeCTariffler.tarifflerPolicyEpoch} < '
                  '${stored.tarifflerPolicyEpoch}',
            );
          }
        }
      } else if (!isImport) {
        return EnvelopeVerificationResult(
          status: EnvelopeVerificationStatus.readOnlyDeterministic,
          envelopeSeq: envelope.envelopeSeq,
          payloadSha256Hex: payloadHash,
          reason: 'No accepted envelope stored for evaluation; import required',
        );
      }

      cachedEvaluation ??= await _evaluateRuntime(
        envelope: envelope,
        payloadHash: payloadHash,
        clock: clock,
        observedTraitDigests: observedTraitDigests,
        wallUtcEpochSec: wallUtcEpochSec,
        activePeriod: activePeriod,
        targetSlot: targetSlot,
      );
      if (cachedEvaluation.earlyFailure case final failure?) {
        return failure;
      }

      if (!isImport) {
        return EnvelopeVerificationResult(
          status: cachedEvaluation.status,
          envelopeSeq: envelope.envelopeSeq,
          payloadSha256Hex: payloadHash,
          quorumResult: cachedEvaluation.quorumResult,
          clockResult: cachedEvaluation.clockResult,
          completableSlots: cachedEvaluation.completableSlots,
        );
      }

      final isSameAcceptedEnvelope =
          stored != null &&
          envelope.envelopeSeq == stored.envelopeSeq &&
          payloadHash == stored.payloadSha256Hex;
      if (isSameAcceptedEnvelope) {
        return EnvelopeVerificationResult(
          status: EnvelopeVerificationStatus.idempotentNoop,
          envelopeSeq: envelope.envelopeSeq,
          payloadSha256Hex: payloadHash,
          quorumResult: cachedEvaluation.quorumResult,
          clockResult: cachedEvaluation.clockResult,
          completableSlots: cachedEvaluation.completableSlots,
        );
      }

      final committed = await stateStore.compareAndSet(
        expected: stored,
        next: AccountEntitlementRecord(
          accountId: envelope.accountId,
          instanceId: envelope.planeAInstance.instanceId,
          envelopeSeq: envelope.envelopeSeq,
          payloadSha256Hex: payloadHash,
          tarifflerPolicyEpoch: envelope.planeCTariffler.tarifflerPolicyEpoch,
        ),
      );
      if (committed) {
        return EnvelopeVerificationResult(
          status: cachedEvaluation.status,
          envelopeSeq: envelope.envelopeSeq,
          payloadSha256Hex: payloadHash,
          quorumResult: cachedEvaluation.quorumResult,
          clockResult: cachedEvaluation.clockResult,
          completableSlots: cachedEvaluation.completableSlots,
        );
      }
    }
  }

  Future<_RuntimeEvaluation> _evaluateRuntime({
    required AxiomaEntitlementEnvelope envelope,
    required String payloadHash,
    required TrustedImportClock clock,
    required Iterable<String>? observedTraitDigests,
    required int? wallUtcEpochSec,
    required String? activePeriod,
    required String? targetSlot,
  }) async {
    // Signed .axlic clock anchor must be observed BEFORE checking wall clock
    // so a lagging local clock is caught on the very first import.
    await clock.recordSignedAxlicAnchor(envelope);
    final clockResult = await clock.currentTrustedTime(
      wallUtcEpochSec: wallUtcEpochSec,
    );
    if (!clockResult.isValid) {
      return _RuntimeEvaluation.failure(
        EnvelopeVerificationResult(
          status: EnvelopeVerificationStatus.readOnlyDeterministic,
          envelopeSeq: envelope.envelopeSeq,
          payloadSha256Hex: payloadHash,
          clockResult: clockResult,
          reason: 'Clock rollback detected (${clockResult.skewSec}s)',
        ),
      );
    }

    HardwareQuorumResult? quorumResult;
    if (envelope.planeAInstance.hwBinding case final hwBinding?) {
      if (observedTraitDigests == null) {
        quorumResult = HardwareQuorumEvaluator.verifyKOfN(
          expected: hwBinding,
          observedTraitDigests: const [],
        );
        return _RuntimeEvaluation.failure(
          EnvelopeVerificationResult(
            status: EnvelopeVerificationStatus.driftReadOnly,
            envelopeSeq: envelope.envelopeSeq,
            payloadSha256Hex: payloadHash,
            quorumResult: quorumResult,
            clockResult: clockResult,
            reason:
                'Observed hardware traits required when hwBinding is present',
          ),
        );
      }
      quorumResult = HardwareQuorumEvaluator.verifyKOfN(
        expected: hwBinding,
        observedTraitDigests: observedTraitDigests,
      );
      if (!quorumResult.isQuorumMet) {
        return _RuntimeEvaluation.failure(
          EnvelopeVerificationResult(
            status: EnvelopeVerificationStatus.driftReadOnly,
            envelopeSeq: envelope.envelopeSeq,
            payloadSha256Hex: payloadHash,
            quorumResult: quorumResult,
            clockResult: clockResult,
            reason:
                'Hardware quorum ${quorumResult.matchedCount}/'
                '${quorumResult.totalN} < ${quorumResult.thresholdK}',
          ),
        );
      }
    }

    var evaluatedStatus = EnvelopeVerificationStatus.active;
    var completableSlots = const <String>[];

    final expiresAt = envelope.planeAInstance.expiresAtUtc;
    if (expiresAt != null) {
      final nowUtc = DateTime.fromMillisecondsSinceEpoch(
        clockResult.effectiveNowUtcEpochSec * 1000,
        isUtc: true,
      );
      if (!nowUtc.isAfter(expiresAt)) {
        final warnStart = expiresAt.subtract(
          Duration(days: envelope.planeAInstance.warnBeforeDays),
        );
        evaluatedStatus = !nowUtc.isBefore(warnStart)
            ? EnvelopeVerificationStatus.warnExpiring
            : EnvelopeVerificationStatus.active;
      } else {
        final graceEnd = expiresAt.add(
          Duration(days: envelope.planeAInstance.graceDays),
        );
        if (!nowUtc.isAfter(graceEnd)) {
          evaluatedStatus = EnvelopeVerificationStatus.grace;
        } else {
          final completion = _evaluateStatutoryCompletion(
            envelope: envelope,
            activePeriod: activePeriod,
            targetSlot: targetSlot,
          );
          if (completion != null) {
            evaluatedStatus =
                EnvelopeVerificationStatus.legacyStatutoryCompletion;
            completableSlots = completion;
          } else {
            return _RuntimeEvaluation.failure(
              EnvelopeVerificationResult(
                status: EnvelopeVerificationStatus.readOnlyDeterministic,
                envelopeSeq: envelope.envelopeSeq,
                payloadSha256Hex: payloadHash,
                quorumResult: quorumResult,
                clockResult: clockResult,
                reason: 'Subscription and grace expired',
              ),
            );
          }
        }
      }
    }

    return _RuntimeEvaluation(
      status: evaluatedStatus,
      quorumResult: quorumResult,
      clockResult: clockResult,
      completableSlots: completableSlots,
    );
  }

  /// Re-evaluates an already accepted [envelope] at runtime without returning
  /// `NOOP` and without accepting or storing new revisions.
  Future<EnvelopeVerificationResult> evaluateActive({
    required AxiomaEntitlementEnvelope envelope,
    required TrustedImportClock clock,
    String? expectedInstanceId,
    Iterable<String>? observedTraitDigests,
    int? wallUtcEpochSec,
    String? activePeriod,
    String? targetSlot,
  }) => verify(
    envelope: envelope,
    clock: clock,
    expectedInstanceId: expectedInstanceId,
    observedTraitDigests: observedTraitDigests,
    wallUtcEpochSec: wallUtcEpochSec,
    activePeriod: activePeriod,
    targetSlot: targetSlot,
    isImport: false,
  );

  static List<String>? _evaluateStatutoryCompletion({
    required AxiomaEntitlementEnvelope envelope,
    required String? activePeriod,
    required String? targetSlot,
  }) {
    if (activePeriod == null) return null;
    final paidThrough = envelope.planeAInstance.paidThroughPeriod;
    final slotMap = envelope.planeCTariffler.slotPaidThrough;
    final activeSlots = envelope.planeCTariffler.activeSlots;

    if (targetSlot != null) {
      if (!_completableSlotPattern.hasMatch(targetSlot)) {
        return null;
      }
      final String? horizon;
      if (slotMap != null && slotMap.containsKey(targetSlot)) {
        horizon = slotMap[targetSlot];
      } else if (activeSlots.contains(targetSlot)) {
        horizon = paidThrough;
      } else {
        horizon = null;
      }
      if (horizon != null && activePeriod.compareTo(horizon) <= 0) {
        return List<String>.unmodifiable([targetSlot]);
      }
      return null;
    }

    final eligible = <String>[];
    final seen = <String>{};
    if (slotMap != null) {
      for (final entry in slotMap.entries) {
        if (_completableSlotPattern.hasMatch(entry.key) &&
            activePeriod.compareTo(entry.value) <= 0 &&
            seen.add(entry.key)) {
          eligible.add(entry.key);
        }
      }
    }
    if (paidThrough != null && activePeriod.compareTo(paidThrough) <= 0) {
      for (final slot in activeSlots) {
        if (_completableSlotPattern.hasMatch(slot) &&
            !(slotMap?.containsKey(slot) ?? false) &&
            seen.add(slot)) {
          eligible.add(slot);
        }
      }
    }
    if (eligible.isNotEmpty) {
      return List<String>.unmodifiable(eligible);
    }
    return null;
  }
}

final class _RuntimeEvaluation {
  const _RuntimeEvaluation({
    required this.status,
    required this.quorumResult,
    required this.clockResult,
    required this.completableSlots,
  }) : earlyFailure = null;

  const _RuntimeEvaluation.failure(EnvelopeVerificationResult this.earlyFailure)
    : status = EnvelopeVerificationStatus.readOnlyDeterministic,
      quorumResult = null,
      clockResult = null,
      completableSlots = const [];

  final EnvelopeVerificationResult? earlyFailure;
  final EnvelopeVerificationStatus status;
  final HardwareQuorumResult? quorumResult;
  final ClockCheckResult? clockResult;
  final List<String> completableSlots;
}

void _rejectUnknownKeys(
  Map<String, Object?> json,
  Set<String> allowedKeys,
  String context,
) {
  for (final key in json.keys) {
    if (!allowedKeys.contains(key)) {
      throw FormatException('Unexpected property "$key" in $context', key);
    }
  }
}

String _requireString(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! String || value.isEmpty) {
    throw FormatException('Expected non-empty string for $key', value);
  }
  return value;
}

String? _requireNullableString(Map<String, Object?> json, String key) {
  if (!json.containsKey(key)) {
    throw FormatException('Missing required key $key');
  }
  final value = json[key];
  if (value == null) return null;
  if (value is! String || value.isEmpty) {
    throw FormatException('Expected non-empty string or null for $key', value);
  }
  return value;
}

String? _optionalNullableString(Map<String, Object?> json, String key) {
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
