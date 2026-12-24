part of 'editor_bars.dart';

class EditorBottomBar extends StatelessWidget {
  const EditorBottomBar({
    super.key,
    required this.controller,
    required this.actions,
    required this.zoomNotifier,
    this.floatingOverlay = false,
  });

  final EditorController controller;
  final EditorScreenActions actions;
  final ValueNotifier<double> zoomNotifier;
  final bool floatingOverlay;

  Future<void> _openBodyStyle(BuildContext context) async {
    final page = controller.page;
    final body = page?.body;
    if (page == null || body == null || controller.readOnly || controller.isDisposed) {
      return;
    }
    final pageId = page.id;
    final l10n = context.l10n;
    final result = await showTextStyleDialog(
      context,
      title: l10n.bodyTextStyle,
      initial: TextStyleSpec(
        fontSize: body.fontSize,
        lineHeight: body.lineHeight,
        color: body.color,
        align: body.align,
        opacity: body.opacity,
      ),
      previewMarkdown: body.markdown,
      previewWidth: body.w,
      previewHeight: body.h,
    );
    if (result == null ||
        !context.mounted ||
        controller.isDisposed ||
        controller.readOnly ||
        controller.page?.id != pageId ||
        controller.page?.body == null) {
      return;
    }
    controller.updateBodyStyle(
      fontSize: result.fontSize,
      lineHeight: result.lineHeight,
      color: result.color,
      align: result.align,
      opacity: result.opacity,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final infinite = controller.kind == DocumentKind.infinite;
    final activeWidthText = '${controller.activeWidth.toStringAsFixed(1)} pt';
    return LayoutBuilder(
      builder: (context, constraints) {
        final paneWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final wideDock = paneWidth >= 760;

    Widget buildPageMoreMenu() {
      return MeowoAnchoredMenuButton<String>(
        tooltip: l10n.more,
        icon: const Icon(Icons.more_horiz, size: 19),
        padding: EdgeInsets.zero,
        iconConstraints: const BoxConstraints(minWidth: 34, minHeight: 34),
        onSelected: (value) => _handlePageMoreMenuAction(value, actions),
        itemBuilder: (context) => _buildPageMoreMenuItems(context, controller),
      );
    }

    Widget buildToolRow() {
      final reduced = MeowoMotion.reduce(context);
      final showSplitBadges =
          !controller.readOnly &&
          !controller.readerMode &&
          controller.fingerTool != controller.stylusTool;
      final fingerTool = controller.fingerTool;
      final stylusTool = controller.stylusTool;
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.fromLTRB(
          wideDock ? 12 : 8,
          2,
          wideDock ? 12 : 20,
          2,
        ),
        child: ClipRect(
          child: AnimatedSize(
            duration: reduced ? Duration.zero : MeowoMotion.enterFast,
            reverseDuration: reduced ? Duration.zero : MeowoMotion.exitFast,
            curve: MeowoMotion.standard,
            alignment: AlignmentDirectional.centerStart,
            child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListenableBuilder(
                listenable: controller.brushState,
                builder: (context, _) => _PhysicalToolButton(
                  key: const ValueKey('tool-pen'),
                  kind: PhysicalToolKind.pen,
                  label: l10n.toolPen,
                  selected: controller.tool == EditorTool.pen,
                  fingerAssigned: showSplitBadges && fingerTool == EditorTool.pen,
                  stylusAssigned: showSplitBadges && stylusTool == EditorTool.pen,
                  enabled: !controller.readOnly,
                  inkColor: controller.penColor,
                  brushKind: controller.brushState.penBrush,
                  onTap: (inputKind) {
                    final currentForInput = inputKind == null
                        ? controller.tool
                        : controller.effectiveToolForPointer(inputKind);
                    if (currentForInput == EditorTool.pen &&
                        controller.tool == EditorTool.pen) {
                      unawaited(_showQuickBrushSheet(context, controller));
                    } else {
                      controller.setTool(EditorTool.pen, inputKind: inputKind);
                    }
                  },
                ),
              ),
              _PhysicalToolButton(
                key: const ValueKey('tool-highlighter'),
                kind: PhysicalToolKind.highlighter,
                label: l10n.toolHighlighter,
                selected: controller.tool == EditorTool.highlighter,
                fingerAssigned:
                    showSplitBadges && fingerTool == EditorTool.highlighter,
                stylusAssigned:
                    showSplitBadges && stylusTool == EditorTool.highlighter,
                enabled: !controller.readOnly,
                inkColor: controller.highlighterColor,
                onTap: (inputKind) {
                  final currentForInput = inputKind == null
                      ? controller.tool
                      : controller.effectiveToolForPointer(inputKind);
                  if (currentForInput == EditorTool.highlighter &&
                      controller.tool == EditorTool.highlighter) {
                    unawaited(_showQuickBrushSheet(context, controller));
                  } else {
                    controller.setTool(
                      EditorTool.highlighter,
                      inputKind: inputKind,
                    );
                  }
                },
              ),
              _PhysicalToolButton(
                key: const ValueKey('tool-eraser'),
                kind: PhysicalToolKind.eraser,
                label: l10n.toolEraser,
                selected: controller.tool == EditorTool.eraser,
                fingerAssigned:
                    showSplitBadges && fingerTool == EditorTool.eraser,
                stylusAssigned:
                    showSplitBadges && stylusTool == EditorTool.eraser,
                enabled: !controller.readOnly,
                inkColor: scheme.primary,
                onTap: (inputKind) =>
                    controller.setTool(EditorTool.eraser, inputKind: inputKind),
              ),
                      // Put active ink quick colors & brush width right next to
                      // Pen/Highlighter so they are 1-tap reachable on narrow
                      // phones without horizontal scrolling!
                      if ((controller.tool == EditorTool.pen ||
                              controller.tool == EditorTool.highlighter) &&
                          !controller.readOnly) ...[
                        const SizedBox(height: 22, child: VerticalDivider(width: 12)),
                        ..._buildQuickColorDots(
                          controller,
                          l10n,
                          enabled: !controller.readOnly,
                          onTap: controller.setActiveColor,
                        ),
                        Semantics(
                          button: true,
                          enabled: !controller.readOnly,
                          label: l10n.strokeWidth,
                          value: activeWidthText,
                          onTap: controller.readOnly ? null : actions.onPickWidth,
                          child: ExcludeSemantics(
                            child: Tooltip(
                              message: l10n.strokeWidth,
                              excludeFromSemantics: true,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 2),
                                child: Material(
                                  color: MeowoSurface.floatingTileColor(scheme),
                                  borderRadius: BorderRadius.circular(10),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: controller.readOnly
                                        ? null
                                        : actions.onPickWidth,
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        minWidth: 44,
                                        minHeight: 44,
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.line_weight,
                                              size: 15,
                                              color: scheme.onSurfaceVariant,
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              activeWidthText,
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: scheme.onSurface,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 22, child: VerticalDivider(width: 12)),
                      ],
                      _ToolButton(
                        icon: Icons.highlight_alt,
                        label: l10n.toolSelect,
                        selected: controller.tool == EditorTool.select,
                        fingerAssigned:
                            showSplitBadges && fingerTool == EditorTool.select,
                        stylusAssigned:
                            showSplitBadges && stylusTool == EditorTool.select,
                        onTap: (inputKind) => controller.setTool(
                          EditorTool.select,
                          inputKind: inputKind,
                        ),
                      ),
                      _ToolButton(
                        icon: Icons.text_fields,
                        label: l10n.toolTextSelect,
                        selected: controller.tool == EditorTool.textSelect,
                        fingerAssigned: showSplitBadges &&
                            fingerTool == EditorTool.textSelect,
                        stylusAssigned: showSplitBadges &&
                            stylusTool == EditorTool.textSelect,
                        onTap: (inputKind) => controller.setTool(
                          EditorTool.textSelect,
                          inputKind: inputKind,
                        ),
                      ),
                      _ToolButton(
                        icon: Icons.pan_tool_outlined,
                        label: l10n.toolHand,
                        selected: controller.tool == EditorTool.hand,
                        fingerAssigned:
                            showSplitBadges && fingerTool == EditorTool.hand,
                        stylusAssigned:
                            showSplitBadges && stylusTool == EditorTool.hand,
                        onTap: (inputKind) => controller.setTool(
                          EditorTool.hand,
                          inputKind: inputKind,
                        ),
                      ),
                      _ToolButton(
                        icon: Icons.category_outlined,
                        label: l10n.toolShape,
                        selected: controller.tool == EditorTool.shape,
                        fingerAssigned:
                            showSplitBadges && fingerTool == EditorTool.shape,
                        stylusAssigned:
                            showSplitBadges && stylusTool == EditorTool.shape,
                        enabled: !controller.readOnly,
                        onTap: (inputKind) => controller.setTool(
                          EditorTool.shape,
                          inputKind: inputKind,
                        ),
                      ),
                      _ToolButton(
                        key: const ValueKey('tool-laser'),
                        icon: Icons.flare_rounded,
                        label: l10n.toolLaser,
                        selected: controller.tool == EditorTool.laser,
                        fingerAssigned:
                            showSplitBadges && fingerTool == EditorTool.laser,
                        stylusAssigned:
                            showSplitBadges && stylusTool == EditorTool.laser,
                        onTap: (inputKind) => controller.setTool(
                          EditorTool.laser,
                          inputKind: inputKind,
                        ),
                      ),
                      if (!infinite && !controller.readOnly)
                        ListenableBuilder(
                          listenable: controller.brushState,
                          builder: (context, _) => _ToolButton(
                            key: const ValueKey('tool-zoom-window'),
                            icon: Icons.zoom_in_map_outlined,
                            label: l10n.zoomWindow,
                            selected: controller.brushState.zoomWindowOpen,
                            onTap: (_) {
                              final page = controller.page;
                              controller.brushState.toggleZoomWindow(
                                pageSize: page == null
                                    ? null
                                    : Size(page.width, page.height),
                              );
                            },
                          ),
                        ),
                      if (controller.tool == EditorTool.shape ||
                          controller.tool == EditorTool.pen ||
                          controller.tool == EditorTool.highlighter ||
                          controller.tool == EditorTool.eraser ||
                          controller.tool == EditorTool.select)
                        const SizedBox(
                          height: 22,
                          child: VerticalDivider(width: 18),
                        ),
                    if (controller.tool == EditorTool.shape) ...[
                      IconButton(
                        key: const ValueKey('shape-stamps-button'),
                        tooltip: l10n.stampsTitle,
                        onPressed: controller.readOnly
                            ? null
                            : () {
                                if (actions.onOpenStamps != null) {
                                  actions.onOpenStamps!();
                                } else {
                                  unawaited(
                                    showVectorStampTray(context, controller),
                                  );
                                }
                              },
                        icon: const Icon(Icons.auto_awesome_outlined, size: 20),
                      ),
                      ListenableBuilder(
                        listenable: controller.brushState,
                        builder: (context, _) => IconButton(
                          key: const ValueKey('shape-ruler-button'),
                          tooltip: controller.brushState.rulerOpen
                              ? l10n.rulerHide
                              : l10n.toolRuler,
                          color: controller.brushState.rulerOpen
                              ? scheme.primary
                              : null,
                          onPressed: controller.readOnly
                              ? null
                              : () {
                                  if (actions.onToggleRuler != null) {
                                    actions.onToggleRuler!();
                                  } else {
                                    controller.brushState.toggleRuler();
                                  }
                                },
                          icon: const Icon(Icons.straighten_rounded, size: 20),
                        ),
                      ),
                      MeowoAnchoredMenuButton<String>(
                        key: const ValueKey('shape-kind-menu'),
                        tooltip: l10n.shapeKind,
                        padding: EdgeInsets.zero,
                        icon: Icon(_shapeKindIcon(controller.shapeKind), size: 20),
                        onSelected: (value) {
                          switch (value) {
                            case 'line':
                              controller.setShapeKind(ShapeKind.line);
                            case 'arrow':
                              controller.setShapeKind(ShapeKind.arrow);
                            case 'doubleArrow':
                              controller.setShapeKind(ShapeKind.doubleArrow);
                            case 'rectangle':
                              controller.setShapeKind(ShapeKind.rectangle);
                            case 'roundedRect':
                              controller.setShapeKind(ShapeKind.roundedRect);
                            case 'ellipse':
                              controller.setShapeKind(ShapeKind.ellipse);
                            case 'diamond':
                              controller.setShapeKind(ShapeKind.diamond);
                            case 'triangle':
                              controller.setShapeKind(ShapeKind.triangle);
                          }
                        },
                        itemBuilder: (context) => [
                          CheckedPopupMenuItem<String>(
                            key: const ValueKey('shape-kind-line'),
                            value: 'line',
                            checked: controller.shapeKind == ShapeKind.line,
                            child: Text(l10n.shapeLine),
                          ),
                          CheckedPopupMenuItem<String>(
                            key: const ValueKey('shape-kind-arrow'),
                            value: 'arrow',
                            checked: controller.shapeKind == ShapeKind.arrow,
                            child: Text(l10n.shapeArrow),
                          ),
                          CheckedPopupMenuItem<String>(
                            key: const ValueKey('shape-kind-doubleArrow'),
                            value: 'doubleArrow',
                            checked:
                                controller.shapeKind == ShapeKind.doubleArrow,
                            child: Text(l10n.shapeDoubleArrow),
                          ),
                          CheckedPopupMenuItem<String>(
                            key: const ValueKey('shape-kind-rectangle'),
                            value: 'rectangle',
                            checked: controller.shapeKind == ShapeKind.rectangle,
                            child: Text(l10n.shapeRectangle),
                          ),
                          CheckedPopupMenuItem<String>(
                            key: const ValueKey('shape-kind-roundedRect'),
                            value: 'roundedRect',
                            checked:
                                controller.shapeKind == ShapeKind.roundedRect,
                            child: Text(l10n.shapeRoundedRect),
                          ),
                          CheckedPopupMenuItem<String>(
                            key: const ValueKey('shape-kind-ellipse'),
                            value: 'ellipse',
                            checked: controller.shapeKind == ShapeKind.ellipse,
                            child: Text(l10n.shapeEllipse),
                          ),
                          CheckedPopupMenuItem<String>(
                            key: const ValueKey('shape-kind-diamond'),
                            value: 'diamond',
                            checked: controller.shapeKind == ShapeKind.diamond,
                            child: Text(l10n.shapeDiamond),
                          ),
                          CheckedPopupMenuItem<String>(
                            key: const ValueKey('shape-kind-triangle'),
                            value: 'triangle',
                            checked: controller.shapeKind == ShapeKind.triangle,
                            child: Text(l10n.shapeTriangle),
                          ),
                        ],
                      ),
                      Semantics(
                        button: true,
                        enabled: !controller.readOnly,
                        label: l10n.penColor,
                        value: localizedColorName(l10n, controller.penColor),
                        onTap: controller.readOnly ? null : actions.onPickColor,
                        child: ExcludeSemantics(
                          child: Tooltip(
                            message: l10n.penColor,
                            excludeFromSemantics: true,
                            child: InkWell(
                              key: const ValueKey('shape-color-button'),
                              borderRadius: BorderRadius.circular(22),
                              onTap: controller.readOnly ? null : actions.onPickColor,
                              child: SizedBox(
                                width: 44,
                                height: 44,
                                child: Center(
                                  child: Container(
                                    width: 26,
                                    height: 26,
                                    decoration: BoxDecoration(
                                      color: controller.penColor,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: scheme.outline,
                                        width: 1.4,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      ..._buildQuickColorDots(
                        controller,
                        l10n,
                        enabled: !controller.readOnly,
                        onTap: controller.setActiveColor,
                      ),
                      Semantics(
                        button: true,
                        enabled: !controller.readOnly,
                        label: l10n.strokeWidth,
                        value: activeWidthText,
                        onTap: controller.readOnly ? null : actions.onPickWidth,
                        child: ExcludeSemantics(
                          child: Tooltip(
                            message: l10n.strokeWidth,
                            excludeFromSemantics: true,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 44),
                              child: TextButton.icon(
                                key: const ValueKey('shape-width-button'),
                                onPressed: controller.readOnly ? null : actions.onPickWidth,
                                icon: const Icon(Icons.line_weight, size: 17),
                                label: Text(activeWidthText),
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  minimumSize: const Size(0, 44),
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (controller.tool == EditorTool.pen ||
                        controller.tool == EditorTool.highlighter) ...[
                      if (controller.tool == EditorTool.pen)
                        ListenableBuilder(
                          listenable: controller.brushState,
                          builder: (context, _) {
                            final currentBrush = controller.brushState.penBrush;
                            return MeowoAnchoredMenuButton<BrushKind>(
                              key: const ValueKey('pen-brush-kind'),
                              tooltip: l10n.brushKind,
                              padding: EdgeInsets.zero,
                              icon: Icon(_brushKindIcon(currentBrush), size: 20),
                              onSelected: controller.brushState.setPenBrush,
                              itemBuilder: (context) => [
                                CheckedPopupMenuItem(
                                  key: const ValueKey('brush-kind-ballpoint'),
                                  value: BrushKind.ballpoint,
                                  checked: currentBrush == BrushKind.ballpoint,
                                  child: Text(l10n.brushBallpoint),
                                ),
                                CheckedPopupMenuItem(
                                  key: const ValueKey('brush-kind-fountain'),
                                  value: BrushKind.fountain,
                                  checked: currentBrush == BrushKind.fountain,
                                  child: Text(l10n.brushFountain),
                                ),
                                CheckedPopupMenuItem(
                                  key: const ValueKey('brush-kind-brush'),
                                  value: BrushKind.brush,
                                  checked: currentBrush == BrushKind.brush,
                                  child: Text(l10n.brushCalligraphy),
                                ),
                                CheckedPopupMenuItem(
                                  key: const ValueKey('brush-kind-marker'),
                                  value: BrushKind.marker,
                                  checked: currentBrush == BrushKind.marker,
                                  child: Text(l10n.brushMarker),
                                ),
                                CheckedPopupMenuItem(
                                  key: const ValueKey('brush-kind-pencil'),
                                  value: BrushKind.pencil,
                                  checked: currentBrush == BrushKind.pencil,
                                  child: Text(l10n.brushPencil),
                                ),
                                CheckedPopupMenuItem(
                                  key: const ValueKey('brush-kind-dashed'),
                                  value: BrushKind.dashed,
                                  checked: currentBrush == BrushKind.dashed,
                                  child: Text(l10n.brushDashed),
                                ),
                                CheckedPopupMenuItem(
                                  key: const ValueKey('brush-kind-tape'),
                                  value: BrushKind.tape,
                                  checked: currentBrush == BrushKind.tape,
                                  child: Text(l10n.brushTape),
                                ),
                              ],
                            );
                          },
                        ),
                      Semantics(
                        button: true,
                        enabled: !controller.readOnly,
                        label: l10n.penColor,
                        value: localizedColorName(l10n, controller.activeColor),
                        onTap: controller.readOnly ? null : actions.onPickColor,
                        child: ExcludeSemantics(
                          child: Tooltip(
                            message: l10n.penColor,
                            excludeFromSemantics: true,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(22),
                              onTap: controller.readOnly ? null : actions.onPickColor,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minWidth: 44,
                                  minHeight: 44,
                                ),
                                child: Center(
                                  child: Container(
                                    width: 26,
                                    height: 26,
                                    decoration: BoxDecoration(
                                      color: controller.activeColor,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: scheme.outline,
                                        width: 1.4,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (controller.readOnly) ...[
                        ..._buildQuickColorDots(
                          controller,
                          l10n,
                          enabled: false,
                          onTap: (_) {},
                        ),
                        Semantics(
                          button: true,
                          enabled: false,
                          label: l10n.strokeWidth,
                          value: activeWidthText,
                          child: ExcludeSemantics(
                            child: Tooltip(
                              message: l10n.strokeWidth,
                              excludeFromSemantics: true,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(minHeight: 44),
                                child: TextButton.icon(
                                  onPressed: null,
                                  icon: const Icon(Icons.line_weight, size: 17),
                                  label: Text(activeWidthText),
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    minimumSize: const Size(0, 44),
                                    padding: const EdgeInsets.symmetric(horizontal: 8),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                      IconButton(
                        tooltip: l10n.pressureCurve,
                        visualDensity: VisualDensity.compact,
                        onPressed: controller.readOnly ? null : actions.onPickPressureCurve,
                        icon: const Icon(Icons.show_chart, size: 20),
                      ),
                    ],
                    if (controller.tool == EditorTool.eraser)
                      MeowoAnchoredMenuButton<String>(
                        key: const ValueKey('eraser-options-menu'),
                        tooltip: l10n.toolEraser,
                        icon: const Icon(Icons.tune, size: 20),
                        padding: EdgeInsets.zero,
                        onSelected: (value) {
                          switch (value) {
                            case 'pixel':
                              controller.setEraserMode(EraserMode.pixel);
                            case 'stroke':
                              controller.setEraserMode(EraserMode.stroke);
                            case 'layer':
                              controller.setEraseAllLayers(false);
                            case 'all':
                              controller.setEraseAllLayers(true);
                            case 'highlighterOnly':
                              controller.setEraserHighlighterOnly(
                                !controller.eraserHighlighterOnly,
                              );
                            case 'sizeSmall':
                              controller.setEraserRadius(8.0);
                            case 'sizeMedium':
                              controller.setEraserRadius(14.0);
                            case 'sizeLarge':
                              controller.setEraserRadius(24.0);
                          }
                        },
                        itemBuilder: (context) => [
                          CheckedPopupMenuItem(
                            value: 'pixel',
                            checked: controller.eraserMode == EraserMode.pixel,
                            child: Text(l10n.eraserPixel),
                          ),
                          CheckedPopupMenuItem(
                            value: 'stroke',
                            checked: controller.eraserMode == EraserMode.stroke,
                            child: Text(l10n.eraserStroke),
                          ),
                          CheckedPopupMenuItem(
                            key: const ValueKey('eraser-highlighter-only'),
                            value: 'highlighterOnly',
                            checked: controller.eraserHighlighterOnly,
                            child: Text(l10n.eraserHighlighterOnly),
                          ),
                          const PopupMenuDivider(),
                          CheckedPopupMenuItem(
                            key: const ValueKey('eraser-size-small'),
                            value: 'sizeSmall',
                            checked: controller.eraserRadius <= 10.0,
                            child: Text(l10n.eraserSizeSmall),
                          ),
                          CheckedPopupMenuItem(
                            key: const ValueKey('eraser-size-medium'),
                            value: 'sizeMedium',
                            checked:
                                controller.eraserRadius > 10.0 &&
                                controller.eraserRadius <= 18.0,
                            child: Text(l10n.eraserSizeMedium),
                          ),
                          CheckedPopupMenuItem(
                            key: const ValueKey('eraser-size-large'),
                            value: 'sizeLarge',
                            checked: controller.eraserRadius > 18.0,
                            child: Text(l10n.eraserSizeLarge),
                          ),
                          const PopupMenuDivider(),
                          CheckedPopupMenuItem(
                            value: 'layer',
                            checked: !controller.eraseAllLayers,
                            child: Text(l10n.eraserScopeLayer),
                          ),
                          CheckedPopupMenuItem(
                            value: 'all',
                            checked: controller.eraseAllLayers,
                            child: Text(l10n.eraserScopeAll),
                          ),
                        ],
                      ),
                    if (controller.tool == EditorTool.select) ...[
                      Tooltip(
                        message: controller.lassoRectangle ? l10n.selectLasso : l10n.selectRect,
                        child: SizedBox(
                          width: 44,
                          height: 44,
                          child: IconButton(
                            padding: EdgeInsets.zero,
                            onPressed: actions.onToggleLassoRectangle,
                            icon: Icon(
                              controller.lassoRectangle ? Icons.gesture : Icons.crop_square,
                              size: 20,
                            ),
                          ),
                        ),
                      ),
                      Semantics(
                        button: true,
                        enabled: true,
                        toggled: controller.additiveSelection,
                        selected: controller.additiveSelection,
                        label: l10n.additiveSelection,
                        child: Tooltip(
                          message: l10n.additiveSelection,
                          excludeFromSemantics: true,
                          child: SizedBox(
                            width: 44,
                            height: 44,
                            child: IconButton(
                              key: const ValueKey('selection-additive'),
                              padding: EdgeInsets.zero,
                              isSelected: controller.additiveSelection,
                              style: IconButton.styleFrom(
                                backgroundColor: controller.additiveSelection
                                    ? scheme.secondaryContainer
                                    : null,
                              ),
                              onPressed: () => controller.setAdditiveSelection(
                                !controller.additiveSelection,
                              ),
                              icon: const Icon(Icons.library_add_check_outlined, size: 20),
                            ),
                          ),
                        ),
                      ),
                      Semantics(
                        button: true,
                        enabled: true,
                        label: l10n.selectAll,
                        child: Tooltip(
                          message: l10n.selectAll,
                          excludeFromSemantics: true,
                          child: SizedBox(
                            width: 44,
                            height: 44,
                            child: IconButton(
                              key: const ValueKey('select-all'),
                              padding: EdgeInsets.zero,
                              onPressed: controller.selectAll,
                              icon: const Icon(Icons.select_all, size: 20),
                            ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 22, child: VerticalDivider(width: 18)),
                    MeowoAnchoredMenuButton<String>(
                      tooltip: l10n.insertMenu,
                      onSelected: (value) {
                        switch (value) {
                          case 'text':
                            actions.onInsertText();
                          case 'image':
                            actions.onInsertImage();
                          case 'attachment':
                            actions.onInsertAttachment();
                          case 'stamps':
                            if (actions.onOpenStamps != null) {
                              actions.onOpenStamps!();
                            } else {
                              unawaited(showVectorStampTray(context, controller));
                            }
                          case 'ruler':
                            if (actions.onToggleRuler != null) {
                              actions.onToggleRuler!();
                            } else {
                              controller.brushState.toggleRuler();
                            }
                          case 'body':
                            actions.onInsertBody();
                          case 'bodyStyle':
                            unawaited(_openBodyStyle(context));
                        }
                      },
                      itemBuilder: (context) => [
                        PopupMenuItem(
                          value: 'text',
                          enabled: !controller.readOnly,
                          child: MeowoMenuRow(
                            icon: Icons.title,
                            label: l10n.insertText,
                          ),
                        ),
                        PopupMenuItem(
                          value: 'image',
                          enabled: !controller.readOnly,
                          child: MeowoMenuRow(
                            icon: Icons.image_outlined,
                            label: l10n.insertImage,
                          ),
                        ),
                        PopupMenuItem(
                          value: 'attachment',
                          enabled: !controller.readOnly,
                          child: MeowoMenuRow(
                            icon: Icons.attach_file,
                            label: l10n.insertAttachment,
                          ),
                        ),
                        PopupMenuItem(
                          key: const ValueKey('insert-stamps'),
                          value: 'stamps',
                          enabled: !controller.readOnly,
                          child: MeowoMenuRow(
                            icon: Icons.auto_awesome_outlined,
                            label: l10n.stampsTitle,
                          ),
                        ),
                        PopupMenuItem(
                          key: const ValueKey('insert-ruler'),
                          value: 'ruler',
                          enabled: !controller.readOnly,
                          child: MeowoMenuRow(
                            icon: Icons.straighten_rounded,
                            label: controller.brushState.rulerOpen
                                ? l10n.rulerHide
                                : l10n.toolRuler,
                            selected: controller.brushState.rulerOpen,
                          ),
                        ),
                        PopupMenuItem(
                          value: 'body',
                          enabled:
                              !controller.readOnly &&
                              !infinite &&
                              !controller.isBookSourcePage,
                          child: MeowoMenuRow(
                            icon: Icons.notes,
                            label: l10n.insertBody,
                          ),
                        ),
                        PopupMenuItem(
                          value: 'bodyStyle',
                          key: const ValueKey('insert-body-style'),
                          enabled:
                              !controller.readOnly &&
                              !infinite &&
                              !controller.isBookSourcePage &&
                              controller.page?.body != null,
                          child: MeowoMenuRow(
                            icon: Icons.format_size,
                            label: l10n.bodyTextStyle,
                          ),
                        ),
                      ],
                      child: Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(8, 8, 12, 8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.add, size: 20),
                            const SizedBox(width: 4),
                            Text(l10n.insertMenu, style: const TextStyle(fontSize: 12)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            );
    }

    Widget buildSculpturalDock() {
      // RepaintBoundary-isolated sculpted floating dock (NO per-frame resizing
      // BackdropFilter blur) so width morphing runs at locked 144Hz without GPU
      // texture re-allocation stutter. Concentric corner geometry: 22 = 18 + 4.
      final isLight = Theme.of(context).brightness == Brightness.light;
      final dockBg = MeowoSurface.floatingColor(scheme).withValues(
        alpha: isLight ? 0.96 : 0.95,
      );
      return RepaintBoundary(
        child: Container(
          key: const ValueKey('editor-floating-dock'),
          decoration: BoxDecoration(
            color: dockBg,
            borderRadius: BorderRadius.circular(22),
            border: MeowoSurface.hairlineBorder(context),
            boxShadow: MeowoSurface.elevatedShadows(context, floating: true),
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            type: MaterialType.transparency,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 58),
              child: MeowoHorizontalFade(
                fadeColor: dockBg,
                leadingWidth: 16,
                trailingWidth: 28,
                child: buildToolRow(),
              ),
            ),
          ),
        ),
      );
    }

    if (floatingOverlay) {
      if (wideDock) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            child: Center(child: buildSculpturalDock()),
          ),
        );
      }
      return Material(
        color: scheme.surface,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Divider(height: 1),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 58),
                child: MeowoHorizontalFade(
                  fadeColor: scheme.surface,
                  leadingWidth: 16,
                  trailingWidth: 28,
                  child: buildToolRow(),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Material(
      color: wideDock && !infinite ? scheme.surfaceContainerLow : scheme.surface,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!wideDock || infinite) const Divider(height: 1),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 38),
              child: Builder(
                builder: (context) {
                  final narrowPageBar = paneWidth < 520;
                  return Row(
                    children: [
                      const SizedBox(width: 4),
                      if (infinite) ...[
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _buildCompactEditorIcon(
                                  tooltip: l10n.infiniteResetOrigin,
                                  icon: Icons.my_location_outlined,
                                  onPressed: actions.onResetInfiniteOrigin,
                                ),
                                _buildCompactEditorIcon(
                                  tooltip: l10n.fitContent,
                                  icon: Icons.fit_screen_outlined,
                                  onPressed: actions.onFitInfiniteContent,
                                ),
                                if (controller.pageHasMindmapConnectors &&
                                    !controller.readOnly &&
                                    actions.onRelayoutMindmap != null)
                                  _buildCompactEditorIcon(
                                    key: const ValueKey(
                                      'infinite-relayout-mindmap',
                                    ),
                                    tooltip: l10n.mindmapRelayoutTree,
                                    icon: Icons.account_tree_outlined,
                                    onPressed: actions.onRelayoutMindmap,
                                  ),
                                if (controller.pageHasMindmapConnectors &&
                                    actions.onStartMindmapPresentation != null)
                                  _buildCompactEditorIcon(
                                    key: const ValueKey(
                                      'infinite-present-mindmap',
                                    ),
                                    tooltip: l10n.mindmapPresent,
                                    icon: Icons.slideshow_outlined,
                                    onPressed:
                                        actions.onStartMindmapPresentation,
                                  ),
                                if (actions.onToggleMinimap != null)
                                  _buildCompactEditorIcon(
                                    key: const ValueKey(
                                      'infinite-toggle-minimap',
                                    ),
                                    tooltip: l10n.spatialMinimap,
                                    icon: actions.minimapVisible
                                        ? Icons.map
                                        : Icons.map_outlined,
                                    color: actions.minimapVisible
                                        ? scheme.primary
                                        : null,
                                    onPressed: actions.onToggleMinimap,
                                  ),
                                _buildCompactEditorIcon(
                                  key: const ValueKey('page-background-button'),
                                  tooltip: l10n.pageBackground,
                                  icon: Icons.wallpaper_outlined,
                                  onPressed: controller.readOnly
                                      ? null
                                      : actions.onPickPageBackground,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ] else ...[
                        const SizedBox(width: 4),
                        _buildCompactEditorIcon(
                          tooltip: l10n.previousPage,
                          icon: Icons.chevron_left,
                          onPressed: controller.previousSummary != null
                              ? () => controller.turnPage(-1)
                              : null,
                        ),
                        Flexible(
                          fit: FlexFit.loose,
                          child: Tooltip(
                            message: l10n.pageOverview,
                            child: TextButton(
                              key: const ValueKey('page-count-button'),
                              onPressed: actions.onOpenPagePicker,
                              style: TextButton.styleFrom(
                                minimumSize: Size.zero,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                l10n.pageIndicator(
                                  controller.pageLabelOrNumber(
                                    controller.pageIndex,
                                  ),
                                  controller.pages.length,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                softWrap: false,
                                style: const TextStyle(
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ),
                        ),
                        _buildCompactEditorIcon(
                          tooltip: l10n.nextPage,
                          icon: Icons.chevron_right,
                          onPressed: controller.nextSummary != null
                              ? () => controller.turnPage(1)
                              : null,
                        ),
                        if (!narrowPageBar && controller.meta.isBook)
                          _buildCompactEditorIcon(
                            tooltip: l10n.bookSourceHint,
                            icon: Icons.info_outline,
                            onPressed: () =>
                                showMessageDialog(context, l10n.bookSourceHint),
                          ),
                        const Spacer(),
                        buildPageMoreMenu(),
                        if (!narrowPageBar)
                          _buildCompactEditorIcon(
                            tooltip: l10n.fitPage,
                            icon: Icons.fit_screen_outlined,
                            onPressed: actions.onFitPage,
                          ),
                      ],
                      _ZoomLabel(notifier: zoomNotifier),
                      const SizedBox(width: 4),
                    ],
                  );
                },
              ),
            ),
            if (!wideDock)
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 58),
                child: MeowoHorizontalFade(
                  fadeColor: scheme.surface,
                  leadingWidth: 16,
                  trailingWidth: 28,
                  child: buildToolRow(),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Center(child: buildSculpturalDock()),
              ),
          ],
        ),
      ),
    );
      },
    );
  }
}

class _ToolInputBadge extends StatelessWidget {
  const _ToolInputBadge({required this.isStylus});

  final bool isStylus;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: Container(
        width: 14,
        height: 14,
        decoration: BoxDecoration(
          color: isStylus ? scheme.primary : scheme.secondaryContainer,
          shape: BoxShape.circle,
          border: Border.all(color: scheme.surface, width: 1.0),
        ),
        child: Icon(
          isStylus ? Icons.edit_rounded : Icons.touch_app_rounded,
          size: 9,
          color: isStylus ? scheme.onPrimary : scheme.onSecondaryContainer,
        ),
      ),
    );
  }
}

class _PhysicalToolButton extends StatefulWidget {
  const _PhysicalToolButton({
    super.key,
    required this.kind,
    required this.label,
    required this.selected,
    required this.enabled,
    required this.inkColor,
    required this.onTap,
    this.brushKind = BrushKind.ballpoint,
    this.fingerAssigned = false,
    this.stylusAssigned = false,
  });

  final PhysicalToolKind kind;
  final String label;
  final bool selected;
  final bool enabled;
  final Color inkColor;
  final BrushKind brushKind;
  final bool fingerAssigned;
  final bool stylusAssigned;
  final ValueChanged<PointerDeviceKind?> onTap;

  @override
  State<_PhysicalToolButton> createState() => _PhysicalToolButtonState();
}

mixin _PointerKindTap<T extends StatefulWidget> on State<T> {
  PointerDeviceKind? _lastPointerKind;

  void _rememberPointerKind(PointerDownEvent event) {
    _lastPointerKind = event.kind;
  }

  VoidCallback? _pointerKindTap(
    bool enabled,
    ValueChanged<PointerDeviceKind?> onTap,
  ) {
    if (!enabled) return null;
    return () {
      final kind = _lastPointerKind;
      _lastPointerKind = null;
      unawaited(HapticFeedback.selectionClick());
      onTap(kind);
    };
  }
}

class _PhysicalToolButtonState extends State<_PhysicalToolButton>
    with _PointerKindTap<_PhysicalToolButton> {

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final secondaryAssigned =
        !widget.selected && (widget.fingerAssigned || widget.stylusAssigned);
    return Semantics(
      button: true,
      enabled: widget.enabled,
      selected: widget.selected,
      label: widget.label,
      child: Tooltip(
        message: widget.label,
        excludeFromSemantics: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: _rememberPointerKind,
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(18),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: _pointerKindTap(widget.enabled, widget.onTap),
                child: AnimatedContainer(
                  duration: MeowoMotion.reduce(context)
                      ? Duration.zero
                      : MeowoMotion.exitFast,
                  curve: MeowoMotion.standard,
                  width: 46,
                  height: 50,
                  decoration: BoxDecoration(
                    color: widget.selected
                        ? scheme.primaryContainer.withValues(alpha: 0.76)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(18),
                    border: secondaryAssigned
                        ? Border.all(
                            color: scheme.outlineVariant.withValues(alpha: 0.8),
                            width: 1.0,
                          )
                        : null,
                  ),
                  child: Stack(
                    alignment: Alignment.bottomCenter,
                    children: [
                      PhysicalToolNib(
                        kind: widget.kind,
                        selected: widget.selected,
                        enabled: widget.enabled,
                        inkColor: widget.inkColor,
                        brushKind: widget.brushKind,
                      ),
                      if (widget.stylusAssigned || widget.fingerAssigned)
                        Positioned(
                          top: 3,
                          right: 3,
                          child: _ToolInputBadge(
                            isStylus: widget.stylusAssigned,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolButton extends StatefulWidget {
  const _ToolButton({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.enabled = true,
    this.fingerAssigned = false,
    this.stylusAssigned = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final ValueChanged<PointerDeviceKind?> onTap;
  final bool enabled;
  final bool fingerAssigned;
  final bool stylusAssigned;

  @override
  State<_ToolButton> createState() => _ToolButtonState();
}

class _ToolButtonState extends State<_ToolButton>
    with _PointerKindTap<_ToolButton> {

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fgColor = !widget.enabled
        ? scheme.onSurface.withValues(alpha: 0.32)
        : (widget.selected
              ? scheme.onPrimaryContainer
              : scheme.onSurfaceVariant);
    final secondaryAssigned =
        !widget.selected && (widget.fingerAssigned || widget.stylusAssigned);
    return Semantics(
      button: true,
      enabled: widget.enabled,
      selected: widget.selected,
      label: widget.label,
      child: Tooltip(
        message: widget.label,
        excludeFromSemantics: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: _rememberPointerKind,
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(18),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: _pointerKindTap(widget.enabled, widget.onTap),
                child: AnimatedContainer(
                  duration: MeowoMotion.reduce(context)
                      ? Duration.zero
                      : MeowoMotion.exitFast,
                  curve: MeowoMotion.standard,
                  width: 44,
                  height: 46,
                  decoration: BoxDecoration(
                    color: widget.selected
                        ? scheme.primaryContainer
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(18),
                    border: secondaryAssigned
                        ? Border.all(
                            color: scheme.outlineVariant.withValues(alpha: 0.8),
                            width: 1.0,
                          )
                        : null,
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Icon(widget.icon, size: 20, color: fgColor),
                      if (widget.stylusAssigned || widget.fingerAssigned)
                        Positioned(
                          top: 3,
                          right: 3,
                          child: _ToolInputBadge(
                            isStylus: widget.stylusAssigned,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

List<Widget> _buildQuickColorDots(
  EditorController controller,
  AppLocalizations l10n, {
  required bool enabled,
  required ValueChanged<Color> onTap,
}) {
  return [
    for (final quickColor in _quickBrushColors(controller))
      _QuickColorDot(
        color: quickColor,
        selected: quickColor.toARGB32() == controller.activeColor.toARGB32(),
        enabled: enabled,
        label: localizedColorName(l10n, quickColor),
        onTap: () => onTap(quickColor),
      ),
  ];
}

List<Color> _quickBrushColors(EditorController controller) {
  final defaults = controller.tool == EditorTool.highlighter
      ? AppColors.highlighterPalette
      : AppColors.penPalette;
  final result = <Color>[];
  final seen = <int>{};
  for (final color in [...controller.recentColors, ...defaults]) {
    if (seen.add(color.toARGB32())) {
      result.add(color);
      if (result.length >= 4) break;
    }
  }
  return result;
}

class _QuickColorDot extends StatelessWidget {
  const _QuickColorDot({
    required this.color,
    required this.selected,
    required this.enabled,
    required this.label,
    required this.onTap,
  });

  final Color color;
  final bool selected;
  final bool enabled;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hex = color.toARGB32().toRadixString(16).padLeft(8, '0');
    return Semantics(
      button: true,
      enabled: enabled,
      selected: selected,
      label: label,
      onTap: enabled ? onTap : null,
      child: ExcludeSemantics(
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: MeowoPressScale(
            enabled: enabled,
            child: InkWell(
              key: ValueKey('quick-color-$hex'),
              borderRadius: BorderRadius.circular(18),
              onTap: enabled
                  ? () {
                      unawaited(HapticFeedback.selectionClick());
                      onTap();
                    }
                  : null,
              child: SizedBox(
                width: 32,
                height: 44,
                child: Center(
                  child: AnimatedContainer(
                    duration: MeowoMotion.reduce(context)
                        ? Duration.zero
                        : MeowoMotion.enterFast,
                    curve: MeowoMotion.standard,
                    width: selected ? 21 : 16,
                    height: selected ? 21 : 16,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: selected ? scheme.primary : scheme.outline,
                        width: selected ? 2.4 : 1.0,
                      ),
                      boxShadow: selected
                          ? [
                              BoxShadow(
                                color: color.withValues(alpha: 0.35),
                                blurRadius: 6,
                              ),
                            ]
                          : const [],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

IconData _brushKindIcon(BrushKind kind) {
  return switch (kind) {
    BrushKind.ballpoint => Icons.create_outlined,
    BrushKind.fountain => Icons.draw_outlined,
    BrushKind.brush => Icons.brush,
    BrushKind.marker => Icons.border_color_outlined,
    BrushKind.pencil => Icons.edit_outlined,
    BrushKind.dashed => Icons.more_horiz,
    BrushKind.tape => Icons.visibility_off_outlined,
  };
}

Future<void> showQuickBrushSheet(
  BuildContext context,
  EditorController controller,
) => _showQuickBrushSheet(context, controller);

Future<void> _showQuickBrushSheet(
  BuildContext context,
  EditorController controller,
) {
  final isHighlighter = controller.tool == EditorTool.highlighter;
  final palette = isHighlighter
      ? AppColors.highlighterPalette
      : AppColors.penPalette;
  final wide = MediaQuery.sizeOf(context).width >= 600;
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    constraints: BoxConstraints(
      maxWidth: wide ? 460 : double.infinity,
      maxHeight: MediaQuery.sizeOf(context).height * 0.85,
    ),
    builder: (sheetContext) => ListenableBuilder(
      listenable: Listenable.merge([controller, controller.brushState]),
      builder: (context, _) {
        final l10n = context.l10n;
        final scheme = Theme.of(context).colorScheme;
        final width = controller.activeWidth;
        final smoothing = controller.brushState.inkSmoothing;
        return Padding(
          key: const ValueKey('brush-quick-sheet'),
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LiveInkPreviewRibbon(
                  key: const ValueKey('brush-live-preview'),
                  color: controller.activeColor,
                  strokeWidth: width,
                  highlighter: isHighlighter,
                  brushKind: controller.brushState.penBrush,
                ),
                const SizedBox(height: 14),
                if (!isHighlighter) ...[
                  Text(
                    l10n.brushKind,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final kind in BrushKind.values)
                        Builder(
                          builder: (context) {
                            final selected =
                                controller.brushState.penBrush == kind;
                            return ChoiceChip(
                              key: ValueKey('quick-brush-${kind.name}'),
                              showCheckmark: false,
                              backgroundColor: MeowoSurface.floatingTileColor(
                                scheme,
                              ),
                              avatar: Icon(
                                _brushKindIcon(kind),
                                size: 17,
                                color: selected
                                    ? scheme.onPrimaryContainer
                                    : scheme.onSurfaceVariant,
                              ),
                              label: Text(
                                switch (kind) {
                                  BrushKind.ballpoint => l10n.brushBallpoint,
                                  BrushKind.fountain => l10n.brushFountain,
                                  BrushKind.brush => l10n.brushCalligraphy,
                                  BrushKind.marker => l10n.brushMarker,
                                  BrushKind.pencil => l10n.brushPencil,
                                  BrushKind.dashed => l10n.brushDashed,
                                  BrushKind.tape => l10n.brushTape,
                                },
                                style: TextStyle(
                                  fontWeight: selected
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                  color: selected
                                      ? scheme.onPrimaryContainer
                                      : scheme.onSurface,
                                ),
                              ),
                              selected: selected,
                              selectedColor: scheme.primaryContainer,
                              side: BorderSide(
                                color: selected
                                    ? scheme.primary
                                    : scheme.outlineVariant.withValues(
                                        alpha: 0.85,
                                      ),
                                width: selected ? 1.4 : 1.0,
                              ),
                              onSelected: (_) {
                                unawaited(HapticFeedback.selectionClick());
                                controller.brushState.setPenBrush(kind);
                              },
                            );
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                ],
                Text(
                  l10n.penColor,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final color in palette)
                      Builder(
                        builder: (context) {
                          final colorLabel = localizedColorName(l10n, color);
                          final isSelected =
                              color.toARGB32() ==
                              controller.activeColor.toARGB32();
                          return Semantics(
                            button: true,
                            selected: isSelected,
                            label: colorLabel,
                            child: Tooltip(
                              message: colorLabel,
                              excludeFromSemantics: true,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(20),
                                onTap: () => controller.setActiveColor(color),
                                child: AnimatedContainer(
                                  duration: MeowoMotion.reduce(context)
                                      ? Duration.zero
                                      : MeowoMotion.exitFast,
                                  curve: MeowoMotion.standard,
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: color,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: isSelected
                                          ? scheme.primary
                                          : scheme.outline,
                                      width: isSelected ? 2.6 : 1.2,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Text(
                      l10n.strokeWidth,
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const Spacer(),
                    Text(
                      '${width.toStringAsFixed(1)} pt',
                      style: const TextStyle(
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                MeowoExpressiveSlider(
                  value: width.clamp(0.5, isHighlighter ? 40.0 : 20.0),
                  min: isHighlighter ? 6.0 : 0.5,
                  max: isHighlighter ? 40.0 : 20.0,
                  semanticLabel: l10n.strokeWidth,
                  semanticFormatterCallback: (v) => '${v.toStringAsFixed(1)} pt',
                  onChanged: controller.setActiveWidth,
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Text(
                      l10n.inkSmoothing,
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const Spacer(),
                    Text(
                      '${(smoothing * 100).round()}%',
                      style: const TextStyle(
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                MeowoExpressiveSlider(
                  key: const ValueKey('ink-smoothing-slider'),
                  value: smoothing,
                  min: 0.0,
                  max: 1.0,
                  semanticLabel: l10n.inkSmoothing,
                  onChanged: controller.brushState.setInkSmoothing,
                ),
                const Divider(height: 16),
                SwitchListTile.adaptive(
                  key: const ValueKey('scribble-to-erase-switch'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    l10n.scribbleToErase,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  subtitle: Text(
                    l10n.scribbleToEraseSubtitle,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  value: controller.brushState.scribbleToErase,
                  onChanged: controller.setScribbleToErase,
                ),
                SwitchListTile.adaptive(
                  key: const ValueKey('smart-highlighter-switch'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    l10n.smartStraightHighlighter,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  subtitle: Text(
                    l10n.smartStraightHighlighterSubtitle,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  value: controller.brushState.smartStraightHighlighter,
                  onChanged: controller.setSmartStraightHighlighter,
                ),
                SwitchListTile.adaptive(
                  key: const ValueKey('multi-finger-gestures-switch'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    l10n.multiFingerGestures,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  subtitle: Text(
                    l10n.multiFingerGesturesSubtitle,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  value: controller.brushState.multiFingerGestures,
                  onChanged: controller.setMultiFingerGestures,
                ),
                SwitchListTile.adaptive(
                  key: const ValueKey('quick-shape-switch'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    l10n.quickShapeGesture,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  subtitle: Text(
                    l10n.quickShapeGestureSubtitle,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  value: controller.brushState.quickShape,
                  onChanged: controller.setQuickShape,
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

IconData _shapeKindIcon(ShapeKind kind) {
  return switch (kind) {
    ShapeKind.line => Icons.show_chart,
    ShapeKind.arrow => Icons.arrow_forward,
    ShapeKind.doubleArrow => Icons.sync_alt_rounded,
    ShapeKind.rectangle => Icons.crop_square,
    ShapeKind.roundedRect => Icons.rounded_corner_rounded,
    ShapeKind.ellipse => Icons.circle_outlined,
    ShapeKind.diamond => Icons.diamond_outlined,
    ShapeKind.triangle => Icons.change_history_rounded,
  };
}

