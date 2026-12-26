part of 'editor_panels.dart';

class _PageTile extends StatefulWidget {
  const _PageTile({
    super.key,
    required this.controller,
    required this.summary,
    required this.displayIndex,
    required this.totalPages,
    required this.selected,
    required this.bookmarked,
    this.active = true,
    this.listLayout = false,
    this.canReorder = false,
    required this.onTap,
    required this.onAction,
  });

  final EditorController controller;
  final PageSummary summary;
  final int displayIndex;
  final int totalPages;
  final bool selected;
  final bool bookmarked;
  final bool active;
  final bool listLayout;
  final bool canReorder;
  final VoidCallback onTap;
  final ValueChanged<String> onAction;

  @override
  State<_PageTile> createState() => _PageTileState();
}

class _PageTileState extends State<_PageTile> {
  static const Duration _kThumbDebounce = Duration(milliseconds: 900);
  static const Duration _kInitialThumbDelay = Duration(milliseconds: 320);

  Future<Uint8List?>? _future;
  Timer? _debounceTimer;
  bool _dirty = true;
  bool _tickerEnabled = true;

  bool get _isVisible => widget.active && _tickerEnabled;

  void _triggerLoadNow() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _dirty = false;
    _future = widget.controller.thumbnailFor(widget.summary);
  }

  void _scheduleInitialOrImmediateLoad() {
    if (widget.controller.peekThumbnail(widget.summary) != null ||
        WidgetsBinding.instance is! WidgetsFlutterBinding) {
      _triggerLoadNow();
      return;
    }
    _dirty = true;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_kInitialThumbDelay, () {
      _debounceTimer = null;
      if (!mounted || !_isVisible || !_dirty) return;
      setState(_triggerLoadNow);
    });
  }

  void _scheduleDebouncedLoad() {
    _dirty = true;
    if (!_isVisible) {
      _debounceTimer?.cancel();
      _debounceTimer = null;
      return;
    }
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_kThumbDebounce, () {
      _debounceTimer = null;
      if (!mounted || !_isVisible || !_dirty) return;
      setState(_triggerLoadNow);
    });
  }

  @override
  void initState() {
    super.initState();
    if (widget.active) {
      _scheduleInitialOrImmediateLoad();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final enabled = TickerMode.valuesOf(context).enabled;
    if (enabled != _tickerEnabled) {
      _tickerEnabled = enabled;
      if (!_isVisible) {
        _debounceTimer?.cancel();
        _debounceTimer = null;
      } else if (_dirty) {
        _triggerLoadNow();
      }
    }
  }

  @override
  void didUpdateWidget(covariant _PageTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldSummary = oldWidget.summary;
    final summary = widget.summary;
    final identityChanged =
        oldWidget.controller != widget.controller || oldSummary.id != summary.id;
    final contentChanged =
        oldSummary.background != summary.background ||
        oldSummary.width != summary.width ||
        oldSummary.height != summary.height ||
        oldSummary.annotationCount != summary.annotationCount ||
        oldSummary.isNotePage != summary.isNotePage ||
        oldSummary.sourceIndex != summary.sourceIndex ||
        oldSummary.sourceAssetId != summary.sourceAssetId ||
        oldSummary.margins != summary.margins ||
        oldSummary.title != summary.title;

    if (!widget.active) {
      _debounceTimer?.cancel();
      _debounceTimer = null;
      if (identityChanged || contentChanged) {
        _dirty = true;
      }
      return;
    }

    if (identityChanged) {
      if (_isVisible) {
        _triggerLoadNow();
      } else {
        _dirty = true;
      }
      return;
    }

    if (!oldWidget.active && widget.active) {
      if (_dirty || contentChanged) {
        if (_isVisible) {
          _triggerLoadNow();
        } else {
          _dirty = true;
        }
      }
      return;
    }

    if (contentChanged) {
      _scheduleDebouncedLoad();
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final summary = widget.summary;
    final isInfinite = widget.controller.meta.isInfinite;
    final label = summary.isNotePage && widget.controller.meta.isBook
        ? l10n.notePageLabel
        : (widget.controller.meta.isBook
            ? l10n.sourcePageLabel
            : (isInfinite && summary.title.isNotEmpty
                ? '#${widget.displayIndex + 1}'
                : null));
    final pageToken = summary.title.isNotEmpty
        ? summary.title
        : (isInfinite
            ? l10n.infiniteSheetDefaultName(widget.displayIndex + 1)
            : widget.controller.pageLabelOrNumber(widget.displayIndex));
    final annotations = annotationCountText(l10n, summary.annotationCount);
    final semanticLabel = [
      _pageTileSemanticLabel(
        l10n,
        pageToken,
        widget.displayIndex,
        widget.totalPages,
        annotations,
        isNamedSheet: isInfinite || summary.title.isNotEmpty,
      ),
      if (widget.bookmarked) l10n.bookmarkMarker,
    ].join(' · ');
    final canWrite = !widget.controller.readOnly;
    Widget buildThumbnail({required double placeholderSize}) {
      return FutureBuilder<Uint8List?>(
        initialData: widget.controller.peekThumbnail(summary),
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.hasData && snapshot.data != null) {
            return Center(
              child: Image.memory(
                snapshot.data!,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
                gaplessPlayback: true,
              ),
            );
          }
          return Center(
            child: Icon(
              Icons.description_outlined,
              color: scheme.outline,
              size: placeholderSize,
            ),
          );
        },
      );
    }

    Widget buildRenameButton() {
      return IconButton(
        key: ValueKey('page-rename-${summary.id}'),
        tooltip: l10n.renameSheet,
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(
          minWidth: 32,
          minHeight: 32,
        ),
        onPressed: () => widget.onAction('rename'),
        icon: Icon(
          Icons.drive_file_rename_outline,
          size: 17,
          color: scheme.onSurfaceVariant,
        ),
      );
    }

    Widget buildActionMenu() {
      return MeowoAnchoredMenuButton<String>(
        key: ValueKey('page-actions-${summary.id}'),
        tooltip: l10n.pageActions,
        padding: EdgeInsets.zero,
        icon: const Icon(Icons.more_vert),
        iconSize: 18,
        iconConstraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        onSelected: widget.onAction,
        itemBuilder: (context) {
          final isBook = widget.controller.meta.isBook;
          final isNote = summary.isNotePage;
          final bookmarked = widget.bookmarked;
          return [
            if (isBook) ...[
              PopupMenuItem(
                value: 'bookmark',
                child: MeowoMenuRow(
                  icon: bookmarked
                      ? Icons.bookmark_remove_outlined
                      : Icons.bookmark_add_outlined,
                  label: bookmarked
                      ? l10n.readerBookmarkRemove
                      : l10n.readerBookmarkAdd,
                ),
              ),
              if (bookmarked)
                PopupMenuItem(
                  value: 'editBookmark',
                  child: MeowoMenuRow(
                    icon: Icons.edit_outlined,
                    label: l10n.bookmarkEditLabel,
                  ),
                ),
              const PopupMenuDivider(),
            ],
            PopupMenuItem(
              value: 'rename',
              enabled: !isBook || isNote,
              child: MeowoMenuRow(
                icon: Icons.drive_file_rename_outline,
                label: isInfinite ? l10n.renameSheet : l10n.renamePage,
              ),
            ),
            PopupMenuItem(
              value: 'insert',
              child: MeowoMenuRow(
                icon: Icons.note_add_outlined,
                label: isInfinite ? l10n.infiniteAddSheet : l10n.addNotePage,
              ),
            ),
            PopupMenuItem(
              value: 'background',
              enabled: !isBook || isNote,
              child: MeowoMenuRow(
                icon: Icons.wallpaper_outlined,
                label: l10n.pageBackground,
              ),
            ),
            PopupMenuItem(
              value: 'duplicate',
              enabled: !isBook || isNote,
              child: MeowoMenuRow(
                icon: Icons.content_copy_outlined,
                label: l10n.duplicatePage,
              ),
            ),
            PopupMenuItem(
              value: 'delete',
              enabled: widget.totalPages > 1 && (!isBook || isNote),
              child: MeowoMenuRow(
                icon: Icons.delete_outline,
                label: l10n.deletePage,
                destructive: true,
              ),
            ),
          ];
        },
      );
    }

    if (widget.listLayout) {
      final reduced = MeowoMotion.reduce(context);
      return Semantics(
        button: true,
        selected: widget.selected,
        label: semanticLabel,
        child: AnimatedContainer(
          duration: reduced ? Duration.zero : MeowoMotion.exitFast,
          curve: MeowoMotion.standard,
          decoration: BoxDecoration(
            color: widget.selected
                ? scheme.onSurface.withValues(alpha: 0.07)
                : MeowoSurface.cardColor(scheme),
            borderRadius: BorderRadius.circular(15),
          ),
          foregroundDecoration: widget.selected
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(
                    color: scheme.primary,
                    width: 2.0,
                    strokeAlign: BorderSide.strokeAlignInside,
                  ),
                )
              : null,
          clipBehavior: Clip.antiAlias,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
            onTap: widget.onTap,
            child: SizedBox(
              height: 92,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
                child: Row(
                  children: [
                    SizedBox(
                      width: 56,
                      height: 76,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Container(
                            clipBehavior: Clip.antiAlias,
                            decoration: BoxDecoration(
                              color: MeowoSurface.cardColor(scheme),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            padding: const EdgeInsets.all(3),
                            child: buildThumbnail(placeholderSize: 22),
                          ),
                          MeowoSurface.imageInnerOutline(
                            context,
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: ExcludeSemantics(
                                  child: Text(
                                    pageToken,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                      color: widget.selected
                                          ? scheme.primary
                                          : scheme.onSurface,
                                    ),
                                  ),
                                ),
                              ),
                              if (label != null) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: summary.isNotePage
                                        ? scheme.tertiaryContainer
                                              .withValues(alpha: 0.7)
                                        : scheme.surfaceContainerHighest,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: ExcludeSemantics(
                                    child: Text(
                                      label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w500,
                                        color: summary.isNotePage
                                            ? scheme.onTertiaryContainer
                                            : scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                              if (widget.bookmarked) ...[
                                const SizedBox(width: 6),
                                Icon(
                                  Icons.bookmark,
                                  key: ValueKey('page-bookmark-${summary.id}'),
                                  size: 16,
                                  color: scheme.primary,
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Flexible(
                                child: Container(
                                  key: ValueKey('page-annotations-${summary.id}'),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: MeowoSurface.blockColor(scheme),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: scheme.outlineVariant.withValues(
                                        alpha: 0.7,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.edit_note,
                                        size: 13,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: ExcludeSemantics(
                                          child: Text(
                                            annotations,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: scheme.onSurfaceVariant,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (widget.canReorder)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: Icon(
                          Icons.drag_indicator,
                          size: 18,
                          color: scheme.outline,
                        ),
                      ),
                    if (canWrite && isInfinite) buildRenameButton(),
                    if (canWrite) buildActionMenu(),
                  ],
                ),
              ),
            ),
          ),
          ),
        ),
      );
    }

    final reducedGrid = MeowoMotion.reduce(context);
    return Semantics(
      button: true,
      selected: widget.selected,
      label: semanticLabel,
      child: AnimatedContainer(
        duration: reducedGrid ? Duration.zero : MeowoMotion.exitFast,
        curve: MeowoMotion.standard,
        decoration: BoxDecoration(
          color: MeowoSurface.cardColor(scheme),
          borderRadius: BorderRadius.circular(15),
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(15),
          border: Border.all(
            color: widget.selected
                ? scheme.primary
                : MeowoSurface.dividerColor(scheme),
            width: widget.selected ? 2.0 : 0.75,
            strokeAlign: BorderSide.strokeAlignInside,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
          onTap: widget.onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Container(
                        color: MeowoSurface.cardColor(scheme),
                        padding: const EdgeInsets.all(8),
                        child: buildThumbnail(placeholderSize: 30),
                      ),
                    ),
                    if (widget.bookmarked)
                      Positioned(
                        top: 4,
                        right: 4,
                        child: Container(
                          key: ValueKey('page-bookmark-${summary.id}'),
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: scheme.surface.withValues(alpha: 0.9),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(Icons.bookmark, size: 15, color: scheme.primary),
                        ),
                      ),
                    Positioned(
                      left: 4,
                      bottom: 4,
                      child: Container(
                        key: ValueKey('page-annotations-${summary.id}'),
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                        decoration: BoxDecoration(
                          color: scheme.surface.withValues(alpha: 0.9),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: scheme.outlineVariant),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.edit_note, size: 12, color: scheme.onSurfaceVariant),
                            const SizedBox(width: 2),
                            Text(
                              '${summary.annotationCount}',
                              style: TextStyle(
                                fontSize: 10,
                                color: scheme.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 2, 4),
                child: Row(
                  children: [
                    if (label != null) ...[
                      Flexible(
                        flex: 2,
                        child: ExcludeSemantics(
                          child: Text(
                            pageToken,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: ExcludeSemantics(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ),
                    ] else
                      Expanded(
                        child: ExcludeSemantics(
                          child: Text(
                            pageToken,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                    if (canWrite && isInfinite) buildRenameButton(),
                    if (canWrite) buildActionMenu(),
                  ],
                ),
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }
}

