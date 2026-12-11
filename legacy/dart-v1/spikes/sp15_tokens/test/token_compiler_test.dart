import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sp15_tokens/token_compiler.dart';

void main() {
  test(
    'three layers resolve and generated output is byte-for-byte current',
    () {
      final compiler = TokenCompiler.fromDirectory(Directory('tokens'));
      expect(compiler.resolve('component.table.light.surface'), '#FFFFFF');
      expect(compiler.rowHeight('compact'), 32);
      expect(compiler.contrastViolations(), isEmpty);
      for (final entry in compiler.generate().entries) {
        expect(File(entry.key).readAsStringSync(), entry.value);
      }
    },
  );

  test('invalid layer reference is rejected', () {
    final compiler = TokenCompiler.fromDirectory(Directory('tokens'));
    final semantic = compiler.documents['semantic']!;
    final light = (semantic['color'] as Map)['light'] as Map;
    light['surface'] = {
      '\$type': 'color',
      '\$value': '{component.table.light.surface}',
    };
    expect(
      () => compiler.resolve('semantic.color.light.surface'),
      throwsFormatException,
    );
  });

  test('primitive colors and dimensions require DTCG object values', () {
    final compiler = TokenCompiler.fromDirectory(Directory('tokens'));
    final primitive = compiler.documents['primitive']!;
    final colors = primitive['color'] as Map;
    colors['white'] = {'\$type': 'color', '\$value': '#FFFFFF'};
    expect(
      () => compiler.resolve('primitive.color.white'),
      throwsFormatException,
    );
    colors['white'] = {
      '\$type': 'color',
      '\$value': {
        'colorSpace': 'srgb',
        'components': [0, 0, 0],
        'hex': '#FFFFFF',
      },
    };
    expect(
      () => compiler.resolve('primitive.color.white'),
      throwsFormatException,
    );
    final dimensions = primitive['dimension'] as Map;
    dimensions['rowCompact'] = {
      '\$type': 'dimension',
      '\$value': {'value': 32, 'unit': 'em'},
    };
    expect(
      () => compiler.resolve('primitive.dimension.rowCompact'),
      throwsFormatException,
    );
  });

  test(
    'injected muted/sunken contrast violation blocks CLI and codegen',
    () async {
      final scratch = Directory.systemTemp.createTempSync('sp15-contrast-');
      try {
        for (final name in [
          'primitive',
          'semantic',
          'component',
          'contrast_registry',
        ]) {
          File('tokens/$name.json').copySync('${scratch.path}/$name.json');
        }
        final semanticFile = File('${scratch.path}/semantic.json');
        final semantic =
            jsonDecode(semanticFile.readAsStringSync()) as Map<String, dynamic>;
        final light = (semantic['color'] as Map)['light'] as Map;
        light['onSurfaceMuted'] = {
          '\$type': 'color',
          '\$value': '{primitive.color.slate500}',
        };
        semanticFile.writeAsStringSync(jsonEncode(semantic));
        final compiler = TokenCompiler.fromDirectory(scratch);
        expect(
          compiler.contrastViolations(),
          contains(contains('light onSurfaceMuted/surfaceSunken')),
        );
        expect(compiler.generate, throwsFormatException);
        final result = await Process.run('dart', [
          'tool/contrast_lint.dart',
          scratch.path,
        ]);
        expect(result.exitCode, 1);
        expect(result.stderr, contains('onSurfaceMuted/surfaceSunken'));
      } finally {
        scratch.deleteSync(recursive: true);
      }
    },
  );
}
