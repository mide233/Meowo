part of 'editor_bars.dart';

class _EditorGlassPill extends StatelessWidget {
  const _EditorGlassPill({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: MeowoSurface.floatingGlassDecoration(
        context,
        radius: 18,
        lightAlpha: 0.96,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          child: child,
        ),
      ),
    );
  }
}

/// Floating frosted corner status pills (`< Page >` on leading corner,
/// `[more] [fit] [zoom%]` on trailing corner) that sit in the empty studio-desk
/// margins at the top of wide tablet canvases, costing ZERO vertical page height
/// and leaving the entire bottom width free for the sculptural physical-nib dock.
class EditorFloatingCornerPills extends StatelessWidget {
  const EditorFloatingCornerPills({
    super.key,
    required this.controller,
    required this.actions,
    required this.zoomNotifier,
  });

  final EditorController controller;
  final EditorScreenActions actions;
  final ValueNotifier<double> zoomNotifier;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final infinite = controller.kind == DocumentKind.infinite;

    final Widget trailingPill = _EditorGlassPill(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (infinite) ...[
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
                key: const ValueKey('infinite-relayout-mindmap'),
                tooltip: l10n.mindmapRelayoutTree,
                icon: Icons.account_tree_outlined,
                onPressed: actions.onRelayoutMindmap,
              ),
            if (controller.pageHasMindmapConnectors &&
                actions.onStartMindmapPresentation != null)
              _buildCompactEditorIcon(
                key: const ValueKey('infinite-present-mindmap'),
                tooltip: l10n.mindmapPresent,
                icon: Icons.slideshow_outlined,
                onPressed: actions.onStartMindmapPresentation,
              ),
            if (actions.onToggleMinimap != null)
              _buildCompactEditorIcon(
                key: const ValueKey('infinite-toggle-minimap'),
                tooltip: l10n.spatialMinimap,
                icon: actions.minimapVisible ? Icons.map : Icons.map_outlined,
                color: actions.minimapVisible ? scheme.primary : null,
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
            SizedBox(
              height: 16,
              child: VerticalDivider(
                width: 8,
                thickness: 0.8,
                color: MeowoSurface.dividerColor(scheme),
              ),
            ),
          ] else ...[
            MeowoAnchoredMenuButton<String>(
              tooltip: l10n.more,
              icon: const Icon(Icons.more_horiz, size: MeowoIconSize.sm),
              iconSize: MeowoIconSize.sm,
              iconConstraints: const BoxConstraints(
                minWidth: 34,
                minHeight: 34,
              ),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 176, maxWidth: 240),
              onSelected: (value) => _handlePageMoreMenuAction(value, actions),
              itemBuilder: (context) => _buildPageMoreMenuItems(context, controller),
            ),
            _buildCompactEditorIcon(
              tooltip: l10n.fitPage,
              icon: Icons.fit_screen_outlined,
              onPressed: actions.onFitPage,
            ),
          ],
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(2, 0, 8, 0),
            child: _ZoomLabel(notifier: zoomNotifier),
          ),
        ],
      ),
    );

    if (infinite) {
      return Align(
        alignment: AlignmentDirectional.centerEnd,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: trailingPill,
        ),
      );
    }

    final leadingPill = _EditorGlassPill(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildCompactEditorIcon(
            tooltip: l10n.previousPage,
            icon: Icons.chevron_left,
            onPressed: controller.previousSummary != null
                ? () => controller.turnPage(-1)
                : null,
          ),
          Tooltip(
            message: l10n.pageOverview,
            child: TextButton(
              key: const ValueKey('page-count-button'),
              onPressed: actions.onOpenPagePicker,
              style: TextButton.styleFrom(
                minimumSize: Size.zero,
                padding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 4,
                ),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: MeowoDirectionalTicker(
                valueKey:
                    '${controller.pageIndex}-${controller.pages.length}',
                numericOrder: controller.pageIndex,
                child: Text(
                  l10n.pageIndicator(
                    controller.pageLabelOrNumber(controller.pageIndex),
                    controller.pages.length,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  softWrap: false,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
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
          _buildCompactEditorIcon(
            key: const ValueKey('editor-doc-details-button'),
            tooltip: l10n.documentDetails,
            icon: Icons.info_outline,
            onPressed: () =>
                showDocumentDetailsDialog(context, controller),
          ),
        ],
      ),
    );

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: leadingPill,
          ),
        ),
        const SizedBox(width: 8),
        trailingPill,
      ],
    );
  }
}

Future<void> showDocumentDetailsDialog(
  BuildContext context,
  EditorController controller,
) {
  final l10n = context.l10n;
  final meta = controller.meta;
  final book = meta.book;
  final isBook = meta.isBook;
  final format = book?.format.toUpperCase() ?? '';
  final kindLabel = switch (meta.kind) {
    DocumentKind.book =>
      format.isNotEmpty ? '${l10n.kindBook} · $format' : l10n.kindBook,
    DocumentKind.infinite => l10n.kindInfinite,
    DocumentKind.paged => l10n.kindPaged,
  };
  final author = book?.author.trim() ?? '';
  final totalPages = controller.pages.length;
  final totalAnnotations = controller.pages.fold<int>(
    0,
    (sum, page) => sum + page.annotationCount,
  );
  String formatTimestamp(int ms) {
    if (ms <= 0) return '—';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
  }

  return showMeowoDialog<void>(
    context: context,
    builder: (dialogContext) {
      final scheme = Theme.of(dialogContext).colorScheme;
      Widget detailRow(String label, String value, {bool tabular = false}) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 3.5),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 84,
                child: Text(
                  label,
                  style: MeowoType.captionStyle(scheme.onSurfaceVariant),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  value,
                  style: MeowoType.labelStyle(
                    scheme.onSurface,
                    weight: FontWeight.w500,
                    tabularFigures: tabular,
                  ),
                ),
              ),
            ],
          ),
        );
      }

      return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      contentPadding: const EdgeInsets.fromLTRB(24, 14, 24, 8),
      actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      title: MeowoDialogHeader(
        icon: isBook
            ? Icons.menu_book_outlined
            : (meta.isInfinite
                  ? Icons.open_with
                  : Icons.description_outlined),
        title: l10n.documentDetails,
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: MeowoSurface.floatingTileColor(scheme),
                  borderRadius: BorderRadius.circular(14),
                  border: MeowoSurface.hairlineBorder(dialogContext),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    detailRow(l10n.titleLabel, meta.title),
                    detailRow(l10n.documentType, kindLabel),
                    if (author.isNotEmpty)
                      detailRow(l10n.documentAuthor, author),
                    detailRow(
                      l10n.pageOverview,
                      l10n.pageIndicator(
                        controller.pageLabelOrNumber(controller.pageIndex),
                        totalPages,
                      ),
                      tabular: true,
                    ),
                    detailRow(
                      l10n.documentAnnotations,
                      '$totalAnnotations',
                      tabular: true,
                    ),
                    if (!isBook && !meta.isInfinite)
                      detailRow(
                        l10n.paperPreset,
                        meta.paper.preset.toUpperCase(),
                      ),
                    detailRow(
                      l10n.sortCreated,
                      formatTimestamp(meta.createdAt),
                      tabular: true,
                    ),
                    detailRow(
                      l10n.sortUpdated,
                      formatTimestamp(meta.updatedAt),
                      tabular: true,
                    ),
                  ],
                ),
              ),
              if (isBook) ...[
                const SizedBox(height: 12),
                Text(
                  l10n.bookSourceHint,
                  style: MeowoType.captionStyle(
                    scheme.onSurfaceVariant,
                    weight: FontWeight.w400,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(l10n.close),
        ),
      ],
      );
    },
  );
}

class _ZoomLabel extends StatelessWidget {
  const _ZoomLabel({required this.notifier});
  final ValueNotifier<double> notifier;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: notifier,
      builder: (context, zoom, _) => ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 40, maxWidth: 80),
        child: Text(
          '${(zoom * 100).round()}%',
          key: const ValueKey('zoom-percentage'),
          textAlign: TextAlign.center,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: MeowoType.captionStyle(
            Theme.of(context).colorScheme.onSurfaceVariant,
            weight: FontWeight.w600,
            tabularFigures: true,
          ),
        ),
      ),
    );
  }
}

String _localizedBuiltInStampName(AppLocalizations l10n, String key) =>
    switch (key) {
      'star' => l10n.stampStar,
      'important' => l10n.stampImportant,
      'question' => l10n.stampQuestion,
      'check' => l10n.stampCheck,
      'callout' => l10n.stampCallout,
      'bracket' => l10n.stampBracket,
      'axes' => l10n.stampAxes,
      'venn' => l10n.stampVenn,
      'diamond' => l10n.stampDiamond,
      'rightTriangle' => l10n.stampRightTriangle,
      _ => key,
    };

/// Opens Meowo's reusable Vector Stamps & Academic Diagrams tray.
Future<void> showVectorStampTray(
  BuildContext context,
  EditorController controller, {
  Offset? insertCenter,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (ctx) => _VectorStampTraySheet(
      controller: controller,
      insertCenter: insertCenter,
    ),
  );
}

class _VectorStampTraySheet extends StatefulWidget {
  const _VectorStampTraySheet({
    required this.controller,
    this.insertCenter,
  });
  final EditorController controller;
  final Offset? insertCenter;

  @override
  State<_VectorStampTraySheet> createState() => _VectorStampTraySheetState();
}

class _VectorStampTraySheetState extends State<_VectorStampTraySheet> {
  int _tab = 0;

  Future<void> _confirmDeleteStamp(VectorStamp stamp) async {
    final l10n = context.l10n;
    final confirmed = await showMeowoDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.stampDelete),
        content: Text(stamp.name),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      widget.controller.deleteCustomStamp(stamp.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final controller = widget.controller;

    return SafeArea(
      top: false,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final stamps = _tab == 0 ? builtInVectorStamps : controller.customStamps;
          final canWrite = !controller.readOnly;
          return ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 440),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.auto_awesome_outlined,
                        size: 20,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l10n.stampsTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  MeowoSegmentedControl<int>(
                    value: _tab,
                    onChanged: (next) => setState(() => _tab = next),
                    height: MeowoControl.compactHeight,
                    segments: [
                      MeowoSegment(
                        value: 0,
                        label: l10n.stampsBuiltIn,
                      ),
                      MeowoSegment(
                        value: 1,
                        label: l10n.stampsCustom,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: MeowoFadeThrough(
                      child: KeyedSubtree(
                        key: ValueKey(_tab),
                        child: stamps.isEmpty
                            ? SingleChildScrollView(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 24,
                                  horizontal: 12,
                                ),
                                child: Text(
                                  l10n.stampsEmptyCustom,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: scheme.onSurfaceVariant),
                                ),
                              )
                            : GridView.builder(
                                shrinkWrap: true,
                                gridDelegate:
                                    const SliverGridDelegateWithMaxCrossAxisExtent(
                                      maxCrossAxisExtent: 112,
                                      mainAxisSpacing: 10,
                                      crossAxisSpacing: 10,
                                      childAspectRatio: 0.90,
                                    ),
                                itemCount: stamps.length,
                                itemBuilder: (context, index) {
                                  final stamp = stamps[index];
                                  final label = stamp.builtIn
                                      ? _localizedBuiltInStampName(l10n, stamp.name)
                                      : stamp.name;
                                  return Material(
                                    color: MeowoSurface.floatingTileColor(scheme),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                      side: BorderSide(
                                        color: MeowoSurface.dividerColor(scheme),
                                        width: 0.8,
                                      ),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: Stack(
                                      children: [
                                        InkWell(
                                          key: ValueKey('stamp-tile-${stamp.id}'),
                                          onTap: canWrite
                                              ? () {
                                                  unawaited(
                                                    HapticFeedback.selectionClick(),
                                                  );
                                                  controller.insertStamp(
                                                    stamp,
                                                    center: widget.insertCenter,
                                                  );
                                                  Navigator.of(context).pop();
                                                }
                                              : null,
                                          onLongPress: !stamp.builtIn && canWrite
                                              ? () => unawaited(
                                                  _confirmDeleteStamp(stamp),
                                                )
                                              : null,
                                          child: Padding(
                                            padding: const EdgeInsets.all(8),
                                            child: Column(
                                              children: [
                                                Expanded(
                                                  child: CustomPaint(
                                                    painter: StampPreviewPainter(
                                                      stamp: stamp,
                                                      color: controller.penColor,
                                                      darkSurface: isDark,
                                                    ),
                                                    child: const SizedBox.expand(),
                                                  ),
                                                ),
                                                const SizedBox(height: 4),
                                                Text(
                                                  label,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .labelSmall,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        if (!stamp.builtIn && canWrite)
                                          Positioned(
                                            top: 0,
                                            right: 0,
                                            child: IconButton(
                                              key: ValueKey(
                                                'stamp-delete-${stamp.id}',
                                              ),
                                              tooltip: l10n.stampDelete,
                                              padding: EdgeInsets.zero,
                                              constraints: const BoxConstraints(
                                                minWidth: 32,
                                                minHeight: 32,
                                              ),
                                              iconSize: 16,
                                              icon: Icon(
                                                Icons.close_rounded,
                                                color: scheme.onSurfaceVariant,
                                              ),
                                              onPressed: () => unawaited(
                                                _confirmDeleteStamp(stamp),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

Future<void> _promptSaveSelectionAsStamp(
  BuildContext context,
  EditorController controller,
) async {
  final l10n = context.l10n;
  if (controller.customStamps.length >= maxCustomStamps) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(l10n.stampLimitReached)));
    return;
  }
  final name = await showMeowoDialog<String>(
    context: context,
    builder: (_) => const _SaveStampNameDialog(),
  );
  if (name == null || name.trim().isEmpty || !context.mounted) return;
  final ok = controller.saveSelectionAsStamp(name.trim());
  if (!ok || !context.mounted) return;
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(l10n.stampSavedNotice)));
}

class _SaveStampNameDialog extends StatefulWidget {
  const _SaveStampNameDialog();

  @override
  State<_SaveStampNameDialog> createState() => _SaveStampNameDialogState();
}

class _SaveStampNameDialogState extends State<_SaveStampNameDialog> {
  final TextEditingController _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.stampSaveSelection),
      content: TextField(
        key: const ValueKey('save-stamp-name-input'),
        controller: _name,
        autofocus: true,
        maxLength: 32,
        textInputAction: TextInputAction.done,
        onSubmitted: (v) {
          if (v.trim().isNotEmpty) Navigator.of(context).pop(v.trim());
        },
        decoration: InputDecoration(hintText: l10n.stampNameHint),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('save-stamp-confirm'),
          onPressed: () {
            final v = _name.text.trim();
            if (v.isNotEmpty) Navigator.of(context).pop(v);
          },
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
