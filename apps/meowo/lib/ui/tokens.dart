import 'package:flutter/material.dart';

/// Strict 4-step icon sizing scale shared across every toolbar, sidebar, card,
/// menu, and inspector so no ad-hoc pixel sizes (`15/17/19/21`) drift apart.
abstract final class MeowoIconSize {
  /// Inline glyphs inside tabs, segmented controls, badges, and clear icons.
  static const double xs = 16.0;

  /// Secondary icons: card footer actions, menu rows, folder rows, page tiles.
  static const double sm = 18.0;

  /// Primary toolbar buttons, sidebar navigation icons, and reader controls.
  static const double md = 20.0;

  /// Prominent modal headers and empty-state callout icons.
  static const double lg = 24.0;
}

/// Strict typography scale synchronized with [MeowoTheme.textTheme].
abstract final class MeowoType {
  /// Format pills (`PDF`, `EPUB`) and tiny micro-badges.
  static const double badge = 11.0;

  /// Card metadata, dates, progress captions, filter chips, sidebar counts.
  static const double caption = 12.0;

  /// Tabs, segmented labels, sidebar destinations, compact inputs, outline rows.
  static const double label = 13.0;

  /// Popup menu rows, search bar input, grid/list card titles, layer names.
  static const double body = 14.0;

  /// Panel & inspector headers (`图层`, `页面`), modal titles.
  static const double title = 16.0;

  /// Hero Spotlight card title.
  static const double heroTitle = 20.0;

  /// Library page main heading (`全部`).
  static const double pageTitle = 24.0;

  static const List<FontFeature> tabular = [FontFeature.tabularFigures()];

  static TextStyle badgeStyle(Color color) => TextStyle(
    fontSize: badge,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.3,
    height: 1.2,
    color: color,
  );

  static TextStyle captionStyle(
    Color color, {
    FontWeight weight = FontWeight.w500,
    bool tabularFigures = false,
  }) => TextStyle(
    fontSize: caption,
    fontWeight: weight,
    height: 1.3,
    color: color,
    fontFeatures: tabularFigures ? tabular : null,
  );

  static TextStyle labelStyle(
    Color color, {
    FontWeight weight = FontWeight.w500,
    bool tabularFigures = false,
  }) => TextStyle(
    fontSize: label,
    fontWeight: weight,
    height: 1.25,
    color: color,
    fontFeatures: tabularFigures ? tabular : null,
  );

  static TextStyle bodyStyle(
    Color color, {
    FontWeight weight = FontWeight.w400,
    bool tabularFigures = false,
  }) => TextStyle(
    fontSize: body,
    fontWeight: weight,
    height: 1.3,
    color: color,
    fontFeatures: tabularFigures ? tabular : null,
  );
}

/// Strict control heights & spacing tokens so top bars, inspector headers,
/// toolbar icon buttons, menus, and inputs align to the exact same rhythm.
abstract final class MeowoControl {
  /// Unified height for Note/Annotate top bar, Reader top bar, and tab bar.
  static const double topBarHeight = 48.0;

  /// Unified height for left (`DocumentNavPanel`) and right (`LayersPanel`)
  /// inspector headers so horizontal dividers align across both sides.
  static const double inspectorHeaderHeight = 48.0;

  /// Compact input/segmented/chip-bar control height (`36dp`).
  static const double compactHeight = 36.0;

  /// Tab pill height inside the `48dp` top bar (`34dp`).
  static const double tabHeight = 34.0;

  /// Standard control height for search pills and primary action buttons (`40dp`).
  static const double standardHeight = 40.0;

  /// Sidebar destination row height (`42dp`).
  static const double sidebarRowHeight = 42.0;

  /// Anchored menu row height (`42dp`).
  static const double menuRowHeight = 42.0;

  /// Uniform compact icon button box inside `48dp` toolbars & inspector headers.
  static const BoxConstraints toolbarIconConstraints = BoxConstraints(
    minWidth: 36,
    minHeight: 36,
  );

  /// Compact icon button box for card footer actions (`☆`, `...`).
  static const BoxConstraints cardIconConstraints = BoxConstraints(
    minWidth: 32,
    minHeight: 32,
  );
}

/// Strict 6-step continuous superellipse corner radius scale.
abstract final class MeowoRadius {
  static const double xs = 8.0;
  static const double sm = 12.0;
  static const double md = 16.0;
  static const double lg = 18.0;
  static const double xl = 20.0;
  static const double pill = 100.0;
}
