import 'dart:io';

/// Use the same generated inputs in CI and when reproducing a failing run.
int propertyTestSeed(int fallback) {
  final configured = Platform.environment['AXIOMA_PROPERTY_SEED'];
  return configured == null ? fallback : int.parse(configured);
}
