import 'package:flutter/material.dart';

import '../platform/dynamic_color.dart';

/// Warm, restrained Material Design 3 editorial palette shared by painting
/// and UI chrome.
///
/// Surfaces use calibrated neutral warm-stone steps (`#FAF8F4` paper canvas,
/// `#FFFFFF` elevated cards, `#F3F0EA` subtle tonal containers) rather than raw
/// seed-tinted peach surfaces, reserving warm amber-bronze strictly for focused
/// accents and active states.
abstract final class AppColors {
  static const Color accent = Color(0xFFB4692A);
  static const Color paper = Color(0xFFFFFCF7);
  static const Color paperShadow = Color(0x1A241E16);
  static const Color ink = Color(0xFF2B2A27);
  static const Color ruledLine = Color(0xFFB9CEDB);
  static const Color lightBackground = Color(0xFFFAF8F4);
  static const Color darkBackground = Color(0xFF161513);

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
  static ThemeData light({DynamicPalette? dynamicPalette}) {
    if (dynamicPalette != null) {
      return _dynamicLight(dynamicPalette);
    }
    final seed = ColorScheme.fromSeed(
      seedColor: AppColors.accent,
      brightness: Brightness.light,
    );
    final scheme = seed.copyWith(
      primary: AppColors.accent,
      onPrimary: const Color(0xFFFFFFFF),
      primaryContainer: const Color(0xFFF4E4D1),
      onPrimaryContainer: const Color(0xFF3A1E05),
      secondary: const Color(0xFF5D564E),
      onSecondary: const Color(0xFFFFFFFF),
      secondaryContainer: const Color(0xFFEBE6DD),
      onSecondaryContainer: const Color(0xFF26211B),
      tertiary: const Color(0xFF3E6856),
      onTertiary: const Color(0xFFFFFFFF),
      tertiaryContainer: const Color(0xFFD7EBE0),
      onTertiaryContainer: const Color(0xFF0E291E),
      surface: AppColors.lightBackground,
      onSurface: const Color(0xFF1E1C19),
      onSurfaceVariant: const Color(0xFF5C5750),
      surfaceContainerLowest: const Color(0xFFFFFFFF),
      surfaceContainerLow: const Color(0xFFF4F1EB),
      surfaceContainer: const Color(0xFFEEEAE2),
      surfaceContainerHigh: const Color(0xFFE7E2D8),
      surfaceContainerHighest: const Color(0xFFDFD9CD),
      outline: const Color(0xFF8C857B),
      outlineVariant: const Color(0xFFE0DAD0),
      shadow: const Color(0xFF241E16),
      scrim: const Color(0xFF000000),
      inverseSurface: const Color(0xFF2E2B27),
      onInverseSurface: const Color(0xFFF7F4EE),
      inversePrimary: const Color(0xFFEAB27E),
    );
    return _base(scheme, AppColors.lightBackground);
  }

  static ThemeData dark({DynamicPalette? dynamicPalette}) {
    if (dynamicPalette != null) {
      return _dynamicDark(dynamicPalette);
    }
    final seed = ColorScheme.fromSeed(
      seedColor: AppColors.accent,
      brightness: Brightness.dark,
    );
    final scheme = seed.copyWith(
      primary: const Color(0xFFE9B380),
      onPrimary: const Color(0xFF3E2004),
      primaryContainer: const Color(0xFF593514),
      onPrimaryContainer: const Color(0xFFFFE3C8),
      secondary: const Color(0xFFC9C0B5),
      onSecondary: const Color(0xFF2E2822),
      secondaryContainer: const Color(0xFF35302A),
      onSecondaryContainer: const Color(0xFFEBE4DB),
      tertiary: const Color(0xFFA6CFB9),
      onTertiary: const Color(0xFF143627),
      tertiaryContainer: const Color(0xFF244D3B),
      onTertiaryContainer: const Color(0xFFD3EFE0),
      surface: AppColors.darkBackground,
      onSurface: const Color(0xFFEBE7DF),
      onSurfaceVariant: const Color(0xFFB3ACA1),
      surfaceContainerLowest: const Color(0xFF11100E),
      surfaceContainerLow: const Color(0xFF1D1B18),
      surfaceContainer: const Color(0xFF24211D),
      surfaceContainerHigh: const Color(0xFF2E2A25),
      surfaceContainerHighest: const Color(0xFF38342E),
      outline: const Color(0xFF8A8277),
      outlineVariant: const Color(0xFF3C3730),
      shadow: const Color(0xFF000000),
      scrim: const Color(0xFF000000),
      inverseSurface: const Color(0xFFEBE7DF),
      onInverseSurface: const Color(0xFF23201C),
      inversePrimary: AppColors.accent,
    );
    return _base(scheme, AppColors.darkBackground);
  }

  /// Material You (Monet) light theme: adopts wallpaper-derived HCT primary,
  /// secondary, and tertiary palettes while keeping surfaces ultra-clean and
  /// eye-friendly for long reading and handwriting sessions.
  static ThemeData _dynamicLight(DynamicPalette palette) {
    final base = ColorScheme.fromSeed(
      seedColor: palette.accent1,
      brightness: Brightness.light,
      dynamicSchemeVariant: DynamicSchemeVariant.tonalSpot,
    );
    final secondaryScheme = palette.accent2 != null
        ? ColorScheme.fromSeed(
            seedColor: palette.accent2!,
            brightness: Brightness.light,
            dynamicSchemeVariant: DynamicSchemeVariant.neutral,
          )
        : null;
    final tertiaryScheme = palette.accent3 != null
        ? ColorScheme.fromSeed(
            seedColor: palette.accent3!,
            brightness: Brightness.light,
            dynamicSchemeVariant: DynamicSchemeVariant.tonalSpot,
          )
        : null;
    final scheme = base.copyWith(
      secondary: secondaryScheme?.primary ?? base.secondary,
      onSecondary: secondaryScheme?.onPrimary ?? base.onSecondary,
      secondaryContainer:
          secondaryScheme?.primaryContainer ?? base.secondaryContainer,
      onSecondaryContainer:
          secondaryScheme?.onPrimaryContainer ?? base.onSecondaryContainer,
      tertiary: tertiaryScheme?.primary ?? base.tertiary,
      onTertiary: tertiaryScheme?.onPrimary ?? base.onTertiary,
      tertiaryContainer:
          tertiaryScheme?.primaryContainer ?? base.tertiaryContainer,
      onTertiaryContainer:
          tertiaryScheme?.onPrimaryContainer ?? base.onTertiaryContainer,
      surfaceContainerLowest: const Color(0xFFFFFFFF),
    );
    return _base(scheme, scheme.surface);
  }

  /// Material You (Monet) dark theme: deep Monet-tinted obsidian surfaces with
  /// luminous wallpaper-matched accents and crisp contrast.
  static ThemeData _dynamicDark(DynamicPalette palette) {
    final base = ColorScheme.fromSeed(
      seedColor: palette.accent1,
      brightness: Brightness.dark,
      dynamicSchemeVariant: DynamicSchemeVariant.tonalSpot,
    );
    final secondaryScheme = palette.accent2 != null
        ? ColorScheme.fromSeed(
            seedColor: palette.accent2!,
            brightness: Brightness.dark,
            dynamicSchemeVariant: DynamicSchemeVariant.neutral,
          )
        : null;
    final tertiaryScheme = palette.accent3 != null
        ? ColorScheme.fromSeed(
            seedColor: palette.accent3!,
            brightness: Brightness.dark,
            dynamicSchemeVariant: DynamicSchemeVariant.tonalSpot,
          )
        : null;
    final scheme = base.copyWith(
      secondary: secondaryScheme?.primary ?? base.secondary,
      onSecondary: secondaryScheme?.onPrimary ?? base.onSecondary,
      secondaryContainer:
          secondaryScheme?.primaryContainer ?? base.secondaryContainer,
      onSecondaryContainer:
          secondaryScheme?.onPrimaryContainer ?? base.onSecondaryContainer,
      tertiary: tertiaryScheme?.primary ?? base.tertiary,
      onTertiary: tertiaryScheme?.onPrimary ?? base.onTertiary,
      tertiaryContainer:
          tertiaryScheme?.primaryContainer ?? base.tertiaryContainer,
      onTertiaryContainer:
          tertiaryScheme?.onPrimaryContainer ?? base.onTertiaryContainer,
    );
    return _base(scheme, scheme.surface);
  }

  static ThemeData _base(ColorScheme scheme, Color background) {
    final isLight = scheme.brightness == Brightness.light;
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      visualDensity: VisualDensity.standard,
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 1,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        color: scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        elevation: isLight ? 0.5 : 0,
        shadowColor: scheme.shadow.withValues(alpha: isLight ? 0.14 : 0.3),
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: isLight ? 0.72 : 0.85),
            width: 0.9,
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        elevation: 2,
        shadowColor: scheme.shadow.withValues(alpha: 0.14),
        menuPadding: const EdgeInsets.symmetric(vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.72)),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        dragHandleColor: scheme.outlineVariant,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          side: BorderSide(color: scheme.outlineVariant),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        ),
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
          borderSide: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.85)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: scheme.surfaceContainerLowest,
        selectedColor: scheme.primaryContainer,
        checkmarkColor: scheme.onPrimaryContainer,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.8)),
        labelStyle: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: scheme.onSurface,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: TextStyle(color: scheme.onInverseSurface, fontSize: 13),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant.withValues(alpha: 0.7),
        space: 1,
        thickness: 0.8,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: scheme.inverseSurface,
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: TextStyle(color: scheme.onInverseSurface, fontSize: 12),
      ),
      textTheme: const TextTheme(
        headlineSmall: TextStyle(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
        titleLarge: TextStyle(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
        ),
        titleMedium: TextStyle(
          fontWeight: FontWeight.w600,
          letterSpacing: -0.1,
        ),
        titleSmall: TextStyle(
          fontWeight: FontWeight.w600,
          height: 1.25,
        ),
        labelLarge: TextStyle(
          fontWeight: FontWeight.w600,
          letterSpacing: 0.1,
        ),
      ),
    );
  }
}
