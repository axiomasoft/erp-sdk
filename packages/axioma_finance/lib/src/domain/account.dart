import 'package:axioma_data/axioma_data.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Technical off-balance bridge account code used to balance single-sided
/// off-balance postings under invariant I1b.
const String offBalanceBridgeCode = '000.OB';

/// Immutable account attributes owned by the shared supersede repository.
final class AccountVersion implements TemporalRow {
  /// Captures an account's version-bound display and ledger attributes.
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

  /// Balance-sheet or off-balance class (`'balance' | 'off_balance'`).
  String get accountClass => values['account_class'] as String? ?? 'balance';

  /// Account polarity/role (`'active' | 'passive' | 'active_passive' |
  /// 'off_balance' | 'off_balance_bridge'`).
  String get accountKind =>
      values['account_kind'] as String? ?? 'active_passive';

  /// Whether direct ledger postings are allowed (false for synthetic groups).
  bool get isPostable => (values['is_postable'] as bool?) ?? true;

  /// Whether negative balances are disallowed on this leaf subaccount.
  bool get disallowNegativeBalance =>
      (values['disallow_negative_balance'] as bool?) ?? false;

  /// Whether tax-accounting amounts (`nu_amount_minor`) are tracked.
  bool get isTaxTrackedNu => (values['is_tax_tracked_nu'] as bool?) ?? false;

  /// Foreign-currency revaluation mode for this account version.
  String get fxRevalMode => values['fx_reval_mode'] as String? ?? 'none';

  /// Optional deferred-tax classification category.
  String? get pbu18Category => values['pbu18_category'] as String?;

  /// JSON subkonto/analytic dimension schema.
  String get subkontoSchema => values['subkonto_schema'] as String? ?? '{}';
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
    String accountClass = 'balance',
    String accountKind = 'active_passive',
    bool isPostable = true,
    bool disallowNegativeBalance = false,
    bool isTaxTrackedNu = false,
    String fxRevalMode = 'none',
    String? pbu18Category,
    String subkontoSchema = '{}',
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
        'account_class': accountClass,
        'account_kind': accountKind,
        'is_postable': isPostable,
        'disallow_negative_balance': disallowNegativeBalance,
        'is_tax_tracked_nu': isTaxTrackedNu,
        'fx_reval_mode': fxRevalMode,
        'pbu18_category': pbu18Category,
        'subkonto_schema': subkontoSchema,
        'valid_from': openedOn.toString(),
        'valid_to': closedOn?.toString(),
      }),
      supersedes: [],
    );
  });

  /// Ensures the technical off-balance bridge account `'000.OB'` exists for
  /// this organization and returns its account lineage ULID.
  Future<Ulid> ensureOffBalanceBridge({
    required String currency,
    BusinessDate openedOn = const BusinessDate(1900, 1, 1),
  }) => storage.transaction(() async {
    final existing = await storage.accountByCode(offBalanceBridgeCode);
    if (existing != null) {
      return Ulid.parse(existing['id']! as String);
    }
    final version = await open(
      code: offBalanceBridgeCode,
      kind: 'off_balance_bridge',
      currency: currency,
      name: '{"en":"Off-balance technical bridge"}',
      openedOn: openedOn,
      accountClass: 'off_balance',
      accountKind: 'off_balance_bridge',
    );
    return Ulid.parse(version.values['account_id']! as String);
  });
}
