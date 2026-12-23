part of 'editor_panels.dart';

Future<String?> showPageRenameDialog(
  BuildContext context, {
  required String initialTitle,
  required bool isInfinite,
}) {
  final l10n = context.l10n;
  return showTextInputDialog(
    context,
    title: isInfinite ? l10n.renameSheet : l10n.renamePage,
    hintText: l10n.sheetNameHint,
    initialValue: initialTitle,
    confirmLabel: l10n.save,
    maxLength: EditorController.maxPageTitleLength,
    maxUtf8Bytes: 200,
    selectAllOnFocus: true,
  );
}

class PagePickerSheet extends StatefulWidget {
  const PagePickerSheet({
    super.key,
    required this.controller,
    this.embedded = false,
    this.active = true,
    this.onSelectPage,
    this.keepOpenOnInsert = false,
  });

  final EditorController controller;
  final bool embedded;
  final bool active;
  final ValueChanged<int>? onSelectPage;
  final bool keepOpenOnInsert;

  @override
  State<PagePickerSheet> createState() => _PagePickerSheetState();
}

class _PagePickerSheetState extends State<PagePickerSheet> {
  final ScrollController _gridScrollController = ScrollController();
  final ScrollController _listScrollController = ScrollController();
  final TextEditingController _jumpController = TextEditingController();
  final GlobalKey _gridKey = GlobalKey();
  final GlobalKey _listKey = GlobalKey();
  final Map<String, GlobalKey> _tileKeys = {};
  String _filter = 'all';
  bool _listView = false;
  bool _multiSelect = false;
  bool _bulkBusy = false;
  final Set<String> _selectedPageIds = <String>{};
  String? _jumpError;
  String? _errorText;
  Timer? _autoScrollTimer;
  double _autoScrollVelocity = 0;
  bool _scrolledToCurrent = false;
  bool _disposed = false;

  ScrollController get _scrollController =>
      _listView ? _listScrollController : _gridScrollController;
  GlobalKey get _viewKey => _listView ? _listKey : _gridKey;

  EditorController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _listView = widget.controller.meta.isInfinite;
    _scheduleReaderInfoLoad();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent());
  }

  @override
  void didUpdateWidget(covariant PagePickerSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _filter = 'all';
      _listView = widget.controller.meta.isInfinite;
      _jumpError = null;
      _errorText = null;
      _scrolledToCurrent = false;
      _tileKeys.clear();
      _scheduleReaderInfoLoad();
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent());
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _stopAutoScroll();
    _gridScrollController.dispose();
    _listScrollController.dispose();
    _jumpController.dispose();
    super.dispose();
  }

  void _scheduleReaderInfoLoad() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _disposed) return;
      maybeAutoLoadReaderInfo(widget.controller);
    });
  }

  void _scrollToCurrent([int attempt = 0]) {
    if (!mounted || _scrolledToCurrent) return;
    final currentId = controller.page?.id;
    if (currentId == null) return;
    final pages = controller.pages;
    var filteredIndex = -1;
    var filteredCount = 0;
    for (var i = 0; i < pages.length; i++) {
      if (!_matchesFilter(pages[i])) continue;
      if (pages[i].id == currentId) filteredIndex = filteredCount;
      filteredCount++;
    }
    if (filteredIndex < 0) return;
    if (filteredIndex == 0) {
      if (_scrollController.hasClients && _scrollController.offset > 0) {
        _scrollController.jumpTo(0.0);
      }
      _scrolledToCurrent = true;
      return;
    }
    final targetContext = _tileKeys['${_listView ? 'list' : 'grid'}:$currentId']?.currentContext;
    if (targetContext != null) {
      final tileBox = targetContext.findRenderObject() as RenderBox?;
      final viewBox = _viewKey.currentContext?.findRenderObject() as RenderBox?;
      final alignment = (tileBox != null &&
              viewBox != null &&
              viewBox.size.height > 0 &&
              tileBox.size.height >= viewBox.size.height - 12)
          ? 0.0
          : 0.5;
      _scrolledToCurrent = true;
      unawaited(
        Scrollable.ensureVisible(
          targetContext,
          alignment: alignment,
          duration: const Duration(milliseconds: 1),
        ),
      );
      return;
    }
    final box = _viewKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !_scrollController.hasClients || box.size.width <= 0) {
      if (attempt < 6) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent(attempt + 1));
      }
      return;
    }
    final shortViewport = MediaQuery.sizeOf(context).height < 520;
    final padding = shortViewport ? 10.0 : 14.0;
    final double target;
    if (_listView) {
      const itemHeight = 92.0;
      const spacing = 10.0;
      final rowTop = padding + filteredIndex * (itemHeight + spacing);
      target = itemHeight >= box.size.height - 12
          ? rowTop
          : rowTop + itemHeight / 2 - box.size.height / 2;
    } else {
      final width = box.size.width;
      final columns = width < 420
          ? 2
          : width < 700
          ? 3
          : 4;
      final spacing = shortViewport ? 8.0 : 12.0;
      final aspectRatio = shortViewport ? 0.98 : 0.68;
      final cellWidth =
          (width - padding * 2 - spacing * (columns - 1)) / columns;
      final cellHeight = cellWidth / aspectRatio;
      final row = filteredIndex ~/ columns;
      final rowTop = padding + row * (cellHeight + spacing);
      target = cellHeight >= box.size.height - 12
          ? rowTop
          : rowTop + cellHeight / 2 - box.size.height / 2;
    }
    final max = _scrollController.position.maxScrollExtent;
    _scrollController.jumpTo(target.clamp(0.0, max).toDouble());
    _scrolledToCurrent = true;
  }

  void _toggleMultiSelect() {
    setState(() {
      _multiSelect = !_multiSelect;
      _selectedPageIds.clear();
    });
  }

  void _togglePageSelection(PageSummary summary) {
    if (controller.meta.isBook && !summary.isNotePage) return;
    setState(() {
      if (!_selectedPageIds.add(summary.id)) {
        _selectedPageIds.remove(summary.id);
      }
    });
  }

  Future<void> _runBulkDuplicate() async {
    if (_bulkBusy || _selectedPageIds.isEmpty) return;
    setState(() => _bulkBusy = true);
    try {
      await controller.bulkDuplicatePages(Set<String>.of(_selectedPageIds));
      if (!mounted) return;
      setState(() {
        _selectedPageIds.clear();
        _multiSelect = false;
      });
    } finally {
      if (mounted) setState(() => _bulkBusy = false);
    }
  }

  Future<void> _runBulkDelete() async {
    if (_bulkBusy || _selectedPageIds.isEmpty) return;
    setState(() => _bulkBusy = true);
    try {
      await controller.bulkDeletePages(Set<String>.of(_selectedPageIds));
      if (!mounted) return;
      setState(() {
        _selectedPageIds.clear();
        _multiSelect = false;
      });
    } finally {
      if (mounted) setState(() => _bulkBusy = false);
    }
  }

  GlobalKey _tileKeyFor(String pageId, {required bool listMode}) {
    if (_tileKeys.length > 64) {
      final liveIds = {for (final p in controller.pages) p.id};
      _tileKeys.removeWhere((k, _) {
        final sep = k.indexOf(':');
        return sep > 0 && !liveIds.contains(k.substring(sep + 1));
      });
    }
    return _tileKeys.putIfAbsent(
      '${listMode ? 'list' : 'grid'}:$pageId',
      GlobalKey.new,
    );
  }

  bool _matchesFilter(PageSummary page) {
    return switch (_filter) {
      'notes' => page.isNotePage,
      'annotated' => page.annotationCount > 0,
      'bookmarked' => controller.isPageBookmarked(page.id),
      _ => true,
    };
  }

  String _emptyFilterText(AppLocalizations l10n) {
    return switch (_filter) {
      'notes' => l10n.filterEmptyNotes,
      'annotated' => l10n.filterEmptyAnnotated,
      'bookmarked' => l10n.filterEmptyBookmarked,
      _ => l10n.noDocuments,
    };
  }

  void _selectPage(int index) {
    if (widget.onSelectPage != null) {
      widget.onSelectPage!(index);
    } else if (ModalRoute.of(context)?.isCurrent ?? false) {
      Navigator.of(context).pop(index);
    }
  }

  void _submitJump() {
    final total = controller.pages.length;
    final value = int.tryParse(_jumpController.text.trim());
    if (value == null || value < 1 || value > total) {
      setState(() => _jumpError = context.l10n.pageJumpInvalid(total));
      return;
    }
    setState(() => _jumpError = null);
    _selectPage(value - 1);
  }

  Future<bool> _ensureCurrent(int index) async {
    if (index < 0 || index >= controller.pages.length) {
      if (mounted) setState(() => _errorText = context.l10n.errorGeneric);
      return false;
    }
    final expectedId = controller.pages[index].id;
    if (controller.pageIndex == index && controller.page?.id == expectedId) {
      return true;
    }
    final navigated = await controller.goToPage(index);
    if (!mounted) return false;
    final ok = navigated &&
        controller.pageIndex == index &&
        controller.page?.id == expectedId;
    if (!ok) {
      setState(() {
        _errorText = controller.saveStatus == SaveStatus.failed
            ? context.l10n.saveFailedBody
            : context.l10n.errorGeneric;
      });
    }
    return ok;
  }

  Future<void> _insertNotePage() async {
    if (controller.readOnly) return;
    final choice = await showInsertNotePageDialog(
      context,
      initialBackground: controller.meta.isBook
          ? PageBackground.blank
          : controller.meta.paper.background,
      isInfinite: controller.meta.isInfinite,
    );
    if (choice == null || !mounted) return;
    setState(() => _errorText = null);
    if (choice.placement == 'end') {
      final last = controller.pages.length - 1;
      if (!await _ensureCurrent(last)) return;
    }
    final ok = controller.addPageAfterCurrent(background: choice.background);
    if (!mounted) return;
    if (!ok) {
      setState(() => _errorText = context.l10n.insertPageFailed);
      return;
    }
    if (!widget.keepOpenOnInsert &&
        (ModalRoute.of(context)?.isCurrent ?? false)) {
      Navigator.of(context).pop();
    }
  }

  void _applyReorder(int from, int to) {
    if (from == to) return;
    if (!controller.canReorderPage(from)) {
      setState(() => _errorText = context.l10n.pageReorderFailed);
      return;
    }
    final ok = controller.reorderPage(from, to);
    if (!mounted) return;
    setState(() {
      _errorText = ok ? null : context.l10n.pageReorderFailed;
    });
  }

  void _onDragStarted() {
    _stopAutoScroll();
    _autoScrollTimer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      _tickAutoScroll();
    });
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final box = _viewKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) {
      _autoScrollVelocity = 0;
      return;
    }
    final local = box.globalToLocal(details.globalPosition);
    const edge = 64.0;
    final height = box.size.height;
    if (local.dy < edge) {
      _autoScrollVelocity = -(((edge - local.dy) / edge).clamp(0.15, 1.0) * 14.0);
    } else if (local.dy > height - edge) {
      _autoScrollVelocity =
          (((local.dy - (height - edge)) / edge).clamp(0.15, 1.0) * 14.0);
    } else {
      _autoScrollVelocity = 0;
    }
  }

  void _tickAutoScroll() {
    if (!_scrollController.hasClients || _autoScrollVelocity == 0) return;
    final position = _scrollController.position;
    if (position.maxScrollExtent <= 0) return;
    final next = (_scrollController.offset + _autoScrollVelocity)
        .clamp(0.0, position.maxScrollExtent)
        .toDouble();
    if (next != _scrollController.offset) _scrollController.jumpTo(next);
  }

  void _stopAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
    _autoScrollVelocity = 0;
  }

  Future<void> _editBookmarkLabel(PageSummary page) async {
    final existing = controller.bookmarks
        .where((entry) => entry.pageId == page.id)
        .firstOrNull;
    final label = await showBookmarkLabelDialog(
      context,
      initialValue: existing?.label ?? '',
    );
    if (label == null || !mounted) return;
    final code = controller.setBookmarkLabel(page.id, label);
    if (!mounted) return;
    setState(() {
      _errorText = code == null ? null : errorCodeText(context.l10n, code);
    });
  }

  Future<void> _confirmDeletePage(PageSummary page, int index) async {
    if (controller.readOnly) return;
    final l10n = context.l10n;
    final confirmed = await showMeowoDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.deletePage),
        content: Text(l10n.deletePageBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('page-delete-confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (index < 0 ||
        index >= controller.pages.length ||
        controller.pages[index].id != page.id) {
      setState(() => _errorText = context.l10n.errorGeneric);
      return;
    }
    if (!await _ensureCurrent(index)) return;
    if (!mounted) return;
    if (controller.page?.id != page.id) {
      setState(() => _errorText = context.l10n.errorGeneric);
      return;
    }
    final ok = controller.deleteCurrentPage();
    if (!mounted) return;
    if (!ok) {
      setState(() => _errorText = context.l10n.errorGeneric);
    }
  }

  Future<void> _runPageAction(String action, PageSummary page, int index) async {
    setState(() => _errorText = null);
    switch (action) {
      case 'rename':
        final result = await showPageRenameDialog(
          context,
          initialTitle: page.title,
          isInfinite: controller.meta.isInfinite,
        );
        if (result == null || !mounted || controller.isDisposed) return;
        controller.renamePage(index, result);
      case 'bookmark':
        final code = controller.toggleBookmark(page.id);
        if (!mounted) return;
        if (code != null) {
          setState(() => _errorText = errorCodeText(context.l10n, code));
        }
      case 'editBookmark':
        await _editBookmarkLabel(page);
      case 'background':
        if (index < 0 ||
            index >= controller.pages.length ||
            controller.pages[index].id != page.id) {
          setState(() => _errorText = context.l10n.errorGeneric);
          return;
        }
        if (!await _ensureCurrent(index)) return;
        if (!mounted || controller.page?.id != page.id) {
          if (mounted) setState(() => _errorText = context.l10n.errorGeneric);
          return;
        }
        final initial =
            controller.page?.background ?? page.background;
        final result = await showPageBackgroundDialog(
          context,
          initial: initial,
          isInfinite: controller.meta.isInfinite,
        );
        if (result == null ||
            !mounted ||
            controller.isDisposed ||
            controller.page?.id != page.id ||
            !controller.canChangePageBackground) {
          return;
        }
        if (controller.setPageBackground(result)) {
          setState(() => _errorText = null);
        }
      case 'insert':
        if (index < 0 ||
            index >= controller.pages.length ||
            controller.pages[index].id != page.id) {
          setState(() => _errorText = context.l10n.errorGeneric);
          return;
        }
        if (!await _ensureCurrent(index)) return;
        if (!mounted || controller.page?.id != page.id) {
          if (mounted) setState(() => _errorText = context.l10n.errorGeneric);
          return;
        }
        final ok = controller.addPageAfterCurrent();
        if (!mounted) return;
        if (ok) {
          if (!widget.keepOpenOnInsert && Navigator.of(context).canPop()) {
            Navigator.of(context).pop();
          }
        } else {
          setState(() => _errorText = context.l10n.insertPageFailed);
        }
      case 'duplicate':
        if (index < 0 ||
            index >= controller.pages.length ||
            controller.pages[index].id != page.id) {
          setState(() => _errorText = context.l10n.errorGeneric);
          return;
        }
        if (!await _ensureCurrent(index)) return;
        if (!mounted || controller.page?.id != page.id) {
          if (mounted) setState(() => _errorText = context.l10n.errorGeneric);
          return;
        }
        final ok = controller.duplicateCurrentPage();
        if (!mounted) return;
        if (!ok) {
          setState(() => _errorText = context.l10n.errorGeneric);
        }
      case 'delete':
        await _confirmDeletePage(page, index);
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final bottomInset = media.viewInsets.bottom;
    final available = (media.size.height - bottomInset - media.padding.top)
        .clamp(220.0, media.size.height)
        .toDouble();
    final sheetHeight = available * 0.86;
    final content = ListenableBuilder(
      listenable: controller.chromeNotifier,
      builder: (context, _) {
        final l10n = context.l10n;
        final scheme = Theme.of(context).colorScheme;
        final pages = controller.pages;
        final entries = <({int index, PageSummary page})>[];
        for (var i = 0; i < pages.length; i++) {
          if (_matchesFilter(pages[i])) {
            entries.add((index: i, page: pages[i]));
          }
        }
        if (!_scrolledToCurrent) {
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _scrollToCurrent(),
          );
        }
        final header = _buildHeader(context, l10n, scheme, pages);
        return Column(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: (widget.embedded ? available : sheetHeight) * 0.55,
              ),
              child: SingleChildScrollView(child: header),
            ),
                  const Divider(height: 1),
                  Expanded(
                    child: entries.isEmpty
                        ? Center(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.filter_alt_off_outlined, size: 40, color: scheme.outline),
                                  const SizedBox(height: 10),
                                  Text(
                                    _emptyFilterText(l10n),
                                    key: const ValueKey('page-picker-empty'),
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                          )
                        : LayoutBuilder(
                            builder: (context, constraints) {
                              final width = constraints.maxWidth;
                              final reduced = MeowoMotion.reduce(context);
                              Widget buildEndDropTarget({required bool listMode}) {
                                final lastIndex = pages.length - 1;
                                return DragTarget<int>(
                                  key: const ValueKey('page-drop-end'),
                                  onWillAcceptWithDetails: (details) =>
                                      !controller.readOnly &&
                                      details.data != lastIndex &&
                                      controller.canReorderPage(details.data),
                                  onAcceptWithDetails: (details) =>
                                      _applyReorder(details.data, lastIndex),
                                  builder: (context, candidates, rejects) {
                                    final active = candidates.isNotEmpty;
                                    return Container(
                                      height: listMode ? 56 : null,
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(14),
                                        color: active
                                            ? scheme.secondaryContainer
                                            : scheme.surfaceContainerLow,
                                        border: Border.all(
                                          color: active
                                              ? scheme.primary
                                              : scheme.outlineVariant,
                                          width: active ? 2 : 1,
                                        ),
                                      ),
                                      child: listMode
                                          ? Row(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              children: [
                                                Icon(
                                                  Icons.move_down,
                                                  size: 18,
                                                  color:
                                                      scheme.onSurfaceVariant,
                                                ),
                                                const SizedBox(width: 8),
                                                Text(
                                                  l10n.moveToEnd,
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    color:
                                                        scheme.onSurfaceVariant,
                                                  ),
                                                ),
                                              ],
                                            )
                                          : Column(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              children: [
                                                Icon(
                                                  Icons.move_down,
                                                  color:
                                                      scheme.onSurfaceVariant,
                                                ),
                                                const SizedBox(height: 4),
                                                Text(
                                                  l10n.moveToEnd,
                                                  textAlign: TextAlign.center,
                                                  maxLines: 2,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    color:
                                                        scheme.onSurfaceVariant,
                                                  ),
                                                ),
                                              ],
                                            ),
                                    );
                                  },
                                );
                              }

                              Widget buildReorderableEntry(
                                ({int index, PageSummary page}) entry, {
                                required bool listMode,
                              }) {
                                final summary = entry.page;
                                final canReorder = controller.canReorderPage(
                                  entry.index,
                                );
                                final selected = _multiSelect
                                    ? _selectedPageIds.contains(summary.id)
                                    : summary.id == controller.page?.id;
                                final selectableInBulk =
                                    !controller.meta.isBook || summary.isNotePage;
                                final Widget tile = Stack(
                                  children: [
                                    _PageTile(
                                      key: _tileKeyFor(
                                        summary.id,
                                        listMode: listMode,
                                      ),
                                      controller: controller,
                                      summary: summary,
                                      displayIndex: entry.index,
                                      totalPages: pages.length,
                                      selected: selected,
                                      bookmarked: controller.isPageBookmarked(
                                        summary.id,
                                      ),
                                      active: widget.active,
                                      listLayout: listMode,
                                      canReorder: canReorder && !_multiSelect,
                                      onTap: () {
                                        if (_multiSelect) {
                                          _togglePageSelection(summary);
                                        } else {
                                          _selectPage(entry.index);
                                        }
                                      },
                                      onAction: (action) => _runPageAction(
                                        action,
                                        summary,
                                        entry.index,
                                      ),
                                    ),
                                    if (_multiSelect && selectableInBulk)
                                      Positioned(
                                        top: 6,
                                        right: 6,
                                        child: IgnorePointer(
                                          child: Container(
                                            width: 22,
                                            height: 22,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: selected
                                                  ? scheme.primary
                                                  : scheme.surface
                                                      .withValues(alpha: 0.90),
                                              border: Border.all(
                                                color: selected
                                                    ? scheme.primary
                                                    : scheme.outline,
                                                width: 1.5,
                                              ),
                                            ),
                                            child: selected
                                                ? Icon(
                                                    Icons.check,
                                                    size: 14,
                                                    color: scheme.onPrimary,
                                                  )
                                                : null,
                                          ),
                                        ),
                                      ),
                                  ],
                                );
                                Widget keyedTile = KeyedSubtree(
                                  key: ValueKey(summary.id),
                                  child: tile,
                                );
                                if (canReorder) {
                                  keyedTile = LongPressDraggable<int>(
                                    data: entry.index,
                                    dragAnchorStrategy:
                                        pointerDragAnchorStrategy,
                                    feedback: Material(
                                      elevation: 6,
                                      borderRadius: BorderRadius.circular(14),
                                      child: SizedBox(
                                        width: listMode ? 220 : 140,
                                        height: listMode ? 68 : 170,
                                        child: Center(
                                          child: Text(
                                            controller.pageLabelOrNumber(
                                              entry.index,
                                            ),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            textAlign: TextAlign.center,
                                            style: const TextStyle(
                                              fontSize: 22,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    childWhenDragging: Opacity(
                                      opacity: 0.35,
                                      child: keyedTile,
                                    ),
                                    onDragStarted: _onDragStarted,
                                    onDragUpdate: _onDragUpdate,
                                    onDragEnd: (_) => _stopAutoScroll(),
                                    onDragCompleted: _stopAutoScroll,
                                    child: keyedTile,
                                  );
                                }
                                return DragTarget<int>(
                                  onWillAcceptWithDetails: (details) =>
                                      !controller.readOnly &&
                                      details.data != entry.index &&
                                      controller.canReorderPage(details.data),
                                  onAcceptWithDetails: (details) =>
                                      _applyReorder(details.data, entry.index),
                                  builder: (context, candidates, rejects) {
                                    final active = candidates.isNotEmpty;
                                    return AnimatedContainer(
                                      duration: reduced
                                          ? Duration.zero
                                          : MeowoMotion.exitFast,
                                      curve: MeowoMotion.standard,
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(16),
                                        border: Border.all(
                                          color: active
                                              ? scheme.primary
                                              : Colors.transparent,
                                          width: 2,
                                        ),
                                      ),
                                      child: keyedTile,
                                    );
                                  },
                                );
                              }

                              final showEndDropTarget =
                                  !controller.readOnly &&
                                  pages.length > 1 &&
                                  entries.any(
                                    (e) => controller.canReorderPage(e.index),
                                  );
                              final itemCount =
                                  entries.length + (showEndDropTarget ? 1 : 0);
                              final shortViewport = media.size.height < 520;
                              final Widget content;
                              if (_listView) {
                                content = ListView.separated(
                                  key: _listKey,
                                  controller: _listScrollController,
                                  padding: EdgeInsets.all(shortViewport ? 10 : 14),
                                  itemCount: itemCount,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(height: 10),
                                  itemBuilder: (context, listIndex) {
                                    if (listIndex >= entries.length) {
                                      return buildEndDropTarget(listMode: true);
                                    }
                                    return buildReorderableEntry(
                                      entries[listIndex],
                                      listMode: true,
                                    );
                                  },
                                );
                              } else {
                                final columns = width < 420
                                    ? 2
                                    : width < 700
                                    ? 3
                                    : 4;
                                content = GridView.builder(
                                  key: _gridKey,
                                  controller: _gridScrollController,
                                  padding: EdgeInsets.all(shortViewport ? 10 : 14),
                                  gridDelegate:
                                      SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: columns,
                                        mainAxisSpacing: shortViewport ? 8 : 12,
                                        crossAxisSpacing: shortViewport ? 8 : 12,
                                        childAspectRatio: shortViewport ? 0.98 : 0.68,
                                      ),
                                  itemCount: itemCount,
                                  itemBuilder: (context, gridIndex) {
                                    if (gridIndex >= entries.length) {
                                      return buildEndDropTarget(
                                        listMode: false,
                                      );
                                    }
                                    return buildReorderableEntry(
                                      entries[gridIndex],
                                      listMode: false,
                                    );
                                  },
                                );
                              }
                              return AnimatedSwitcher(
                                duration: reduced
                                    ? Duration.zero
                                    : MeowoMotion.enterFast,
                                reverseDuration: reduced
                                    ? Duration.zero
                                    : MeowoMotion.exitFast,
                                switchInCurve: MeowoMotion.standard,
                                switchOutCurve: MeowoMotion.exit,
                                child: KeyedSubtree(
                                  key: ValueKey(
                                    _listView
                                        ? 'page-picker-list'
                                        : 'page-picker-grid',
                                  ),
                                  child: content,
                                ),
                              );
                            },
                          ),
                  ),
                  if (_multiSelect && !controller.readOnly)
                    Material(
                      key: const ValueKey('page-picker-bulk-bar'),
                      color: MeowoSurface.chromeColor(scheme),
                      child: SafeArea(
                        top: false,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            border: Border(
                              top: BorderSide(
                                color: MeowoSurface.dividerColor(scheme),
                              ),
                            ),
                          ),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            alignment: WrapAlignment.spaceBetween,
                            children: [
                              Text(
                                '${_selectedPageIds.length}',
                                style: Theme.of(context).textTheme.labelLarge
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              Wrap(
                                spacing: 4,
                                runSpacing: 4,
                                children: [
                                  TextButton.icon(
                                    key: const ValueKey('page-bulk-duplicate'),
                                    onPressed:
                                        _bulkBusy || _selectedPageIds.isEmpty
                                        ? null
                                        : () => unawaited(_runBulkDuplicate()),
                                    icon: const Icon(
                                      Icons.copy_outlined,
                                      size: 16,
                                    ),
                                    label: Text(l10n.pageBulkDuplicate),
                                  ),
                                  FilledButton.tonalIcon(
                                    key: const ValueKey('page-bulk-delete'),
                                    style: FilledButton.styleFrom(
                                      foregroundColor: scheme.error,
                                    ),
                                    onPressed:
                                        _bulkBusy ||
                                            _selectedPageIds.isEmpty ||
                                            pages.length <= 1
                                        ? null
                                        : () => unawaited(_runBulkDelete()),
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      size: 16,
                                    ),
                                    label: Text(l10n.pageBulkDelete),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          );
    if (widget.embedded) {
      return content;
    }
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SafeArea(
        top: false,
        child: SizedBox(
          key: const ValueKey('page-picker-sheet'),
          height: sheetHeight,
          child: content,
        ),
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
    List<PageSummary> pages,
  ) {
    if (widget.embedded) {
      // Compact, calm inspector header that keeps ~82% of the sidebar for
      // live page thumbnails & list rows instead of stacked form chrome.
      final shortViewport = MediaQuery.sizeOf(context).height < 520;
      return Padding(
        padding: EdgeInsets.fromLTRB(
          12,
          shortViewport ? 6 : 8,
          10,
          shortViewport ? 6 : 8,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('page-jump-field'),
                    controller: _jumpController,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    textInputAction: TextInputAction.go,
                    style: const TextStyle(
                      fontSize: 13,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                    onChanged: (_) {
                      if (_jumpError != null) setState(() => _jumpError = null);
                    },
                    onSubmitted: (_) => _submitJump(),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: MeowoSurface.blockColor(scheme),
                      hintText: l10n.jumpToPage,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(100),
                        borderSide: BorderSide.none,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(100),
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(100),
                        borderSide: BorderSide(
                          color: scheme.primary.withValues(alpha: 0.72),
                          width: 1.5,
                        ),
                      ),
                      suffixIconConstraints: const BoxConstraints(
                        minWidth: 34,
                        minHeight: 32,
                      ),
                      suffixIcon: IconButton(
                        key: const ValueKey('page-jump-go'),
                        tooltip: l10n.go,
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        onPressed: _submitJump,
                        icon: Icon(
                          Icons.arrow_forward,
                          size: MeowoIconSize.sm,
                          color: scheme.primary,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                MergeSemantics(
                  child: Tooltip(
                    message: controller.meta.isInfinite
                        ? l10n.infiniteAddSheet
                        : l10n.addNotePage,
                    child: OutlinedButton(
                      key: const ValueKey('page-picker-add-note'),
                      onPressed: controller.readOnly ? null : _insertNotePage,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(
                          MeowoControl.compactHeight,
                          MeowoControl.compactHeight,
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        backgroundColor: MeowoSurface.blockColor(scheme),
                        side: BorderSide.none,
                        shape: MeowoSurface.superellipse(MeowoRadius.sm),
                      ),
                      child: const Icon(
                        Icons.note_add_outlined,
                        size: MeowoIconSize.sm,
                      ),
                    ),
                  ),
                ),
                if (!controller.readOnly)
                  IconButton(
                    key: const ValueKey('page-picker-multiselect'),
                    tooltip: l10n.pageMultiSelect,
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: MeowoControl.toolbarIconConstraints,
                    isSelected: _multiSelect,
                    onPressed: _toggleMultiSelect,
                    icon: Icon(
                      _multiSelect
                          ? Icons.checklist_rtl
                          : Icons.checklist_outlined,
                      size: MeowoIconSize.md,
                      color: _multiSelect ? scheme.primary : null,
                    ),
                  ),
                IconButton(
                  key: const ValueKey('page-picker-view-toggle'),
                  tooltip: _listView ? l10n.viewGrid : l10n.viewList,
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: MeowoControl.toolbarIconConstraints,
                  onPressed: () {
                    setState(() {
                      _listView = !_listView;
                      _scrolledToCurrent = false;
                    });
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => _scrollToCurrent(),
                    );
                  },
                  icon: MeowoIconSwap(
                    child: Icon(
                      _listView
                          ? Icons.grid_view_outlined
                          : Icons.view_agenda_outlined,
                      key: ValueKey(_listView),
                      size: MeowoIconSize.md,
                    ),
                  ),
                ),
              ],
            ),
            if (_jumpError != null)
              Padding(
                padding: const EdgeInsets.only(top: 4, left: 4),
                child: Text(
                  _jumpError!,
                  style: MeowoType.captionStyle(scheme.error),
                ),
              ),
            SizedBox(height: shortViewport ? 4 : 6),
            Wrap(
              spacing: 5,
              runSpacing: 5,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 3),
                  child: Text(
                    pageCountText(l10n, pages.length),
                    style: MeowoType.captionStyle(
                      scheme.onSurfaceVariant,
                      tabularFigures: true,
                    ),
                  ),
                ),
                for (final item in [
                  ('all', l10n.filterAllPages),
                  if (controller.meta.isBook) ('notes', l10n.filterNotePages),
                  ('annotated', l10n.filterAnnotated),
                  if (controller.meta.isBook)
                    ('bookmarked', l10n.filterBookmarked),
                ])
                  ChoiceChip(
                    key: ValueKey('page-filter-${item.$1}'),
                    showCheckmark: false,
                    side: BorderSide.none,
                    backgroundColor: MeowoSurface.blockColor(scheme),
                    selectedColor: scheme.primaryContainer,
                    shape: MeowoSurface.superellipse(MeowoRadius.pill),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 0,
                    ),
                    labelPadding: const EdgeInsets.symmetric(horizontal: 2),
                    label: Text(
                      item.$2,
                      style: MeowoType.captionStyle(
                        _filter == item.$1
                            ? scheme.onPrimaryContainer
                            : scheme.onSurfaceVariant,
                        weight: _filter == item.$1
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                    selected: _filter == item.$1,
                    onSelected: (_) => setState(() {
                      _filter = item.$1;
                      _errorText = null;
                    }),
                  ),
              ],
            ),
            if (_errorText != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _errorText!,
                  key: const ValueKey('page-picker-error'),
                  style: TextStyle(color: scheme.error, fontSize: 12),
                ),
              ),
          ],
        ),
      );
    }
    final book = controller.meta.book;
    final bookLine = controller.meta.isBook
        ? [
            controller.meta.title,
            if (book != null && book.author.trim().isNotEmpty) book.author.trim(),
          ].join(' · ')
        : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  controller.meta.isInfinite
                      ? l10n.infiniteSheetsTitle
                      : l10n.pagePickerTitle,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (controller.meta.isBook)
                IconButton(
                  tooltip: l10n.bookSourceHint,
                  onPressed: () =>
                      showMessageDialog(context, l10n.bookSourceHint),
                  icon: const Icon(Icons.info_outline),
                ),
              IconButton(
                key: const ValueKey('page-picker-close'),
                tooltip: l10n.close,
                onPressed: () {
                  if (Navigator.of(context).canPop()) {
                    Navigator.of(context).pop();
                  }
                },
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          Text(
            pageCountText(l10n, pages.length),
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
          ),
          if (bookLine != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                bookLine,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
              ),
            ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('page-jump-field'),
                  controller: _jumpController,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  textInputAction: TextInputAction.go,
                  onChanged: (_) {
                    if (_jumpError != null) setState(() => _jumpError = null);
                  },
                  onSubmitted: (_) => _submitJump(),
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: l10n.jumpToPage,
                    hintText: l10n.jumpToPageHint(pages.length),
                    errorText: _jumpError,
                    errorMaxLines: 3,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: FilledButton(
                  key: const ValueKey('page-jump-go'),
                  onPressed: _submitJump,
                  child: Text(l10n.go),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final item in [
                  ('all', l10n.filterAllPages),
                  if (controller.meta.isBook) ('notes', l10n.filterNotePages),
                  ('annotated', l10n.filterAnnotated),
                  if (controller.meta.isBook)
                    ('bookmarked', l10n.filterBookmarked),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      key: ValueKey('page-filter-${item.$1}'),
                      label: Text(item.$2),
                      selected: _filter == item.$1,
                      onSelected: (_) => setState(() {
                        _filter = item.$1;
                        _errorText = null;
                      }),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    key: const ValueKey('page-picker-add-note'),
                    onPressed: controller.readOnly ? null : _insertNotePage,
                    icon: const Icon(Icons.note_add_outlined, size: 18),
                    label: Text(
                      controller.meta.isInfinite
                          ? l10n.infiniteAddSheet
                          : l10n.addNotePage,
                    ),
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('page-picker-view-toggle'),
                tooltip: _listView ? l10n.viewGrid : l10n.viewList,
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  setState(() {
                    _listView = !_listView;
                    _scrolledToCurrent = false;
                  });
                  WidgetsBinding.instance.addPostFrameCallback(
                    (_) => _scrollToCurrent(),
                  );
                },
                icon: MeowoIconSwap(
                  child: Icon(
                    _listView
                        ? Icons.grid_view_outlined
                        : Icons.view_agenda_outlined,
                    key: ValueKey(_listView),
                  ),
                ),
              ),
            ],
          ),
          if (_errorText != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _errorText!,
                key: const ValueKey('page-picker-error'),
                style: TextStyle(color: scheme.error, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}

String _pageTileSemanticLabel(
  AppLocalizations l10n,
  String pageToken,
  int displayIndex,
  int totalPages,
  String annotations, {
  bool isNamedSheet = false,
}) {
  if (isNamedSheet) {
    return '$pageToken (${displayIndex + 1}/$totalPages), $annotations';
  }
  final numericLabel = l10n.pageTileSemantic(
    displayIndex + 1,
    totalPages,
    annotations,
  );
  if (pageToken == '${displayIndex + 1}') return numericLabel;
  final numericPrefix = l10n.readingProgressFormat(
    displayIndex + 1,
    totalPages,
  );
  final tokenPrefix = l10n.readingProgressFormat(pageToken, totalPages);
  if (numericLabel.startsWith(numericPrefix)) {
    return '$tokenPrefix${numericLabel.substring(numericPrefix.length)}';
  }
  return '$tokenPrefix, $annotations';
}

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
  static const Duration _kThumbDebounce = Duration(milliseconds: 250);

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
      _triggerLoadNow();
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
        oldSummary.hasBody != summary.hasBody ||
        oldSummary.annotationCount != summary.annotationCount ||
        oldSummary.isNotePage != summary.isNotePage ||
        oldSummary.sourceIndex != summary.sourceIndex ||
        oldSummary.sourceAssetId != summary.sourceAssetId;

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
              summary.hasBody ? Icons.notes : Icons.description_outlined,
              color: scheme.outline,
              size: placeholderSize,
            ),
          );
        },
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
                              if (summary.hasBody) ...[
                                const SizedBox(width: 6),
                                Icon(
                                  Icons.notes,
                                  size: 14,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ],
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
                    if (canWrite && isInfinite)
                      IconButton(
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
                      ),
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
                    if (canWrite && isInfinite)
                      IconButton(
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
                      ),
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

