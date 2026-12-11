import 'dart:convert';
import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_regcontent/src/application/regulatory_client.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Trusted billing projection: entitlement gates updates, preserves old
/// content.
final class RegulatorySubscriptions {
  /// Binds the trusted billing projection to storage and UTC time.
  RegulatorySubscriptions({
    required this.storage,
    required this.clock,
    required this.ids,
  });

  /// Host storage capability; never an end-user repository.
  final RegcontentStorage storage;

  /// UTC boundary for entitlement expiry.
  final Clock clock;

  /// Identities for newly projected subscriptions.
  final UlidGenerator ids;

  /// Upserts the canonical identity, including the unique federal NULL scope.
  Future<void> update({
    required OrgId orgId,
    required String jurisdiction,
    required String channel,
    String? region,
    DateTime? entitlementUntil,
  }) async {
    if (jurisdiction.isEmpty ||
        !{'stable', 'urgent'}.contains(channel) ||
        region == '*' ||
        region == '') {
      throw ArgumentError('Invalid subscription identity');
    }
    await storage.transaction(jurisdiction, channel, () async {
      final existing =
          (await storage.rows('regc_channel_subscription', orgId: orgId))
              .where(
                (r) =>
                    r['jurisdiction'] == jurisdiction &&
                    r['channel'] == channel &&
                    r['region_scope'] == region,
              )
              .toList();
      final now = clock.nowUtc().microsecondsSinceEpoch;
      await storage.put('regc_channel_subscription', {
        'id': existing.isEmpty ? ids.next().toString() : existing.single['id'],
        'created_at': existing.isEmpty ? now : existing.single['created_at'],
        'org_id': orgId.value.toString(),
        'jurisdiction': jurisdiction,
        'channel': channel,
        'region_scope': region,
        'scope_key': region ?? '*',
        'entitlement_until': entitlementUntil?.toUtc().microsecondsSinceEpoch,
        'last_package_id': existing.isEmpty
            ? null
            : existing.single['last_package_id'],
      }, orgId: orgId);
    });
  }

  /// Every requested federal/region scope needs a current subscription.
  Future<bool> allows(OrgId orgId, ContentManifestScope scope) async {
    final rows = await storage.rows('regc_channel_subscription', orgId: orgId);
    final wanted = <String?>[
      if (scope.scope['federal'] == true) null,
      ...(scope.scope['regions'] as List? ?? const []).cast<String>(),
    ];
    if (wanted.isEmpty) return false;
    return wanted.every(
      (region) => rows.any(
        (r) =>
            r['jurisdiction'] == scope.jurisdiction &&
            r['channel'] == scope.channel &&
            r['region_scope'] == region &&
            (r['entitlement_until'] == null ||
                (r['entitlement_until']! as int) >
                    clock.nowUtc().microsecondsSinceEpoch),
      ),
    );
  }

  /// Host diagnostics contain no secret key material.
  Future<String> describe(OrgId orgId) async =>
      jsonEncode(await storage.rows('regc_channel_subscription', orgId: orgId));
}
