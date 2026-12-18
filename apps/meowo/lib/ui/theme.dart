import 'package:flutter/material.dart';

/// Warm, restrained palette shared by painting and UI chrome.
abstract final class AppColors {
  static const Color accent = Color(0xFFB4692A);
  static const Color paper = Color(0xFFFFFCF5);
  static const Color paperShadow = Color(0x1F3B2A14);
  static const Color ink = Color(0xFF2B2A27);
  static const Color ruledLine = Color(0xFFB9CEDB);
  static const Color lightBackground = Color(0xFFF7F3EA);
  static const Color darkBackground = Color(0xFF191715);

  static const List<Color> penPalette = [
    Color(0xFF2B2A27),
    Color(0xFFB3261E),
    Color(0xFFB4692A),
    Color(0xFF2E6B4F),
    Color(0xFF275D8C),
    Color(0xFF6B4C9A),
    Color(0xFFD8A21B),
    Color(0xFF767676),
  ];

  static const List<Color> highlighterPalette = [
    Color(0xFFF4D35E),
    Color(0xFFFFB4A2),
    Color(0xFFA8DADC),
    Color(0xFFB9E4C9),
    Color(0xFFD4B8E8),
    Color(0xFFFFD6A5),
  ];
}

abstract final class MeowoTheme {
  static ThemeData light() {
    final scheme = ColorScheme.fromSeed(
      seedColor: AppColors.accent,
      brightness: Brightness.light,
      surface: const Color(0xFFFCF9F2),
    );
    return _base(scheme, AppColors.lightBackground);
  }

  static ThemeData dark() {
    final scheme = ColorScheme.fromSeed(
      seedColor: AppColors.accent,
      brightness: Brightness.dark,
    );
    return _base(scheme, AppColors.darkBackground);
  }

  static ThemeData _base(ColorScheme scheme, Color background) {
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      visualDensity: VisualDensity.standard,
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.55)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerLowest,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.7)),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant.withValues(alpha: 0.6),
        space: 1,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: scheme.inverseSurface,
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: TextStyle(color: scheme.onInverseSurface, fontSize: 12),
      ),
      textTheme: const TextTheme(
        headlineSmall: TextStyle(fontWeight: FontWeight.w700, letterSpacing: -0.2),
        titleLarge: TextStyle(fontWeight: FontWeight.w700),
        titleMedium: TextStyle(fontWeight: FontWeight.w600),
      ),
    );
  }
}
