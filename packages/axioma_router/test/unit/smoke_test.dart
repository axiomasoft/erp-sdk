import 'package:test/test.dart';

// Баррел НЕ импортируем: он пуст, unused_import завалит analyze --fatal-infos.
void main() {
  test('skeleton smoke', () {
    expect(1 + 1, equals(2));
  });
}
