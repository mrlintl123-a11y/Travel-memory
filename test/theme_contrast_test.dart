import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:travel_mate/app/theme/app_theme.dart';
import 'package:travel_mate/app/theme/app_theme_tokens.dart';
import 'package:travel_mate/data/models/trip_memory_palette.dart';

void main() {
  test('primary buttons keep readable foregrounds in both themes', () {
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      final colors = theme.colorScheme;
      expect(
        _contrast(colors.primary, colors.onPrimary),
        greaterThanOrEqualTo(4.5),
      );
    }
  });

  test('surface text remains readable in both themes', () {
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      final colors = theme.colorScheme;
      expect(
        _contrast(colors.surface, colors.onSurface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrast(colors.surface, colors.onSurfaceVariant),
        greaterThanOrEqualTo(4.5),
      );
    }
  });

  test('travel palette tints never replace the active themed surface', () {
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      final colors = theme.colorScheme;
      for (final palette in TripMemoryPalette.presets) {
        final tripCard = colors.softTint(palette.primary, alpha: 0.09);
        final destinationCard = colors.softTint(palette.primary, alpha: 0.12);
        expect(
          _contrast(tripCard, colors.onSurface),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(destinationCard, colors.onSurface),
          greaterThanOrEqualTo(4.5),
        );
      }
    }
  });

  test('readableForeground selects the stronger black or white contrast', () {
    const pale = Color(0xFFEFF4EA);
    const dark = Color(0xFF26302A);

    expect(
      _contrast(pale, readableForeground(pale)),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      _contrast(dark, readableForeground(dark)),
      greaterThanOrEqualTo(4.5),
    );
  });
}

double _contrast(Color first, Color second) {
  final firstLuminance = first.computeLuminance();
  final secondLuminance = second.computeLuminance();
  final lighter =
      firstLuminance > secondLuminance ? firstLuminance : secondLuminance;
  final darker =
      firstLuminance < secondLuminance ? firstLuminance : secondLuminance;
  return (lighter + 0.05) / (darker + 0.05);
}
