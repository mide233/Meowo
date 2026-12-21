import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../../l10n/l10n.dart';
import '../../ui/controls.dart';
import '../../ui/motion.dart';

Future<String?> showMarkdownEditor(
  BuildContext context, {
  required String initial,
  required String title,
}) {
  return showMeowoDialog<String>(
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

  void _wrapSelection(String prefix, String suffix, String placeholder) {
    final value = _controller.value;
    final text = value.text;
    final sel = value.selection;
    final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
    final end = sel.isValid ? sel.end.clamp(start, text.length) : text.length;
    final selected = text.substring(start, end);
    final inner = selected.isEmpty ? placeholder : selected;
    final nextText = '${text.substring(0, start)}$prefix$inner$suffix${text.substring(end)}';
    final selStart = start + prefix.length;
    final selEnd = selStart + inner.length;
    _controller.value = TextEditingValue(
      text: nextText,
      selection: TextSelection(baseOffset: selStart, extentOffset: selEnd),
    );
    setState(() {});
  }

  void _prefixLine(String prefix) {
    final value = _controller.value;
    final text = value.text;
    final sel = value.selection;
    final cursor = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
    final lineStart = cursor == 0 ? 0 : (text.lastIndexOf('\n', cursor - 1) + 1);
    final nextText = '${text.substring(0, lineStart)}$prefix${text.substring(lineStart)}';
    final nextCursor = cursor + prefix.length;
    _controller.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextCursor),
    );
    setState(() {});
  }

  Widget _buildFormatBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget btn(String keyId, String label, VoidCallback onTap) {
      return Padding(
        padding: const EdgeInsets.only(right: 4),
        child: ActionChip(
          key: ValueKey('md-fmt-$keyId'),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          label: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: scheme.onSurface,
            ),
          ),
          onPressed: onTap,
        ),
      );
    }

    return SingleChildScrollView(
      key: const ValueKey('markdown-format-bar'),
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          btn('h1', 'H1', () => _prefixLine('# ')),
          btn('h2', 'H2', () => _prefixLine('## ')),
          btn('bold', 'B', () => _wrapSelection('**', '**', 'bold')),
          btn('italic', 'I', () => _wrapSelection('*', '*', 'italic')),
          btn('code', '</>', () => _wrapSelection('`', '`', 'code')),
          btn('quote', '>', () => _prefixLine('> ')),
          btn('list', '•', () => _prefixLine('- ')),
          btn('task', '☑', () => _prefixLine('- [ ] ')),
          btn('math', r'$x^2$', () => _wrapSelection(r'$', r'$', r'E = mc^2')),
          btn(
            'table',
            '⊞',
            () => _prefixLine('| Column A | Column B |\n| --- | --- |\n| Value 1 | Value 2 |\n'),
          ),
        ],
      ),
    );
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

    final source = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildFormatBar(context),
        Expanded(
          child: TextField(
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
          ),
        ),
      ],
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
          MeowoSegmentedControl<bool>(
            value: _showPreviewOnly,
            onChanged: (value) => setState(() => _showPreviewOnly = value),
            segments: [
              MeowoSegment(value: false, label: l10n.markdownSource),
              MeowoSegment(value: true, label: l10n.markdownPreview),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: MeowoFadeThrough(
              child: KeyedSubtree(
                key: ValueKey(_showPreviewOnly),
                child: _showPreviewOnly ? preview : source,
              ),
            ),
          ),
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
