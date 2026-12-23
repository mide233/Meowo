part of 'editor_panels.dart';

class LayersPanel extends StatelessWidget {
  const LayersPanel({
    super.key,
    required this.controller,
    this.onClose,
    this.docked = false,
  });

  final EditorController controller;
  final VoidCallback? onClose;
  final bool docked;

  static bool _usesDefaultLayerName(PageLayer layer) {
    final trimmed = layer.name.trim();
    return trimmed.isEmpty || (layer.index == 0 && trimmed == 'Layer 1');
  }

  Future<void> _rename(BuildContext context, PageLayer layer) async {
    final l10n = context.l10n;
    final pageId = controller.page?.id;
    final result = await showTextInputDialog(
      context,
      title: l10n.layerRename,
      initialValue: _usesDefaultLayerName(layer) ? '' : layer.name,
      labelText: l10n.layerNameHint,
      hintText: l10n.layerDefault(layer.index + 1),
      maxLength: 60,
    );
    if (result == null || controller.isDisposed || controller.page?.id != pageId) {
      return;
    }
    controller.renameLayer(layer.id, result);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final l10n = context.l10n;
        final scheme = Theme.of(context).colorScheme;
        final page = controller.page;
        final layers = page?.layers ?? const <PageLayer>[];
        final ordered = layers.reversed.toList();
        final isRtl = Directionality.of(context) == TextDirection.rtl;
        return Material(
          color: docked
              ? MeowoSurface.chromeColor(scheme)
              : MeowoSurface.floatingColor(scheme),
          surfaceTintColor: Colors.transparent,
          child: SafeArea(
            top: false,
            left: docked ? isRtl : false,
            right: docked ? !isRtl : false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
              ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: MeowoControl.inspectorHeaderHeight,
                ),
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(14, 0, 6, 0),
                  child: Row(
                    children: [
                      Icon(
                        Icons.layers_outlined,
                        size: MeowoIconSize.md,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l10n.layers,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('layer-add'),
                        tooltip: l10n.layerAdd,
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: MeowoControl.toolbarIconConstraints,
                        onPressed:
                            controller.readOnly ? null : controller.addLayer,
                        icon: const Icon(Icons.add, size: MeowoIconSize.md),
                      ),
                      if (onClose != null)
                        IconButton(
                          tooltip: l10n.close,
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: MeowoControl.toolbarIconConstraints,
                          onPressed: onClose,
                          icon: const Icon(Icons.close, size: MeowoIconSize.md),
                        ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemCount: ordered.length,
                  itemBuilder: (context, index) {
                    final layer = ordered[index];
                    final active = layer.id == controller.activeLayerId;
                    final canMoveUp = index > 0;
                    final canMoveDown = index < ordered.length - 1;
                    final canDelete = ordered.length > 1;
                    final displayName = _usesDefaultLayerName(layer)
                        ? l10n.layerDefault(layer.index + 1)
                        : layer.name;
                    return AnimatedContainer(
                      duration: MeowoMotion.reduce(context)
                          ? Duration.zero
                          : MeowoMotion.enterFast,
                      curve: MeowoMotion.standard,
                      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: ShapeDecoration(
                        color: active
                            ? (docked
                                  ? scheme.onSurface.withValues(alpha: 0.075)
                                  : MeowoSurface.floatingTileColor(scheme))
                            : Colors.transparent,
                        shape: MeowoSurface.superellipse(14),
                      ),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: MeowoControl.cardIconConstraints,
                                tooltip: layer.visible ? l10n.layerHide : l10n.layerShow,
                                onPressed: controller.readOnly
                                    ? null
                                    : () => controller.setLayerVisibility(layer.id, !layer.visible),
                                icon: MeowoIconSwap(
                                  child: Icon(
                                    layer.visible
                                        ? Icons.visibility_outlined
                                        : Icons.visibility_off_outlined,
                                    key: ValueKey(layer.visible),
                                    size: MeowoIconSize.sm,
                                  ),
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: MeowoControl.cardIconConstraints,
                                tooltip: layer.locked ? l10n.layerUnlock : l10n.layerLock,
                                onPressed: controller.readOnly
                                    ? null
                                    : () => controller.setLayerLocked(layer.id, !layer.locked),
                                icon: MeowoIconSwap(
                                  child: Icon(
                                    layer.locked
                                        ? Icons.lock_outline
                                        : Icons.lock_open_outlined,
                                    key: ValueKey(layer.locked),
                                    size: MeowoIconSize.sm,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Semantics(
                                  button: true,
                                  selected: active,
                                  label: displayName,
                                  child: InkWell(
                                    onTap: () => controller.selectLayer(layer.id),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 8,
                                      ),
                                      child: ExcludeSemantics(
                                        child: Text(
                                          displayName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: MeowoType.bodyStyle(
                                            layer.visible
                                                ? scheme.onSurface
                                                : scheme.onSurfaceVariant,
                                            weight: active
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (!controller.readOnly)
                                MeowoAnchoredMenuButton<String>(
                                  tooltip: l10n.more,
                                  padding: EdgeInsets.zero,
                                  visualDensity: VisualDensity.compact,
                                  iconConstraints:
                                      MeowoControl.cardIconConstraints,
                                  icon: const Icon(
                                    Icons.more_vert,
                                    size: MeowoIconSize.sm,
                                  ),
                                  iconSize: MeowoIconSize.sm,
                                  constraints: const BoxConstraints(
                                    minWidth: 168,
                                    maxWidth: 220,
                                  ),
                                  onSelected: (value) {
                                    switch (value) {
                                      case 'rename':
                                        _rename(context, layer);
                                      case 'up':
                                        controller.moveLayer(layer.id, 1);
                                      case 'down':
                                        controller.moveLayer(layer.id, -1);
                                      case 'delete':
                                        controller.deleteLayer(layer.id);
                                    }
                                  },
                                  itemBuilder: (context) => [
                                    PopupMenuItem(
                                      value: 'rename',
                                      child: MeowoMenuRow(
                                        icon: Icons.drive_file_rename_outline,
                                        label: l10n.layerRename,
                                      ),
                                    ),
                                    PopupMenuItem(
                                      value: 'up',
                                      enabled: canMoveUp,
                                      child: MeowoMenuRow(
                                        icon: Icons.arrow_upward_rounded,
                                        label: l10n.layerMoveUp,
                                      ),
                                    ),
                                    PopupMenuItem(
                                      value: 'down',
                                      enabled: canMoveDown,
                                      child: MeowoMenuRow(
                                        icon: Icons.arrow_downward_rounded,
                                        label: l10n.layerMoveDown,
                                      ),
                                    ),
                                    const PopupMenuDivider(),
                                    PopupMenuItem(
                                      value: 'delete',
                                      enabled: canDelete,
                                      child: MeowoMenuRow(
                                        icon: Icons.delete_outline,
                                        label: l10n.layerDelete,
                                        destructive: true,
                                      ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                          MeowoReveal(
                            visible: active,
                            slideOffset: const Offset(0, -0.08),
                            alignment: Alignment.topCenter,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                              child: _LayerOpacitySlider(
                                controller: controller,
                                layer: layer,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
            ),
          ),
        );
      },
    );
  }
}

class _LayerOpacitySlider extends StatefulWidget {
  const _LayerOpacitySlider({required this.controller, required this.layer});
  final EditorController controller;
  final PageLayer layer;

  @override
  State<_LayerOpacitySlider> createState() => _LayerOpacitySliderState();
}

class _LayerOpacitySliderState extends State<_LayerOpacitySlider> {
  late double _value = widget.layer.opacity;
  bool _dragging = false;

  @override
  void didUpdateWidget(covariant _LayerOpacitySlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.layer.id != widget.layer.id) {
      _dragging = false;
      _value = widget.layer.opacity;
    } else if (!_dragging && oldWidget.layer.opacity != widget.layer.opacity) {
      _value = widget.layer.opacity;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Row(
      children: [
        const Icon(Icons.opacity, size: MeowoIconSize.xs),
        const SizedBox(width: 8),
        Expanded(
          child: MeowoExpressiveSlider(
            value: _value.clamp(0.05, 1.0),
            min: 0.05,
            max: 1.0,
            trackHeight: 6,
            thumbHeight: 16,
            semanticLabel: l10n.layerOpacity,
            semanticFormatterCallback: (value) => '${(value * 100).round()}%',
            onChanged: widget.controller.readOnly
                ? null
                : (value) => setState(() {
                    _dragging = true;
                    _value = value;
                  }),
            onChangeEnd: (value) {
              setState(() {
                _dragging = false;
                _value = value;
              });
              widget.controller.setLayerOpacity(widget.layer.id, value);
            },
          ),
        ),
        SizedBox(
          width: 44,
          child: Text(
            '${(_value * 100).round()}%',
            textAlign: TextAlign.right,
            maxLines: 1,
            style: MeowoType.captionStyle(
              Theme.of(context).colorScheme.onSurfaceVariant,
              tabularFigures: true,
            ),
          ),
        ),
      ],
    );
  }
}

