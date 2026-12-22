import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/anchored_menu.dart';
import '../../ui/controls.dart';
import '../../ui/motion.dart';
import '../../ui/rich_markdown_view.dart';
import '../../ui/surfaces.dart';
import 'markdown_stats.dart';
import 'math_composer_bar.dart';
import 'wiki_link_helper.dart';

Future<String?> showMarkdownEditor(
  BuildContext context, {
  required String initial,
  required String title,
  List<DocumentSummary> linkableDocuments = const [],
}) {
  return showMeowoDialog<String>(
    context: context,
    builder: (context) => _MarkdownEditorDialog(
      initial: initial,
      title: title,
      linkableDocuments: linkableDocuments,
    ),
  );
}

class _MarkdownEditorDialog extends StatefulWidget {
  const _MarkdownEditorDialog({
    required this.initial,
    required this.title,
    this.linkableDocuments = const [],
  });

  final String initial;
  final String title;
  final List<DocumentSummary> linkableDocuments;

  @override
  State<_MarkdownEditorDialog> createState() => _MarkdownEditorDialogState();
}

class _MarkdownEditorDialogState extends State<_MarkdownEditorDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initial);
  final FocusNode _editorFocus = FocusNode();
  bool _showPreviewOnly = false;
  bool _showMathBar = false;

  @override
  void dispose() {
    _editorFocus.dispose();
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

    return MeowoHorizontalFade(
      fadeColor: MeowoSurface.floatingColor(scheme),
      leadingWidth: 14,
      trailingWidth: 20,
      child: SingleChildScrollView(
        key: const ValueKey('markdown-format-bar'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsetsDirectional.fromSTEB(0, 0, 14, 8),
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
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: FilterChip(
                key: const ValueKey('md-fmt-math-bar'),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                showCheckmark: false,
                selected: _showMathBar,
                label: Text(
                  '∑ ${context.l10n.mathComposerToggle}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onSelected: (v) => setState(() => _showMathBar = v),
              ),
            ),
            btn(
              'table',
              '⊞',
              () => _prefixLine(
                '| Column A | Column B |\n| --- | --- |\n| Value 1 | Value 2 |\n',
              ),
            ),
          ],
        ),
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

    final stats = computeMarkdownStats(_controller.text);
    final source = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildFormatBar(context),
        if (widget.linkableDocuments.isNotEmpty)
          WikiLinkSuggestionBar(
            controller: _controller,
            documents: widget.linkableDocuments,
            onInserted: () {
              setState(() {});
              _editorFocus.requestFocus();
            },
          ),
        MeowoReveal(
          visible: _showMathBar,
          slideOffset: const Offset(0, -0.12),
          alignment: Alignment.topCenter,
          child: MathComposerBar(
            controller: _controller,
            onInserted: () => setState(() {}),
          ),
        ),
        Expanded(
          child: TextField(
            controller: _controller,
            focusNode: _editorFocus,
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
            onChanged: (_) => setState(() {}),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                key: const ValueKey('markdown-stats-footer'),
                l10n.markdownStatsSummary(stats.words, stats.readingMinutes),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            if (stats.headings.isNotEmpty)
              MeowoAnchoredMenuButton<int>(
                key: const ValueKey('markdown-headings-menu'),
                tooltip: l10n.markdownHeadingsCount(stats.headings.length),
                onSelected: (offset) {
                  final safe = offset.clamp(0, _controller.text.length);
                  _editorFocus.requestFocus();
                  _controller.selection = TextSelection.collapsed(offset: safe);
                },
                itemBuilder: (_) => [
                  for (final h in stats.headings)
                    PopupMenuItem<int>(
                      value: h.offset,
                      child: Padding(
                        padding: EdgeInsets.only(left: (h.level - 1) * 10.0),
                        child: Text(
                          h.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                ],
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.toc, size: 15, color: colorScheme.primary),
                      const SizedBox(width: 4),
                      Text(
                        l10n.markdownHeadingsCount(stats.headings.length),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
    final preview = Container(
      decoration: BoxDecoration(
        color: MeowoSurface.cardColor(colorScheme),
        border: Border.all(
          color: MeowoSurface.dividerColor(colorScheme),
          width: 0.8,
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      padding: const EdgeInsets.all(14),
      child: SingleChildScrollView(
        child: MeowoRichMarkdownView(
          data: _controller.text,
          selectable: true,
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
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
      titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 12),
      contentPadding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
      actionsPadding: const EdgeInsets.fromLTRB(22, 8, 22, 18),
      title: MeowoDialogHeader(
        icon: Icons.edit_note_rounded,
        title: widget.title,
      ),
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
