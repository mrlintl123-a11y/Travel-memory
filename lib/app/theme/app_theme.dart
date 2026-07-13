import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_colors.dart';
import 'app_text_styles.dart';

class AppTheme {
  AppTheme._();

  static ThemeData get light => _build(
        brightness: Brightness.light,
        background: AppColors.background,
        surface: AppColors.surface,
      );

  static ThemeData get dark => _build(
        brightness: Brightness.dark,
        background: const Color(0xFF1B211C),
        surface: const Color(0xFF242B26),
      );

  static ThemeData _build({
    required Brightness brightness,
    required Color background,
    required Color surface,
  }) {
    final isLight = brightness == Brightness.light;
    final onSurface = isLight ? AppColors.textPrimary : const Color(0xFFE7ECE6);
    final onSurfaceVariant =
        isLight ? AppColors.textSecondary : const Color(0xFFB8C6BA);
    final onSurfaceMuted =
        isLight ? AppColors.textTertiary : const Color(0xFF93A196);
    final surfaceAlt = isLight ? AppColors.surfaceAlt : const Color(0xFF303A33);
    final outline = isLight ? AppColors.divider : const Color(0xFF657267);
    final primary = isLight ? AppColors.primaryDark : const Color(0xFFA8DDBF);
    final onPrimary =
        isLight ? AppColors.textOnPrimary : const Color(0xFF173529);
    final secondary =
        isLight ? const Color(0xFF765A12) : const Color(0xFFF0CE78);
    final onSecondary =
        isLight ? AppColors.textOnPrimary : const Color(0xFF352A08);
    final tertiary =
        isLight ? const Color(0xFFA94834) : const Color(0xFFFFB4A2);
    final onTertiary =
        isLight ? AppColors.textOnPrimary : const Color(0xFF45140A);
    final selectedSurface =
        isLight ? AppColors.primaryLight : const Color(0xFF355A49);
    final onSelectedSurface =
        isLight ? AppColors.textPrimary : const Color(0xFFEAF3EA);

    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: primary,
      onPrimary: onPrimary,
      secondary: secondary,
      onSecondary: onSecondary,
      tertiary: tertiary,
      onTertiary: onTertiary,
      error: AppColors.error,
      onError: AppColors.textOnPrimary,
      surface: surface,
      onSurface: onSurface,
      onSurfaceVariant: onSurfaceVariant,
      surfaceContainerHighest: surfaceAlt,
      outline: outline,
    );
    final textTheme = TextTheme(
      displayLarge: AppTextStyles.h1.copyWith(color: onSurface),
      displayMedium: AppTextStyles.h2.copyWith(color: onSurface),
      headlineMedium: AppTextStyles.h3.copyWith(color: onSurface),
      titleLarge: AppTextStyles.h3.copyWith(color: onSurface),
      titleMedium: AppTextStyles.bodyLarge.copyWith(color: onSurface),
      titleSmall: AppTextStyles.bodyMedium.copyWith(color: onSurface),
      bodyLarge: AppTextStyles.bodyLarge.copyWith(color: onSurface),
      bodyMedium: AppTextStyles.bodyMedium.copyWith(color: onSurface),
      bodySmall: AppTextStyles.bodySmall.copyWith(color: onSurfaceVariant),
      labelLarge: AppTextStyles.button.copyWith(color: onSurface),
      labelMedium: AppTextStyles.bodySmall.copyWith(color: onSurfaceVariant),
      labelSmall: AppTextStyles.caption.copyWith(color: onSurfaceMuted),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: background,
      canvasColor: background,
      splashFactory: InkSparkle.splashFactory,
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: colorScheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: AppTextStyles.h3.copyWith(color: onSurface),
        systemOverlayStyle:
            isLight ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light,
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(
            color: outline,
            width: 0.5,
          ),
        ),
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: surface,
        selectedItemColor: primary,
        unselectedItemColor: onSurfaceMuted,
        type: BottomNavigationBarType.fixed,
        elevation: 0,
        showUnselectedLabels: true,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        indicatorColor: selectedSurface,
        labelTextStyle: WidgetStatePropertyAll(
          AppTextStyles.caption.copyWith(color: onSurface),
        ),
        height: 64,
        elevation: 0,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: onPrimary,
          disabledBackgroundColor: onSurface.withValues(alpha: 0.12),
          disabledForegroundColor: onSurface.withValues(alpha: 0.42),
          textStyle: AppTextStyles.button,
          minimumSize: const Size(0, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: primary,
        foregroundColor: onPrimary,
        focusColor: primary.withValues(alpha: 0.20),
        hoverColor: primary.withValues(alpha: 0.16),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: onPrimary,
          disabledBackgroundColor: onSurface.withValues(alpha: 0.12),
          disabledForegroundColor: onSurface.withValues(alpha: 0.42),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: primary,
          side: BorderSide(color: primary),
          textStyle: AppTextStyles.button.copyWith(
            color: primary,
          ),
          minimumSize: const Size(0, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: primary,
          textStyle: AppTextStyles.button.copyWith(
            color: primary,
          ),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            return states.contains(WidgetState.selected)
                ? onSelectedSurface
                : onSurfaceVariant;
          }),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            return states.contains(WidgetState.selected)
                ? selectedSurface
                : surface;
          }),
          side: WidgetStatePropertyAll(BorderSide(color: outline)),
          textStyle: const WidgetStatePropertyAll(AppTextStyles.bodySmall),
          iconColor: WidgetStateProperty.resolveWith((states) {
            return states.contains(WidgetState.selected)
                ? onSelectedSurface
                : onSurfaceVariant;
          }),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        labelStyle: AppTextStyles.bodyMedium.copyWith(
          color: onSurfaceVariant,
        ),
        floatingLabelStyle: AppTextStyles.bodyMedium.copyWith(
          color: primary,
          fontWeight: FontWeight.w600,
        ),
        hintStyle: AppTextStyles.bodyMedium.copyWith(
          color: onSurfaceMuted,
        ),
        helperStyle: AppTextStyles.bodySmall.copyWith(
          color: onSurfaceVariant,
        ),
        prefixIconColor: onSurfaceVariant,
        suffixIconColor: onSurfaceVariant,
        counterStyle: AppTextStyles.caption.copyWith(
          color: onSurfaceMuted,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: outline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: outline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(
            color: primary,
            width: 1.5,
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: surfaceAlt,
        selectedColor: selectedSurface,
        disabledColor: surfaceAlt.withValues(alpha: 0.45),
        side: BorderSide(color: outline),
        labelStyle: AppTextStyles.bodySmall.copyWith(
          color: onSurfaceVariant,
        ),
        secondaryLabelStyle: AppTextStyles.bodySmall.copyWith(
          color: onSelectedSurface,
        ),
        checkmarkColor: onSelectedSurface,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: outline,
        thickness: 0.5,
        space: 1,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        titleTextStyle: textTheme.headlineMedium,
        contentTextStyle: textTheme.bodyMedium,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        modalBackgroundColor: surface,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surface,
        textStyle: textTheme.bodyMedium,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: onSurface,
        contentTextStyle: textTheme.bodyMedium?.copyWith(color: surface),
        actionTextColor:
            isLight ? const Color(0xFFCFE1B9) : const Color(0xFF355A49),
      ),
      listTileTheme: ListTileThemeData(
        textColor: onSurface,
        iconColor: onSurfaceVariant,
        subtitleTextStyle: textTheme.bodySmall,
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: primary,
        selectionColor: primary.withValues(alpha: isLight ? 0.22 : 0.34),
      ),
      textTheme: textTheme,
      primaryTextTheme: textTheme,
    );
  }
}
