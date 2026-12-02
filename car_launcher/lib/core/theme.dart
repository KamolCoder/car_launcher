import 'package:flutter/material.dart';

class AppColors {
  AppColors._();

  /// Pure black: AMOLED pixels off, no glare at night.
  static const background = Color(0xFF000000);
  static const surface = Color(0xFF111215);
  static const surfaceHigh = Color(0xFF1E2025);
  static const accent = Color(0xFFFFCC00);
  static const textPrimary = Color(0xFFF5F5F7);
  static const textSecondary = Color(0xFF8A8F98);
  static const textTertiary = Color(0xFF4A4E55);
  static const ok = Color(0xFF34C759);
  static const error = Color(0xFFFF453A);
  static const cold = Color(0xFF4DA3FF);
}

/// Shared text styles: thin large numerals, tabular figures everywhere numbers change.
class AppText {
  AppText._();

  static const tabular = [FontFeature.tabularFigures()];

  static const display = TextStyle(
    fontWeight: FontWeight.w200,
    color: AppColors.textPrimary,
    height: 1,
    letterSpacing: -2,
    fontFeatures: tabular,
  );

  static const label = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w500,
    color: AppColors.textSecondary,
    letterSpacing: 1.2,
  );
}

class AppTheme {
  AppTheme._();

  static ThemeData get dark => ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: AppColors.background,
        colorScheme: const ColorScheme.dark(
          primary: AppColors.accent,
          onPrimary: Colors.black,
          surface: AppColors.surface,
          onSurface: AppColors.textPrimary,
        ),
        appBarTheme: const AppBarTheme(backgroundColor: AppColors.background, elevation: 0),
        sliderTheme: const SliderThemeData(
          trackHeight: 4,
          activeTrackColor: AppColors.textPrimary,
          inactiveTrackColor: Color(0x33FFFFFF),
          thumbColor: AppColors.textPrimary,
          thumbShape: RoundSliderThumbShape(enabledThumbRadius: 10),
          overlayShape: RoundSliderOverlayShape(overlayRadius: 28),
        ),
      );
}
