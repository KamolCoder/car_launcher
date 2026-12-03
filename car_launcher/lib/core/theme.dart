import 'package:flutter/material.dart';

class AppColors {
  AppColors._();

  // Background gradient: deep navy -> graphite -> black
  static const backgroundTop = Color(0xFF0B1220);
  static const backgroundMid = Color(0xFF070A12);
  static const background = Color(0xFF000000);

  /// Glass card fill (on top of the gradient).
  static const glass = Color(0x0FFFFFFF);
  static const glassHighlight = Color(0x1AFFFFFF);
  static const glassBorder = Color(0x1FFFFFFF);

  /// Opaque surfaces (dialogs, settings).
  static const surface = Color(0xFF12161E);
  static const surfaceHigh = Color(0xFF1E232D);

  /// Main accent: calm cyan. State colors below replace it when something is wrong.
  static const accent = Color(0xFF4FC3F7);
  static const warning = Color(0xFFFFB020);
  static const error = Color(0xFFFF453A);
  static const ok = Color(0xFF34C759);
  static const cold = Color(0xFF4D8DFF);

  static const textPrimary = Color(0xFFF2F4F8);
  static const textSecondary = Color(0xFF8B93A1);
  static const textTertiary = Color(0xFF465060);
}

/// Shared text styles: thin large numerals, small spaced caps labels.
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
    fontSize: 14,
    fontWeight: FontWeight.w600,
    color: AppColors.textSecondary,
    letterSpacing: 1.8,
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
        dialogTheme: const DialogThemeData(backgroundColor: AppColors.surface),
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
