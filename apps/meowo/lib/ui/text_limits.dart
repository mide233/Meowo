import 'dart:convert';

import 'package:flutter/services.dart';

/// Truncates [input] to at most [maxBytes] UTF-8 bytes without ever splitting
/// a Unicode code point.
String truncateUtf8(String input, int maxBytes) {
  if (input.isEmpty || maxBytes <= 0) return '';
  if (utf8.encode(input).length <= maxBytes) return input;
  final buffer = StringBuffer();
  var used = 0;
  for (final rune in input.runes) {
    final character = String.fromCharCode(rune);
    final length = utf8.encode(character).length;
    if (used + length > maxBytes) break;
    buffer.write(character);
    used += length;
  }
  return buffer.toString();
}

/// Limits text input by UTF-8 byte length (used where the native core enforces
/// byte-based limits such as document titles and folder names).
class Utf8ByteLimitTextInputFormatter extends TextInputFormatter {
  const Utf8ByteLimitTextInputFormatter(this.maxBytes);

  final int maxBytes;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    if (utf8.encode(newValue.text).length <= maxBytes) return newValue;
    final truncated = truncateUtf8(newValue.text, maxBytes);
    return TextEditingValue(
      text: truncated,
      selection: TextSelection.collapsed(offset: truncated.length),
      composing: TextRange.empty,
    );
  }
}
