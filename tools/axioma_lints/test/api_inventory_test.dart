import 'dart:io';

import 'package:axioma_lints/src/api_inventory.dart';
import 'package:test/test.dart';

void main() {
  test('transitive exports, show/hide, parts and public signature changes', () {
    final dir = Directory.systemTemp.createTempSync('api-inventory-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final lib = Directory('${dir.path}/lib')..createSync();
    File(
      '${lib.path}/x.dart',
    ).writeAsStringSync("export 'relay.dart' show A, fromPart;");
    File(
      '${lib.path}/relay.dart',
    ).writeAsStringSync("export 'impl.dart' hide Hidden;");
    final impl = File('${lib.path}/impl.dart')
      ..writeAsStringSync(
        "part 'part.dart'; class A { int value() => 1; "
        'void _hidden() {} } class Hidden {}',
      );
    File(
      '${lib.path}/part.dart',
    ).writeAsStringSync("part of 'impl.dart'; int fromPart(String key) => 1;");
    final inventory = ApiInventory({'example': dir.path});
    final first = inventory.surface('${lib.path}/x.dart');
    expect(first.keys, ['A', 'fromPart']);
    impl.writeAsStringSync(
      "part 'part.dart'; class A { int value() => 2; "
      "void _hidden() { print('body'); } } class Hidden {}",
    );
    expect(inventory.surface('${lib.path}/x.dart'), first);
    impl.writeAsStringSync(
      "part 'part.dart'; class A { String value() => '2'; } class Hidden {}",
    );
    expect(inventory.surface('${lib.path}/x.dart'), isNot(first));
  });
}
