import 'package:sp7_riverpod_scope/bootstrap_container.dart';
import 'package:test/test.dart';

void main() {
  test('org and module scopes have independent state', () {
    final a = bootstrapContainer(orgId: 'org-a', moduleId: 'finance');
    final b = bootstrapContainer(orgId: 'org-b', moduleId: 'finance');
    final c = bootstrapContainer(orgId: 'org-a', moduleId: 'tax');
    addTearDown(() {
      a.dispose();
      b.dispose();
      c.dispose();
    });
    expect(a.read(orgIdProvider), 'org-a');
    expect(b.read(orgIdProvider), 'org-b');
    expect(c.read(moduleIdProvider), 'tax');
    a.read(counterProvider.notifier).increment();
    a.read(counterProvider.notifier).increment();
    c.read(counterProvider.notifier).increment();
    expect(a.read(counterProvider), 2);
    expect(b.read(counterProvider), 0);
    expect(c.read(counterProvider), 1);
  });

  test('server bootstrap is pure Dart and rejects missing scope', () {
    expect(
      () => bootstrapContainer(orgId: '', moduleId: 'finance'),
      throwsArgumentError,
    );
    final server = bootstrapContainer(orgId: 'org-a', moduleId: 'server');
    addTearDown(server.dispose);
    expect(server.read(orgIdProvider), 'org-a');
    expect(server.read(counterProvider), 0);
  });
}
