import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import 'editor_controller.dart';
import 'markdown_dialog.dart';

/// Direct on-canvas OneNote-style inline Markdown & LaTeX note container.
///
/// Features:
/// - Zoom-synchronized, rotation-aware [TextField] with live auto-growing height
/// - OneNote top drag-grip header bar to reposition the container anywhere live
/// - OneNote right-edge resize handle to adjust paragraph column width live
/// - Quiet floating format pill (`H1`, `B`, `I`, `☑`, `$$`, Full Editor, Done)
/// - Chrome vanishes completely on commit so notes blend organically onto paper!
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

  // Live OneNote drag-move and right-edge width-resize deltas in world coords.
  double _liveWorldX = 0;
  double _liveWorldY = 0;
  double _liveWorldW = 0;
  bool _draggingContainer = false;
  bool _resizingWidth = false;

  @override
  void initState() {
    super.initState();
    _syncLiveGeometry(widget.element);
    _text = TextEditingController(text: widget.element.markdown);
    _text.addListener(_onTextChanged);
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

  void _syncLiveGeometry(TextElement el) {
    _liveWorldX = el.x;
    _liveWorldY = el.y;
    _liveWorldW = el.w;
  }

  void _onTextChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant InlineCanvasTextOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.element.id != widget.element.id ||
        oldWidget.controller != widget.controller) {
      final prevController = oldWidget.controller;
      final prevElement = oldWidget.element;
      final prevText = _text.text;
      final prevX = _liveWorldX;
      final prevY = _liveWorldY;
      final prevW = _liveWorldW;
      final prevH = _estimatedWorldHeightFor(prevElement, prevW);
      final shouldCommit = !_committed && !prevController.isDisposed;
      prevController.registerInlineCommitHook(null);
      if (shouldCommit) {
        scheduleMicrotask(() {
          if (prevController.isDisposed) return;
          prevController.commitInlineEditText(
            prevElement.id,
            prevText,
            x: prevX,
            y: prevY,
            width: prevW,
            height: prevH,
          );
        });
      }
      _committed = false;
      _syncLiveGeometry(widget.element);
      _text.text = widget.element.markdown;
      widget.controller.registerInlineCommitHook(_commit);
    } else if (!_draggingContainer &&
        !_resizingWidth &&
        (oldWidget.element.x != widget.element.x ||
            oldWidget.element.y != widget.element.y ||
            oldWidget.element.w != widget.element.w)) {
      _syncLiveGeometry(widget.element);
    }
  }

  @override
  void dispose() {
    _text.removeListener(_onTextChanged);
    if (!_committed) {
      widget.controller.registerInlineCommitHook(null);
    }
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  double _estimatedWorldHeightFor(TextElement el, double worldW) {
    final bounds = Rect.fromLTWH(_liveWorldX, _liveWorldY, worldW, el.h);
    final contentRect = cardTextContentRect(bounds, el.cardTint);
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
    final h = tp.height + 18.0 + padY;
    tp.dispose();
    return math.max(el.h, h);
  }

  double _estimatedWorldHeight() =>
      _estimatedWorldHeightFor(widget.element, _liveWorldW);

  void _commit() {
    if (_committed || _openingDialog) return;
    _committed = true;
    widget.controller.registerInlineCommitHook(null);
    widget.controller.commitInlineEditText(
      widget.element.id,
      _text.text,
      x: _liveWorldX,
      y: _liveWorldY,
      width: _liveWorldW,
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
        linkable = await widget.controller.repository.listDocumentsAsync(
          trash: false,
        );
      } catch (_) {}
      if (!mounted || widget.controller.isDisposed) return;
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
    final isInfinite = widget.controller.meta.isInfinite;
    final scale = math.max(0.25, widget.scale);
    final estWorldH = _estimatedWorldHeight();
    final rawW = _liveWorldW * scale;
    final rawH = estWorldH * scale;
    final width = math.max(140.0, rawW);
    final minHeight = math.max(44.0, rawH);
    const handleBarH = 20.0;
    final showOneNoteChrome = isInfinite && normalizeElementRotation(el.rotation) < 1e-3;
    final left = widget.canvasOffset.dx + _liveWorldX * scale - (width - rawW) * 0.5;
    final top = widget.canvasOffset.dy +
        _liveWorldY * scale -
        (showOneNoteChrome ? handleBarH : 0.0);
    final fontSize = (el.fontSize * scale).clamp(11.0, 72.0);
    final rotRad = normalizeElementRotation(el.rotation) * math.pi / 180.0;
    final maxBoxHeight = math.max(minHeight, widget.viewport.height * 0.65);

    final inkIsLight = el.color.computeLuminance() > 0.45;
    final darkSurface = widget.controller.paperTone.isDark;
    final effectiveSurface = el.cardTint != CardTint.none
        ? el.cardTint.fillColor(darkSurface: darkSurface)
        : (inkIsLight
              ? const Color(0xFF1F2328)
              : darkSurface
                  ? const Color(0xFF1A1B1E)
                  : widget.controller.paperTone.fillColor);
    final surfaceIsDark = effectiveSurface.computeLuminance() < 0.4;
    final editorInkColor = (surfaceIsDark && el.color.computeLuminance() < 0.35)
        ? const Color(0xFFE8E6E1)
        : (!surfaceIsDark && el.color.computeLuminance() > 0.72)
            ? const Color(0xFF2B2A27)
            : el.color;
    final boxFill = (el.cardTint != CardTint.none
            ? el.cardTint.fillColor(darkSurface: darkSurface)
            : (inkIsLight
                  ? const Color(0xFF1F2328)
                  : darkSurface
                      ? const Color(0xFFFAF6EE)
                      : widget.controller.paperTone.fillColor))
        .withValues(alpha: 0.96);
    final effectiveEditorInkColor =
        (boxFill.computeLuminance() < 0.4 && editorInkColor.computeLuminance() < 0.35)
            ? const Color(0xFFE8E6E1)
            : (boxFill.computeLuminance() >= 0.4 && editorInkColor.computeLuminance() > 0.72)
                ? const Color(0xFF2B2A27)
                : editorInkColor;

    const pillHeight = 40.0;
    final maxPillW = math.max(140.0, widget.viewport.width - 16.0);
    final pillEstW = math.min(320.0, maxPillW);
    final rawPillTop = (top - pillHeight - 8.0) >= 8.0
        ? top - pillHeight - 8.0
        : top + minHeight + (showOneNoteChrome ? handleBarH : 0.0) + 8.0;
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
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(
                  color: scheme.primary.withValues(alpha: 0.65),
                  width: 1.2,
                ),
              ),
              elevation: _draggingContainer ? 6 : 2,
              shadowColor: scheme.shadow.withValues(alpha: 0.14),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (showOneNoteChrome)
                    MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: GestureDetector(
                        key: const ValueKey('onenote-container-drag-handle'),
                        behavior: HitTestBehavior.opaque,
                        onPanStart: (_) {
                          setState(() => _draggingContainer = true);
                        },
                        onPanUpdate: (details) {
                          setState(() {
                            _liveWorldX += details.delta.dx / scale;
                            _liveWorldY += details.delta.dy / scale;
                          });
                        },
                        onPanEnd: (_) {
                          setState(() => _draggingContainer = false);
                        },
                        onPanCancel: () {
                          if (_draggingContainer) {
                            setState(() => _draggingContainer = false);
                          }
                        },
                        child: Container(
                          height: handleBarH,
                          color: scheme.surfaceContainerHighest.withValues(
                            alpha: 0.65,
                          ),
                          alignment: Alignment.center,
                          child: Container(
                            width: 28,
                            height: 3.5,
                            decoration: BoxDecoration(
                              color: scheme.onSurfaceVariant.withValues(
                                alpha: 0.45,
                              ),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ),
                    ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minHeight: minHeight,
                            maxHeight: maxBoxHeight,
                          ),
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 6,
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
                                color: effectiveEditorInkColor,
                              ),
                              cursorColor: scheme.primary,
                              decoration:
                                  MeowoSurface.borderlessInputDecoration(
                                    contentPadding: EdgeInsets.zero,
                                  ),
                            ),
                          ),
                        ),
                      ),
                      if (showOneNoteChrome)
                        MouseRegion(
                          cursor: SystemMouseCursors.resizeLeftRight,
                          child: GestureDetector(
                            key: const ValueKey(
                              'onenote-container-resize-handle',
                            ),
                            behavior: HitTestBehavior.opaque,
                            onHorizontalDragStart: (_) {
                              setState(() => _resizingWidth = true);
                            },
                            onHorizontalDragUpdate: (details) {
                              setState(() {
                                _liveWorldW =
                                    (_liveWorldW + details.delta.dx / scale)
                                        .clamp(160.0, 960.0)
                                        .toDouble();
                              });
                            },
                            onHorizontalDragEnd: (_) {
                              setState(() => _resizingWidth = false);
                            },
                            onHorizontalDragCancel: () {
                              if (_resizingWidth) {
                                setState(() => _resizingWidth = false);
                              }
                            },
                            child: Container(
                              width: 12,
                              alignment: Alignment.center,
                              child: Container(
                                width: 2.5,
                                height: 22,
                                decoration: BoxDecoration(
                                  color: scheme.outline.withValues(alpha: 0.45),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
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
              color: MeowoSurface.floatingColor(scheme).withValues(alpha: 0.96),
              elevation: 3,
              shadowColor: scheme.shadow.withValues(alpha: 0.16),
              shape: StadiumBorder(
                side: BorderSide(color: MeowoSurface.dividerColor(scheme)),
              ),
              child: SizedBox(
                height: pillHeight,
                child: MeowoHorizontalFade(
                  fadeColor: MeowoSurface.floatingColor(scheme),
                  leadingWidth: 10,
                  trailingWidth: 12,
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
                          color: MeowoSurface.dividerColor(scheme),
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('inline-fmt-expand'),
                        icon: const Icon(Icons.open_in_full_rounded, size: 17),
                        tooltip: l10n.inlineEditExpand,
                        visualDensity: VisualDensity.compact,
                        style: const ButtonStyle(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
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
                        style: const ButtonStyle(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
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
        ),
      ],
    );
  }
}
