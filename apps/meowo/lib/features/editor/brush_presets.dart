import 'dart:ui' show Color;

import '../../ui/theme.dart';

enum BrushPreset { fine, standard, bold, highlighter }

extension BrushPresetSpec on BrushPreset {
  bool get isHighlighter => this == BrushPreset.highlighter;

  double get width => switch (this) {
    BrushPreset.fine => 1.5,
    BrushPreset.standard => 2.5,
    BrushPreset.bold => 5.0,
    BrushPreset.highlighter => 14.0,
  };

  Color get color => switch (this) {
    BrushPreset.fine ||
    BrushPreset.standard ||
    BrushPreset.bold => AppColors.ink,
    BrushPreset.highlighter => AppColors.highlighterPalette.first,
  };
}

const List<BrushPreset> penBrushPresets = [
  BrushPreset.fine,
  BrushPreset.standard,
  BrushPreset.bold,
];

const List<BrushPreset> highlighterBrushPresets = [BrushPreset.highlighter];
