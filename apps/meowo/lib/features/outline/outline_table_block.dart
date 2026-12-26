import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import 'outline_block_model.dart';
import 'outline_controller.dart';
import 'outline_inline_editor.dart';

class OutlineTableBlockWidget extends StatelessWidget {
  const OutlineTableBlockWidget({
    super.key,
    required this.block,
    required this.readOnly,
    required this.bufferVersion,
    required this.onCellChanged,
    required this.onAddRow,
    required this.onRemoveRow,
    required this.onAddColumn,
    required this.onRemoveColumn,
    required this.onCycleAlign,
    this.findQuery = '',
    this.activeFindMatch,
  });

  final OutlineBlock block;
  final bool readOnly;
  final int bufferVersion;
  final String findQuery;
  final OutlineFindMatch? activeFindMatch;
  final void Function(int row, int col, String value) onCellChanged;
  final VoidCallback onAddRow;
  final ValueChanged<int> onRemoveRow;
  final VoidCallback onAddColumn;
  final ValueChanged<int> onRemoveColumn;
  final ValueChanged<int> onCycleAlign;

  TextAlign _textAlign(TableColumnAlign a) => switch (a) {
    TableColumnAlign.center => TextAlign.center,
    TableColumnAlign.right => TextAlign.right,
    TableColumnAlign.left => TextAlign.left,
  };

  IconData _alignIcon(TableColumnAlign a) => switch (a) {
    TableColumnAlign.center => Icons.format_align_center_rounded,
    TableColumnAlign.right => Icons.format_align_right_rounded,
    TableColumnAlign.left => Icons.format_align_left_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final rows = block.rows.isEmpty
        ? [
            [l10n.outlineTableColDefault(1), l10n.outlineTableColDefault(2)],
            ['', ''],
          ]
        : block.rows;
    final colCount = rows.first.length;
    final borderColor = MeowoSurface.dividerColor(scheme);
    final query = findQuery.trim().toLowerCase();
    final activeMatch = activeFindMatch;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(MeowoRadius.xs),
              border: Border.all(color: borderColor),
            ),
            clipBehavior: Clip.antiAlias,
            child: Table(
              columnWidths: {
                for (var c = 0; c < colCount; c++) c: const FixedColumnWidth(160),
                if (!readOnly && rows.length > 2)
                  colCount: const FixedColumnWidth(40),
              },
              border: TableBorder(
                horizontalInside: BorderSide(color: borderColor),
                verticalInside: BorderSide(color: borderColor),
              ),
              children: [
                for (var r = 0; r < rows.length; r++)
                  TableRow(
                    decoration: BoxDecoration(
                      color: r == 0 ? MeowoSurface.insetColor(scheme) : null,
                    ),
                    children: [
                      for (var c = 0; c < colCount; c++)
                        _TableCellEditor(
                          key: ValueKey('${block.id}-$r-$c'),
                          bufferVersion: bufferVersion,
                          initialValue: c < rows[r].length ? rows[r][c] : '',
                          findQuery: findQuery,
                          isHeader: r == 0,
                          readOnly: readOnly,
                          isFindMatch: query.isNotEmpty &&
                              (c < rows[r].length
                                  ? rows[r][c].toLowerCase().contains(query)
                                  : false),
                          isActiveFindMatch: activeMatch != null &&
                              activeMatch.field == OutlineFindField.tableCell &&
                              activeMatch.tableRow == r &&
                              activeMatch.tableColumn == c,
                          align: _textAlign(
                            c < block.alignments.length
                                ? block.alignments[c]
                                : TableColumnAlign.left,
                          ),
                          alignIcon: _alignIcon(
                            c < block.alignments.length
                                ? block.alignments[c]
                                : TableColumnAlign.left,
                          ),
                          canRemoveCol: colCount > 1,
                          canRemoveRow: false,
                          onChanged: (v) => onCellChanged(r, c, v),
                          onCycleAlign: () => onCycleAlign(c),
                          onRemoveCol: () => onRemoveColumn(c),
                          onRemoveRow: () => onRemoveRow(r),
                        ),
                      if (!readOnly && rows.length > 2)
                        r > 0
                            ? Center(
                                child: _TableIconAction(
                                  label: l10n.outlineTableRemoveRow,
                                  onTap: () => onRemoveRow(r),
                                  icon: Icons.delete_outline_rounded,
                                  color: scheme.error.withValues(alpha: 0.72),
                                ),
                              )
                            : const SizedBox.shrink(),
                    ],
                  ),
              ],
            ),
          ),
        ),
        if (!readOnly)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  avatar: const Icon(Icons.add_rounded, size: MeowoIconSize.xs - 2),
                  label: Text(
                    l10n.outlineTableAddRow,
                    style: const TextStyle(fontSize: MeowoType.caption),
                  ),
                  onPressed: onAddRow,
                ),
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  avatar: const Icon(Icons.add_rounded, size: MeowoIconSize.xs - 2),
                  label: Text(
                    l10n.outlineTableAddColumn,
                    style: const TextStyle(fontSize: MeowoType.caption),
                  ),
                  onPressed: onAddColumn,
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _TableCellEditor extends StatefulWidget {
  const _TableCellEditor({
    super.key,
    required this.bufferVersion,
    required this.initialValue,
    required this.findQuery,
    required this.isHeader,
    required this.readOnly,
    required this.isFindMatch,
    required this.isActiveFindMatch,
    required this.align,
    required this.alignIcon,
    required this.canRemoveCol,
    required this.canRemoveRow,
    required this.onChanged,
    required this.onCycleAlign,
    required this.onRemoveCol,
    required this.onRemoveRow,
  });

  final int bufferVersion;
  final String initialValue;
  final String findQuery;
  final bool isHeader;
  final bool readOnly;
  final bool isFindMatch;
  final bool isActiveFindMatch;
  final TextAlign align;
  final IconData alignIcon;
  final bool canRemoveCol;
  final bool canRemoveRow;
  final ValueChanged<String> onChanged;
  final VoidCallback onCycleAlign;
  final VoidCallback onRemoveCol;
  final VoidCallback onRemoveRow;

  @override
  State<_TableCellEditor> createState() => _TableCellEditorState();
}

class _TableCellEditorState extends State<_TableCellEditor> {
  late final OutlineTextEditingController _ctrl =
      OutlineTextEditingController(text: widget.initialValue);
  late final FocusNode _focusNode = FocusNode()
    ..addListener(_onFocusChanged);
  bool _focused = false;

  void _onFocusChanged() {
    if (!mounted) return;
    setState(() => _focused = _focusNode.hasFocus);
  }

  @override
  void didUpdateWidget(covariant _TableCellEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.bufferVersion != oldWidget.bufferVersion &&
        _ctrl.text != widget.initialValue) {
      final safeOff = _ctrl.selection.isValid
          ? _ctrl.selection.baseOffset.clamp(0, widget.initialValue.length)
          : widget.initialValue.length;
      _ctrl.value = TextEditingValue(
        text: widget.initialValue,
        selection: TextSelection.collapsed(offset: safeOff),
      );
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = TextStyle(
      fontSize: 13.5,
      fontWeight: widget.isHeader ? FontWeight.w600 : FontWeight.w400,
      color: scheme.onSurface,
    );
    final dark = scheme.brightness == Brightness.dark;
    final highlightColor = widget.isActiveFindMatch
        ? const Color(0xFFF59E0B).withValues(alpha: 0.32)
        : (widget.isFindMatch
            ? (dark ? const Color(0xFF713F12) : const Color(0xFFFDE68A))
                .withValues(alpha: dark ? 0.55 : 0.65)
            : null);
    return Container(
      color: highlightColor,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: (widget.readOnly || !_focused)
                ? GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.readOnly
                        ? null
                        : () {
                            setState(() => _focused = true);
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) _focusNode.requestFocus();
                            });
                          },
                    child: OutlineInlineDisplay(
                      text: widget.readOnly ? widget.initialValue : _ctrl.text,
                      style: style,
                      textAlign: widget.align,
                      allowTableBr: true,
                      highlightQuery: widget.findQuery,
                      isActiveFindBlock: widget.isActiveFindMatch,
                    ),
                  )
                : TextField(
                    controller: _ctrl,
                    focusNode: _focusNode,
                    textAlign: widget.align,
                    style: style,
                    maxLines: null,
                    decoration: MeowoSurface.borderlessInputDecoration(
                      hintText: '',
                      contentPadding: EdgeInsets.zero,
                    ),
                    onChanged: widget.onChanged,
                  ),
          ),
          if (!widget.readOnly && widget.isHeader) ...[
            _TableIconAction(
              label: context.l10n.outlineTableCycleAlign,
              onTap: widget.onCycleAlign,
              icon: widget.alignIcon,
              color: scheme.onSurfaceVariant,
            ),
            if (widget.canRemoveCol)
              _TableIconAction(
                label: context.l10n.outlineTableRemoveColumn,
                onTap: widget.onRemoveCol,
                icon: Icons.close_rounded,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
              ),
          ],
          if (!widget.readOnly && widget.canRemoveRow)
            _TableIconAction(
              label: context.l10n.outlineTableRemoveRow,
              onTap: widget.onRemoveRow,
              icon: Icons.delete_outline_rounded,
              color: scheme.error.withValues(alpha: 0.7),
            ),
        ],
      ),
    );
  }
}


class _TableIconAction extends StatelessWidget {
  const _TableIconAction({
    required this.label,
    required this.onTap,
    required this.icon,
    required this.color,
  });

  final String label;
  final VoidCallback onTap;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 28,
            height: 28,
            child: Icon(icon, size: 15, color: color),
          ),
        ),
      ),
    );
  }
}
