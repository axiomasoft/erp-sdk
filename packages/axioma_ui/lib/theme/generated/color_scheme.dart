// GENERATED CODE - DO NOT MODIFY BY HAND.
// ignore_for_file: public_member_api_docs
import 'package:axioma_ui/theme/generated/ax_tokens.dart';
import 'package:flutter/material.dart';

ColorScheme axColorScheme(AxMode mode) {
  final tokens = AxTokens.resolve(mode, AxDensity.comfortable);
  return ColorScheme.fromSeed(
    seedColor: tokens.primary,
    brightness: mode == AxMode.dark ? Brightness.dark : Brightness.light,
  ).copyWith(
    primary: tokens.primary,
    onPrimary: tokens.onPrimary,
    surface: tokens.surface,
    onSurface: tokens.onSurface,
    error: tokens.danger,
    onError: tokens.onDanger,
  );
}
