import 'dart:convert';
import 'package:axioma_tax/axioma_tax.dart';

/// Append/supersede temporal instruction; a parsed change carries no trust
/// claim.
final class RuleChange {
  RuleChange._(
    this.ruleKey,
    this.operation,
    this.supersedes,
    this.validFrom,
    this.validTo,
    this.legalSource,
    this.jurisdiction,
    this._payload,
  );

  /// Rejects unknown operation/fields, invalid interval and absent legal
  /// anchor.
  factory RuleChange.fromJson(Object? input) {
    final m = contentObject(input, {
      'rule_key',
      'op',
      'supersedes',
      'payload',
      'valid_from',
      'valid_to',
      'legal_source',
      'jurisdiction',
    });
    final op = contentString(m, 'op');
    if (!const {'append', 'supersede'}.contains(op)) {
      throw const FormatException('Unsupported temporal operation');
    }
    final supersedes = (m['supersedes']! as List).cast<String>();
    if ((op == 'append' && supersedes.isNotEmpty) ||
        (op == 'supersede' && supersedes.isEmpty) ||
        supersedes.toSet().length != supersedes.length ||
        supersedes.any((v) => v.isEmpty)) {
      throw const FormatException('Invalid supersede linkage');
    }
    final from = BusinessDate.parse(contentString(m, 'valid_from'));
    final to = m['valid_to'] == null
        ? null
        : BusinessDate.parse(contentString(m, 'valid_to'));
    if (to != null && from.compareTo(to) >= 0) {
      throw const FormatException('Invalid temporal interval');
    }
    if (m['payload'] is! Map<String, Object?>) {
      throw const FormatException('Rule payload must be an object');
    }
    return RuleChange._(
      contentString(m, 'rule_key'),
      op,
      List.unmodifiable(supersedes),
      from,
      to,
      contentString(m, 'legal_source'),
      contentString(m, 'jurisdiction'),
      jsonEncode(m['payload']),
    );
  }

  /// Stable rule business key.
  final String ruleKey;

  /// append or supersede.
  final String operation;

  /// Replaced surrogate versions.
  final List<String> supersedes;

  /// Inclusive valid date.
  final BusinessDate validFrom;

  /// Exclusive valid date.
  final BusinessDate? validTo;

  /// Required legal-source identity.
  final String legalSource;

  /// Required jurisdiction identity.
  final String jurisdiction;
  final String _payload;

  /// Detached data object; changing it cannot change the parsed instruction.
  Map<String, Object?> get payload =>
      (jsonDecode(_payload) as Map).cast<String, Object?>();
}
