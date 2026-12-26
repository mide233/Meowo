part of 'editor_bars.dart';

class SelectionBar extends StatelessWidget {
  const SelectionBar({super.key, required this.controller, required this.actions});

  final EditorController controller;
  final EditorScreenActions actions;

  Future<void> _openTextStyle(BuildContext context, TextElement element) async {
    if (controller.readOnly || controller.isDisposed) return;
    final pageId = controller.page?.id;
    if (pageId == null) return;
    final result = await showTextStyleDialog(
      context,
      initial: TextStyleSpec(
        fontSize: element.fontSize,
        lineHeight: element.lineHeight,
        color: element.color,
        align: element.align,
        opacity: element.opacity,
      ),
      previewMarkdown: element.markdown,
      previewWidth: element.w,
      previewHeight: element.h,
    );
    if (result == null ||
        !context.mounted ||
        controller.isDisposed ||
        controller.readOnly ||
        controller.page?.id != pageId ||
        controller.page?.elementById(element.id) is! TextElement) {
      return;
    }
    controller.updateTextElementStyle(
      element.id,
      fontSize: result.fontSize,
      lineHeight: result.lineHeight,
      color: result.color,
      align: result.align,
      opacity: result.opacity,
    );
  }

  PopupMenuItem<String> _arrangeItem({
    required String value,
    required String label,
    required IconData icon,
    required bool enabled,
  }) {
    return PopupMenuItem<String>(
      key: ValueKey('selection-arrange-$value'),
      value: value,
      enabled: enabled,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18),
          const SizedBox(width: 8),
          Flexible(child: Text(label)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final single = controller.singleSelectedElement;
    final count = controller.selectedIds.length;
    final canEdit = !controller.readOnly;
    final canAlign = canEdit && count >= 2;
    final canDistribute = canEdit && count >= 3;
    final canReorderLayers = canEdit && count >= 1;
    void onArrange(String value) {
      switch (value) {
        case 'alignLeft':
          controller.alignSelection(SelectionAlign.left);
        case 'alignHorizontalCenter':
          controller.alignSelection(SelectionAlign.centerHorizontal);
        case 'alignRight':
          controller.alignSelection(SelectionAlign.right);
        case 'alignTop':
          controller.alignSelection(SelectionAlign.top);
        case 'alignVerticalCenter':
          controller.alignSelection(SelectionAlign.centerVertical);
        case 'alignBottom':
          controller.alignSelection(SelectionAlign.bottom);
        case 'distributeHorizontal':
          controller.distributeSelection(horizontal: true);
        case 'distributeVertical':
          controller.distributeSelection(horizontal: false);
        case 'bringToFront':
          controller.bringSelectionToFront();
        case 'sendToBack':
          controller.sendSelectionToBack();
      }
    }

    Widget pillDivider() => Container(
      width: 1,
      height: 18,
      margin: const EdgeInsets.symmetric(horizontal: 4),
      color: MeowoSurface.dividerColor(scheme),
    );

    const iconConstraints = BoxConstraints(minWidth: 44, minHeight: 44);
    final barBg = MeowoSurface.floatingColor(scheme).withValues(alpha: 0.96);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Center(
        heightFactor: 1.0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Material(
            key: const ValueKey('selection-bar'),
            color: barBg,
            elevation: 4,
            shadowColor: scheme.shadow.withValues(alpha: 0.16),
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(
                color: MeowoSurface.dividerColor(scheme),
                width: 0.85,
              ),
            ),
            child: MeowoHorizontalFade(
              fadeColor: barBg,
              leadingWidth: 14,
              trailingWidth: 20,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      l10n.selectedCount(count),
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: scheme.onPrimaryContainer,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (single is TextElement || single is ImageElement)
                    IconButton(
                      key: const ValueKey('selection-edit'),
                      tooltip: l10n.edit,
                      constraints: iconConstraints,
                      padding: EdgeInsets.zero,
                      onPressed: canEdit ? actions.onEditSelection : null,
                      icon: const Icon(Icons.edit_outlined, size: 19),
                    ),
                  if (single is TextElement) ...[
                    IconButton(
                      key: const ValueKey('selection-text-style'),
                      tooltip: l10n.textStyle,
                      constraints: iconConstraints,
                      padding: EdgeInsets.zero,
                      onPressed: canEdit
                          ? () => _openTextStyle(context, single)
                          : null,
                      icon: const Icon(Icons.text_format, size: 20),
                    ),
                    IconButton(
                      key: const ValueKey('selection-fit-text'),
                      tooltip: l10n.fitTextBox,
                      constraints: iconConstraints,
                      padding: EdgeInsets.zero,
                      onPressed: canEdit ? actions.onFitTextSelection : null,
                      icon: const Icon(Icons.fit_screen_outlined, size: 19),
                    ),
                  ],
                  if (single is AttachmentElement)
                    IconButton(
                      key: const ValueKey('selection-open-attachment'),
                      tooltip: l10n.attachmentOpen,
                      constraints: iconConstraints,
                      padding: EdgeInsets.zero,
                      onPressed: actions.onOpenSelectionAttachment,
                      icon: const Icon(Icons.open_in_new, size: 19),
                    ),
                  if (controller.hasSelectedStroke && canEdit) ...[
                    MeowoAnchoredMenuButton<Color>(
                      key: const ValueKey('selection-stroke-color'),
                      tooltip: l10n.recolorStrokes,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 168),
                      icon: const Icon(Icons.palette_outlined, size: 19),
                      onSelected: controller.recolorSelectedStrokes,
                      itemBuilder: (context) => [
                        for (final color in [
                          ...AppColors.penPalette.take(6),
                          ...AppColors.highlighterPalette.take(3),
                        ])
                          PopupMenuItem<Color>(
                            value: color,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 18,
                                  height: 18,
                                  decoration: BoxDecoration(
                                    color: color,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: scheme.outline,
                                      width: 1,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(localizedColorName(l10n, color)),
                              ],
                            ),
                          ),
                      ],
                    ),
                    MeowoAnchoredMenuButton<String>(
                      key: const ValueKey('selection-stroke-style'),
                      tooltip: l10n.strokeStyle,
                      padding: EdgeInsets.zero,
                      icon: const Icon(Icons.brush_outlined, size: 19),
                      onSelected: (value) {
                        switch (value) {
                          case 'ballpoint':
                            controller.setSelectedStrokesBrush(BrushKind.ballpoint);
                          case 'fountain':
                            controller.setSelectedStrokesBrush(BrushKind.fountain);
                          case 'brush':
                            controller.setSelectedStrokesBrush(BrushKind.brush);
                          case 'marker':
                            controller.setSelectedStrokesBrush(BrushKind.marker);
                          case 'pencil':
                            controller.setSelectedStrokesBrush(BrushKind.pencil);
                          case 'dashed':
                            controller.setSelectedStrokesBrush(BrushKind.dashed);
                          case 'tape':
                            controller.setSelectedStrokesBrush(BrushKind.tape);
                          case 'w15':
                            controller.setSelectedStrokesWidth(1.5);
                          case 'w25':
                            controller.setSelectedStrokesWidth(2.5);
                          case 'w50':
                            controller.setSelectedStrokesWidth(5.0);
                          case 'w80':
                            controller.setSelectedStrokesWidth(8.0);
                          case 'toShape':
                            controller.convertSelectedStrokesToShapes();
                          case 'saveStamp':
                            unawaited(
                              _promptSaveSelectionAsStamp(context, controller),
                            );
                        }
                      },
                      itemBuilder: (context) => [
                        PopupMenuItem(
                          value: 'ballpoint',
                          child: MeowoMenuRow(
                            icon: _brushKindIcon(BrushKind.ballpoint),
                            label: l10n.brushBallpoint,
                          ),
                        ),
                        PopupMenuItem(
                          value: 'fountain',
                          child: MeowoMenuRow(
                            icon: _brushKindIcon(BrushKind.fountain),
                            label: l10n.brushFountain,
                          ),
                        ),
                        PopupMenuItem(
                          value: 'pencil',
                          child: MeowoMenuRow(
                            icon: _brushKindIcon(BrushKind.pencil),
                            label: l10n.brushPencil,
                          ),
                        ),
                        PopupMenuItem(
                          value: 'dashed',
                          child: MeowoMenuRow(
                            icon: _brushKindIcon(BrushKind.dashed),
                            label: l10n.brushDashed,
                          ),
                        ),
                        PopupMenuItem(
                          value: 'tape',
                          child: MeowoMenuRow(
                            icon: _brushKindIcon(BrushKind.tape),
                            label: l10n.brushTape,
                          ),
                        ),
                        const PopupMenuDivider(),
                        const PopupMenuItem(
                          value: 'w15',
                          child: MeowoMenuRow(
                            icon: Icons.line_weight,
                            label: '1.5 pt',
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'w25',
                          child: MeowoMenuRow(
                            icon: Icons.line_weight,
                            label: '2.5 pt',
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'w50',
                          child: MeowoMenuRow(
                            icon: Icons.line_weight,
                            label: '5.0 pt',
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'w80',
                          child: MeowoMenuRow(
                            icon: Icons.line_weight,
                            label: '8.0 pt',
                          ),
                        ),
                        const PopupMenuDivider(),
                        PopupMenuItem(
                          key: const ValueKey('selection-convert-shape'),
                          value: 'toShape',
                          child: MeowoMenuRow(
                            icon: Icons.auto_fix_high,
                            label: l10n.convertToShape,
                          ),
                        ),
                        PopupMenuItem(
                          key: const ValueKey('selection-save-stamp'),
                          value: 'saveStamp',
                          child: MeowoMenuRow(
                            icon: Icons.auto_awesome_outlined,
                            label: l10n.stampSaveSelection,
                          ),
                        ),
                      ],
                    ),
                  ],
                  pillDivider(),
                  IconButton(
                    tooltip: l10n.copy,
                    constraints: iconConstraints,
                    padding: EdgeInsets.zero,
                    onPressed: controller.copySelection,
                    icon: const Icon(Icons.copy_all_outlined, size: 19),
                  ),
                  if (controller.canPaste && !controller.readOnly)
                    IconButton(
                      tooltip: l10n.paste,
                      constraints: iconConstraints,
                      padding: EdgeInsets.zero,
                      onPressed: controller.pasteClipboard,
                      icon: const Icon(Icons.content_paste_outlined, size: 19),
                    ),
                  IconButton(
                    tooltip: l10n.delete,
                    constraints: iconConstraints,
                    padding: EdgeInsets.zero,
                    onPressed:
                        controller.readOnly ? null : controller.deleteSelection,
                    icon: Icon(
                      Icons.delete_outline,
                      size: 19,
                      color: controller.readOnly ? null : scheme.error,
                    ),
                  ),
                  pillDivider(),
                  if (controller.tool == EditorTool.select)
                    IconButton(
                      tooltip: controller.lassoRectangle
                          ? l10n.selectLasso
                          : l10n.selectRect,
                      constraints: iconConstraints,
                      padding: EdgeInsets.zero,
                      onPressed: actions.onToggleLassoRectangle,
                      icon: Icon(
                        controller.lassoRectangle
                            ? Icons.gesture
                            : Icons.crop_square,
                        size: 19,
                      ),
                    ),
                  MeowoAnchoredMenuButton<String>(
                    key: const ValueKey('selection-arrange'),
                    tooltip: l10n.arrangeSelection,
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.tune, size: 19),
                    onSelected: onArrange,
                    itemBuilder: (context) => [
                      _arrangeItem(
                        value: 'alignLeft',
                        label: l10n.alignLeft,
                        icon: Icons.align_horizontal_left,
                        enabled: canAlign,
                      ),
                      _arrangeItem(
                        value: 'alignHorizontalCenter',
                        label: l10n.alignHorizontalCenter,
                        icon: Icons.align_horizontal_center,
                        enabled: canAlign,
                      ),
                      _arrangeItem(
                        value: 'alignRight',
                        label: l10n.alignRight,
                        icon: Icons.align_horizontal_right,
                        enabled: canAlign,
                      ),
                      _arrangeItem(
                        value: 'alignTop',
                        label: l10n.alignTop,
                        icon: Icons.align_vertical_top,
                        enabled: canAlign,
                      ),
                      _arrangeItem(
                        value: 'alignVerticalCenter',
                        label: l10n.alignVerticalCenter,
                        icon: Icons.align_vertical_center,
                        enabled: canAlign,
                      ),
                      _arrangeItem(
                        value: 'alignBottom',
                        label: l10n.alignBottom,
                        icon: Icons.align_vertical_bottom,
                        enabled: canAlign,
                      ),
                      const PopupMenuDivider(),
                      _arrangeItem(
                        value: 'distributeHorizontal',
                        label: l10n.distributeHorizontally,
                        icon: Icons.horizontal_distribute,
                        enabled: canDistribute,
                      ),
                      _arrangeItem(
                        value: 'distributeVertical',
                        label: l10n.distributeVertically,
                        icon: Icons.vertical_distribute,
                        enabled: canDistribute,
                      ),
                      const PopupMenuDivider(),
                      _arrangeItem(
                        value: 'bringToFront',
                        label: l10n.bringToFront,
                        icon: Icons.flip_to_front,
                        enabled: canReorderLayers,
                      ),
                      _arrangeItem(
                        value: 'sendToBack',
                        label: l10n.sendToBack,
                        icon: Icons.flip_to_back,
                        enabled: canReorderLayers,
                      ),
                    ],
                  ),
                  IconButton(
                    tooltip: l10n.clearSelection,
                    constraints: iconConstraints,
                    padding: EdgeInsets.zero,
                    onPressed: controller.clearSelection,
                    icon: const Icon(Icons.close, size: 18),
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
}

class TextSelectionBar extends StatelessWidget {
  const TextSelectionBar({
    super.key,
    required this.controller,
    required this.onCopy,
    required this.onClear,
    this.onHighlight,
    this.onHighlightColor,
    this.onRemoveHighlight,
    this.onCapture,
  });

  final EditorController controller;
  final VoidCallback onCopy;
  final VoidCallback onClear;
  final VoidCallback? onHighlight;
  final ValueChanged<Color>? onHighlightColor;
  final VoidCallback? onRemoveHighlight;
  final VoidCallback? onCapture;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final preview = controller.selectedText.replaceAll(RegExp(r'\s+'), ' ').trim();
    final canHighlight = controller.selectedTextQuads.isNotEmpty;
    final hasText = preview.isNotEmpty;
    final quickColors = AppColors.highlighterPalette.take(4).toList(growable: false);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680, minHeight: 46),
      child: DecoratedBox(
        decoration: MeowoSurface.floatingGlassDecoration(
          context,
          radius: 24,
          lightAlpha: 0.97,
          darkAlpha: 0.94,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: Material(
            key: const ValueKey('text-selection-bar'),
            type: MaterialType.transparency,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsetsDirectional.only(
                      start: 10,
                      end: 2,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 136),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Text(
                              preview,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        if (!controller.readOnly && onHighlightColor != null)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (var i = 0; i < quickColors.length; i++)
                                Tooltip(
                                  message: l10n.readerHighlightSelection,
                                  child: InkWell(
                                    key: i == 0
                                        ? const ValueKey(
                                            'text-selection-highlight',
                                          )
                                        : ValueKey('text-selection-hl-$i'),
                                    customBorder: const CircleBorder(),
                                    onTap: canHighlight
                                        ? () {
                                            unawaited(
                                              HapticFeedback.selectionClick(),
                                            );
                                            onHighlightColor!(quickColors[i]);
                                          }
                                        : null,
                                    child: Padding(
                                      padding: const EdgeInsets.all(6),
                                      child: Container(
                                        width: 20,
                                        height: 20,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: quickColors[i].withValues(
                                            alpha: canHighlight ? 1.0 : 0.35,
                                          ),
                                          border: Border.all(
                                            color: scheme.onSurface.withValues(
                                              alpha: canHighlight ? 0.25 : 0.12,
                                            ),
                                            width: 1.2,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          )
                        else if (!controller.readOnly && onHighlight != null)
                          IconButton(
                            key: const ValueKey('text-selection-highlight'),
                            tooltip: l10n.readerHighlightSelection,
                            onPressed: canHighlight ? onHighlight : null,
                            icon: const Icon(
                              Icons.border_color_outlined,
                              size: 19,
                            ),
                          ),
                        if (!controller.readOnly &&
                            onRemoveHighlight != null &&
                            controller.selectedTextHasHighlight)
                          IconButton(
                            key: const ValueKey('text-selection-unhighlight'),
                            tooltip: l10n.readerRemoveHighlight,
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              unawaited(HapticFeedback.selectionClick());
                              onRemoveHighlight!();
                            },
                            icon: const Icon(
                              Icons.format_color_reset_outlined,
                              size: 19,
                            ),
                          ),
                        if (!controller.readOnly && onCapture != null) ...[
                          SizedBox(
                            height: 20,
                            child: VerticalDivider(
                              width: 10,
                              thickness: 0.8,
                              color: MeowoSurface.dividerColor(scheme),
                            ),
                          ),
                          IconButton(
                            key: const ValueKey('text-selection-capture'),
                            tooltip: l10n.captureSelection,
                            visualDensity: VisualDensity.compact,
                            onPressed: hasText ? onCapture : null,
                            icon: const Icon(
                              Icons.library_add_outlined,
                              size: 19,
                            ),
                          ),
                        ],
                        IconButton(
                          key: const ValueKey('text-selection-copy'),
                          tooltip: l10n.copy,
                          visualDensity: VisualDensity.compact,
                          onPressed: controller.selectedText.isEmpty
                              ? null
                              : onCopy,
                          icon: const Icon(Icons.copy_all_outlined, size: 19),
                        ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('text-selection-clear'),
                  tooltip: l10n.clearSelection,
                  visualDensity: VisualDensity.compact,
                  onPressed: onClear,
                  icon: const Icon(Icons.close, size: 19),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

