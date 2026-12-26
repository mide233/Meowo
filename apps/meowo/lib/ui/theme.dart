import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../platform/dynamic_color.dart';

/// Wraps [child] in an [AnnotatedRegion] whose system bar icon brightness
/// matches the resolved light or dark [ThemeData].
Widget buildSystemUiRegion(BuildContext context, Widget? child) {
  final brightness = Theme.of(context).brightness;
  final isDark = brightness == Brightness.dark;
  final iconBrightness = isDark ? Brightness.light : Brightness.dark;
  final base = isDark
      ? SystemUiOverlayStyle.light
      : SystemUiOverlayStyle.dark;
  return AnnotatedRegion<SystemUiOverlayStyle>(
    value: base.copyWith(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: iconBrightness,
      statusBarBrightness: brightness,
      systemStatusBarContrastEnforced: false,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: iconBrightness,
      systemNavigationBarContrastEnforced: false,
    ),
    child: child ?? const SizedBox.shrink(),
  );
}

/// Warm, restrained Material Design 3 editorial palette shared by painting
/// and UI chrome.
///
/// Surfaces use calibrated neutral warm-stone steps (`#FAF8F4` paper canvas,
/// `#FFFFFF` elevated cards, `#F3F0EA` subtle tonal containers) rather than raw
/// seed-tinted peach surfaces, reserving warm amber-bronze strictly for focused
/// accents and active states.
abstract final class AppColors {
  static const Color accent = Color(0xFFB4692A);

  /// Higher-contrast warm bronze for normal-size text on light surfaces
  /// (>= 4.5:1 on both white cards and the #F3F2EE page background).
  static const Color accentStrong = Color(0xFF9A5218);
  static const Color paper = Color(0xFFFFFCF7);
  static const Color paperShadow = Color(0x1A241E16);
  static const Color ink = Color(0xFF2B2A27);
  static const Color ruledLine = Color(0xFFB9CEDB);
  static const Color lightBackground = Color(0xFFF3F2EE);
  static const Color darkBackground = Color(0xFF111112);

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
  static Color _calmNeutral(Color raw, Color anchor, double blend) =>
      Color.lerp(raw, anchor, blend) ?? raw;

  static ThemeData light({DynamicPalette? dynamicPalette}) {
    if (dynamicPalette != null) {
      return _dynamicLight(dynamicPalette);
    }
    final seed = ColorScheme.fromSeed(
      seedColor: AppColors.accent,
      brightness: Brightness.light,
    );
    final scheme = seed.copyWith(
      primary: AppColors.accentStrong,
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
      onSurface: const Color(0xFF1B1A18),
      onSurfaceVariant: const Color(0xFF5D5953),
      surfaceContainerLowest: const Color(0xFFFFFFFF),
      surfaceContainerLow: const Color(0xFFECEAE5),
      surfaceContainer: AppColors.lightBackground,
      surfaceContainerHigh: const Color(0xFFE6E3DC),
      surfaceContainerHighest: const Color(0xFFDCD8CF),
      outline: const Color(0xFF8C857B),
      outlineVariant: const Color(0xFFDDD8CE),
      shadow: const Color(0xFF1A1713),
      scrim: const Color(0xFF000000),
      inverseSurface: const Color(0xFF2C2A27),
      onInverseSurface: const Color(0xFFF7F5F0),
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
      onSurface: const Color(0xFFF3F1EC),
      onSurfaceVariant: const Color(0xFFB3AEA6),
      surfaceContainerLowest: const Color(0xFF0B0B0C),
      surfaceContainerLow: const Color(0xFF171719),
      surfaceContainer: const Color(0xFF1F1F22),
      surfaceContainerHigh: const Color(0xFF29292D),
      surfaceContainerHighest: const Color(0xFF35353A),
      outline: const Color(0xFF8A857E),
      outlineVariant: const Color(0xFF3A3835),
      shadow: const Color(0xFF000000),
      scrim: const Color(0xFF000000),
      inverseSurface: const Color(0xFFF0EEE9),
      onInverseSurface: const Color(0xFF1E1D1B),
      inversePrimary: AppColors.accent,
    );
    return _base(scheme, AppColors.darkBackground);
  }

  static ({ColorScheme? secondary, ColorScheme? tertiary}) _accentSchemes(
    DynamicPalette palette,
    Brightness brightness,
  ) => (
    secondary: palette.accent2 != null
        ? ColorScheme.fromSeed(
            seedColor: palette.accent2!,
            brightness: brightness,
            dynamicSchemeVariant: DynamicSchemeVariant.neutral,
          )
        : null,
    tertiary: palette.accent3 != null
        ? ColorScheme.fromSeed(
            seedColor: palette.accent3!,
            brightness: brightness,
            dynamicSchemeVariant: DynamicSchemeVariant.tonalSpot,
          )
        : null,
  );

  static ColorScheme _withAccentRoles(
    ColorScheme base,
    ({ColorScheme? secondary, ColorScheme? tertiary}) accents,
  ) {
    final secondaryScheme = accents.secondary;
    final tertiaryScheme = accents.tertiary;
    return base.copyWith(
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
  }

  /// Material You (Monet) light theme: keeps wallpaper-derived accents vivid
  /// while calibrating neutral surfaces to crisp paper-gray lightness steps so
  /// structure reads through surface fills rather than wireframe borders.
  static ThemeData _dynamicLight(DynamicPalette palette) {
    final base = ColorScheme.fromSeed(
      seedColor: palette.accent1,
      brightness: Brightness.light,
      dynamicSchemeVariant: DynamicSchemeVariant.tonalSpot,
    );
    final accents = _accentSchemes(palette, Brightness.light);
    final pageTone = _calmNeutral(
      base.surfaceContainer,
      const Color(0xFFF2F2F5),
      0.55,
    );
    final scheme = _withAccentRoles(base, accents).copyWith(
      surface: _calmNeutral(base.surface, const Color(0xFFF8F8FA), 0.55),
      surfaceContainerLowest: const Color(0xFFFFFFFF),
      surfaceContainerLow: _calmNeutral(
        base.surfaceContainerLow,
        const Color(0xFFECECF0),
        0.55,
      ),
      surfaceContainer: pageTone,
      surfaceContainerHigh: _calmNeutral(
        base.surfaceContainerHigh,
        const Color(0xFFE5E6EB),
        0.55,
      ),
      surfaceContainerHighest: _calmNeutral(
        base.surfaceContainerHighest,
        const Color(0xFFDCDDE4),
        0.55,
      ),
    );
    return _base(scheme, pageTone);
  }

  /// Material You (Monet) dark theme: deep obsidian page with wider dark
  /// container tone steps (matching modern dark-surface legibility) and crisp
  /// lifted titles.
  static ThemeData _dynamicDark(DynamicPalette palette) {
    final base = ColorScheme.fromSeed(
      seedColor: palette.accent1,
      brightness: Brightness.dark,
      dynamicSchemeVariant: DynamicSchemeVariant.tonalSpot,
    );
    final accents = _accentSchemes(palette, Brightness.dark);
    final darkPage = _calmNeutral(base.surface, const Color(0xFF101012), 0.6);
    final scheme = _withAccentRoles(base, accents).copyWith(
      onSurface: _calmNeutral(base.onSurface, const Color(0xFFF5F5F7), 0.55),
      surface: darkPage,
      surfaceContainerLowest: const Color(0xFF0A0A0C),
      surfaceContainerLow: _calmNeutral(
        base.surfaceContainerLow,
        const Color(0xFF17171A),
        0.65,
      ),
      surfaceContainer: _calmNeutral(
        base.surfaceContainer,
        const Color(0xFF1F1F24),
        0.65,
      ),
      surfaceContainerHigh: _calmNeutral(
        base.surfaceContainerHigh,
        const Color(0xFF292930),
        0.65,
      ),
      surfaceContainerHighest: _calmNeutral(
        base.surfaceContainerHighest,
        const Color(0xFF35353E),
        0.65,
      ),
    );
    return _base(scheme, darkPage);
  }

  static ThemeData _base(ColorScheme scheme, Color background) {
    final isLight = scheme.brightness == Brightness.light;
    final dividerColor = scheme.onSurface.withValues(
      alpha: isLight ? 0.10 : 0.12,
    );
    final cardFill = isLight
        ? scheme.surfaceContainerLowest
        : scheme.surfaceContainer;
    final floatingFill = isLight
        ? scheme.surfaceContainerLowest
        : scheme.surfaceContainerHigh;
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      // On Android tablets with styluses (e.g. Xiaomi Smart Pen), MIUI often
      // leaves a stale hover pointer parked after pen lift, washing the widget
      // underneath in a gray hover tint. Disable InkWell hover tint on Android
      // while preserving desktop mouse hover feedback.
      hoverColor: defaultTargetPlatform == TargetPlatform.android
          ? Colors.transparent
          : null,
      visualDensity: VisualDensity.standard,
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        color: cardFill,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shadowColor: Colors.transparent,
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(Radius.circular(18)),
          side: BorderSide(
            color: isLight
                ? Colors.black.withValues(alpha: 0.065)
                : Colors.white.withValues(alpha: 0.09),
            width: 0.85,
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: floatingFill,
        surfaceTintColor: Colors.transparent,
        elevation: isLight ? 4 : 8,
        shadowColor: scheme.shadow.withValues(alpha: isLight ? 0.14 : 0.42),
        menuPadding: const EdgeInsets.symmetric(vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(Radius.circular(20)),
          side: isLight
              ? BorderSide.none
              : BorderSide(
                  color: Colors.white.withValues(alpha: 0.08),
                  width: 0.8,
                ),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: floatingFill,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        modalElevation: 0,
        dragHandleColor: scheme.onSurface.withValues(alpha: 0.26),
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          side: BorderSide(
            color: isLight
                ? Colors.black.withValues(alpha: 0.08)
                : Colors.white.withValues(alpha: 0.09),
            width: 0.85,
          ),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: floatingFill,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(Radius.circular(24)),
          side: BorderSide(
            color: isLight
                ? Colors.black.withValues(alpha: 0.08)
                : Colors.white.withValues(alpha: 0.09),
            width: 0.85,
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(14)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(14)),
          ),
          side: BorderSide(color: dividerColor),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isLight
            ? scheme.surfaceContainerLowest
            : scheme.surfaceContainer,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: dividerColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: dividerColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.primary, width: 1.6),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
      chipTheme: ChipThemeData(
        showCheckmark: false,
        backgroundColor: isLight
            ? scheme.surfaceContainerLow
            : scheme.surfaceContainerHighest,
        selectedColor: scheme.primaryContainer,
        checkmarkColor: scheme.onPrimaryContainer,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
        ),
        side: BorderSide.none,
        labelStyle: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: scheme.onSurface,
        ),
        secondaryLabelStyle: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: scheme.onPrimaryContainer,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: TextStyle(color: scheme.onInverseSurface, fontSize: 13),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(16)),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: dividerColor,
        space: 1,
        thickness: 0.8,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: scheme.inverseSurface,
          borderRadius: BorderRadius.circular(10),
        ),
        textStyle: TextStyle(color: scheme.onInverseSurface, fontSize: 12),
      ),
      textTheme: const TextTheme(
        headlineSmall: TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
          height: 1.2,
        ),
        titleLarge: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
          height: 1.25,
        ),
        titleMedium: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.1,
          height: 1.3,
        ),
        titleSmall: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          height: 1.3,
        ),
        bodyLarge: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w400,
          height: 1.35,
        ),
        bodyMedium: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w400,
          height: 1.35,
        ),
        bodySmall: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w400,
          height: 1.3,
        ),
        labelLarge: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.1,
        ),
        labelMedium: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
        labelSmall: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}
