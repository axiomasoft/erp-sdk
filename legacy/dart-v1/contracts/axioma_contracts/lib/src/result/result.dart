import 'package:axioma_contracts/src/result/failure.dart';

/// §7.3: typed-исход бизнес-операции. Публичные методы application-слоя
/// возвращают `Future<Result<T>>`.
sealed class Result<T> {
  /// Base constructor for the sealed outcome.
  const Result();

  /// Creates a successful business outcome.
  const factory Result.ok(T value) = Ok<T>;

  /// Creates an expected business failure.
  const factory Result.err(Failure failure) = Err<T>;

  /// Explicit failure spelling used by event registry validation.
  const factory Result.failure(Failure failure) = Err<T>;

  /// Whether this operation succeeded.
  bool get isOk => this is Ok<T>;

  /// Whether this operation returned a business failure.
  bool get isErr => this is Err<T>;

  /// Success value, or null after failure.
  T? get valueOrNull => switch (this) {
    Ok(:final value) => value,
    Err() => null,
  };

  /// Failure diagnostic, or null after success.
  Failure? get failureOrNull => switch (this) {
    Ok() => null,
    Err(:final failure) => failure,
  };

  /// Handles both outcomes exhaustively.
  R fold<R>(R Function(T value) onOk, R Function(Failure failure) onErr) =>
      switch (this) {
        Ok(:final value) => onOk(value),
        Err(:final failure) => onErr(failure),
      };

  /// Transforms the success value, preserving any failure.
  Result<R> map<R>(R Function(T value) f) => switch (this) {
    Ok(:final value) => Ok(f(value)),
    Err(:final failure) => Err<R>(failure),
  };

  /// Continues only successful operations.
  Result<R> andThen<R>(Result<R> Function(T value) f) => switch (this) {
    Ok(:final value) => f(value),
    Err(:final failure) => Err<R>(failure),
  };

  /// For outer boundaries only (main, tests, scripts).
  T getOrThrow() => switch (this) {
    Ok(:final value) => value,
    Err(:final failure) => throw StateError(
      'Result.getOrThrow on Err: $failure',
    ),
  };
}

/// Successful branch of the business outcome.
final class Ok<T> extends Result<T> {
  /// Stores the successful value.
  const Ok(this.value);

  /// Successful operation result.
  final T value;
}

/// Expected failure branch of the business outcome.
final class Err<T> extends Result<T> {
  /// Stores the expected failure.
  const Err(this.failure);

  /// Machine-readable business diagnostic.
  final Failure failure;
}

/// Composition helpers for asynchronous business operations.
extension FutureResultX<T> on Future<Result<T>> {
  /// Maps a successful asynchronous operation.
  Future<Result<R>> mapOk<R>(R Function(T value) f) async =>
      (await this).map(f);

  /// Continues a successful operation asynchronously.
  Future<Result<R>> andThenAsync<R>(
    Future<Result<R>> Function(T value) f,
  ) async => switch (await this) {
    Ok(:final value) => await f(value),
    Err(:final failure) => Err<R>(failure),
  };
}
