// Intentional failures; invoked explicitly by verify_shrinking.py only.
import 'dart:convert';
import 'dart:io';
import 'package:kiri_check/kiri_check.dart';
import 'package:kiri_check/stateful_test.dart';
import 'package:test/test.dart';
import 'gen.dart';

final class Counter {
  int value = 0;
}

final class BrokenCounter extends Behavior<Counter, Counter> {
  @override
  Counter initialState() => Counter();
  @override
  Counter createSystem(Counter s) => Counter();
  @override
  void destroySystem(Counter s) {}
  @override
  List<Command<Counter, Counter>> generateCommands(Counter state) => [
    Action0<Counter, Counter, int>(
      'irrelevant posting',
      nextState: (s) {},
      run: (s) => s.value,
    ),
    Action0<Counter, Counter, int>(
      'broken third posting',
      nextState: (s) => s.value++,
      run: (s) {
        s.value++;
        return s.value == 3 ? 4 : s.value;
      },
      postcondition: (s, v) => v == s.value + 1,
    ),
  ];
}

void main() {
  final output = File(Platform.environment['AXIOMA_SHRINK_OUTPUT']!);
  final evidence = <String, Object?>{};
  property(
    'intentional value shrink failure',
    () => forAll(
      integer(min: 0, max: 1000000),
      (n) {
        if (n >= 10) evidence.putIfAbsent('original_value', () => n);
        expect(n, lessThan(10));
      },
      seed: propertySeed,
      maxExamples: 500,
      shrinkingPolicy: ShrinkingPolicy.full,
      onFalsify: (n) => evidence['minimal_value'] = n,
      onShrink: (n) => evidence['shrink_attempts'] =
          (evidence['shrink_attempts'] as int? ?? 0) + 1,
    ),
  );
  property(
    'intentional command shrink failure',
    () => runBehavior(
      BrokenCounter(),
      seed: propertySeed,
      maxCycles: 20,
      maxSteps: 40,
      onFalsify: (f) {
        evidence['original_commands'] = f.originalSteps.length;
        evidence['minimal_commands'] = f.falsifyingSteps.length;
      },
    ),
  );
  tearDownAll(() => output.writeAsStringSync(jsonEncode(evidence)));
}
