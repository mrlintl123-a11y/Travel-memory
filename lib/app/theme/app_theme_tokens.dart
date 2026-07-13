import 'package:flutter/material.dart';

/// Theme-aware colors for custom Travel Mate surfaces.
///
/// Memory palettes remain useful as accents, but custom cards must always be
/// painted on top of the active theme surface so their foreground colors stay
/// readable in both brightness modes.
extension AppThemeColorTokens on ColorScheme {
  Color softTint(Color accent, {double alpha = 0.10}) {
    final effectiveAlpha = brightness == Brightness.dark ? alpha * 0.72 : alpha;
    return Color.alphaBlend(
      accent.withValues(alpha: effectiveAlpha),
      surface,
    );
  }

  Color accentGraphic(Color accent) {
    return Color.lerp(
      accent,
      onSurface,
      brightness == Brightness.dark ? 0.32 : 0.08,
    )!;
  }
}

/// Chooses a stable high-contrast foreground for arbitrary user/palette colors.
Color readableForeground(Color background) {
  const dark = Color(0xFF17201B);
  const light = Color(0xFFF7FAF7);

  double contrast(Color foreground) {
    final lighter =
        foreground.computeLuminance() > background.computeLuminance()
            ? foreground.computeLuminance()
            : background.computeLuminance();
    final darker = foreground.computeLuminance() < background.computeLuminance()
        ? foreground.computeLuminance()
        : background.computeLuminance();
    return (lighter + 0.05) / (darker + 0.05);
  }

  return contrast(dark) >= contrast(light) ? dark : light;
}
