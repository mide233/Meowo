import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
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
    required this.zh,
    required this.isFocused,
    required this.isActiveFind,
    required this.onWikiLinkTap,
    required this.onLinkTap,
    required this.onOpenPage,
    required this.onOpenAttachment,
    required this.onCopyFeedback,
    required this.onActiveControllerChanged,
  });

  final int index;
  final OutlineBlock block;
  final int orderedNumber;
  final OutlineController controller;
  final bool zh;
  final bool isFocused;
  final bool isActiveFind;
  final ValueChanged<String> onWikiLinkTap;
  final ValueChanged<String> onLinkTap;
  final ValueChanged<String> onOpenPage;
  final void Function(String url, String name, String mime) onOpenAttachment;
  final VoidCallback onCopyFeedback;
  final ValueChanged<OutlineTextEditingController?> onActiveControllerChanged;

  @override
  State<OutlineBlockRow> createState() => _OutlineBlockRowState();
}

class _OutlineBlockRowState extends State<OutlineBlockRow> {
  late final OutlineTextEditingController _textCtrl;
  late final TextEditingController _toggleBodyCtrl;
  late final FocusNode _focusNode;
  int _lastVer = -1;
  bool _editingMath = false;

  bool get _isComposing =>
      _textCtrl.value.composing.isValid && !_textCtrl.value.composing.isCollapsed;

  bool get _splitsOnEnter =>
      widget.block.kind != OutlineBlockKind.code &&
      widget.block.kind != OutlineBlockKind.math &&
      widget.block.kind != OutlineBlockKind.callout &&
      widget.block.kind != OutlineBlockKind.blockquote;

  @override
  void initState() {
    super.initState();
    _textCtrl = OutlineTextEditingController(text: widget.block.text);
    _toggleBodyCtrl = TextEditingController(text: widget.block.secondaryText);
    _focusNode = FocusNode(onKeyEvent: _handleKeyEvent);
    _focusNode.addListener(_onFocusChanged);
    _lastVer = widget.controller.bufferVersion;
    _textCtrl.setFindHighlight(
      widget.controller.findOpen ? widget.controller.findQuery : '',
      isActiveBlock: widget.isActiveFind,
    );
    final pendingOff = widget.isFocused
        ? widget.controller.consumePendingFocusOffset()
        : -1;
    _scheduleFocusIfNeeded(pendingOffset: pendingOff);
  }

  void _scheduleFocusIfNeeded({int pendingOffset = -1}) {
    if (!widget.isFocused ||
        _focusNode.hasFocus ||
        !widget.block.isTextual ||
        widget.controller.readMode ||
        widget.controller.readOnly) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_focusNode.hasFocus) _focusNode.requestFocus();
      if (pendingOffset >= 0 && !_isComposing) {
        _textCtrl.selection = TextSelection.collapsed(
          offset: pendingOffset.clamp(0, _textCtrl.text.length),
        );
      }
    });
  }

  @override
  void didUpdateWidget(covariant OutlineBlockRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final pendingOff = widget.isFocused
        ? widget.controller.consumePendingFocusOffset()
        : -1;
    if (widget.controller.bufferVersion != _lastVer) {
      _lastVer = widget.controller.bufferVersion;
      if (!_isComposing && _textCtrl.text != widget.block.text) {
        final safeOff = pendingOff >= 0
            ? pendingOff.clamp(0, widget.block.text.length)
            : (_textCtrl.selection.isValid
                  ? _textCtrl.selection.baseOffset.clamp(
                      0,
                      widget.block.text.length,
                    )
                  : widget.block.text.length);
        _textCtrl.value = TextEditingValue(
          text: widget.block.text,
          selection: TextSelection.collapsed(offset: safeOff),
        );
      } else if (pendingOff >= 0 &&
          !_isComposing &&
          _textCtrl.text == widget.block.text) {
        _textCtrl.selection = TextSelection.collapsed(
          offset: pendingOff.clamp(0, _textCtrl.text.length),
        );
      }
      if (_toggleBodyCtrl.text != widget.block.secondaryText) {
        _toggleBodyCtrl.text = widget.block.secondaryText;
      }
    } else if (pendingOff >= 0 &&
        !_isComposing &&
        _textCtrl.text == widget.block.text) {
      _textCtrl.selection = TextSelection.collapsed(
        offset: pendingOff.clamp(0, _textCtrl.text.length),
      );
    }
    _textCtrl.setFindHighlight(
      widget.controller.findOpen ? widget.controller.findQuery : '',
      isActiveBlock: widget.isActiveFind,
    );
    _scheduleFocusIfNeeded(pendingOffset: pendingOff);
  }

  void _onFocusChanged() {
    if (_focusNode.hasFocus) {
      widget.onActiveControllerChanged(_textCtrl);
      widget.controller.focusBlock(widget.block.id);
    } else if (widget.controller.focusedBlockId == widget.block.id) {
      widget.onActiveControllerChanged(null);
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
        _textCtrl.selection.baseOffset == 0 &&
        widget.block.isTextual) {
      ctrl.mergeWithPreviousBlock(widget.index);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter &&
        !shift &&
        !cmdOrCtrl &&
        widget.block.kind != OutlineBlockKind.code &&
        widget.block.kind != OutlineBlockKind.math &&
        widget.block.kind != OutlineBlockKind.callout &&
        widget.block.kind != OutlineBlockKind.blockquote &&
        ctrl.slashTrigger == null &&
        ctrl.wikiTrigger == null) {
      final off = _textCtrl.selection.isValid
          ? _textCtrl.selection.baseOffset
          : _textCtrl.text.length;
      ctrl.splitBlockAt(widget.index, off);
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
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    _textCtrl.dispose();
    _toggleBodyCtrl.dispose();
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
    return SizedBox(
      width: 44,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PopupMenuButton<String>(
            padding: EdgeInsets.zero,
            tooltip: widget.zh ? '块操作' : 'Block actions',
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
                  ctrl.convertBlockKind(widget.index, OutlineBlockKind.paragraph);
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
                child: Text(widget.zh ? '在下方插入块' : 'Insert below'),
              ),
              PopupMenuItem(
                value: 'dup',
                child: Text(widget.zh ? '复制块' : 'Duplicate'),
              ),
              PopupMenuItem(
                value: 'up',
                child: Text(widget.zh ? '上移' : 'Move up'),
              ),
              PopupMenuItem(
                value: 'down',
                child: Text(widget.zh ? '下移' : 'Move down'),
              ),
              const PopupMenuDivider(),
              PopupMenuItem(value: 'p', child: Text(widget.zh ? '转为正文' : 'Turn into Text')),
              PopupMenuItem(value: 'h1', child: Text(widget.zh ? '转为标题 1' : 'Turn into H1')),
              PopupMenuItem(value: 'h2', child: Text(widget.zh ? '转为标题 2' : 'Turn into H2')),
              PopupMenuItem(value: 'h3', child: Text(widget.zh ? '转为标题 3' : 'Turn into H3')),
              PopupMenuItem(value: 'bullet', child: Text(widget.zh ? '转为无序列表' : 'Turn into Bullet')),
              PopupMenuItem(value: 'todo', child: Text(widget.zh ? '转为待办' : 'Turn into Todo')),
              PopupMenuItem(value: 'quote', child: Text(widget.zh ? '转为引用' : 'Turn into Quote')),
              PopupMenuItem(value: 'callout', child: Text(widget.zh ? '转为提示块' : 'Turn into Notice')),
              PopupMenuItem(value: 'toggle', child: Text(widget.zh ? '转为折叠块' : 'Turn into Toggle')),
              const PopupMenuDivider(),
              PopupMenuItem(
                value: 'del',
                child: Text(
                  widget.zh ? '删除块' : 'Delete',
                  style: TextStyle(color: scheme.error),
                ),
              ),
            ],
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Icon(
                Icons.add_rounded,
                size: 16,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.45),
              ),
            ),
          ),
          ReorderableDragStartListener(
            index: widget.index,
            child: Padding(
              padding: const EdgeInsets.only(top: 4, left: 2),
              child: Icon(
                Icons.drag_indicator_rounded,
                size: 16,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.35),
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
                _focusNode.requestFocus();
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
    return TextField(
      controller: _textCtrl,
      focusNode: _focusNode,
      maxLines: null,
      style: effectiveStyle,
      keyboardType: TextInputType.multiline,
      decoration: MeowoSurface.borderlessInputDecoration(
        hintText: placeholder,
        hintStyle: effectiveStyle.copyWith(
          color: Theme.of(context)
              .colorScheme
              .onSurfaceVariant
              .withValues(alpha: 0.4),
        ),
        contentPadding: EdgeInsets.zero,
      ),
      onChanged: (v) {
        if (!_isComposing &&
            _splitsOnEnter &&
            widget.controller.slashTrigger == null &&
            widget.controller.wikiTrigger == null &&
            v.contains('\n')) {
          final selBase = _textCtrl.selection.isValid
              ? _textCtrl.selection.baseOffset
              : v.length;
          int nlIdx = -1;
          if (selBase > 0 &&
              selBase <= v.length &&
              v.codeUnitAt(selBase - 1) == 0x0A) {
            nlIdx = selBase - 1;
          } else {
            nlIdx = v.indexOf('\n');
          }
          final removeStart =
              (nlIdx > 0 && v.codeUnitAt(nlIdx - 1) == 0x0D) ? nlIdx - 1 : nlIdx;
          final withoutNl =
              v.substring(0, removeStart) + v.substring(nlIdx + 1);
          widget.controller.splitBlockAtWithText(
            widget.index,
            withoutNl,
            removeStart,
          );
          return;
        }
        widget.controller.updateBlockText(
          widget.index,
          v,
          cursorOffset: _textCtrl.selection.isValid
              ? _textCtrl.selection.baseOffset
              : v.length,
          applyInputRules: !_isComposing,
        );
      },
    );
  }

  Widget _buildBody(BuildContext context, bool readOnly) {
    final b = widget.block;
    final ctrl = widget.controller;
    final scheme = Theme.of(context).colorScheme;
    final zh = widget.zh;
    final textStyle = _textStyleFor(b.kind, scheme);

    switch (b.kind) {
      case OutlineBlockKind.paragraph:
        return _buildTextFieldOrDisplay(
          context,
          readOnly,
          textStyle,
          placeholder: widget.index == 0
              ? (zh ? '输入 / 插入块，或直接写 Markdown...' : 'Type / for commands or write Markdown...')
              : '',
        );

      case OutlineBlockKind.heading1:
      case OutlineBlockKind.heading2:
      case OutlineBlockKind.heading3:
      case OutlineBlockKind.heading4:
        return _buildTextFieldOrDisplay(
          context,
          readOnly,
          textStyle,
          placeholder: zh ? '标题 ${b.kind.headingLevel}' : 'Heading ${b.kind.headingLevel}',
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
                  '${widget.orderedNumber}.',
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
                  placeholder: zh ? '待办事项' : 'To-do',
                ),
              ),
            ],
          ),
        );

      case OutlineBlockKind.blockquote:
        return Container(
          padding: const EdgeInsets.fromLTRB(14, 4, 8, 4),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: scheme.primary.withValues(alpha: 0.7), width: 3),
            ),
          ),
          child: _buildTextFieldOrDisplay(
            context,
            readOnly,
            textStyle.copyWith(color: scheme.onSurfaceVariant),
            placeholder: zh ? '引用内容...' : 'Quote...',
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
          onLanguageChanged: (lang) => ctrl.setCodeLanguage(widget.index, lang),
          onCodeChanged: (code) => ctrl.updateBlockText(
            widget.index,
            code,
            applyInputRules: false,
          ),
          onCopyFeedback: widget.onCopyFeedback,
        );

      case OutlineBlockKind.table:
        return OutlineTableBlockWidget(
          block: b,
          readOnly: readOnly,
          bufferVersion: ctrl.bufferVersion,
          onCellChanged: (r, c, v) => ctrl.updateTableCell(widget.index, r, c, v),
          onAddRow: () => ctrl.addTableRow(widget.index),
          onRemoveRow: (r) => ctrl.removeTableRow(widget.index, r),
          onAddColumn: () => ctrl.addTableColumn(widget.index),
          onRemoveColumn: (c) => ctrl.removeTableColumn(widget.index, c),
          onCycleAlign: (c) => ctrl.cycleTableColumnAlign(widget.index, c),
        );

      case OutlineBlockKind.divider:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Divider(
            height: 1,
            color: scheme.outlineVariant.withValues(alpha: 0.75),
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
              placeholder: widget.zh ? '输入提示内容...' : 'Notice content...',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToggle(BuildContext context, bool readOnly, TextStyle style) {
    final scheme = Theme.of(context).colorScheme;
    final b = widget.block;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () => widget.controller.toggleCollapseBlock(widget.index),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    b.collapsed
                        ? Icons.arrow_right_rounded
                        : Icons.arrow_drop_down_rounded,
                    size: 22,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              Expanded(
                child: _buildTextFieldOrDisplay(
                  context,
                  readOnly,
                  style.copyWith(fontWeight: FontWeight.w600),
                  placeholder: widget.zh ? '折叠标题...' : 'Toggle heading...',
                ),
              ),
            ],
          ),
          if (!b.collapsed)
            Padding(
              padding: const EdgeInsets.fromLTRB(30, 4, 6, 6),
              child: readOnly
                  ? OutlineInlineDisplay(
                      text: b.secondaryText,
                      style: style,
                      onWikiLinkTap: widget.onWikiLinkTap,
                      onLinkTap: widget.onLinkTap,
                    )
                  : TextField(
                      controller: _toggleBodyCtrl,
                      maxLines: null,
                      style: style,
                      decoration: MeowoSurface.borderlessInputDecoration(
                        hintText: widget.zh ? '展开内容...' : 'Details...',
                        hintStyle: style.copyWith(
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.42),
                        ),
                        contentPadding: EdgeInsets.zero,
                      ),
                      onChanged: (v) =>
                          widget.controller.updateToggleBody(widget.index, v),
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
    final expr = widget.block.text.trim();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            onTap: readOnly
                ? null
                : () => setState(() => _editingMath = !_editingMath),
            child: Center(
              child: expr.isEmpty
                  ? Text(
                      widget.zh ? '点击输入 LaTeX 公式' : 'Tap to edit LaTeX formula',
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    )
                  : MathBoxWidget(
                      latex: expr,
                      fontSize: 18,
                      color: scheme.onSurface,
                    ),
            ),
          ),
          if (!readOnly && _editingMath) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _textCtrl,
              maxLines: null,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                hintText: r'\frac{-b \pm \sqrt{b^2 - 4ac}}{2a}',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onChanged: (v) => widget.controller.updateBlockText(
                widget.index,
                v,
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
    Widget imageWidget;
    if (b.url.startsWith('meowo-blob://')) {
      final sha = b.url.substring('meowo-blob://'.length);
      final cached = ctrl.cachedBlobFilePath(sha);
      if (cached != null) {
        imageWidget = Image(
          image: FileImage(File(cached)),
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined, size: 42),
        );
      } else {
        ctrl.resolveBlobFilePath(sha);
        imageWidget = const SizedBox(
          height: 140,
          child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
        );
      }
    } else if (b.url.isNotEmpty && File(b.url).existsSync()) {
      imageWidget = Image(image: FileImage(File(b.url)), fit: BoxFit.contain);
    } else {
      imageWidget = const SizedBox(
        height: 120,
        child: Center(child: Icon(Icons.image_outlined, size: 42)),
      );
    }

    final align = switch (b.imageAlign) {
      'left' => Alignment.centerLeft,
      'right' => Alignment.centerRight,
      _ => Alignment.center,
    };

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = (constraints.maxWidth * b.imageWidth.maxFraction)
            .clamp(140.0, constraints.maxWidth);
        return Align(
          alignment: align,
          child: SizedBox(
            width: maxW,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GestureDetector(
                  onTap: () {
                    if (b.url.startsWith('meowo-blob://')) {
                      final sha = b.url.substring('meowo-blob://'.length);
                      final p = ctrl.cachedBlobFilePath(sha);
                      if (p != null) _showLightbox(context, p);
                    }
                  },
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: imageWidget,
                  ),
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
                                hintText: widget.zh ? '添加图片说明...' : 'Add caption...',
                                contentPadding: EdgeInsets.zero,
                              ),
                              onChanged: (v) => ctrl.setImageStyle(
                                widget.index,
                                caption: v,
                              ),
                            ),
                    ),
                    if (!readOnly)
                      PopupMenuButton<String>(
                        iconSize: 16,
                        padding: EdgeInsets.zero,
                        icon: Icon(
                          Icons.aspect_ratio_rounded,
                          size: 16,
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
                          PopupMenuItem(value: 'compact', child: Text(widget.zh ? '小 (45%)' : 'Compact (45%)')),
                          PopupMenuItem(value: 'medium', child: Text(widget.zh ? '中 (75%)' : 'Medium (75%)')),
                          PopupMenuItem(value: 'full', child: Text(widget.zh ? '全宽 (100%)' : 'Full (100%)')),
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
              child: Center(child: Image.file(File(filePath))),
            ),
            Positioned(
              right: 8,
              top: 8,
              child: IconButton(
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
    final kb = (b.metaSize / 1024).toStringAsFixed(1);
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => widget.onOpenAttachment(b.url, b.metaName, b.metaMime),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.55)),
        ),
        child: Row(
          children: [
            Icon(Icons.attach_file_rounded, color: scheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    b.metaName.isEmpty ? 'Attachment' : b.metaName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Text(
                    '$kb KB · ${b.metaMime}',
                    style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            Icon(Icons.open_in_new_rounded, size: 17, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }

  Widget _buildInlineToc(BuildContext context, ColorScheme scheme) {
    final headings = widget.controller.headings;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.toc_rounded, size: 16, color: scheme.primary),
              const SizedBox(width: 6),
              Text(
                widget.zh ? '目录' : 'Table of Contents',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (headings.isEmpty)
            Text(
              widget.zh ? '暂无标题' : 'No headings yet.',
              style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
            )
          else
            for (final h in headings)
              InkWell(
                onTap: () => widget.controller.focusBlock(h.blockId),
                child: Padding(
                  padding: EdgeInsets.only(
                    left: ((h.level - 1) * 14.0).clamp(0.0, 42.0),
                    top: 3,
                    bottom: 3,
                  ),
                  child: Text(
                    h.text,
                    style: TextStyle(
                      fontSize: 13,
                      color: scheme.primary,
                      decoration: TextDecoration.underline,
                      decorationColor: scheme.primary.withValues(alpha: 0.35),
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }

  Widget _buildEmbedCard(BuildContext context, ColorScheme scheme) {
    final b = widget.block;
    final label = b.metaName.isNotEmpty
        ? b.metaName
        : (b.text.isNotEmpty ? b.text : b.url);
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => widget.onOpenPage(b.url),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
        ),
        child: Row(
          children: [
            Icon(Icons.article_outlined, color: scheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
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
