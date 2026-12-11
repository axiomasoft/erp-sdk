// GENERATED CODE - DO NOT MODIFY BY HAND.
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
