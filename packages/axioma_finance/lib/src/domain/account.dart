import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Immutable account attributes owned by the shared supersede repository.
final class AccountVersion implements TemporalRow {
  /// Captures an account's version-bound display attributes.
  AccountVersion(Map<String, Object?> values)
    : values = Map.unmodifiable(values);

  /// Primitive domain/temporal attributes.
  final Map<String, Object?> values;
  @override
  String get id => values['id'] as String? ?? '';
  @override
  String get validFrom => values['valid_from']! as String;
  @override
  String? get validTo => values['valid_to'] as String?;
  @override
  int get recordedAt => values['recorded_at'] as int? ?? 0;
  @override
  String? get supersededById => values['superseded_by_id'] as String?;
  @override
  int? get supersededAt => values['superseded_at'] as int?;
}

/// Fixed account-version codec with repository-owned temporal metadata.
final class AccountVersionCodec implements TemporalCodec<AccountVersion> {
  /// Cannot address another table.
  const AccountVersionCodec();
  @override
  String get tableName => 'fin_account_version';
  @override
  Map<String, Object?> encode(AccountVersion row) => {
    for (final e in row.values.entries)
      if (!const {
        'id',
        'valid_from',
        'valid_to',
        'recorded_at',
        'superseded_by_id',
        'superseded_at',
      }.contains(e.key))
        e.key: e.value,
  };
  @override
  AccountVersion decode(Map<String, Object?> values) => AccountVersion(values);
}

/// Host-owned account setup; versions remain writable only by supersede().
final class AccountRepository {
  /// Uses an own-org trusted facet and shared clock/ULID infrastructure.
  AccountRepository({
    required OrgDataAccess access,
    required this.clock,
    required this.ids,
  }) : storage = access.finance,
       versions = access.database.temporal(
         codec: const AccountVersionCodec(),
         clock: clock,
         ids: ids,
         orgId: access.orgId,
       );

  /// Fixed tenant lineage storage.
  final FinanceStorage storage;

  /// The sole attribute version write path.
  final TemporalRepository<AccountVersion> versions;

  /// Infrastructure timestamp source.
  final Clock clock;

  /// Existing identity generator.
  final UlidGenerator ids;

  /// Creates lineage and initial attributes atomically under the org lock.
  Future<AccountVersion> open({
    required String code,
    required String kind,
    required String currency,
    required String name,
    required BusinessDate openedOn,
    BusinessDate? closedOn,
  }) => storage.transaction(() async {
    if (code.isEmpty ||
        kind.isEmpty ||
        (closedOn != null && closedOn.compareTo(openedOn) <= 0)) {
      throw ArgumentError('Invalid account interval');
    }
    final id = ids.next().toString();
    await storage.createAccount({
      'id': id,
      'created_at': clock.nowUtc().microsecondsSinceEpoch,
      'code': code,
      'kind': kind,
      'currency': currency,
      'opened_on': openedOn.toString(),
      'closed_on': closedOn?.toString(),
    });
    return versions.supersede(
      AccountVersion({
        'org_id': storage.orgId.value.toString(),
        'created_at': clock.nowUtc().microsecondsSinceEpoch,
        'account_id': id,
        'name_i18n': name,
        'parent_path': code,
        'valid_from': openedOn.toString(),
        'valid_to': closedOn?.toString(),
      }),
      supersedes: [],
    );
  });
}
