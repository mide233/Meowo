import 'package:flutter/services.dart';

/// Wraps the selected text (or [placeholder] when the selection is empty)
/// with [prefix] and [suffix], selecting the inner text afterwards.
TextEditingValue wrapTextSelection(
  TextEditingValue value, {
  required String prefix,
  required String suffix,
  required String placeholder,
}) {
  final text = value.text;
  final sel = value.selection;
  final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
  final end = sel.isValid ? sel.end.clamp(start, text.length) : text.length;
  final selected = text.substring(start, end);
  final inner = selected.isEmpty ? placeholder : selected;
  final nextText =
      '${text.substring(0, start)}$prefix$inner$suffix${text.substring(end)}';
  return TextEditingValue(
    text: nextText,
    selection: TextSelection(
      baseOffset: start + prefix.length,
      extentOffset: start + prefix.length + inner.length,
    ),
  );
}

/// Inserts [prefix] at the start of the line containing the selection start
/// and places the collapsed caret after the inserted prefix.
TextEditingValue insertPrefixOnCurrentLine(
  TextEditingValue value,
  String prefix,
) {
  final text = value.text;
  final sel = value.selection;
  final cursor = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
  final lineStart =
      cursor == 0 ? 0 : (text.lastIndexOf('\n', cursor - 1) + 1);
  final nextText =
      '${text.substring(0, lineStart)}$prefix${text.substring(lineStart)}';
  return TextEditingValue(
    text: nextText,
    selection: TextSelection.collapsed(offset: cursor + prefix.length),
  );
}
