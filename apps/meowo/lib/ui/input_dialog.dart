import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import 'motion.dart';
import 'text_limits.dart';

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
  int? maxUtf8Bytes,
  String? emptyErrorText,
  String? confirmLabel,
  bool selectAllOnFocus = false,
}) {
  return showMeowoDialog<String>(
    context: context,
    builder: (context) => _TextInputDialog(
      title: title,
      initialValue: initialValue,
      labelText: labelText,
      hintText: hintText,
      errorText: errorText,
      obscureText: obscureText,
      maxLength: maxLength,
      maxUtf8Bytes: maxUtf8Bytes,
      emptyErrorText: emptyErrorText,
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
    required this.maxUtf8Bytes,
    required this.emptyErrorText,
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
  final int? maxUtf8Bytes;
  final String? emptyErrorText;
  final String? confirmLabel;
  final bool selectAllOnFocus;

  @override
  State<_TextInputDialog> createState() => _TextInputDialogState();
}

class _TextInputDialogState extends State<_TextInputDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initialValue);
  late final FocusNode _focusNode = FocusNode();
  String? _localError;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_handleFocusChange);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_handleFocusChange);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _handleFocusChange() {
    if (!widget.selectAllOnFocus || !_focusNode.hasFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_focusNode.hasFocus) return;
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
    });
  }

  void _submit() {
    final value = _controller.text;
    if (widget.emptyErrorText != null && value.trim().isEmpty) {
      setState(() => _localError = widget.emptyErrorText);
      return;
    }
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      title: Text(widget.title),
      content: SizedBox(
        width: 380,
        child: TextField(
          controller: _controller,
          focusNode: _focusNode,
          autofocus: true,
          obscureText: widget.obscureText,
          maxLength: widget.maxLength,
          inputFormatters: [
            if (widget.maxUtf8Bytes != null)
              Utf8ByteLimitTextInputFormatter(widget.maxUtf8Bytes!),
          ],
          onChanged: (_) {
            if (_localError != null) setState(() => _localError = null);
          },
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            labelText: widget.labelText,
            hintText: widget.hintText,
            errorText: _localError ?? widget.errorText,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(widget.confirmLabel ?? l10n.save),
        ),
      ],
    );
  }
}
