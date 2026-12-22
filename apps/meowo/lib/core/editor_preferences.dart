import 'dart:convert';
import 'dart:ui' show Color;

const String editorRecentColorsKey = 'editor.recentColors';
const String editorScribbleToEraseKey = 'editor.scribbleToErase';
const String editorSmartStraightHighlighterKey = 'editor.smartStraightHighlighter';
const String editorMultiFingerGesturesKey = 'editor.multiFingerGestures';
const String editorQuickShapeKey = 'editor.quickShape';
const int maxRecentColors = 8;
const int maxRecentColorsValueBytes = 256;

/// Decodes a compact `'1'`/`'0'` or `'true'`/`'false'` workspace boolean
/// setting defensively, falling back to [fallback] when missing or malformed.
bool decodeBoolSetting(String? raw, {bool fallback = true}) {
  if (raw == null) return fallback;
  final trimmed = raw.trim().toLowerCase();
  if (trimmed == '1' || trimmed == 'true') return true;
  if (trimmed == '0' || trimmed == 'false') return false;
  return fallback;
}

String encodeBoolSetting(bool value) => value ? '1' : '0';

/// Parses the recent editor colors setting defensively.
///
/// Missing, corrupt, oversized or unsupported-version values yield an empty
/// list instead of throwing. Malformed entries are skipped, duplicates keep
/// the first occurrence (compared by ARGB value), and at most
/// [maxRecentColors] opaque colors are returned in stored order.
List<Color> decodeRecentColors(String? raw) {
  if (raw == null) return const [];
  final List<int> bytes;
  try {
    bytes = utf8.encode(raw);
  } catch (_) {
    return const [];
  }
  if (bytes.length > maxRecentColorsValueBytes) return const [];
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return const [];
  }
  if (decoded is! Map) return const [];
  final version = decoded['v'];
  if (version is! int || version != 1) return const [];
  final rawColors = decoded['colors'];
  if (rawColors is! List) return const [];
  final colors = <Color>[];
  final seen = <int>{};
  for (final rawColor in rawColors) {
    if (colors.length >= maxRecentColors) break;
    if (rawColor is! String) continue;
    final argb = _parseOpaqueHexColor(rawColor);
    if (argb == null) continue;
    if (!seen.add(argb)) continue;
    colors.add(Color(argb));
  }
  return List.unmodifiable(colors);
}

/// Encodes recent editor colors into the compact v1 setting value.
///
/// Only opaque colors are accepted. Duplicates are collapsed keeping the first
/// occurrence. More than [maxRecentColors] unique colors or an encoded value
/// above [maxRecentColorsValueBytes] UTF-8 bytes returns null.
String? encodeRecentColors(Iterable<Color> colors) {
  final unique = <int>[];
  final seen = <int>{};
  for (final color in colors) {
    final argb = color.toARGB32();
    if ((argb >> 24) & 0xff != 0xff) return null;
    if (!seen.add(argb)) continue;
    if (unique.length >= maxRecentColors) return null;
    unique.add(argb);
  }
  final encoded = jsonEncode({
    'v': 1,
    'colors': [for (final argb in unique) _hexForArgb(argb)],
  });
  if (utf8.encode(encoded).length > maxRecentColorsValueBytes) return null;
  return encoded;
}

int? _parseOpaqueHexColor(String raw) {
  if (raw.length != 7 || !raw.startsWith('#')) return null;
  final digits = raw.substring(1);
  for (var i = 0; i < digits.length; i++) {
    final unit = digits.codeUnitAt(i);
    final isDigit = unit >= 0x30 && unit <= 0x39;
    final isUpper = unit >= 0x41 && unit <= 0x46;
    final isLower = unit >= 0x61 && unit <= 0x66;
    if (!isDigit && !isUpper && !isLower) return null;
  }
  final rgb = int.tryParse(digits, radix: 16);
  if (rgb == null) return null;
  return 0xFF000000 | rgb;
}

String _hexForArgb(int argb) {
  final rgb = argb & 0xffffff;
  return '#${rgb.toRadixString(16).padLeft(6, '0')}';
}
