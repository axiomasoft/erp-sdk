import 'package:axioma_contracts/axioma_contracts.dart';

/// Internal revocation handle shared with the dispatch queue.
final class EventSubscription implements Subscription {
  /// Calls removal exactly once and disables queued delivery immediately.
  EventSubscription(this._remove);
  final void Function() _remove;

  /// False after either cancellation or owner unload.
  bool get isActive => _active;
  bool _active = true;

  @override
  void cancel() {
    if (!_active) return;
    _active = false;
    _remove();
  }
}
