import 'package:flutter/material.dart';

import 'generated/ax_tokens.dart';
import 'generated/color_scheme.dart';

/// A tiny runtime harness proving that mode and density change without codegen.
class AxThemePreview extends StatefulWidget {
  const AxThemePreview({super.key});

  @override
  State<AxThemePreview> createState() => _AxThemePreviewState();
}

class _AxThemePreviewState extends State<AxThemePreview> {
  AxMode mode = AxMode.light;
  AxDensity density = AxDensity.comfortable;

  @override
  Widget build(BuildContext context) {
    final tokens = AxTokens.resolve(mode, density);
    return MaterialApp(
      theme: ThemeData(colorScheme: axColorScheme(mode), extensions: [tokens]),
      home: Scaffold(
        body: Column(
          children: [
            TextButton(
              key: const Key('toggle-mode'),
              onPressed: () => setState(() {
                mode = mode == AxMode.light ? AxMode.dark : AxMode.light;
              }),
              child: const Text('Mode'),
            ),
            TextButton(
              key: const Key('toggle-density'),
              onPressed: () => setState(() {
                density = density == AxDensity.comfortable
                    ? AxDensity.compact
                    : AxDensity.comfortable;
              }),
              child: const Text('Density'),
            ),
            Container(
              key: const Key('token-row'),
              height: tokens.rowHeight,
              color: tokens.surface,
              child: Text('Row', style: TextStyle(color: tokens.onSurface)),
            ),
          ],
        ),
      ),
    );
  }
}
