import 'dart:convert';
import 'dart:typed_data';

import 'package:axioma_utils/axioma_utils.dart';

/// Parsed fields covered by an offline lease signature.
final class OfflineLease {
  /// Creates an already validated lease value.
  OfflineLease({
    required this.licenseId,
    required this.customerId,
    required this.product,
    required this.edition,
    required this.issuedAt,
    required this.machineFingerprint,
    required this.issuer,
    required this.buildFloor,
    required this.entitlements,
    this.expiry,
    this.maxOfflineDays,
  }) : _signedPayload = null;

  /// Parses the canonical payload model and rejects missing or mistyped data.
  factory OfflineLease.fromJson(Map<String, Object?> json) =>
      OfflineLease._fromJson(json);

  /// Parses and retains the exact canonical bytes covered by the signature.
  factory OfflineLease.fromCanonicalBytes(Uint8List canonicalPayload) {
    final decoded = jsonDecode(utf8.decode(canonicalPayload));
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Expected a JSON object lease');
    }
    final normalized = CanonicalJson.canonicalBytes(decoded);
    if (!constantTimeEquals(normalized, canonicalPayload)) {
      throw const FormatException('Lease payload is not canonical JSON');
    }
    return OfflineLease._fromJson(
      decoded,
      signedPayload: Uint8List.fromList(canonicalPayload),
    );
  }

  factory OfflineLease._fromJson(
    Map<String, Object?> json, {
    Uint8List? signedPayload,
  }) {
    String requiredString(String key) {
      final value = json[key];
      if (value is! String || value.isEmpty) {
        throw FormatException('Expected non-empty string', key);
      }
      return value;
    }

    DateTime requiredDate(String key) =>
        DateTime.parse(requiredString(key)).toUtc();

    DateTime? optionalDate(String key) {
      final value = json[key];
      if (value == null) return null;
      if (value is! String) throw FormatException('Expected date string', key);
      return DateTime.parse(value).toUtc();
    }

    final rawEntitlements = json['entitlements'];
    if (rawEntitlements is! Map<Object?, Object?> ||
        rawEntitlements.keys.any((key) => key is! String)) {
      throw const FormatException('Expected entitlements object');
    }
    final offlineDays = json['max_offline_days'];
    if (offlineDays != null && (offlineDays is! int || offlineDays <= 0)) {
      throw const FormatException('Expected positive max_offline_days');
    }
    return OfflineLease(
      licenseId: requiredString('license_id'),
      customerId: requiredString('customer_id'),
      product: requiredString('product'),
      edition: requiredString('edition'),
      issuedAt: requiredDate('issued_at'),
      expiry: optionalDate('expiry'),
      maxOfflineDays: offlineDays as int?,
      machineFingerprint: requiredString('machine_fingerprint'),
      entitlements: Map.unmodifiable(rawEntitlements.cast<String, Object?>()),
      issuer: requiredString('issuer'),
      buildFloor: requiredDate('build_floor'),
    ).._signedPayload = signedPayload;
  }

  Uint8List? _signedPayload;

  /// Lease identity.
  final String licenseId;

  /// Customer identity.
  final String customerId;

  /// Product SKU.
  final String product;

  /// Standalone or on-premise edition.
  final String edition;

  /// UTC issue date.
  final DateTime issuedAt;

  /// UTC expiry, absent for perpetual editions.
  final DateTime? expiry;

  /// Maximum offline interval, absent for perpetual editions.
  final int? maxOfflineDays;

  /// Expected stable machine fingerprint.
  final String machineFingerprint;

  /// Boxed entitlement payload.
  final Map<String, Object?> entitlements;

  /// Signing authority identifier.
  final String issuer;

  /// Minimum sensible build date.
  final DateTime buildFloor;

  /// Exact canonical bytes to sign for this value.
  Uint8List canonicalBytes() => CanonicalJson.canonicalBytes({
    'build_floor': _date(buildFloor),
    'customer_id': customerId,
    'edition': edition,
    'entitlements': entitlements,
    'expiry': expiry == null ? null : _date(expiry!),
    'issued_at': _date(issuedAt),
    'issuer': issuer,
    'license_id': licenseId,
    'machine_fingerprint': machineFingerprint,
    'max_offline_days': maxOfflineDays,
    'product': product,
  });

  /// Exact canonical payload supplied at the verification boundary.
  Uint8List signedPayload() =>
      Uint8List.fromList(_signedPayload ?? canonicalBytes());

  static String _date(DateTime value) =>
      value.toUtc().toIso8601String().split('T').first;
}
