// GENERATED CODE - DO NOT MODIFY BY HAND.
// ignore_for_file: public_member_api_docs
import 'package:flutter/material.dart';

enum AxMode { light, dark, highContrast }

enum AxDensity { comfortable, compact, dense, touch }

class AxTokens extends ThemeExtension<AxTokens> {
  const AxTokens({
    required this.mode,
    required this.density,
    required this.rowHeight,
    required this.navigationWidth,
    required this.chartHeight,
    required this.surface,
    required this.surfaceRaised,
    required this.surfaceSunken,
    required this.onSurface,
    required this.onSurfaceMuted,
    required this.primary,
    required this.onPrimary,
    required this.danger,
    required this.onDanger,
    required this.finIncome,
    required this.finExpense,
    required this.finNegativeAlert,
    required this.finStorno,
    required this.finDraftAi,
    required this.tableSurface,
    required this.tableText,
  });
  factory AxTokens.resolve(AxMode mode, AxDensity density) {
    return AxTokens(
      mode: mode,
      density: density,
      navigationWidth: 200,
      chartHeight: 240,
      rowHeight: switch (density) {
        AxDensity.comfortable => 40.0,
        AxDensity.compact => 32.0,
        AxDensity.dense => 28.0,
        AxDensity.touch => 48.0,
      },
      surface: switch (mode) {
        AxMode.light => const Color(0xFFFFFFFF),
        AxMode.dark => const Color(0xFF0F172A),
        AxMode.highContrast => const Color(0xFFFFFFFF),
      },
      surfaceRaised: switch (mode) {
        AxMode.light => const Color(0xFFF8FAFC),
        AxMode.dark => const Color(0xFF334155),
        AxMode.highContrast => const Color(0xFFFFFFFF),
      },
      surfaceSunken: switch (mode) {
        AxMode.light => const Color(0xFFF1F5F9),
        AxMode.dark => const Color(0xFF020617),
        AxMode.highContrast => const Color(0xFFFFFFFF),
      },
      onSurface: switch (mode) {
        AxMode.light => const Color(0xFF0F172A),
        AxMode.dark => const Color(0xFFFFFFFF),
        AxMode.highContrast => const Color(0xFF000000),
      },
      onSurfaceMuted: switch (mode) {
        AxMode.light => const Color(0xFF475569),
        AxMode.dark => const Color(0xFFCBD5E1),
        AxMode.highContrast => const Color(0xFF000000),
      },
      primary: switch (mode) {
        AxMode.light => const Color(0xFF2563EB),
        AxMode.dark => const Color(0xFF60A5FA),
        AxMode.highContrast => const Color(0xFF000000),
      },
      onPrimary: switch (mode) {
        AxMode.light => const Color(0xFFFFFFFF),
        AxMode.dark => const Color(0xFF020617),
        AxMode.highContrast => const Color(0xFFFFFFFF),
      },
      danger: switch (mode) {
        AxMode.light => const Color(0xFFB91C1C),
        AxMode.dark => const Color(0xFFF87171),
        AxMode.highContrast => const Color(0xFF000000),
      },
      onDanger: switch (mode) {
        AxMode.light => const Color(0xFFFFFFFF),
        AxMode.dark => const Color(0xFF020617),
        AxMode.highContrast => const Color(0xFFFFFFFF),
      },
      finIncome: switch (mode) {
        AxMode.light => const Color(0xFF15803D),
        AxMode.dark => const Color(0xFF4ADE80),
        AxMode.highContrast => const Color(0xFF000000),
      },
      finExpense: switch (mode) {
        AxMode.light => const Color(0xFF334155),
        AxMode.dark => const Color(0xFF94A3B8),
        AxMode.highContrast => const Color(0xFF000000),
      },
      finNegativeAlert: switch (mode) {
        AxMode.light => const Color(0xFFDC2626),
        AxMode.dark => const Color(0xFFF87171),
        AxMode.highContrast => const Color(0xFF000000),
      },
      finStorno: switch (mode) {
        AxMode.light => const Color(0xFFB91C1C),
        AxMode.dark => const Color(0xFFF87171),
        AxMode.highContrast => const Color(0xFF000000),
      },
      finDraftAi: switch (mode) {
        AxMode.light => const Color(0xFF7C3AED),
        AxMode.dark => const Color(0xFFA78BFA),
        AxMode.highContrast => const Color(0xFF000000),
      },
      tableSurface: switch (mode) {
        AxMode.light => const Color(0xFFFFFFFF),
        AxMode.dark => const Color(0xFF0F172A),
        AxMode.highContrast => const Color(0xFFFFFFFF),
      },
      tableText: switch (mode) {
        AxMode.light => const Color(0xFF0F172A),
        AxMode.dark => const Color(0xFFFFFFFF),
        AxMode.highContrast => const Color(0xFF0F172A),
      },
    );
  }
  final AxMode mode;
  final AxDensity density;
  final double rowHeight;
  final double navigationWidth;
  final double chartHeight;
  final Color surface;
  final Color surfaceRaised;
  final Color surfaceSunken;
  final Color onSurface;
  final Color onSurfaceMuted;
  final Color primary;
  final Color onPrimary;
  final Color danger;
  final Color onDanger;
  final Color finIncome;
  final Color finExpense;
  final Color finNegativeAlert;
  final Color finStorno;
  final Color finDraftAi;
  final Color tableSurface;
  final Color tableText;
  @override
  AxTokens copyWith({
    AxMode? mode,
    AxDensity? density,
    double? rowHeight,
    double? navigationWidth,
    double? chartHeight,
    Color? surface,
    Color? surfaceRaised,
    Color? surfaceSunken,
    Color? onSurface,
    Color? onSurfaceMuted,
    Color? primary,
    Color? onPrimary,
    Color? danger,
    Color? onDanger,
    Color? finIncome,
    Color? finExpense,
    Color? finNegativeAlert,
    Color? finStorno,
    Color? finDraftAi,
    Color? tableSurface,
    Color? tableText,
  }) => AxTokens(
    mode: mode ?? this.mode,
    density: density ?? this.density,
    rowHeight: rowHeight ?? this.rowHeight,
    navigationWidth: navigationWidth ?? this.navigationWidth,
    chartHeight: chartHeight ?? this.chartHeight,
    surface: surface ?? this.surface,
    surfaceRaised: surfaceRaised ?? this.surfaceRaised,
    surfaceSunken: surfaceSunken ?? this.surfaceSunken,
    onSurface: onSurface ?? this.onSurface,
    onSurfaceMuted: onSurfaceMuted ?? this.onSurfaceMuted,
    primary: primary ?? this.primary,
    onPrimary: onPrimary ?? this.onPrimary,
    danger: danger ?? this.danger,
    onDanger: onDanger ?? this.onDanger,
    finIncome: finIncome ?? this.finIncome,
    finExpense: finExpense ?? this.finExpense,
    finNegativeAlert: finNegativeAlert ?? this.finNegativeAlert,
    finStorno: finStorno ?? this.finStorno,
    finDraftAi: finDraftAi ?? this.finDraftAi,
    tableSurface: tableSurface ?? this.tableSurface,
    tableText: tableText ?? this.tableText,
  );
  @override
  AxTokens lerp(covariant ThemeExtension<AxTokens>? other, double t) {
    if (other is! AxTokens) return this;
    return AxTokens(
      mode: t < 0.5 ? mode : other.mode,
      density: t < 0.5 ? density : other.density,
      chartHeight: chartHeight + (other.chartHeight - chartHeight) * t,
      navigationWidth:
          navigationWidth + (other.navigationWidth - navigationWidth) * t,
      rowHeight: rowHeight + (other.rowHeight - rowHeight) * t,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceRaised: Color.lerp(surfaceRaised, other.surfaceRaised, t)!,
      surfaceSunken: Color.lerp(surfaceSunken, other.surfaceSunken, t)!,
      onSurface: Color.lerp(onSurface, other.onSurface, t)!,
      onSurfaceMuted: Color.lerp(onSurfaceMuted, other.onSurfaceMuted, t)!,
      primary: Color.lerp(primary, other.primary, t)!,
      onPrimary: Color.lerp(onPrimary, other.onPrimary, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      onDanger: Color.lerp(onDanger, other.onDanger, t)!,
      finIncome: Color.lerp(finIncome, other.finIncome, t)!,
      finExpense: Color.lerp(finExpense, other.finExpense, t)!,
      finNegativeAlert: Color.lerp(
        finNegativeAlert,
        other.finNegativeAlert,
        t,
      )!,
      finStorno: Color.lerp(finStorno, other.finStorno, t)!,
      finDraftAi: Color.lerp(finDraftAi, other.finDraftAi, t)!,
      tableSurface: Color.lerp(tableSurface, other.tableSurface, t)!,
      tableText: Color.lerp(tableText, other.tableText, t)!,
    );
  }
}
