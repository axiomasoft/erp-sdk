import 'dart:math';
import 'package:sqlite3/sqlite3.dart';

/// Internal caller-side helper. Retry the whole operation, never one statement.
Future<T> retryOnBusy<T>(
  Future<T> Function() action, {
  int maxAttempts = 3,
}) async {
  if (maxAttempts < 1) throw ArgumentError.value(maxAttempts, 'maxAttempts');
  for (var attempt = 1; ; attempt++) {
    try {
      return await action();
    } on SqliteException catch (error) {
      if (error.resultCode != 5 || attempt >= maxAttempts) rethrow;
      await Future<void>.delayed(
        Duration(milliseconds: 10 + Random().nextInt(41)),
      );
    }
  }
}
