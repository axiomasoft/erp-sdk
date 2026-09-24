import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dart_style/dart_style.dart';

const modes = ['light', 'dark'];
const densities = ['comfortable', 'compact', 'dense', 'touch'];
const colorNames = [
  'surface',
  'surfaceRaised',
  'surfaceSunken',
  'onSurface',
  'onSurfaceMuted',
  'primary',
  'onPrimary',
  'danger',
  'onDanger',
  'finIncome',
  'finExpense',
  'finNegativeAlert',
  'finStorno',
  'finDraftAi',
  'tableSurface',
  'tableText',
];

/// Pure-Dart compiler: the Flutter app only imports its generated result.
class TokenCompiler {
  TokenCompiler(this.documents);

  final Map<String, Map<String, dynamic>> documents;

  static TokenCompiler fromDirectory(Directory directory) {
    final documents = <String, Map<String, dynamic>>{};
    for (final name in [
      'primitive',
      'semantic',
      'component',
      'contrast_registry',
    ]) {
      documents[name] =
          jsonDecode(File('${directory.path}/$name.json').readAsStringSync())
              as Map<String, dynamic>;
    }
    return TokenCompiler(documents);
  }

  Object resolve(String path, [Set<String>? visited]) {
    final seen = {...?visited};
    if (!seen.add(path)) throw FormatException('Cyclic token reference: $path');
    final parts = path.split('.');
    if (parts.length < 2) throw FormatException('Invalid token path: $path');
    Object? value = documents[parts.first];
    for (final part in parts.skip(1)) {
      if (value is! Map || !value.containsKey(part)) {
        throw FormatException('Unknown token: $path');
      }
      value = value[part];
    }
    if (value is! Map ||
        !value.containsKey('\$value') ||
        value['\$type'] is! String) {
      throw FormatException('Not a DTCG token: $path');
    }
    final type = value['\$type'] as String;
    final raw = value['\$value'];
    if (raw is String && raw.startsWith('{') && raw.endsWith('}')) {
      final target = raw.substring(1, raw.length - 1);
      final parent = parts.first;
      if (parent == 'primitive' ||
          (parent == 'semantic' && !target.startsWith('primitive.')) ||
          (parent == 'component' && !target.startsWith('semantic.'))) {
        throw FormatException('Invalid layer reference: $path → $target');
      }
      final resolved = resolve(target, seen);
      // The referenced token must retain the declared type.
      if (type == 'color' && resolved is String ||
          type == 'dimension' && resolved is num) {
        return resolved;
      }
      throw FormatException('Type mismatch: $path → $target');
    }
    if (type == 'color' && raw is Map) {
      final hex = raw['hex'];
      final components = raw['components'];
      if (raw['colorSpace'] == 'srgb' &&
          hex is String &&
          RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(hex) &&
          components is List &&
          components.length == 3 &&
          components.every((part) => part is num && part >= 0 && part <= 1) &&
          (raw['alpha'] == null || raw['alpha'] == 1)) {
        final channelHex = components
            .cast<num>()
            .map(
              (part) => (part * 255).round().toRadixString(16).padLeft(2, '0'),
            )
            .join()
            .toUpperCase();
        if (hex.substring(1).toUpperCase() == channelHex) {
          return hex.toUpperCase();
        }
      }
    }
    if (type == 'dimension' && raw is Map) {
      final number = raw['value'];
      if (raw['unit'] == 'px' &&
          number is num &&
          number.isFinite &&
          number >= 0) {
        return number;
      }
    }
    throw FormatException('Invalid $type value: $path');
  }

  String color(String mode, String name) =>
      resolve(switch (name) {
            'tableSurface' => 'component.table.$mode.surface',
            'tableText' => 'component.table.$mode.text',
            _ => 'semantic.color.$mode.$name',
          })
          as String;

  double rowHeight(String density) =>
      (resolve('semantic.layout.$density.rowHeight') as num).toDouble();

  /// Registry, not a naming heuristic: every declared pair is checked in both modes.
  List<String> contrastViolations() {
    final registry = documents['contrast_registry']!;
    final minimum = (registry['minimum'] as num).toDouble();
    final pairs = registry['pairs'] as List<dynamic>;
    final violations = <String>[];
    for (final mode in modes) {
      for (final item in pairs) {
        final pair = item as List<dynamic>;
        if (pair.length != 2) {
          throw const FormatException('Invalid contrast pair');
        }
        final foreground = pair[0] as String;
        final background = pair[1] as String;
        final ratio = contrastRatio(
          color(mode, foreground),
          color(mode, background),
        );
        if (ratio < minimum) {
          violations.add(
            '$mode $foreground/$background: ${ratio.toStringAsFixed(2)} < $minimum',
          );
        }
      }
    }
    return violations;
  }

  Map<String, String> generate() {
    // Resolve all declared component references too, even if this PoC emits only
    // the common AxTokens / ColorScheme surface.
    for (final mode in modes) {
      for (final name in colorNames) {
        color(mode, name);
      }
    }
    for (final density in densities) {
      rowHeight(density);
    }
    final violations = contrastViolations();
    if (violations.isNotEmpty) throw FormatException(violations.join('\n'));
    final formatter = DartFormatter(
      languageVersion: DartFormatter.latestLanguageVersion,
    );
    return {
      'lib/generated/ax_tokens.dart': formatter.format(_generateAxTokens()),
      'lib/generated/color_scheme.dart': formatter.format(
        _generateColorScheme(),
      ),
    };
  }

  String _generateAxTokens() {
    final out = StringBuffer('''// GENERATED CODE - DO NOT MODIFY BY HAND.
import 'package:flutter/material.dart';

enum AxMode { light, dark }
enum AxDensity { comfortable, compact, dense, touch }

class AxTokens extends ThemeExtension<AxTokens> {
  const AxTokens({required this.mode, required this.density, required this.rowHeight,
''');
    for (final name in colorNames) {
      out.writeln('    required this.$name,');
    }
    out.writeln('  });');
    out.writeln('  final AxMode mode;');
    out.writeln('  final AxDensity density;');
    out.writeln('  final double rowHeight;');
    for (final name in colorNames) {
      out.writeln('  final Color $name;');
    }
    out.writeln('  static AxTokens resolve(AxMode mode, AxDensity density) {');
    out.writeln('    return AxTokens(');
    out.writeln('      mode: mode, density: density,');
    out.writeln('      rowHeight: switch (density) {');
    for (final density in densities) {
      out.writeln(
        '        AxDensity.$density => ${rowHeight(density).toStringAsFixed(1)},',
      );
    }
    out.writeln('      },');
    for (final name in colorNames) {
      out.writeln('      $name: switch (mode) {');
      for (final mode in modes) {
        out.writeln(
          '        AxMode.$mode => const Color(0xFF${color(mode, name).substring(1)}),',
        );
      }
      out.writeln('      },');
    }
    out.writeln('    );\n  }');
    out.writeln('  @override');
    out.writeln(
      '  AxTokens copyWith({AxMode? mode, AxDensity? density, double? rowHeight,',
    );
    for (final name in colorNames) {
      out.writeln('    Color? $name,');
    }
    out.writeln('  }) => AxTokens(');
    out.writeln(
      '    mode: mode ?? this.mode, density: density ?? this.density,',
    );
    out.writeln('    rowHeight: rowHeight ?? this.rowHeight,');
    for (final name in colorNames) {
      out.writeln('    $name: $name ?? this.$name,');
    }
    out.writeln('  );');
    out.writeln('  @override');
    out.writeln(
      '  AxTokens lerp(covariant ThemeExtension<AxTokens>? other, double t) {',
    );
    out.writeln('    if (other is! AxTokens) return this;');
    out.writeln('    return AxTokens(');
    out.writeln('      mode: t < 0.5 ? mode : other.mode,');
    out.writeln('      density: t < 0.5 ? density : other.density,');
    out.writeln(
      '      rowHeight: rowHeight + (other.rowHeight - rowHeight) * t,',
    );
    for (final name in colorNames) {
      out.writeln('      $name: Color.lerp($name, other.$name, t)!,');
    }
    out.writeln('    );\n  }\n}');
    return out.toString();
  }

  String _generateColorScheme() => '''// GENERATED CODE - DO NOT MODIFY BY HAND.
import 'package:flutter/material.dart';
import 'ax_tokens.dart';

ColorScheme axColorScheme(AxMode mode) {
  final tokens = AxTokens.resolve(mode, AxDensity.comfortable);
  return ColorScheme.fromSeed(
    seedColor: tokens.primary,
    brightness: mode == AxMode.light ? Brightness.light : Brightness.dark,
  ).copyWith(
    primary: tokens.primary,
    onPrimary: tokens.onPrimary,
    surface: tokens.surface,
    onSurface: tokens.onSurface,
    error: tokens.danger,
    onError: tokens.onDanger,
  );
}
''';

  static double contrastRatio(String foreground, String background) {
    double luminance(String hex) {
      final channels = [1, 3, 5].map((index) {
        final value =
            int.parse(hex.substring(index, index + 2), radix: 16) / 255;
        return value <= 0.04045
            ? value / 12.92
            : math.pow((value + 0.055) / 1.055, 2.4).toDouble();
      }).toList();
      return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722;
    }

    final a = luminance(foreground);
    final b = luminance(background);
    return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
  }
}
