import 'package:flutter/material.dart';

import '../l10n/l10n.dart';

/// Simple single-field dialog that owns its TextEditingController for the full
/// route lifetime (including the closing animation).
Future<String?> showTextInputDialog(
  BuildContext context, {
  required String title,
  String initialValue = '',
  String? labelText,
  String? hintText,
  String? errorText,
  bool obscureText = false,
  int? maxLength,
  String? confirmLabel,
  bool selectAllOnFocus = false,
}) {
  return showDialog<String>(
    context: context,
    builder: (context) => _TextInputDialog(
      title: title,
      initialValue: initialValue,
      labelText: labelText,
      hintText: hintText,
      errorText: errorText,
      obscureText: obscureText,
      maxLength: maxLength,
      confirmLabel: confirmLabel,
      selectAllOnFocus: selectAllOnFocus,
    ),
  );
}

class _TextInputDialog extends StatefulWidget {
  const _TextInputDialog({
    required this.title,
    required this.initialValue,
    required this.labelText,
    required this.hintText,
    required this.errorText,
    required this.obscureText,
    required this.maxLength,
    required this.confirmLabel,
    required this.selectAllOnFocus,
  });

  final String title;
  final String initialValue;
  final String? labelText;
  final String? hintText;
  final String? errorText;
  final bool obscureText;
  final int? maxLength;
  final String? confirmLabel;
  final bool selectAllOnFocus;

  @override
  State<_TextInputDialog> createState() => _TextInputDialogState();
}

class _TextInputDialogState extends State<_TextInputDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initialValue);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 380,
        child: TextField(
          controller: _controller,
          autofocus: true,
          obscureText: widget.obscureText,
          maxLength: widget.maxLength,
          onSubmitted: (value) => Navigator.pop(context, value),
          decoration: InputDecoration(
            labelText: widget.labelText,
            hintText: widget.hintText,
            errorText: widget.errorText,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: Text(widget.confirmLabel ?? l10n.save),
        ),
      ],
    );
  }
}
