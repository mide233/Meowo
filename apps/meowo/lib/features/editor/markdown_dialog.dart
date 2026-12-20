import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../../l10n/l10n.dart';

Future<String?> showMarkdownEditor(
  BuildContext context, {
  required String initial,
  required String title,
}) {
  return showDialog<String>(
    context: context,
    builder: (context) => _MarkdownEditorDialog(initial: initial, title: title),
  );
}

class _MarkdownEditorDialog extends StatefulWidget {
  const _MarkdownEditorDialog({required this.initial, required this.title});

  final String initial;
  final String title;

  @override
  State<_MarkdownEditorDialog> createState() => _MarkdownEditorDialogState();
}

class _MarkdownEditorDialogState extends State<_MarkdownEditorDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initial);
  bool _showPreviewOnly = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final media = MediaQuery.sizeOf(context);
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final wide = media.width >= 760;
    final dialogWidth = (media.width - 48).clamp(280.0, 860.0);
    final availableHeight = media.height - viewInsets.bottom - 160;
    final dialogHeight = availableHeight.clamp(200.0, 560.0);

    final source = TextField(
      controller: _controller,
      expands: true,
      maxLines: null,
      minLines: null,
      autofocus: true,
      textAlignVertical: TextAlignVertical.top,
      style: const TextStyle(fontFamily: 'monospace', fontSize: 13, height: 1.45),
      decoration: InputDecoration(
        labelText: l10n.markdownSource,
        hintText: l10n.markdownHint,
        alignLabelWithHint: true,
      ),
      onChanged: (_) {
        // Rebuild preview in wide side-by-side mode and in narrow preview mode.
        if (wide || _showPreviewOnly) setState(() {});
      },
    );
    final preview = Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        border: Border.all(color: colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(14),
      ),
      padding: const EdgeInsets.all(14),
      child: SingleChildScrollView(
        child: MarkdownBody(
          data: _controller.text,
          selectable: true,
          // Intentional parity with canvas rich Markdown: single newlines stay
          // line breaks instead of flutter_markdown collapsing them to spaces.
          softLineBreak: true,
          styleSheet: MarkdownStyleSheet.fromTheme(theme),
        ),
      ),
    );

    Widget content;
    if (wide) {
      content = Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: source),
          const SizedBox(width: 14),
          Expanded(child: preview),
        ],
      );
    } else {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: Text(l10n.markdownSource)),
              ButtonSegment(value: true, label: Text(l10n.markdownPreview)),
            ],
            selected: {_showPreviewOnly},
            onSelectionChanged: (value) => setState(() => _showPreviewOnly = value.first),
          ),
          const SizedBox(height: 10),
          Expanded(child: _showPreviewOnly ? preview : source),
        ],
      );
    }

    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(width: dialogWidth, height: dialogHeight, child: content),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: Text(l10n.apply),
        ),
      ],
    );
  }
}
