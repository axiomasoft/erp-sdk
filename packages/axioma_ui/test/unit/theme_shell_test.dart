import 'dart:io';

import 'package:axioma_contracts/axioma_contracts.dart';
import 'package:axioma_ui/axioma_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/token_compiler.dart';

const labels = ShellLabels(
  askAi: 'Ask AI',
  offline: 'Offline',
  stale: 'Update content',
  sync: 'Sync',
  organization: 'Organization',
  administration: 'Administration',
  home: 'Home',
);
Widget shell(
  ShellCapabilities capabilities,
  ValueNotifier<ShellRuntimeState> runtime, {
  AxMode mode = AxMode.light,
  VoidCallback? ask,
}) => MaterialApp(
  theme: ThemeData(
    colorScheme: axColorScheme(mode),
    extensions: [AxTokens.resolve(mode, AxDensity.comfortable)],
  ),
  home: RepaintBoundary(
    key: const Key('shell'),
    child: AxiomaShell(
      capabilities: capabilities,
      runtime: runtime,
      layout: ComposedLayout({}, []),
      labels: labels,
      contributionLabels: const {},
      workspace: const Center(child: Text('Signals and work queue')),
      onNavigate: (_) {},
      onAskAi: ask ?? () {},
      organizationSwitcher: const Text('Org selector'),
      instanceAdministration: const Text('Instance admin'),
    ),
  ),
);
void main() {
  test('generated tokens have zero drift and contrast passes every mode', () {
    final compiler = TokenCompiler.fromDirectory(Directory('theme/tokens'));
    expect(compiler.contrastViolations(), isEmpty);
    final once = compiler.generate();
    final twice = compiler.generate();
    expect(once, twice);
    for (final entry in once.entries) {
      expect(File(entry.key).readAsStringSync(), entry.value);
    }
  });
  testWidgets('three deploy capability profiles and reactive network state', (
    tester,
  ) async {
    final runtime = ValueNotifier(ShellRuntimeState(connected: true));
    for (final capabilities in [
      ShellCapabilities(instanceAdmin: true),
      ShellCapabilities(instanceAdmin: true, remoteSync: true, multiOrg: true),
      ShellCapabilities(remoteSync: true, multiOrg: true),
    ]) {
      await tester.pumpWidget(shell(capabilities, runtime));
      expect(
        find.text('Instance admin'),
        capabilities.instanceAdmin ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Org selector'),
        capabilities.multiOrg ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Sync: 0'),
        capabilities.remoteSync ? findsOneWidget : findsNothing,
      );
    }
    runtime.value = ShellRuntimeState(
      connected: false,
      syncBacklog: 2,
      contentStaleness: const Duration(days: 1),
    );
    await tester.pump();
    expect(find.text('Offline'), findsOneWidget);
    expect(find.text('offline-limited'), findsOneWidget);
    expect(find.text('Update content'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    runtime.dispose();
  });
  testWidgets('keyboard and semantics activate Ask AI', (tester) async {
    final semantics = tester.ensureSemantics();
    var asked = 0;
    final runtime = ValueNotifier(ShellRuntimeState(connected: true));
    await tester.pumpWidget(
      shell(ShellCapabilities(), runtime, ask: () => asked++),
    );
    expect(find.bySemanticsLabel('Ask AI'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(asked, 1);
    semantics.dispose();
    await tester.pumpWidget(const SizedBox());
    runtime.dispose();
  });
  for (final mode in AxMode.values) {
    testWidgets('shell golden ${mode.name}', (tester) async {
      final runtime = ValueNotifier(ShellRuntimeState(connected: true));
      await tester.pumpWidget(shell(ShellCapabilities(), runtime, mode: mode));
      await tester.pumpAndSettle();
      await expectLater(
        find.byKey(const Key('shell')),
        matchesGoldenFile('goldens/shell_${mode.name}.png'),
      );
      await tester.pumpWidget(const SizedBox());
      runtime.dispose();
    });
  }
}
