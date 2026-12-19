import 'package:flutter/material.dart';

class AppColors {
  AppColors._();

  // Primary brand palette
  static const Color navy = Color(0xFF1A2B3C);
  static const Color navyLight = Color(0xFF28415A);
  static const Color teal = Color(0xFF0F766E);
  static const Color tealSoft = Color(0xFFCCFBF1);
  static const Color tealBg = Color(0xFFF0FDFA);

  // Semantic status palette
  static const Color green = Color(0xFF15803D);
  static const Color greenSoft = Color(0xFFDCFCE7);
  static const Color amber = Color(0xFFB45309);
  static const Color amberSoft = Color(0xFFFEF3C7);
  static const Color coral = Color(0xFFC2410C);
  static const Color red = Color(0xFFB91C1C);
  static const Color redSoft = Color(0xFFFEE2E2);

  // Neutral surfaces & borders
  static const Color background = Color(0xFFF4F6F9);
  static const Color surface = Colors.white;
  static const Color surfaceMuted = Color(0xFFF8FAFC);
  static const Color border = Color(0xFFE2E8F0);
  static const Color textPrimary = Color(0xFF0F172A);
  static const Color textSecondary = Color(0xFF475569);
  static const Color textMuted = Color(0xFF64748B);
}

class AppTheme {
  AppTheme._();

  static ThemeData light() {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: AppColors.navy,
      primary: AppColors.navy,
      secondary: AppColors.teal,
      error: AppColors.red,
      surface: AppColors.surface,
      brightness: Brightness.light,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: AppColors.background,
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.navy,
        foregroundColor: Colors.white,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 19,
          fontWeight: FontWeight.w600,
          color: Colors.white,
          letterSpacing: -0.2,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.navy,
          foregroundColor: Colors.white,
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.teal,
          foregroundColor: Colors.white,
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.navy,
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          side: const BorderSide(color: AppColors.border, width: 1.4),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: AppColors.teal,
        foregroundColor: Colors.white,
        elevation: 2,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppColors.teal, width: 1.8),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppColors.red, width: 1.4),
        ),
        labelStyle: const TextStyle(color: AppColors.textSecondary),
        hintStyle: const TextStyle(color: AppColors.textMuted),
      ),
      dividerTheme: const DividerThemeData(
        color: AppColors.border,
        thickness: 1,
        space: 1,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.navy,
        contentTextStyle: const TextStyle(color: Colors.white, fontSize: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }
}

/// Format marks cleanly (e.g. 3.0 -> "3", 1.5 -> "1.5", 0.25 -> "0.25").
String formatMarks(double value) {
  if ((value - value.roundToDouble()).abs() < 0.001) {
    return value.round().toString();
  }
  final two = value.toStringAsFixed(2);
  if (two.endsWith('0')) {
    return value.toStringAsFixed(1);
  }
  return two;
}

/// Human-readable label for Table 8 flag codes.
String flagLabel(String code) {
  switch (code) {
    case 'blur_rejected':
      return 'Photo too blurry';
    case 'blank_answer':
      return 'Blank / nearly blank';
    case 'line_segmentation_fallback':
      return 'Line split fallback';
    case 'low_ocr_confidence':
      return 'Low OCR confidence';
    case 'near_threshold':
      return 'Near threshold';
    case 'distractor_matched':
      return 'Distractor matched';
    case 'negation_mismatch':
      return 'Negation mismatch';
    case 'over_max_capped':
      return 'Capped at max marks';
    default:
      return code.replaceAll('_', ' ');
  }
}

Color flagColor(String code) {
  switch (code) {
    case 'blur_rejected':
    case 'distractor_matched':
    case 'negation_mismatch':
    case 'blank_answer':
      return AppColors.red;
    case 'near_threshold':
    case 'low_ocr_confidence':
    case 'line_segmentation_fallback':
    case 'over_max_capped':
      return AppColors.amber;
    default:
      return AppColors.coral;
  }
}

Color flagBgColor(String code) {
  switch (code) {
    case 'blur_rejected':
    case 'distractor_matched':
    case 'negation_mismatch':
    case 'blank_answer':
      return AppColors.redSoft;
    default:
      return AppColors.amberSoft;
  }
}
