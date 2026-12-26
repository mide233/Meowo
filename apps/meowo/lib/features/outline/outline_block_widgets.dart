import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../ui/anchored_menu.dart';
import '../../ui/home_chrome.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import '../editor/latex_parser.dart';
import '../editor/math_box_painter.dart';
import 'outline_block_model.dart';
import 'outline_code_syntax.dart';
import 'outline_controller.dart';
import 'outline_inline_editor.dart';
import 'outline_table_block.dart';

class OutlineBlockRow extends StatefulWidget {
  const OutlineBlockRow({
    super.key,
    required this.index,
    required this.block,
    required this.orderedNumber,
    required this.controller,
    required this.isFocused,
    required this.isActiveFind,
    required this.onWikiLinkTap,
    required this.onLinkTap,
    required this.onOpenPage,
    required this.onOpenAttachment,
    required this.onCopyFeedback,
    required this.onActiveControllerChanged,
    this.onJumpToBlock,
    this.onOverlayNavigate,
    this.onOverlaySelect,
  });

  final int index;
  final OutlineBlock block;
  final int orderedNumber;
  final OutlineController controller;
  final bool isFocused;
  final bool isActiveFind;
  final ValueChanged<String> onWikiLinkTap;
  final ValueChanged<String> onLinkTap;
  final ValueChanged<String> onOpenPage;
  final void Function(String url, String name, String mime) onOpenAttachment;
  final VoidCallback onCopyFeedback;
  final void Function(
    OutlineTextEditingController? next, {
    OutlineTextEditingController? previous,
  }) onActiveControllerChanged;
  final ValueChanged<String>? onJumpToBlock;
  final ValueChanged<int>? onOverlayNavigate;
  final bool Function()? onOverlaySelect;

  @override
  State<OutlineBlockRow> createState() => _OutlineBlockRowState();
}

class _OutlineBlockRowState extends State<OutlineBlockRow> {
  late final OutlineTextEditingController _textCtrl;
  OutlineTextEditingController? _toggleBodyCtrl;
  FocusNode? _toggleBodyFocus;
  bool _toggleBodyFocused = false;
  late final FocusNode _focusNode;
  final GlobalKey _textFieldKey = GlobalKey();
  int _lastVer = -1;
  int _lastFocusRequestSeq = -1;
  bool _editingMath = false;
  double? _draggingImageWidth;
  bool _resizingImage = false;

  void _onToggleBodyFocusChanged() {
    final fn = _toggleBodyFocus;
    final tc = _toggleBodyCtrl;
    if (fn == null || tc == null) return;
    if (_toggleBodyFocused != fn.hasFocus && mounted) {
      setState(() => _toggleBodyFocused = fn.hasFocus);
    } else {
      _toggleBodyFocused = fn.hasFocus;
    }
    if (fn.hasFocus) {
      widget.onActiveControllerChanged(tc);
    } else {
      widget.onActiveControllerChanged(null, previous: tc);
    }
  }

  OutlineTextEditingController _ensureToggleBodyCtrl() {
    final existing = _toggleBodyCtrl;
    if (existing != null) return existing;
    final created = OutlineTextEditingController(text: widget.block.secondaryText);
    final findQuery =
        widget.controller.findOpen ? widget.controller.findQuery : '';
    created.setFindHighlight(findQuery, isActiveBlock: widget.isActiveFind);
    _toggleBodyCtrl = created;
    _toggleBodyFocus = FocusNode()..addListener(_onToggleBodyFocusChanged);
    return created;
  }

  bool get _isComposing =>
      _textCtrl.value.composing.isValid && !_textCtrl.value.composing.isCollapsed;

  bool get _splitsOnEnter =>
      widget.block.kind != OutlineBlockKind.code &&
      widget.block.kind != OutlineBlockKind.math &&
      widget.block.kind != OutlineBlockKind.callout &&
      widget.block.kind != OutlineBlockKind.blockquote;

  bool get _usesLeadingSentinel =>
      widget.block.isTextual &&
      (widget.index > 0 ||
          widget.block.kind != OutlineBlockKind.paragraph ||
          widget.controller.blocks.length > 1);

  @override
  void initState() {
    super.initState();
    _textCtrl = OutlineTextEditingController(
      useLeadingSentinel: _usesLeadingSentinel,
    );
    _textCtrl.setLogicalText(
      widget.block.text,
      collapsedOffset: widget.block.text.length,
    );
    if (widget.block.kind == OutlineBlockKind.toggle) {
      _ensureToggleBodyCtrl();
    }
    _focusNode = FocusNode(onKeyEvent: _handleKeyEvent);
    _focusNode.addListener(_onFocusChanged);
    _lastVer = widget.controller.bufferVersion;
    final findQuery =
        widget.controller.findOpen ? widget.controller.findQuery : '';
    _textCtrl.setFindHighlight(findQuery, isActiveBlock: widget.isActiveFind);
    final pendingOff = widget.isFocused
        ? widget.controller.consumePendingFocusOffset()
        : -1;
    _scheduleFocusIfNeeded(pendingOffset: pendingOff);
  }

  void _scheduleFocusIfNeeded({int pendingOffset = -1}) {
    if (!widget.isFocused ||
        !widget.block.isTextual ||
        widget.controller.readMode ||
        widget.controller.readOnly) {
      return;
    }
    final seq = widget.controller.focusRequestSeq;
    final needsRequest =
        !_focusNode.hasFocus || _lastFocusRequestSeq != seq || pendingOffset >= 0;
    if (!needsRequest) return;
    _lastFocusRequestSeq = seq;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !widget.isFocused ||
          !widget.block.isTextual ||
          widget.controller.readMode ||
          widget.controller.readOnly) {
        return;
      }
      if (!_focusNode.hasFocus) {
        _focusNode.requestFocus();
      } else if (WidgetsBinding.instance is WidgetsFlutterBinding) {
        unawaited(
          SystemChannels.textInput
              .invokeMethod<void>('TextInput.show')
              .catchError((_) {}),
        );
      }
      if (pendingOffset >= 0 && !_isComposing) {
        _textCtrl.selection = TextSelection.collapsed(
          offset: _textCtrl.toRawOffset(pendingOffset),
        );
      } else if (!_isComposing &&
          _usesLeadingSentinel &&
          (!_textCtrl.selection.isValid ||
              _textCtrl.selection.baseOffset == 0)) {
        _textCtrl.selection = TextSelection.collapsed(
          offset: _textCtrl.text.length,
        );
      }
    });
  }

  @override
  void didUpdateWidget(covariant OutlineBlockRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.block.id != oldWidget.block.id ||
        (!_resizingImage &&
            (widget.block.imagePxWidth != oldWidget.block.imagePxWidth ||
                widget.block.imageWidth != oldWidget.block.imageWidth))) {
      _draggingImageWidth = null;
    }
    if (!widget.block.isTextual && _focusNode.hasFocus) {
      _focusNode.unfocus();
    }
    final pendingOff = widget.isFocused
        ? widget.controller.consumePendingFocusOffset()
        : -1;
    if (widget.block.kind == OutlineBlockKind.math &&
        oldWidget.block.kind != OutlineBlockKind.math &&
        widget.isFocused) {
      _editingMath = true;
    }
    if (widget.block.kind == OutlineBlockKind.toggle) {
      _ensureToggleBodyCtrl();
    }
    if (!_isComposing) {
      _textCtrl.setUseLeadingSentinel(_usesLeadingSentinel);
    }
    if (widget.controller.bufferVersion != _lastVer) {
      _lastVer = widget.controller.bufferVersion;
      if (_textCtrl.logicalText != widget.block.text || _isComposing) {
        final safeOff = pendingOff >= 0
            ? pendingOff.clamp(0, widget.block.text.length)
            : (_textCtrl.selection.isValid
                  ? _textCtrl
                        .toLogicalOffset(_textCtrl.selection.baseOffset)
                        .clamp(0, widget.block.text.length)
                  : widget.block.text.length);
        _textCtrl.setLogicalText(widget.block.text, collapsedOffset: safeOff);
      } else if (pendingOff >= 0) {
        _textCtrl.selection = TextSelection.collapsed(
          offset: _textCtrl.toRawOffset(pendingOff),
        );
      }
      final toggleCtrl = _toggleBodyCtrl;
      if (toggleCtrl != null && toggleCtrl.text != widget.block.secondaryText) {
        final prevOff = toggleCtrl.selection.isValid
            ? toggleCtrl.selection.baseOffset
            : widget.block.secondaryText.length;
        toggleCtrl.value = TextEditingValue(
          text: widget.block.secondaryText,
          selection: TextSelection.collapsed(
            offset: prevOff.clamp(0, widget.block.secondaryText.length),
          ),
        );
      }
    } else if (pendingOff >= 0 &&
        !_isComposing &&
        _textCtrl.logicalText == widget.block.text) {
      _textCtrl.selection = TextSelection.collapsed(
        offset: _textCtrl.toRawOffset(pendingOff),
      );
    }
    final findQuery =
        widget.controller.findOpen ? widget.controller.findQuery : '';
    _textCtrl.setFindHighlight(findQuery, isActiveBlock: widget.isActiveFind);
    _toggleBodyCtrl?.setFindHighlight(
      findQuery,
      isActiveBlock: widget.isActiveFind,
    );
    _scheduleFocusIfNeeded(pendingOffset: pendingOff);
  }

  void _onFocusChanged() {
    if (_focusNode.hasFocus) {
      widget.onActiveControllerChanged(_textCtrl);
      if (widget.controller.focusedBlockId != widget.block.id) {
        widget.controller.focusBlock(widget.block.id);
      }
    } else {
      widget.onActiveControllerChanged(null, previous: _textCtrl);
      if (widget.controller.focusedBlockId == widget.block.id) {
        widget.controller.focusBlock(null);
      }
      if (!widget.controller.readOnly &&
          !widget.controller.readMode &&
          widget.block.kind == OutlineBlockKind.paragraph) {
        widget.controller.commitDividerIfSyntax(widget.index);
      }
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (_isComposing) return KeyEventResult.ignored;
    final ctrl = widget.controller;
    final key = event.logicalKey;
    final shift = HardwareKeyboard.instance.isShiftPressed;
    final cmdOrCtrl = HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;

    if (key == LogicalKeyboardKey.escape &&
        (ctrl.slashTrigger != null || ctrl.wikiTrigger != null)) {
      ctrl.dismissOverlays();
      return KeyEventResult.handled;
    }
    if ((ctrl.slashTrigger != null || ctrl.wikiTrigger != null) &&
        (key == LogicalKeyboardKey.arrowDown ||
            key == LogicalKeyboardKey.arrowUp)) {
      widget.onOverlayNavigate?.call(
        key == LogicalKeyboardKey.arrowDown ? 1 : -1,
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab && widget.block.isList) {
      if (shift) {
        ctrl.outdentBlock(widget.index);
      } else {
        ctrl.indentBlock(widget.index);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.backspace &&
        _textCtrl.selection.isCollapsed &&
        _textCtrl.toLogicalOffset(_textCtrl.selection.baseOffset) == 0 &&
        widget.block.isTextual) {
      ctrl.mergeWithPreviousBlock(widget.index);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter &&
        !shift &&
        !cmdOrCtrl &&
        (ctrl.slashTrigger != null || ctrl.wikiTrigger != null)) {
      final consumed = widget.onOverlaySelect?.call() ?? false;
      if (consumed) return KeyEventResult.handled;
      ctrl.dismissOverlays();
    }
    if (key == LogicalKeyboardKey.enter &&
        !shift &&
        !cmdOrCtrl &&
        widget.block.kind != OutlineBlockKind.code &&
        widget.block.kind != OutlineBlockKind.math &&
        widget.block.kind != OutlineBlockKind.callout &&
        widget.block.kind != OutlineBlockKind.blockquote) {
      final logicalVal = _textCtrl.logicalValue;
      final text = logicalVal.text;
      final sel = logicalVal.selection;
      if (sel.isValid && !sel.isCollapsed) {
        final start = sel.start.clamp(0, text.length);
        final end = sel.end.clamp(start, text.length);
        final collapsed = '${text.substring(0, start)}${text.substring(end)}';
        ctrl.splitBlockAtWithText(widget.index, collapsed, start);
      } else {
        final off = sel.isValid
            ? sel.baseOffset.clamp(0, text.length)
            : text.length;
        ctrl.splitBlockAtWithText(widget.index, text, off);
      }
      return KeyEventResult.handled;
    }
    if (cmdOrCtrl && key == LogicalKeyboardKey.enter) {
      ctrl.insertBlockAfter(widget.index);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    widget.onActiveControllerChanged(null, previous: _textCtrl);
    if (_toggleBodyCtrl != null) {
      widget.onActiveControllerChanged(null, previous: _toggleBodyCtrl);
    }
    _toggleBodyFocus?.removeListener(_onToggleBodyFocusChanged);
    _toggleBodyFocus?.dispose();
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    _textCtrl.dispose();
    _toggleBodyCtrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final readOnly = ctrl.readOnly || ctrl.readMode;
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: EdgeInsets.only(
        top: widget.block.kind.isHeading ? 12 : 2,
        bottom: widget.block.kind.isHeading ? 4 : 2,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!readOnly) _buildGutter(context, scheme),
          Expanded(child: _buildBody(context, readOnly)),
        ],
      ),
    );
  }

  Widget _buildGutter(BuildContext context, ColorScheme scheme) {
    final ctrl = widget.controller;
    final l10n = context.l10n;
    final canTurnInto = widget.block.isTextual;
    return SizedBox(
      width: 54,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          MeowoAnchoredMenuButton<String>(
            padding: EdgeInsets.zero,
            iconSize: MeowoIconSize.xs,
            iconConstraints: const BoxConstraints(minWidth: 30, minHeight: 32),
            tooltip: l10n.outlineBlockActions,
            onSelected: (v) {
              switch (v) {
                case 'add':
                  ctrl.insertBlockAfter(widget.index);
                case 'dup':
                  ctrl.duplicateBlock(widget.index);
                case 'up':
                  if (widget.index > 0) {
                    ctrl.moveBlock(widget.index, widget.index - 1);
                  }
                case 'down':
                  if (widget.index + 1 < ctrl.blocks.length) {
                    ctrl.moveBlock(widget.index, widget.index + 2);
                  }
                case 'del':
                  ctrl.deleteBlock(widget.index);
                case 'p':
                  if (widget.block.kind == OutlineBlockKind.divider) {
                    ctrl.editDividerBlock(widget.index);
                  } else {
                    ctrl.convertBlockKind(
                      widget.index,
                      OutlineBlockKind.paragraph,
                    );
                  }
                case 'h1':
                  ctrl.convertBlockKind(widget.index, OutlineBlockKind.heading1);
                case 'h2':
                  ctrl.convertBlockKind(widget.index, OutlineBlockKind.heading2);
                case 'h3':
                  ctrl.convertBlockKind(widget.index, OutlineBlockKind.heading3);
                case 'bullet':
                  ctrl.convertBlockKind(widget.index, OutlineBlockKind.bulletList);
                case 'todo':
                  ctrl.convertBlockKind(widget.index, OutlineBlockKind.todoList);
                case 'quote':
                  ctrl.convertBlockKind(widget.index, OutlineBlockKind.blockquote);
                case 'callout':
                  ctrl.convertBlockKind(widget.index, OutlineBlockKind.callout);
                case 'toggle':
                  ctrl.convertBlockKind(widget.index, OutlineBlockKind.toggle);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'add',
                child: MeowoMenuRow(
                  icon: Icons.add_rounded,
                  label: l10n.outlineInsertBelow,
                ),
              ),
              PopupMenuItem(
                value: 'dup',
                child: MeowoMenuRow(
                  icon: Icons.content_copy_rounded,
                  label: l10n.outlineDuplicateBlock,
                ),
              ),
              PopupMenuItem(
                value: 'up',
                enabled: widget.index > 0,
                child: MeowoMenuRow(
                  icon: Icons.arrow_upward_rounded,
                  label: l10n.outlineMoveUp,
                ),
              ),
              PopupMenuItem(
                value: 'down',
                enabled: widget.index + 1 < ctrl.blocks.length,
                child: MeowoMenuRow(
                  icon: Icons.arrow_downward_rounded,
                  label: l10n.outlineMoveDown,
                ),
              ),
              if (canTurnInto) ...[
                const PopupMenuDivider(),
                PopupMenuItem(value: 'p', child: MeowoMenuRow(icon: Icons.notes_rounded, label: l10n.outlineTurnInto(l10n.outlineSlashText))),
                PopupMenuItem(value: 'h1', child: MeowoMenuRow(icon: Icons.looks_one_outlined, label: l10n.outlineTurnInto(l10n.outlineSlashH1))),
                PopupMenuItem(value: 'h2', child: MeowoMenuRow(icon: Icons.looks_two_outlined, label: l10n.outlineTurnInto(l10n.outlineSlashH2))),
                PopupMenuItem(value: 'h3', child: MeowoMenuRow(icon: Icons.looks_3_outlined, label: l10n.outlineTurnInto(l10n.outlineSlashH3))),
                PopupMenuItem(value: 'bullet', child: MeowoMenuRow(icon: Icons.format_list_bulleted_rounded, label: l10n.outlineTurnInto(l10n.outlineSlashBulletList))),
                PopupMenuItem(value: 'todo', child: MeowoMenuRow(icon: Icons.check_box_outlined, label: l10n.outlineTurnInto(l10n.outlineSlashChecklist))),
                PopupMenuItem(value: 'quote', child: MeowoMenuRow(icon: Icons.format_quote_rounded, label: l10n.outlineTurnInto(l10n.outlineSlashQuote))),
                PopupMenuItem(value: 'callout', child: MeowoMenuRow(icon: Icons.info_outline_rounded, label: l10n.outlineTurnInto(l10n.outlineSlashNoticeInfo))),
                PopupMenuItem(value: 'toggle', child: MeowoMenuRow(icon: Icons.arrow_right_rounded, label: l10n.outlineTurnInto(l10n.outlineSlashToggle))),
              ] else if (widget.block.kind == OutlineBlockKind.divider) ...[
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: 'p',
                  child: MeowoMenuRow(
                    icon: Icons.notes_rounded,
                    label: l10n.outlineTurnInto(l10n.outlineSlashText),
                  ),
                ),
              ],
              const PopupMenuDivider(),
              PopupMenuItem(
                value: 'del',
                child: MeowoMenuRow(
                  icon: Icons.delete_outline_rounded,
                  label: l10n.outlineDeleteBlock,
                  destructive: true,
                ),
              ),
            ],
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Icon(
                Icons.add_rounded,
                size: MeowoIconSize.xs,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.45),
              ),
            ),
          ),
          ReorderableDragStartListener(
            index: widget.index,
            child: Tooltip(
              message: l10n.outlineDragHandle,
              child: Semantics(
                button: true,
                label: l10n.outlineDragHandle,
                child: SizedBox(
                  width: 24,
                  height: 36,
                  child: Icon(
                    Icons.drag_indicator_rounded,
                    size: MeowoIconSize.xs,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.35),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  TextStyle _textStyleFor(OutlineBlockKind kind, ColorScheme scheme) {
    final base = TextStyle(color: scheme.onSurface, height: 1.55);
    return switch (kind) {
      OutlineBlockKind.heading1 => base.copyWith(fontSize: 25, fontWeight: FontWeight.w700, height: 1.25),
      OutlineBlockKind.heading2 => base.copyWith(fontSize: 21, fontWeight: FontWeight.w700, height: 1.3),
      OutlineBlockKind.heading3 => base.copyWith(fontSize: 18, fontWeight: FontWeight.w600, height: 1.35),
      OutlineBlockKind.heading4 => base.copyWith(fontSize: 16, fontWeight: FontWeight.w600, height: 1.4),
      OutlineBlockKind.heading5 => base.copyWith(fontSize: 14.5, fontWeight: FontWeight.w600, height: 1.45),
      OutlineBlockKind.heading6 => base.copyWith(
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
        height: 1.45,
        color: scheme.onSurfaceVariant,
      ),
      _ => base.copyWith(fontSize: 15.5),
    };
  }

  Widget _buildTextFieldOrDisplay(
    BuildContext context,
    bool readOnly,
    TextStyle style, {
    String placeholder = '',
    bool strike = false,
  }) {
    final effectiveStyle = strike
        ? style.copyWith(
            decoration: TextDecoration.lineThrough,
            color: style.color?.withValues(alpha: 0.55),
          )
        : style;
    if (readOnly || !widget.isFocused) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: readOnly
            ? null
            : () {
                widget.controller.focusBlock(widget.block.id);
              },
        child: OutlineInlineDisplay(
          text: widget.block.text,
          style: effectiveStyle,
          placeholder: readOnly ? '' : placeholder,
          highlightQuery: widget.controller.findOpen
              ? widget.controller.findQuery
              : '',
          isActiveFindBlock: widget.isActiveFind,
          onWikiLinkTap: widget.onWikiLinkTap,
          onLinkTap: widget.onLinkTap,
        ),
      );
    }
    final hintStyle = effectiveStyle.copyWith(
      color: Theme.of(context)
          .colorScheme
          .onSurfaceVariant
          .withValues(alpha: 0.4),
    );
    final useOverlayHint = _usesLeadingSentinel && placeholder.isNotEmpty;
    final field = TextField(
      key: _textFieldKey,
      controller: _textCtrl,
      focusNode: _focusNode,
      maxLines: null,
      style: effectiveStyle,
      keyboardType: TextInputType.multiline,
      decoration: MeowoSurface.borderlessInputDecoration(
        hintText: useOverlayHint ? '' : placeholder,
        hintStyle: hintStyle,
        contentPadding: EdgeInsets.zero,
      ),
      onChanged: (v) {
        final sentinelActive =
            _textCtrl.useLeadingSentinel || _usesLeadingSentinel;
        final liveHadText =
            (widget.index >= 0 && widget.index < widget.controller.blocks.length)
                ? widget.controller.blocks[widget.index].text
                : widget.block.text;
        String logicalText;
        int logicalOffset;
        if (sentinelActive &&
            !v.startsWith(OutlineTextEditingController.leadingSentinel)) {
          final clean = v.replaceAll(
            OutlineTextEditingController.leadingSentinel,
            '',
          );
          final deletedAtStart = _textCtrl.selection.isCollapsed &&
              _textCtrl.selection.baseOffset == 0;
          if (deletedAtStart &&
              ((liveHadText.isEmpty && clean.isEmpty) ||
                  (liveHadText.isNotEmpty &&
                      clean == liveHadText &&
                      !v.contains(
                        OutlineTextEditingController.leadingSentinel,
                      )))) {
            _textCtrl.setLogicalText(liveHadText, collapsedOffset: 0);
            widget.controller.mergeWithPreviousBlock(widget.index);
            return;
          }
          final rawOff = _textCtrl.selection.isValid
              ? _textCtrl.selection.baseOffset
              : v.length;
          logicalOffset = v
              .substring(0, rawOff.clamp(0, v.length))
              .replaceAll(OutlineTextEditingController.leadingSentinel, '')
              .length;
          if (_isComposing) {
            final comp = _textCtrl.value.composing;
            final compStart = v
                .substring(0, comp.start.clamp(0, v.length))
                .replaceAll(OutlineTextEditingController.leadingSentinel, '')
                .length;
            final compEnd = v
                .substring(0, comp.end.clamp(0, v.length))
                .replaceAll(OutlineTextEditingController.leadingSentinel, '')
                .length;
            _textCtrl.setLogicalValue(
              TextEditingValue(
                text: clean,
                selection: TextSelection.collapsed(offset: logicalOffset),
                composing: TextRange(start: compStart, end: compEnd),
              ),
            );
          } else {
            _textCtrl.setUseLeadingSentinel(_usesLeadingSentinel);
            _textCtrl.setLogicalText(clean, collapsedOffset: logicalOffset);
          }
          logicalText = clean;
        } else {
          logicalText = sentinelActive
              ? v.replaceAll(OutlineTextEditingController.leadingSentinel, '')
              : v;
          logicalOffset = _textCtrl.selection.isValid
              ? _textCtrl.toLogicalOffset(_textCtrl.selection.baseOffset)
              : logicalText.length;
          if (!_isComposing) {
            _textCtrl.setUseLeadingSentinel(_usesLeadingSentinel);
          }
        }
        if (!_isComposing &&
            _splitsOnEnter &&
            (logicalText.contains('\n') || logicalText.contains('\r'))) {
          final hasOverlay =
              widget.controller.slashTrigger != null ||
              widget.controller.wikiTrigger != null;
          if (hasOverlay) {
            final cleaned = logicalText.replaceAll(RegExp(r'[\r\n]'), '');
            final cleanedOff = logicalOffset.clamp(0, cleaned.length);
            _textCtrl.setLogicalText(cleaned, collapsedOffset: cleanedOff);
            widget.controller.updateBlockText(
              widget.index,
              cleaned,
              cursorOffset: cleanedOff,
              applyInputRules: false,
            );
            return;
          }
          final normalized =
              logicalText.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
          final newlineCount = '\n'.allMatches(normalized).length;
          if (newlineCount > 1) {
            widget.controller.insertMultilineText(
              widget.index,
              logicalText,
              logicalOffset,
            );
            return;
          }
          final selBase = logicalOffset.clamp(0, logicalText.length);
          int nlIdx = -1;
          if (selBase > 0 &&
              selBase <= logicalText.length &&
              logicalText.codeUnitAt(selBase - 1) == 0x0A) {
            nlIdx = selBase - 1;
          } else {
            nlIdx = logicalText.indexOf('\n');
          }
          final removeStart = (nlIdx > 0 &&
                  logicalText.codeUnitAt(nlIdx - 1) == 0x0D)
              ? nlIdx - 1
              : nlIdx;
          final withoutNl = logicalText.substring(0, removeStart) +
              logicalText.substring(nlIdx + 1);
          widget.controller.splitBlockAtWithText(
            widget.index,
            withoutNl,
            removeStart,
          );
          return;
        }
        widget.controller.updateBlockText(
          widget.index,
          logicalText,
          cursorOffset: logicalOffset,
          applyInputRules: !_isComposing,
        );
      },
    );
    final fieldWithPreview = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(
          alignment: AlignmentDirectional.topStart,
          children: [
            if (useOverlayHint)
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _textCtrl,
                builder: (context, _, _) {
                  if (_textCtrl.logicalText.isNotEmpty) {
                    return const SizedBox.shrink();
                  }
                  return IgnorePointer(child: Text(placeholder, style: hintStyle));
                },
              )
            else
              const SizedBox.shrink(),
            field,
          ],
        ),
        if (widget.block.isTextual)
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _textCtrl,
            builder: (context, _, _) {
              final lv = _textCtrl.logicalValue;
              final offset = lv.selection.isValid ? lv.selection.baseOffset : -1;
              if (offset < 0) return const SizedBox.shrink();
              final expr = activeInlineMathAtCursor(lv.text, offset);
              if (expr == null) return const SizedBox.shrink();
              final diag = parseLatexWithDiagnostics(expr, displayMode: false);
              final scheme = Theme.of(context).colorScheme;
              return Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: MeowoSurface.insetColor(scheme),
                      borderRadius: BorderRadius.circular(MeowoRadius.sm),
                      border: Border.all(
                        color: diag.hasError
                            ? scheme.error.withValues(alpha: 0.45)
                            : scheme.primary.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        MathBoxWidget(
                          latex: expr,
                          fontSize: (effectiveStyle.fontSize ?? 15.5) * 1.05,
                          color: scheme.onSurface,
                          displayMode: false,
                        ),
                        if (diag.hasError)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text(
                              diag.error!.message,
                              style: TextStyle(
                                fontSize: 11,
                                color: scheme.error,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
    return fieldWithPreview;
  }

  Widget _buildBody(BuildContext context, bool readOnly) {
    final b = widget.block;
    final ctrl = widget.controller;
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final textStyle = _textStyleFor(b.kind, scheme);

    switch (b.kind) {
      case OutlineBlockKind.paragraph:
        return _buildTextFieldOrDisplay(
          context,
          readOnly,
          textStyle,
          placeholder: widget.index == 0 ? l10n.outlinePlaceholderRoot : '',
        );

      case OutlineBlockKind.heading1:
      case OutlineBlockKind.heading2:
      case OutlineBlockKind.heading3:
      case OutlineBlockKind.heading4:
      case OutlineBlockKind.heading5:
      case OutlineBlockKind.heading6:
        return _buildTextFieldOrDisplay(
          context,
          readOnly,
          textStyle,
          placeholder: l10n.outlineHeadingPlaceholder(b.kind.headingLevel),
        );

      case OutlineBlockKind.bulletList:
        return Padding(
          padding: EdgeInsets.only(left: b.indent * 22.0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 10, right: 10),
                child: Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: scheme.onSurface.withValues(alpha: 0.72),
                  ),
                ),
              ),
              Expanded(child: _buildTextFieldOrDisplay(context, readOnly, textStyle)),
            ],
          ),
        );

      case OutlineBlockKind.orderedList:
        return Padding(
          padding: EdgeInsets.only(left: b.indent * 22.0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1, right: 8),
                child: Text(
                  formatOrderedListMarker(b, widget.orderedNumber),
                  style: textStyle.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              Expanded(child: _buildTextFieldOrDisplay(context, readOnly, textStyle)),
            ],
          ),
        );

      case OutlineBlockKind.todoList:
        return Padding(
          padding: EdgeInsets.only(left: b.indent * 22.0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(4),
                onTap: readOnly ? null : () => ctrl.toggleTodoBlock(widget.index),
                child: Padding(
                  padding: const EdgeInsets.only(top: 3, right: 8),
                  child: Icon(
                    b.checked
                        ? Icons.check_box_rounded
                        : Icons.check_box_outline_blank_rounded,
                    size: 19,
                    color: b.checked ? scheme.primary : scheme.onSurfaceVariant,
                  ),
                ),
              ),
              Expanded(
                child: _buildTextFieldOrDisplay(
                  context,
                  readOnly,
                  textStyle,
                  strike: b.checked,
                  placeholder: l10n.outlineListHint,
                ),
              ),
            ],
          ),
        );

      case OutlineBlockKind.blockquote:
        final depthPad = ((b.quoteDepth - 1).clamp(0, 4)) * 12.0;
        return Padding(
          padding: EdgeInsetsDirectional.only(start: depthPad),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 4, 8, 4),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: scheme.primary.withValues(alpha: 0.7),
                  width: 3,
                ),
              ),
            ),
            child: _buildTextFieldOrDisplay(
              context,
              readOnly,
              textStyle.copyWith(color: scheme.onSurfaceVariant),
              placeholder: l10n.outlineQuoteHint,
            ),
          ),
        );

      case OutlineBlockKind.callout:
        return _buildCallout(context, readOnly, textStyle);

      case OutlineBlockKind.toggle:
        return _buildToggle(context, readOnly, textStyle);

      case OutlineBlockKind.code:
        return OutlineCodeBlockWidget(
          language: b.language,
          code: b.text,
          readOnly: readOnly,
          bufferVersion: ctrl.bufferVersion,
          findQuery: ctrl.findOpen ? ctrl.findQuery : '',
          isActiveFind: widget.isActiveFind,
          onLanguageChanged: (lang) => ctrl.setCodeLanguage(widget.index, lang),
          onCodeChanged: (code) => ctrl.updateBlockText(
            widget.index,
            code,
            applyInputRules: false,
          ),
          onCopyFeedback: widget.onCopyFeedback,
        );

      case OutlineBlockKind.table:
        final findMatch = ctrl.findOpen &&
                ctrl.findMatches.isNotEmpty &&
                ctrl.findActiveIndex >= 0 &&
                ctrl.findActiveIndex < ctrl.findMatches.length
            ? ctrl.findMatches[ctrl.findActiveIndex]
            : null;
        return OutlineTableBlockWidget(
          block: b,
          readOnly: readOnly,
          bufferVersion: ctrl.bufferVersion,
          findQuery: ctrl.findOpen ? ctrl.findQuery : '',
          activeFindMatch:
              findMatch?.blockIndex == widget.index ? findMatch : null,
          onCellChanged: (r, c, v) => ctrl.updateTableCell(widget.index, r, c, v),
          onAddRow: () => ctrl.addTableRow(widget.index),
          onRemoveRow: (r) => ctrl.removeTableRow(widget.index, r),
          onAddColumn: () => ctrl.addTableColumn(widget.index),
          onRemoveColumn: (c) => ctrl.removeTableColumn(widget.index, c),
          onCycleAlign: (c) => ctrl.cycleTableColumnAlign(widget.index, c),
        );

      case OutlineBlockKind.divider:
        return MouseRegion(
          cursor: readOnly
              ? SystemMouseCursors.basic
              : SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: readOnly ? null : () => ctrl.editDividerBlock(widget.index),
            child: Semantics(
              button: !readOnly,
              label: l10n.outlineSlashDivider,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Divider(
                  height: 1,
                  color: MeowoSurface.dividerColor(scheme),
                ),
              ),
            ),
          ),
        );

      case OutlineBlockKind.math:
        return _buildMathBlock(context, readOnly, scheme);

      case OutlineBlockKind.image:
        return _buildImageBlock(context, readOnly, scheme);

      case OutlineBlockKind.attachment:
        return _buildAttachmentBlock(context, scheme);

      case OutlineBlockKind.toc:
        return _buildInlineToc(context, scheme);

      case OutlineBlockKind.embed:
        return _buildEmbedCard(context, scheme);
    }
  }

  Widget _buildCallout(BuildContext context, bool readOnly, TextStyle style) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final v = widget.block.calloutVariant;
    final (bg, accent, icon) = switch (v) {
      CalloutVariant.info => (
        dark ? const Color(0xFF172536) : const Color(0xFFEFF6FF),
        dark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB),
        Icons.info_outline_rounded,
      ),
      CalloutVariant.tip => (
        dark ? const Color(0xFF152E24) : const Color(0xFFECFDF5),
        dark ? const Color(0xFF34D399) : const Color(0xFF059669),
        Icons.lightbulb_outline_rounded,
      ),
      CalloutVariant.warning => (
        dark ? const Color(0xFF332613) : const Color(0xFFFFFBEB),
        dark ? const Color(0xFFFBBF24) : const Color(0xFFD97706),
        Icons.warning_amber_rounded,
      ),
      CalloutVariant.danger => (
        dark ? const Color(0xFF35191A) : const Color(0xFFFEF2F2),
        dark ? const Color(0xFFF87171) : const Color(0xFFDC2626),
        Icons.error_outline_rounded,
      ),
    };
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: readOnly
                ? null
                : () {
                    const order = CalloutVariant.values;
                    final next = order[(order.indexOf(v) + 1) % order.length];
                    widget.controller.setCalloutVariant(widget.index, next);
                  },
            child: Padding(
              padding: const EdgeInsets.only(top: 2, right: 10),
              child: Icon(icon, size: 19, color: accent),
            ),
          ),
          Expanded(
            child: _buildTextFieldOrDisplay(
              context,
              readOnly,
              style,
              placeholder: context.l10n.outlineNoticeContentHint,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToggle(BuildContext context, bool readOnly, TextStyle style) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final b = widget.block;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: MeowoSurface.blockColor(scheme),
        borderRadius: BorderRadius.circular(MeowoRadius.sm),
        border: MeowoSurface.hairlineBorder(context),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Tooltip(
                message: b.collapsed ? l10n.outlineExpand : l10n.outlineCollapse,
                child: Semantics(
                  button: true,
                  label: b.collapsed
                      ? l10n.outlineExpand
                      : l10n.outlineCollapse,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(MeowoRadius.xs),
                    onTap: () =>
                        widget.controller.toggleCollapseBlock(widget.index),
                    child: SizedBox(
                      width: 36,
                      height: 36,
                      child: AnimatedRotation(
                        turns: b.collapsed ? 0.0 : 0.25,
                        duration: MeowoMotion.reduce(context)
                            ? Duration.zero
                            : MeowoMotion.enterFast,
                        child: Icon(
                          Icons.arrow_right_rounded,
                          size: MeowoIconSize.lg - 2,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: _buildTextFieldOrDisplay(
                  context,
                  readOnly,
                  style.copyWith(fontWeight: FontWeight.w600),
                  placeholder: l10n.outlineToggleTitleHint,
                ),
              ),
            ],
          ),
          MeowoReveal(
            visible: !b.collapsed,
            slideOffset: const Offset(0, -0.06),
            alignment: Alignment.topCenter,
            enterDuration: MeowoMotion.enterFast,
            exitDuration: MeowoMotion.exitFast,
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(30, 4, 6, 6),
              child: (readOnly || !_toggleBodyFocused)
                  ? GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: readOnly
                          ? null
                          : () {
                              _ensureToggleBodyCtrl();
                              setState(() => _toggleBodyFocused = true);
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (mounted) _toggleBodyFocus?.requestFocus();
                              });
                            },
                      child: OutlineInlineDisplay(
                        text: b.secondaryText,
                        style: style,
                        placeholder: readOnly ? '' : l10n.outlineToggleBodyHint,
                        highlightQuery: widget.controller.findOpen
                            ? widget.controller.findQuery
                            : '',
                        isActiveFindBlock: widget.isActiveFind,
                        onWikiLinkTap: widget.onWikiLinkTap,
                        onLinkTap: widget.onLinkTap,
                      ),
                    )
                  : TextField(
                      controller: _ensureToggleBodyCtrl(),
                      focusNode: _toggleBodyFocus,
                      maxLines: null,
                      style: style,
                      decoration: MeowoSurface.borderlessInputDecoration(
                        hintText: l10n.outlineToggleBodyHint,
                        hintStyle: style.copyWith(
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.42),
                        ),
                        contentPadding: EdgeInsets.zero,
                      ),
                      onChanged: (v) =>
                          widget.controller.updateToggleBody(widget.index, v),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMathBlock(
    BuildContext context,
    bool readOnly,
    ColorScheme scheme,
  ) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: MeowoSurface.blockColor(scheme),
        borderRadius: BorderRadius.circular(MeowoRadius.sm),
        border: MeowoSurface.hairlineBorder(context),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            onTap: readOnly
                ? null
                : () => setState(() => _editingMath = !_editingMath),
            child: Center(
              child: ValueListenableBuilder<TextEditingValue>(
                valueListenable: _textCtrl,
                builder: (context, _, _) {
                  final expr = _textCtrl.logicalText.trim();
                  if (expr.isEmpty) {
                    return Text(
                      context.l10n.outlineMathTapToEdit,
                      style: MeowoType.bodyStyle(scheme.onSurfaceVariant),
                    );
                  }
                  return MathBoxWidget(
                    latex: expr,
                    fontSize: 18,
                    color: scheme.onSurface,
                  );
                },
              ),
            ),
          ),
          if (!readOnly && _editingMath) ...[
            const SizedBox(height: 10),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _textCtrl,
              builder: (context, _, _) {
                final expr = _textCtrl.logicalText.trim();
                if (expr.isEmpty) return const SizedBox.shrink();
                final diag = parseLatexWithDiagnostics(expr, displayMode: true);
                if (!diag.hasError) return const SizedBox.shrink();
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    diag.error!.message,
                    style: TextStyle(fontSize: 11.5, color: scheme.error),
                  ),
                );
              },
            ),
            TextField(
              controller: _textCtrl,
              maxLines: null,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                hintText: r'\frac{-b \pm \sqrt{b^2 - 4ac}}{2a}',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(MeowoRadius.sm),
                ),
              ),
              onChanged: (v) => widget.controller.updateBlockText(
                widget.index,
                v.replaceAll(OutlineTextEditingController.leadingSentinel, ''),
                applyInputRules: false,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildImageBlock(
    BuildContext context,
    bool readOnly,
    ColorScheme scheme,
  ) {
    final b = widget.block;
    final ctrl = widget.controller;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final align = switch (b.imageAlign) {
      'left' => Alignment.centerLeft,
      'right' => Alignment.centerRight,
      _ => Alignment.center,
    };

    return LayoutBuilder(
      builder: (context, constraints) {
        final minW = math.min(120.0, constraints.maxWidth);
        final baseW = b.imagePxWidth != null
            ? b.imagePxWidth!.toDouble()
            : constraints.maxWidth * b.imageWidth.maxFraction;
        final maxW = (_draggingImageWidth ?? baseW)
            .clamp(minW, constraints.maxWidth);
        final cacheW = (constraints.maxWidth * dpr).round().clamp(256, 2048);
        Widget imageWidget;
        String? lightboxPath;
        if (b.url.startsWith('meowo-blob://')) {
          final sha = b.url.substring('meowo-blob://'.length);
          final cached = ctrl.cachedBlobFilePath(sha);
          if (cached != null) {
            lightboxPath = cached;
            imageWidget = Image(
              image: ResizeImage.resizeIfNeeded(
                cacheW,
                null,
                FileImage(File(cached)),
              ),
              width: maxW,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  final owned = ctrl.isOwnedBlobFile(sha);
                  ctrl.evictCachedBlob(sha, markFailed: owned);
                  if (!owned) {
                    ctrl.resolveBlobFilePath(sha, forceRetry: true);
                  }
                });
                return const Icon(Icons.broken_image_outlined, size: 42);
              },
            );
          } else if (ctrl.isBlobFileFailed(sha)) {
            imageWidget = const SizedBox(
              height: 140,
              child: Center(
                child: Icon(Icons.broken_image_outlined, size: 42),
              ),
            );
          } else {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              ctrl.resolveBlobFilePath(
                sha,
                mime: b.metaMime,
                fileName: b.metaName,
              );
            });
            imageWidget = const SizedBox(
              height: 140,
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            );
          }
        } else if (b.url.isNotEmpty) {
          lightboxPath = b.url;
          imageWidget = Image(
            image: ResizeImage.resizeIfNeeded(
              cacheW,
              null,
              FileImage(File(b.url)),
            ),
            width: maxW,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) =>
                const Icon(Icons.broken_image_outlined, size: 42),
          );
        } else {
          imageWidget = const SizedBox(
            height: 120,
            child: Center(child: Icon(Icons.image_outlined, size: 42)),
          );
        }

        Widget buildResizeHandle({required bool isLeft}) {
          final sign = isLeft ? -1.0 : 1.0;
          final factor = b.imageAlign == 'center' ? 2.0 : 1.0;
          return Positioned(
            left: isLeft ? 0 : null,
            right: isLeft ? null : 0,
            top: 0,
            bottom: 0,
            child: MouseRegion(
              cursor: SystemMouseCursors.resizeLeftRight,
              child: GestureDetector(
                key: ValueKey(
                  isLeft
                      ? 'outline-image-resize-left-${b.id}'
                      : 'outline-image-resize-right-${b.id}',
                ),
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (_) {
                  setState(() {
                    _resizingImage = true;
                    _draggingImageWidth = maxW;
                  });
                },
                onHorizontalDragUpdate: (details) {
                  final next =
                      ((_draggingImageWidth ?? maxW) +
                              details.delta.dx * sign * factor)
                          .clamp(minW, constraints.maxWidth);
                  setState(() => _draggingImageWidth = next);
                },
                onHorizontalDragEnd: (_) {
                  final committed = (_draggingImageWidth ?? maxW)
                      .clamp(minW, constraints.maxWidth)
                      .round();
                  setState(() {
                    _resizingImage = false;
                    _draggingImageWidth = null;
                  });
                  ctrl.setImageStyle(widget.index, imagePxWidth: committed);
                },
                onHorizontalDragCancel: () {
                  setState(() {
                    _resizingImage = false;
                    _draggingImageWidth = null;
                  });
                },
                child: SizedBox(
                  width: 42,
                  child: Center(
                    child: AnimatedContainer(
                      duration: MeowoMotion.reduce(context)
                          ? Duration.zero
                          : MeowoMotion.enterFast,
                      width: _resizingImage ? 5 : 4,
                      height: _resizingImage ? 48 : 38,
                      decoration: BoxDecoration(
                        color: _resizingImage
                            ? scheme.primary
                            : Colors.black.withValues(alpha: 0.52),
                        borderRadius: BorderRadius.circular(MeowoRadius.pill),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.85),
                          width: 1,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.22),
                            blurRadius: 4,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        final widthPct = constraints.maxWidth > 0
            ? ((maxW / constraints.maxWidth) * 100).round().clamp(1, 100)
            : 100;

        return Align(
          alignment: align,
          child: SizedBox(
            width: maxW,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Stack(
                  alignment: Alignment.center,
                  children: [
                    GestureDetector(
                      onTap: lightboxPath == null
                          ? null
                          : () => _showLightbox(context, lightboxPath!),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(MeowoRadius.sm),
                        child: imageWidget,
                      ),
                    ),
                    if (!readOnly) ...[
                      buildResizeHandle(isLeft: true),
                      buildResizeHandle(isLeft: false),
                    ],
                    if (_resizingImage)
                      Positioned(
                        bottom: 10,
                        child: IgnorePointer(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.72),
                              borderRadius: BorderRadius.circular(
                                MeowoRadius.pill,
                              ),
                            ),
                            child: Text(
                              '${maxW.round()} px · $widthPct%',
                              style: MeowoType.captionStyle(
                                Colors.white,
                                weight: FontWeight.w600,
                                tabularFigures: true,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: readOnly
                          ? Text(
                              b.text,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                color: scheme.onSurfaceVariant,
                              ),
                            )
                          : TextField(
                              controller: _textCtrl,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                color: scheme.onSurfaceVariant,
                              ),
                              decoration: MeowoSurface.borderlessInputDecoration(
                                hintText: context.l10n.outlineImageCaptionHint,
                                contentPadding: EdgeInsets.zero,
                              ),
                              onChanged: (v) => ctrl.setImageStyle(
                                widget.index,
                                caption: v,
                              ),
                            ),
                    ),
                    if (!readOnly)
                      MeowoAnchoredMenuButton<String>(
                        iconSize: MeowoIconSize.xs,
                        tooltip: context.l10n.outlineImageWidth,
                        padding: EdgeInsets.zero,
                        iconConstraints: const BoxConstraints(
                          minWidth: 28,
                          minHeight: 28,
                        ),
                        icon: Icon(
                          Icons.aspect_ratio_rounded,
                          size: MeowoIconSize.xs,
                          color: scheme.onSurfaceVariant,
                        ),
                        onSelected: (v) {
                          if (v == 'compact' || v == 'medium' || v == 'full') {
                            ctrl.setImageStyle(
                              widget.index,
                              width: ImageWidthPreset.parse(v),
                            );
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'compact',
                            child: MeowoMenuRow(
                              icon: Icons.photo_size_select_small_rounded,
                              label: context.l10n.outlineImageWidthCompact,
                            ),
                          ),
                          PopupMenuItem(
                            value: 'medium',
                            child: MeowoMenuRow(
                              icon: Icons.photo_size_select_large_rounded,
                              label: context.l10n.outlineImageWidthMedium,
                            ),
                          ),
                          PopupMenuItem(
                            value: 'full',
                            child: MeowoMenuRow(
                              icon: Icons.photo_size_select_actual_rounded,
                              label: context.l10n.outlineImageWidthFull,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showLightbox(BuildContext context, String filePath) {
    showMeowoDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(16),
        child: Stack(
          children: [
            InteractiveViewer(
              maxScale: 5.0,
              child: Center(
                child: Image.file(
                  File(filePath),
                  cacheWidth: 2048,
                  errorBuilder: (_, _, _) => const Icon(
                    Icons.broken_image_outlined,
                    size: 48,
                    color: Colors.white54,
                  ),
                ),
              ),
            ),
            Positioned(
              right: 8,
              top: 8,
              child: IconButton(
                tooltip: context.l10n.close,
                icon: const Icon(Icons.close_rounded, color: Colors.white),
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAttachmentBlock(BuildContext context, ColorScheme scheme) {
    final b = widget.block;
    final l10n = context.l10n;
    final kb = (b.metaSize / 1024).toStringAsFixed(1);
    return InkWell(
      borderRadius: BorderRadius.circular(MeowoRadius.sm),
      onTap: () => widget.onOpenAttachment(b.url, b.metaName, b.metaMime),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: MeowoSurface.blockColor(scheme),
          borderRadius: BorderRadius.circular(MeowoRadius.sm),
          border: MeowoSurface.hairlineBorder(context),
        ),
        child: Row(
          children: [
            Icon(Icons.attach_file_rounded, color: scheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  OutlineInlineDisplay(
                    text: b.metaName.isEmpty
                        ? l10n.outlineAttachmentDefault
                        : b.metaName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    highlightQuery: widget.controller.findOpen
                        ? widget.controller.findQuery
                        : '',
                    isActiveFindBlock: widget.isActiveFind,
                    style: MeowoType.bodyStyle(
                      scheme.onSurface,
                      weight: FontWeight.w500,
                    ),
                  ),
                  Text(
                    '$kb KB · ${b.metaMime}',
                    style: MeowoType.captionStyle(
                      scheme.onSurfaceVariant,
                      tabularFigures: true,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.open_in_new_rounded,
              size: MeowoIconSize.sm,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInlineToc(BuildContext context, ColorScheme scheme) {
    final l10n = context.l10n;
    final ctrl = widget.controller;
    final editable = !ctrl.readOnly && !ctrl.readMode;
    return ValueListenableBuilder<int>(
      valueListenable: ctrl.headingsNotifier,
      builder: (context, _, _) {
        final headings = ctrl.headings;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: editable
              ? () {
                  final nextIndex = widget.index + 1;
                  if (nextIndex < ctrl.blocks.length &&
                      ctrl.blocks[nextIndex].isTextual) {
                    ctrl.focusBlock(ctrl.blocks[nextIndex].id, offset: 0);
                  } else {
                    ctrl.insertBlockAfter(widget.index);
                  }
                }
              : null,
          child: Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: MeowoSurface.blockColor(scheme),
        borderRadius: BorderRadius.circular(MeowoRadius.sm),
        border: MeowoSurface.hairlineBorder(context),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.toc_rounded, size: MeowoIconSize.xs, color: scheme.primary),
              const SizedBox(width: 6),
              Text(
                l10n.outlineInlineTocTitle,
                style: MeowoType.labelStyle(
                  scheme.onSurfaceVariant,
                  weight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (headings.isEmpty)
            Text(
              l10n.outlineInlineTocEmpty,
              style: MeowoType.captionStyle(scheme.onSurfaceVariant),
            )
          else
            for (final h in headings)
              InkWell(
                onTap: () {
                  if (widget.onJumpToBlock != null) {
                    widget.onJumpToBlock!(h.blockId);
                  } else {
                    widget.controller.focusBlock(h.blockId);
                  }
                },
                child: Padding(
                  padding: EdgeInsetsDirectional.only(
                    start: ((h.level - 1) * 14.0).clamp(0.0, 42.0),
                    top: 3,
                    bottom: 3,
                  ),
                  child: Text(
                    h.text,
                    style: TextStyle(
                      fontSize: MeowoType.label,
                      color: scheme.primary,
                      decoration: TextDecoration.underline,
                      decorationColor: scheme.primary.withValues(alpha: 0.35),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        );
      },
    );
  }

  Widget _buildEmbedCard(BuildContext context, ColorScheme scheme) {
    final b = widget.block;
    final label = b.metaName.isNotEmpty
        ? b.metaName
        : (b.text.isNotEmpty ? b.text : b.url);
    return InkWell(
      borderRadius: BorderRadius.circular(MeowoRadius.sm),
      onTap: () => widget.onOpenPage(b.url),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: MeowoSurface.cardColor(scheme),
          borderRadius: BorderRadius.circular(MeowoRadius.sm),
          border: MeowoSurface.hairlineBorder(context),
        ),
        child: Row(
          children: [
            Icon(Icons.article_outlined, color: scheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: OutlineInlineDisplay(
                text: label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                highlightQuery: widget.controller.findOpen
                    ? widget.controller.findQuery
                    : '',
                isActiveFindBlock: widget.isActiveFind,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}
