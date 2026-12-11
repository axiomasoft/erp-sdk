/// Pre-compiled OKLCH brand tokens (`0%` color math in thin UI).
final class AxBrandTokens {
  const AxBrandTokens({
    required this.accent,
    required this.onAccent,
    required this.surface,
    this.statusDanger = immutableStatusDangerOklch,
  });

  static const String immutableStatusDangerOklch = 'oklch(0.5500 0.2200 27.00)';

  final String accent;
  final String onAccent;
  final String surface;
  final String statusDanger;
}
