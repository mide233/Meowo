import 'dart:convert';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/brush_presets.dart';
import 'package:meowo/ui/theme.dart';

void main() {
  group('recent color codec', () {
    test('uses the workspace-global key and compact v1 limits', () {
      expect(editorRecentColorsKey, 'editor.recentColors');
      expect(maxRecentColors, 8);
      expect(maxRecentColorsValueBytes, 256);

      const ink = Color(0xFF2B2A27);
      const red = Color(0xFFB3261E);
      final encoded = encodeRecentColors(const [red, ink, red]);
      expect(encoded, '{"v":1,"colors":["#b3261e","#2b2a27"]}');
      expect(decodeRecentColors(encoded), const [red, ink]);
      expect(decodeRecentColors(encodeRecentColors(const [])), isEmpty);
    });

    test('decode tolerates missing, corrupt, oversized and malformed values', () {
      expect(decodeRecentColors(null), isEmpty);
      expect(decodeRecentColors(''), isEmpty);
      expect(decodeRecentColors('not json'), isEmpty);
      expect(decodeRecentColors('[]'), isEmpty);
      expect(decodeRecentColors('{"v":2,"colors":["#123456"]}'), isEmpty);
      expect(decodeRecentColors('{"v":"1","colors":["#123456"]}'), isEmpty);
      expect(decodeRecentColors('{"v":1,"colors":{}}'), isEmpty);
      expect(decodeRecentColors('{"v":1,"colors":"#123456"}'), isEmpty);
      expect(decodeRecentColors('{"v":1}'), isEmpty);

      final padded = '{"v":1,"colors":["#123456"]}${' ' * 250}';
      expect(utf8.encode(padded).length, greaterThan(maxRecentColorsValueBytes));
      expect(decodeRecentColors(padded), isEmpty);

      final decoded = decodeRecentColors(
        '{"v":1,"colors":[null,5,"#abc","#12345g","123456","#12345678",'
        '"#aBcDeF","#abcdef","#123456"]}',
      );
      expect(decoded, const [Color(0xFFABCDEF), Color(0xFF123456)]);
    });

    test('decode keeps first duplicates and caps at eight entries', () {
      final rawColors = <dynamic>[
        '#AABBCC',
        '#aabbcc',
        '#AABBCC',
        for (var i = 0; i < 10; i++)
          '#${(0x100000 + i).toRadixString(16).padLeft(6, '0')}',
      ];
      final decoded = decodeRecentColors(jsonEncode({'v': 1, 'colors': rawColors}));
      expect(decoded.length, maxRecentColors);
      expect(decoded.first, const Color(0xFFAABBCC));
      expect(decoded[1], const Color(0xFF100000));
      expect(decoded.last, const Color(0xFF100006));
    });

    test('encode accepts opaque colors, dedupes and rejects invalid inputs', () {
      const c1 = Color(0xFF000001);
      const c2 = Color(0xFF000002);
      expect(
        encodeRecentColors(const [c1, c2, c1]),
        '{"v":1,"colors":["#000001","#000002"]}',
      );
      expect(encodeRecentColors(const [Color(0x80000001)]), isNull);
      expect(encodeRecentColors(const [Color(0xFE000001)]), isNull);

      final eight = [for (var i = 0; i < 8; i++) Color(0xFF000010 + i)];
      expect(encodeRecentColors(eight), isNotNull);
      // More than eight distinct colors is rejected.
      expect(encodeRecentColors([...eight, const Color(0xFF0000FF)]), isNull);
      // Duplicates do not count toward the eight-color cap.
      expect(encodeRecentColors([...eight, eight.first]), isNotNull);
    });
  });

  group('brush presets', () {
    test('defines widths, colors and pen/highlighter lists', () {
      expect(BrushPreset.values, [
        BrushPreset.fine,
        BrushPreset.standard,
        BrushPreset.bold,
        BrushPreset.highlighter,
      ]);
      expect(penBrushPresets, const [
        BrushPreset.fine,
        BrushPreset.standard,
        BrushPreset.bold,
      ]);
      expect(highlighterBrushPresets, const [BrushPreset.highlighter]);

      expect(BrushPreset.fine.width, 1.5);
      expect(BrushPreset.standard.width, 2.5);
      expect(BrushPreset.bold.width, 5.0);
      expect(BrushPreset.highlighter.width, 14.0);

      expect(BrushPreset.fine.color, AppColors.ink);
      expect(BrushPreset.standard.color, AppColors.ink);
      expect(BrushPreset.bold.color, AppColors.ink);
      expect(BrushPreset.highlighter.color, AppColors.highlighterPalette.first);

      expect(BrushPreset.highlighter.isHighlighter, isTrue);
      expect(BrushPreset.fine.isHighlighter, isFalse);
      expect(BrushPreset.standard.isHighlighter, isFalse);
      expect(BrushPreset.bold.isHighlighter, isFalse);

      for (final preset in [...penBrushPresets, ...highlighterBrushPresets]) {
        expect(encodeRecentColors([preset.color]), isNotNull);
      }
    });
  });
}
