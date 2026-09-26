import 'package:axioma_contracts/axioma_contracts.dart';

/// Converts an infrastructure exception at an application boundary.
InfraFailure mapInfraFailure(Exception exception, {required bool retryable}) =>
    InfraFailure(
      message: 'Infrastructure operation failed',
      retryable: retryable,
      cause: exception,
    );

/// Runs an infrastructure operation while allowing programming [Error]s to
/// escape unchanged.
Future<Result<T>> guardInfra<T>(
  Future<T> Function() operation, {
  required bool retryable,
}) async {
  try {
    return Result.ok(await operation());
  } on Exception catch (exception) {
    return Result.failure(
      mapInfraFailure(exception, retryable: retryable),
    );
  }
}
