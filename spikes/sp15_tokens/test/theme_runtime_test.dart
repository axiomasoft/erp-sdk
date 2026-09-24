import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sp15_tokens/generated/ax_tokens.dart';
import 'package:sp15_tokens/generated/color_scheme.dart';
import 'package:sp15_tokens/theme_runtime.dart';

void main() {
  test('generated ColorScheme preserves explicit semantic roles', () {
    for (final mode in AxMode.values) {
      final tokens = AxTokens.resolve(mode, AxDensity.comfortable);
      final scheme = axColorScheme(mode);
      expect(scheme.primary, tokens.primary);
      expect(scheme.onPrimary, tokens.onPrimary);
      expect(scheme.surface, tokens.surface);
      expect(scheme.onSurface, tokens.onSurface);
      expect(scheme.error, tokens.danger);
      expect(scheme.onError, tokens.onDanger);
    }
  });

  testWidgets('mode and density switch in a mounted app', (tester) async {
    await tester.pumpWidget(const AxThemePreview());
    ThemeData theme() =>
        Theme.of(tester.element(find.byKey(const Key('token-row'))));
    expect(theme().brightness, Brightness.light);
    expect(theme().extension<AxTokens>()!.rowHeight, 40);
    await tester.tap(find.byKey(const Key('toggle-mode')));
    await tester.pumpAndSettle();
    expect(theme().brightness, Brightness.dark);
    expect(theme().extension<AxTokens>()!.mode, AxMode.dark);
    await tester.tap(find.byKey(const Key('toggle-density')));
    await tester.pumpAndSettle();
    expect(theme().extension<AxTokens>()!.rowHeight, 32);
    expect(tester.getSize(find.byKey(const Key('token-row'))).height, 32);
  });
}
