import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Wallpaper-derived Material You (Monet) seed palette extracted natively on
/// Android 12+ (API 31+). Null on platforms without dynamic system colors.
@immutable
class DynamicPalette {
  const DynamicPalette({
    required this.accent1,
    this.accent2,
    this.accent3,
    this.lightPrimary,
    this.darkPrimary,
  });

  final Color accent1;
  final Color? accent2;
  final Color? accent3;
  final Color? lightPrimary;
  final Color? darkPrimary;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DynamicPalette &&
          accent1 == other.accent1 &&
          accent2 == other.accent2 &&
          accent3 == other.accent3 &&
          lightPrimary == other.lightPrimary &&
          darkPrimary == other.darkPrimary;

  @override
  int get hashCode =>
      Object.hash(accent1, accent2, accent3, lightPrimary, darkPrimary);
}

const MethodChannel _systemPaletteChannel = MethodChannel('app.meowo/files');

Color? _colorFromInt(Object? raw) {
  if (raw is! int) return null;
  return Color(raw & 0xFFFFFFFF);
}

/// Fetches Android 12+ Material You Monet palette via native `MainActivity`.
/// Returns `null` silently on non-Android platforms, Android < 12, or tests.
Future<DynamicPalette?> fetchSystemDynamicPalette() async {
  if (!Platform.isAndroid) return null;
  try {
    final map = await _systemPaletteChannel
        .invokeMapMethod<String, Object?>('getDynamicPalette');
    if (map == null) return null;
    final accent1 = _colorFromInt(map['accent1']);
    if (accent1 == null) return null;
    return DynamicPalette(
      accent1: accent1,
      accent2: _colorFromInt(map['accent2']),
      accent3: _colorFromInt(map['accent3']),
      lightPrimary: _colorFromInt(map['lightPrimary']),
      darkPrimary: _colorFromInt(map['darkPrimary']),
    );
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  } catch (_) {
    return null;
  }
}
