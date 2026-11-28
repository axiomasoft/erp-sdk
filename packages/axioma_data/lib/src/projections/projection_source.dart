import 'dart:convert';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_utils/axioma_utils.dart';

/// Immutable event read from the owning organization's append-only journal.
final class ProjectionEvent {
  /// Freezes JSON payloads so an asynchronous build cannot observe mutation.
  ProjectionEvent(this.sequence, Object? payload)
    : _json = CanonicalJson.canonicalize(payload);

  /// Positive monotonically ordered journal position.
  final int sequence;
  final String _json;

  /// Fresh JSON value for a pure reducer.
  Object? get payload => jsonDecode(_json);
}

/// Read-only journal boundary. Implementations must honor the supplied org
/// scope.
abstract interface class ProjectionSource {
  /// Largest committed position in this organization, zero for an empty
  /// journal.
  Future<int> head(OrgId orgId);

  /// Ascending events in (after, through], from the same journal snapshot.
  Future<List<ProjectionEvent>> read(
    OrgId orgId, {
    required int after,
    required int through,
  });
}
