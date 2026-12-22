import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/tokens.dart';
import 'editor_controller.dart';
import 'markdown_dialog.dart';

/// Direct on-canvas inline Markdown & LaTeX text editor overlay.
///
/// Renders a zoom-synchronized, rotation-aware [TextField] right over the
/// active [TextElement] with a compact floating format pill (`H1`, `B`, `I`,
/// `☑`, `$$`, Full Editor, Done). Automatically commits on blur, page turn,
/// save flush, or `Ctrl/Cmd+Enter` / `Escape`.
class InlineCanvasTextOverlay extends StatefulWidget {
  const InlineCanvasTextOverlay({
    super.key,
    required this.controller,
    required this.element,
    required this.canvasOffset,
    required this.scale,
    required this.viewport,
  });

  final EditorController controller;
  final TextElement element;
  final Offset canvasOffset;
  final double scale;
  final Size viewport;

  @override
  State<InlineCanvasTextOverlay> createState() =>
      _InlineCanvasTextOverlayState();
}

class _InlineCanvasTextOverlayState extends State<InlineCanvasTextOverlay> {
  late final TextEditingController _text;
  late final FocusNode _focus;
  bool _committed = false;
  bool _openingDialog = false;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: widget.element.markdown);
    _focus = FocusNode(
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.escape) {
          _commit();
          return KeyEventResult.handled;
        }
        final primary =
            HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isMetaPressed;
        if (primary && event.logicalKey == LogicalKeyboardKey.enter) {
          _commit();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
    );
    widget.controller.registerInlineCommitHook(_commit);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_focus.hasFocus) {
        _focus.requestFocus();
        _text.selection = TextSelection.collapsed(offset: _text.text.length);
      }
    });
  }

  @override
  void didUpdateWidget(covariant InlineCanvasTextOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.element.id != widget.element.id ||
        oldWidget.controller != widget.controller) {
      if (!_committed && !oldWidget.controller.isDisposed) {
        oldWidget.controller.registerInlineCommitHook(null);
        oldWidget.controller.commitInlineEditText(
          oldWidget.element.id,
          _text.text,
          height: _estimatedWorldHeightFor(oldWidget.element),
        );
      } else {
        oldWidget.controller.registerInlineCommitHook(null);
      }
      _committed = false;
      _text.text = widget.element.markdown;
      widget.controller.registerInlineCommitHook(_commit);
    }
  }

  @override
  void dispose() {
    if (!_committed) {
      widget.controller.registerInlineCommitHook(null);
    }
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  double _estimatedWorldHeightFor(TextElement el) {
    final contentRect = cardTextContentRect(el.bounds, el.cardTint);
    final padY = (el.h - contentRect.height).clamp(0.0, 24.0);
    final tp = TextPainter(
      text: TextSpan(
        text: _text.text.isEmpty ? ' ' : _text.text,
        style: TextStyle(
          fontSize: el.fontSize,
          height: el.lineHeight,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: math.max(40.0, contentRect.width - 4.0));
    final h = tp.height + 16.0 + padY;
    tp.dispose();
    return math.max(el.h, h);
  }

  double _estimatedWorldHeight() => _estimatedWorldHeightFor(widget.element);

  void _commit() {
    if (_committed || _openingDialog) return;
    _committed = true;
    widget.controller.registerInlineCommitHook(null);
    widget.controller.commitInlineEditText(
      widget.element.id,
      _text.text,
      height: _estimatedWorldHeight(),
    );
  }

  void _wrap(String prefix, String suffix, String placeholder) {
    final val = _text.value;
    final text = val.text;
    final sel = val.selection;
    final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
    final end = sel.isValid ? sel.end.clamp(start, text.length) : text.length;
    final selected = text.substring(start, end);
    final inner = selected.isEmpty ? placeholder : selected;
    final next =
        '${text.substring(0, start)}$prefix$inner$suffix${text.substring(end)}';
    _text.value = TextEditingValue(
      text: next,
      selection: TextSelection(
        baseOffset: start + prefix.length,
        extentOffset: start + prefix.length + inner.length,
      ),
    );
    _focus.requestFocus();
  }

  void _prefixLine(String prefix) {
    final val = _text.value;
    final text = val.text;
    final sel = val.selection;
    final cursor = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
    final lineStart =
        cursor == 0 ? 0 : (text.lastIndexOf('\n', cursor - 1) + 1);
    final next =
        '${text.substring(0, lineStart)}$prefix${text.substring(lineStart)}';
    _text.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: cursor + prefix.length),
    );
    _focus.requestFocus();
  }

  Future<void> _openFullDialog() async {
    if (_openingDialog) return;
    _openingDialog = true;
    final draft = _text.text;
    final l10n = context.l10n;
    try {
      List<DocumentSummary> linkable = const [];
      try {
        linkable = widget.controller.repository.listDocuments(trash: false);
      } catch (_) {}
      final result = await showMarkdownEditor(
        context,
        initial: draft,
        title: l10n.textEditorEditTitle,
        linkableDocuments: linkable,
      );
      if (!mounted || widget.controller.isDisposed) return;
      if (result != null) {
        _text.text = result;
        _openingDialog = false;
        _commit();
      } else {
        _openingDialog = false;
        if (!_committed) {
          widget.controller.registerInlineCommitHook(_commit);
        }
        _focus.requestFocus();
      }
    } finally {
      _openingDialog = false;
    }
  }

  TextAlign _mapAlign(TextAlignment align) => switch (align) {
        TextAlignment.left => TextAlign.left,
        TextAlignment.center => TextAlign.center,
        TextAlignment.right => TextAlign.right,
      };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final el = widget.element;
    final scale = math.max(0.25, widget.scale);
    final rawW = el.w * scale;
    final rawH = el.h * scale;
    final width = math.max(120.0, rawW);
    final minHeight = math.max(44.0, rawH);
    final left = widget.canvasOffset.dx + el.x * scale - (width - rawW) * 0.5;
    final top = widget.canvasOffset.dy + el.y * scale;
    final fontSize = (el.fontSize * scale).clamp(11.0, 72.0);
    final rotRad = normalizeElementRotation(el.rotation) * math.pi / 180.0;
    final maxBoxHeight = math.max(minHeight, widget.viewport.height * 0.65);

    // Choose a surface fill that preserves high contrast with the element ink
    // and matches any semantic CardTint surface!
    final inkIsLight = el.color.computeLuminance() > 0.45;
    final darkSurface = widget.controller.paperTone.isDark;
    final boxFill = (el.cardTint != CardTint.none
            ? el.cardTint.fillColor(darkSurface: darkSurface)
            : (inkIsLight
                  ? const Color(0xFF1F2328)
                  : darkSurface
                      ? const Color(0xFFFAF6EE)
                      : widget.controller.paperTone.fillColor))
        .withValues(alpha: 0.96);

    // Position the compact formatting pill right above the text box (or below
    // if near the top edge), always clamped inside the viewport.
    const pillHeight = 40.0;
    final maxPillW = math.max(140.0, widget.viewport.width - 16.0);
    final pillEstW = math.min(320.0, maxPillW);
    final rawPillTop = (top - pillHeight - 8.0) >= 8.0
        ? top - pillHeight - 8.0
        : top + minHeight + 8.0;
    final pillTop = rawPillTop
        .clamp(8.0, math.max(8.0, widget.viewport.height - pillHeight - 8.0))
        .toDouble();
    final pillLeft = (left + width * 0.5 - pillEstW * 0.5)
        .clamp(8.0, math.max(8.0, widget.viewport.width - pillEstW - 8.0))
        .toDouble();

    Widget fmtBtn(String keyId, String label, VoidCallback onTap) {
      return InkWell(
        key: ValueKey('inline-fmt-$keyId'),
        borderRadius: BorderRadius.circular(MeowoRadius.sm),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: scheme.onSurface,
            ),
          ),
        ),
      );
    }

    return Stack(
      clipBehavior: Clip.none,
      children: [
        // Transparent backdrop tap catcher to commit inline edits naturally.
        Positioned.fill(
          child: GestureDetector(
            key: const ValueKey('inline-text-backdrop'),
            behavior: HitTestBehavior.translucent,
            onTap: _commit,
          ),
        ),
        Positioned(
          left: left,
          top: top,
          width: width,
          child: Transform.rotate(
            angle: rotRad,
            alignment: Alignment.topCenter,
            origin: Offset(0, rawH * 0.5),
            child: Material(
              key: const ValueKey('inline-text-editor-box'),
              color: boxFill,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(MeowoRadius.sm),
                side: BorderSide(color: scheme.primary, width: 1.5),
              ),
              elevation: 2,
              shadowColor: scheme.shadow.withValues(alpha: 0.16),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: minHeight,
                  maxHeight: maxBoxHeight,
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  child: TextField(
                    key: const ValueKey('inline-text-field'),
                    controller: _text,
                    focusNode: _focus,
                    maxLines: null,
                    textAlign: _mapAlign(el.align),
                    style: TextStyle(
                      fontSize: fontSize,
                      height: el.lineHeight,
                      color: el.color,
                    ),
                    cursorColor: scheme.primary,
                    decoration: const InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: pillLeft,
          top: pillTop,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxPillW),
            child: Material(
              key: const ValueKey('inline-text-format-pill'),
            color: scheme.surfaceContainerHigh,
            elevation: 3,
            shadowColor: scheme.shadow.withValues(alpha: 0.2),
            shape: StadiumBorder(
              side: BorderSide(color: scheme.outlineVariant),
            ),
            child: SizedBox(
              height: pillHeight,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    fmtBtn('h1', 'H1', () => _prefixLine('# ')),
                    fmtBtn('bold', 'B', () => _wrap('**', '**', 'bold')),
                    fmtBtn('italic', 'I', () => _wrap('*', '*', 'italic')),
                    fmtBtn('task', '☑', () => _prefixLine('- [ ] ')),
                    fmtBtn('math', r'$$', () => _wrap('\$\$\n', '\n\$\$', r'E = mc^2')),
                    SizedBox(
                      height: 18,
                      child: VerticalDivider(
                        width: 10,
                        thickness: 1,
                        color: scheme.outlineVariant,
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('inline-fmt-expand'),
                      icon: const Icon(Icons.open_in_full_rounded, size: 17),
                      tooltip: l10n.inlineEditExpand,
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: _openFullDialog,
                    ),
                    IconButton(
                      key: const ValueKey('inline-fmt-done'),
                      icon: Icon(
                        Icons.check_rounded,
                        size: 18,
                        color: scheme.primary,
                      ),
                      tooltip: l10n.done,
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      padding: EdgeInsets.zero,
                      onPressed: _commit,
                    ),
                  ],
                ),
              ),
            ),
            ),
          ),
        ),
      ],
    );
  }
}
