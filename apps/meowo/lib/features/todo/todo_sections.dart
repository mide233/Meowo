part of 'todo_screen.dart';

extension _TodoScreenSections on TodoScreenState {
  Widget _buildCompletionRing(
    BuildContext context, {
    required int completedCount,
    required int totalCount,
  }) {
    if (totalCount <= 0) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final progress = (completedCount / totalCount).clamp(0.0, 1.0);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: MeowoSurface.cardColor(scheme),
        borderRadius: BorderRadius.circular(MeowoRadius.pill),
        border: MeowoSurface.hairlineBorder(context),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(end: progress),
              duration: MeowoMotion.reduce(context)
                  ? Duration.zero
                  : MeowoMotion.enterMedium,
              curve: MeowoMotion.standard,
              builder: (context, val, _) => CircularProgressIndicator(
                value: val,
                strokeWidth: 2.2,
                backgroundColor: scheme.surfaceContainerHighest,
                color: scheme.primary,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '$completedCount/$totalCount',
            style: MeowoType.captionStyle(
              scheme.onSurfaceVariant,
              weight: FontWeight.w600,
              tabularFigures: true,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmbeddedTaskCard(
    BuildContext context,
    EmbeddedMarkdownTask task,
  ) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final sourceIcon = switch (task.sourceKind) {
      EmbeddedTaskSourceKind.memoBasic ||
      EmbeddedTaskSourceKind.memoDetail => Icons.chat_bubble_outline_rounded,
      EmbeddedTaskSourceKind.outlinePage => Icons.account_tree_outlined,
      EmbeddedTaskSourceKind.canvasCard
          when task.documentKind == DocumentKind.infinite =>
        Icons.open_with,
      EmbeddedTaskSourceKind.canvasCard
          when task.documentKind == DocumentKind.book =>
        Icons.menu_book_outlined,
      _ => Icons.description_outlined,
    };
    final resolvedTitle = task.sourceTitle.isNotEmpty
        ? task.sourceTitle
        : (task.isMemo ? l10n.memoTitle : l10n.untitled);
    final sourceLabel = (!task.isMemo &&
            task.documentKind != DocumentKind.infinite &&
            task.pageIndex != null)
        ? '$resolvedTitle · ${l10n.pageShort('${task.pageIndex! + 1}')}'
        : resolvedTitle;

    return Material(
      key: ValueKey('todo-embedded-item-${task.key}'),
      color: MeowoSurface.cardColor(scheme),
      borderRadius: BorderRadius.circular(MeowoRadius.md),
      child: Container(
        padding: const EdgeInsets.fromLTRB(6, 6, 10, 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(MeowoRadius.md),
          border: MeowoSurface.hairlineBorder(context),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              button: true,
              enabled: !todo.readOnly,
              checked: task.completed,
              label: task.title,
              child: InkWell(
                key: ValueKey('todo-embedded-toggle-${task.key}'),
                customBorder: const CircleBorder(),
                onTap: todo.readOnly
                    ? null
                    : () => unawaited(_toggleEmbeddedTask(task)),
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: MeowoIconSwap(
                    child: Icon(
                      task.completed
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      key: ValueKey(task.completed),
                      size: 22,
                      color: (task.completed
                              ? scheme.primary
                              : scheme.onSurfaceVariant)
                          .withValues(alpha: todo.readOnly ? 0.55 : 1.0),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.title,
                      style: MeowoType.bodyStyle(
                        task.completed
                            ? scheme.onSurfaceVariant
                            : scheme.onSurface,
                      ).copyWith(
                        decoration: task.completed
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Semantics(
                      button: true,
                      label: '${l10n.todoJumpToSource}: $sourceLabel',
                      child: InkWell(
                        key: ValueKey('todo-embedded-open-${task.key}'),
                        borderRadius: BorderRadius.circular(MeowoRadius.pill),
                        onTap: () => unawaited(_openEmbeddedSource(task)),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.secondaryContainer.withValues(
                              alpha: 0.65,
                            ),
                            borderRadius: BorderRadius.circular(
                              MeowoRadius.pill,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                sourceIcon,
                                size: 13,
                                color: scheme.onSecondaryContainer,
                              ),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  sourceLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: MeowoType.captionStyle(
                                    scheme.onSecondaryContainer,
                                    weight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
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
      ),
    );
  }

  Widget _buildEmbeddedEmptyContent(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.checklist_rtl_rounded, size: 56, color: scheme.outline),
        const SizedBox(height: 12),
        Text(
          l10n.todoFromNotesEmpty,
          style: Theme.of(context).textTheme.titleMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 6),
        Text(
          l10n.todoFromNotesEmptyBody,
          textAlign: TextAlign.center,
          style: MeowoType.bodyStyle(scheme.onSurfaceVariant),
        ),
      ],
    );
  }

  Widget _buildEmbeddedTasksBody(
    BuildContext context, {
    required bool wide,
    required List<EmbeddedMarkdownTask> visibleTasks,
  }) {
    if (visibleTasks.isEmpty) {
      return LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: (constraints.maxHeight - 56).clamp(0.0, double.infinity),
            ),
            child: Center(child: _buildEmbeddedEmptyContent(context)),
          ),
        ),
      );
    }

    final hPad = paneHorizontalPadding(context, wide: wide);
    return ListView.separated(
      key: const ValueKey('todo-embedded-list'),
      padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 18),
      itemCount: visibleTasks.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) =>
          _buildEmbeddedTaskCard(context, visibleTasks[index]),
    );
  }

  Widget _buildTaskItem(
    BuildContext context,
    TodoItemModel item, {
    required String today,
    required bool inlineDetail,
    bool allowLongPressSelect = true,
  }) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final isMultiSelected = _selectionMode && _selectedIds.contains(item.id);
    final tile = _TodoTaskTile(
      key: ValueKey('todo-item-${item.id}'),
      item: item,
      today: today,
      list: item.listId != null ? todo.listById(item.listId) : null,
      selected: inlineDetail && !_selectionMode && _selectedTaskId == item.id,
      multiSelectMode: _selectionMode,
      multiSelected: isMultiSelected,
      readOnly: todo.readOnly,
      onTap: _selectionMode
          ? () => _toggleSelectTask(item.id)
          : () => _openTaskDetail(item, inlineDetail: inlineDetail),
      onLongPress: (todo.readOnly || !allowLongPressSelect)
          ? null
          : () {
              if (!_selectionMode) {
                _enterSelectionMode(item.id);
              } else {
                _toggleSelectTask(item.id);
              }
            },
      onToggleComplete: () {
        if (_selectionMode) {
          _toggleSelectTask(item.id);
          return;
        }
        unawaited(HapticFeedback.selectionClick());
        unawaited(_guard(() => todo.toggleCompleted(item)));
      },
      onToggleImportant: () {
        if (_selectionMode) {
          _toggleSelectTask(item.id);
          return;
        }
        unawaited(HapticFeedback.selectionClick());
        unawaited(_guard(() => todo.toggleImportant(item)));
      },
      onOpenSourceRef: (!_selectionMode && item.sourceRef != null)
          ? () => unawaited(_openSourceRef(item.sourceRef!))
          : null,
    );
    if (todo.readOnly || _selectionMode) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: tile,
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: MeowoSwipeActionTile(
        key: ValueKey('todo-swipe-${item.id}'),
        actionRadius: MeowoRadius.md,
        startAction: MeowoSwipeAction(
          icon: item.isInMyDay(today)
              ? Icons.star_outline
              : Icons.wb_sunny_outlined,
          label: item.isInMyDay(today)
              ? l10n.todoImportant
              : l10n.todoAddToMyDay,
          backgroundColor: scheme.primaryContainer,
          foregroundColor: scheme.onPrimaryContainer,
          onTriggered: () async {
            unawaited(HapticFeedback.lightImpact());
            await _guard(() {
              if (item.isInMyDay(today)) {
                todo.toggleImportant(item);
              } else {
                todo.toggleMyDay(item);
              }
            });
          },
        ),
        endAction: MeowoSwipeAction(
          icon: Icons.delete_outline,
          label: l10n.delete,
          backgroundColor: scheme.errorContainer,
          foregroundColor: scheme.onErrorContainer,
          onTriggered: () async {
            unawaited(HapticFeedback.mediumImpact());
            await _confirmDeleteTask(item);
          },
        ),
        child: tile,
      ),
    );
  }

  void _enterSelectionMode([String? initialId]) {
    if (todo.readOnly || _showEmbeddedView) return;
    FocusManager.instance.primaryFocus?.unfocus();
    unawaited(HapticFeedback.selectionClick());
    _setState(() {
      _selectionMode = true;
      _selectedTaskId = null;
      if (initialId != null) _selectedIds.add(initialId);
    });
  }

  void _exitSelectionMode() {
    if (!_selectionMode && _selectedIds.isEmpty) return;
    _setState(() {
      _selectionMode = false;
      _selectedIds.clear();
    });
  }

  void _toggleSelectTask(String id) {
    unawaited(HapticFeedback.selectionClick());
    _setState(() {
      if (!_selectedIds.remove(id)) {
        _selectedIds.add(id);
      }
    });
  }

  Future<void> _confirmBatchDeleteTasks(List<TodoItemModel> selected) async {
    if (selected.isEmpty) return;
    final l10n = context.l10n;
    final ok = await showConfirmDialog(
      context,
      title: l10n.todoDeleteTask,
      content: Text(l10n.todoDeleteSelectedConfirm(selected.length)),
      confirmLabel: l10n.delete,
    );
    if (!ok || !mounted) return;
    await _guard(() {
      final ids = selected.map((i) => i.id).toList(growable: false);
      todo.batchDelete(ids);
      if (_selectedTaskId != null && ids.contains(_selectedTaskId)) {
        _selectedTaskId = null;
      }
      _exitSelectionMode();
    });
  }

  Future<void> _showBatchMoveListSheet(List<TodoItemModel> selected) async {
    if (selected.isEmpty) return;
    final l10n = context.l10n;
    const clearSentinel = '__meowo_default_tasks_list__';
    final picked = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetCtx) => SafeArea(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                child: Text(
                  l10n.todoMoveToList,
                  style: Theme.of(sheetCtx)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    ListTile(
                      key: const ValueKey('todo-batch-move-default'),
                      leading: const Icon(Icons.home_outlined),
                      title: Text(l10n.todoTasks),
                      onTap: () => Navigator.of(sheetCtx).pop(clearSentinel),
                    ),
                    for (final list in todo.lists)
                      ListTile(
                        key: ValueKey('todo-batch-move-${list.id}'),
                        leading: Icon(
                          Icons.list_rounded,
                          color: list.color != null ? Color(list.color!) : null,
                        ),
                        title: Text(
                          list.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => Navigator.of(sheetCtx).pop(list.id),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    await _guard(() {
      todo.batchMoveToList(
        selected.map((i) => i.id),
        picked == clearSentinel ? null : picked,
      );
      _exitSelectionMode();
    });
  }

  Widget _buildSelectionHeaderBar(
    BuildContext context, {
    required List<TodoItemModel> allVisible,
    required List<TodoItemModel> selectedItems,
    required bool wide,
  }) {
    final allSelected =
        allVisible.isNotEmpty && selectedItems.length == allVisible.length;
    return MeowoSelectionHeaderBar(
      barKey: const ValueKey('todo-selection-header'),
      closeKey: const ValueKey('todo-select-close'),
      selectAllKey: const ValueKey('todo-select-all'),
      hPad: paneHorizontalPadding(context, wide: wide),
      selectedCount: selectedItems.length,
      allSelected: allSelected,
      onClose: _exitSelectionMode,
      onToggleAll: allVisible.isEmpty
          ? null
          : () {
              _setState(() {
                if (allSelected) {
                  _selectedIds.clear();
                } else {
                  _selectedIds
                    ..clear()
                    ..addAll(allVisible.map((i) => i.id));
                }
              });
            },
    );
  }

  Widget _buildBatchActionBar(
    BuildContext context, {
    required List<TodoItemModel> selectedItems,
    required String today,
    required bool wide,
    bool floating = false,
  }) {
    final l10n = context.l10n;
    final hPad = paneHorizontalPadding(context, wide: wide);
    final hasSelection = selectedItems.isNotEmpty;
    final shouldComplete = selectedItems.any((i) => !i.completed);
    final shouldImportant = selectedItems.any((i) => !i.important);
    final shouldAddMyDay = selectedItems.any((i) => !i.isInMyDay(today));

    return MeowoBatchActionBar(
      barKey: const ValueKey('todo-batch-bar'),
      hPad: hPad,
      floating: floating,
      children: [
              MeowoBatchActionButton(
                horizontalPadding: 10,
                key: const ValueKey('todo-batch-complete'),
                icon: shouldComplete
                    ? Icons.check_circle_outline_rounded
                    : Icons.radio_button_unchecked,
                label: shouldComplete
                    ? l10n.todoMarkComplete
                    : l10n.todoMarkIncomplete,
                onPressed: !hasSelection
                    ? null
                    : () => _guard(() {
                        todo.batchSetCompleted(
                          selectedItems.map((i) => i.id),
                          shouldComplete,
                        );
                        _exitSelectionMode();
                      }),
              ),
              MeowoBatchActionButton(
                horizontalPadding: 10,
                key: const ValueKey('todo-batch-important'),
                icon: shouldImportant ? Icons.star_rounded : Icons.star_outline,
                label: l10n.todoImportant,
                onPressed: !hasSelection
                    ? null
                    : () => _guard(() {
                        todo.batchSetImportant(
                          selectedItems.map((i) => i.id),
                          shouldImportant,
                        );
                        _exitSelectionMode();
                      }),
              ),
              MeowoBatchActionButton(
                horizontalPadding: 10,
                key: const ValueKey('todo-batch-myday'),
                icon: Icons.wb_sunny_outlined,
                label: shouldAddMyDay
                    ? l10n.todoAddToMyDay
                    : l10n.todoRemoveFromMyDay,
                onPressed: !hasSelection
                    ? null
                    : () => _guard(() {
                        todo.batchSetMyDay(
                          selectedItems.map((i) => i.id),
                          shouldAddMyDay,
                        );
                        _exitSelectionMode();
                      }),
              ),
              MeowoBatchActionButton(
                horizontalPadding: 10,
                key: const ValueKey('todo-batch-move'),
                icon: Icons.drive_file_move_outlined,
                label: l10n.todoMoveToList,
                onPressed: !hasSelection
                    ? null
                    : () => unawaited(_showBatchMoveListSheet(selectedItems)),
              ),
              MeowoBatchActionButton(
                horizontalPadding: 10,
                key: const ValueKey('todo-batch-delete'),
                icon: Icons.delete_outline,
                label: l10n.delete,
                destructive: true,
                onPressed: !hasSelection
                    ? null
                    : () => unawaited(_confirmBatchDeleteTasks(selectedItems)),
              ),
      ],
    );
  }

  Widget _buildMainColumn(
    BuildContext context, {
    required bool wide,
    required bool inlineDetail,
  }) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final active = todo.activeItems;
    final completed = todo.completedItems;
    final today = todo.today;
    final heading = _currentHeading(context);
    final isMyDayView =
        !_showEmbeddedView && todo.filter == TodoSmartFilter.myDay;
    final selectedList =
        (!_showEmbeddedView && todo.filter == TodoSmartFilter.list)
        ? todo.listById(todo.selectedListId)
        : null;
    final visibleEmbedded = _showEmbeddedView
        ? _visibleEmbeddedTasks(l10n)
        : const <EmbeddedMarkdownTask>[];
    final displayCompletedCount = _showEmbeddedView
        ? visibleEmbedded.where((t) => t.completed).length
        : completed.length;
    final displayTotalCount = _showEmbeddedView
        ? visibleEmbedded.length
        : (active.length + completed.length);
    final allVisibleTasks = _showEmbeddedView
        ? const <TodoItemModel>[]
        : [...active, if (todo.showCompleted) ...completed];
    final effectiveSelectionMode = _selectionMode && !_showEmbeddedView;
    final selectedTasks = effectiveSelectionMode
        ? [
            for (final item in allVisibleTasks)
              if (_selectedIds.contains(item.id)) item,
          ]
        : const <TodoItemModel>[];

    final hPad = paneHorizontalPadding(context, wide: wide);
    final embeddedPortraitScroll = !wide && !widget.showPortraitChrome;
    final portraitHeaderWidgets = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: MeowoPressScale(
                  child: Material(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(MeowoRadius.sm),
                    child: InkWell(
                      key: const ValueKey('todo-heading-selector'),
                      borderRadius: BorderRadius.circular(MeowoRadius.sm),
                      onTap: _openListsSheet,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 3,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                isMyDayView
                                    ? '$heading · $today'
                                    : '$heading · ${todoCountText(l10n, displayTotalCount)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: MeowoType.labelStyle(
                                  scheme.onSurface,
                                  weight: FontWeight.w600,
                                  tabularFigures: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: MeowoIconSize.sm,
                              color: scheme.onSurfaceVariant,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (!todo.readOnly && isMyDayView) ...[
              IconButton(
                key: const ValueKey('todo-myday-suggestions-btn'),
                tooltip: l10n.todoSuggestions,
                constraints: MeowoControl.toolbarIconConstraints,
                visualDensity: VisualDensity.compact,
                onPressed: _openMyDaySuggestions,
                icon: Icon(
                  Icons.lightbulb_outline_rounded,
                  size: MeowoIconSize.md,
                  color: scheme.primary,
                ),
              ),
              const SizedBox(width: 4),
            ],
            if (!todo.readOnly &&
                !_showEmbeddedView &&
                displayTotalCount > 0) ...[
              IconButton(
                key: const ValueKey('todo-select-toggle'),
                tooltip: effectiveSelectionMode ? l10n.close : l10n.select,
                constraints: MeowoControl.toolbarIconConstraints,
                visualDensity: VisualDensity.compact,
                onPressed: effectiveSelectionMode
                    ? _exitSelectionMode
                    : _enterSelectionMode,
                icon: Icon(
                  effectiveSelectionMode
                      ? Icons.close_rounded
                      : Icons.checklist_rounded,
                  size: MeowoIconSize.md,
                  color: effectiveSelectionMode ? scheme.primary : null,
                ),
              ),
              const SizedBox(width: 2),
            ],
            _buildCompletionRing(
              context,
              completedCount: displayCompletedCount,
              totalCount: displayTotalCount,
            ),
            if (!todo.readOnly && selectedList != null) ...[
              const SizedBox(width: 4),
              MeowoAnchoredMenuButton<String>(
                tooltip: l10n.more,
                icon: const Icon(Icons.more_horiz, size: MeowoIconSize.md),
                iconConstraints: MeowoControl.toolbarIconConstraints,
                onSelected: (v) =>
                    _handleListMenuAction(v, selectedList),
                itemBuilder: (context) => _buildListMenuItems(l10n),
              ),
            ],
          ],
        ),
      ),
      _buildCompactFilterStrip(context),
      const SizedBox(height: 6),
    ];

    final taskSlivers = <Widget>[
      if (!todo.readOnly &&
          !effectiveSelectionMode &&
          todo.query.isEmpty &&
          todo.filter != TodoSmartFilter.planned &&
          active.length > 1)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            hPad,
            4,
            hPad,
            completed.isEmpty ? 16 : 0,
          ),
          sliver: SliverReorderableList(
            itemCount: active.length,
            proxyDecorator: (child, index, animation) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                elevation: 4,
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(MeowoRadius.md),
                clipBehavior: Clip.antiAlias,
                child: child,
              ),
            ),
            onReorderItem: (oldIndex, newIndex) {
              unawaited(HapticFeedback.mediumImpact());
              unawaited(
                _guard(
                  () => todo.reorderActiveItems(
                    oldIndex,
                    newIndex > oldIndex ? newIndex + 1 : newIndex,
                  ),
                ),
              );
            },
            itemBuilder: (context, index) {
              final item = active[index];
              return ReorderableDelayedDragStartListener(
                key: ValueKey('todo-reorder-${item.id}'),
                index: index,
                child: _buildTaskItem(
                  context,
                  item,
                  today: today,
                  inlineDetail: inlineDetail,
                  allowLongPressSelect: false,
                ),
              );
            },
          ),
        )
      else if (active.isNotEmpty)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            hPad,
            4,
            hPad,
            completed.isEmpty ? 16 : 0,
          ),
          sliver: SliverList.builder(
            itemCount: active.length,
            itemBuilder: (context, index) => _buildTaskItem(
              context,
              active[index],
              today: today,
              inlineDetail: inlineDetail,
            ),
          ),
        ),
      if (completed.isNotEmpty) ...[
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            hPad,
            active.isEmpty ? 4 : 6,
            hPad,
            todo.showCompleted ? 8 : 16,
          ),
          sliver: SliverToBoxAdapter(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Material(
                color: MeowoSurface.cardColor(scheme),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(MeowoRadius.pill),
                  side: BorderSide(
                    color: MeowoSurface.dividerColor(scheme),
                    width: 0.75,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: todo.toggleShowCompleted,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 5,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AnimatedRotation(
                          turns: todo.showCompleted ? 0.25 : 0.0,
                          duration: MeowoMotion.reduce(context)
                              ? Duration.zero
                              : MeowoMotion.exitFast,
                          child: Icon(
                            Icons.chevron_right,
                            size: MeowoIconSize.xs,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          l10n.todoCompletedSection(completed.length),
                          style: MeowoType.captionStyle(
                            scheme.onSurfaceVariant,
                            weight: FontWeight.w600,
                            tabularFigures: true,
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
        if (todo.showCompleted)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 16),
            sliver: SliverList.builder(
              itemCount: completed.length,
              itemBuilder: (context, index) => _buildTaskItem(
                context,
                completed[index],
                today: today,
                inlineDetail: inlineDetail,
              ),
            ),
          ),
      ],
    ];

    final emptyTasksContent = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 42),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            todo.query.trim().isNotEmpty
                ? Icons.search_off_rounded
                : _currentHeadingIcon(),
            size: 56,
            color: scheme.outline,
          ),
          const SizedBox(height: 12),
          Text(
            todo.query.trim().isNotEmpty
                ? l10n.searchNoResults
                : l10n.todoEmptyTitle,
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          if (todo.query.trim().isEmpty) ...[
            const SizedBox(height: 6),
            Text(
              l10n.todoEmptyBody,
              textAlign: TextAlign.center,
              style: MeowoType.bodyStyle(scheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );

    final selectionHeader = MeowoReveal(
      visible: effectiveSelectionMode,
      slideOffset: const Offset(0, -0.2),
      alignment: Alignment.topCenter,
      child: effectiveSelectionMode
          ? _buildSelectionHeaderBar(
              context,
              allVisible: allVisibleTasks,
              selectedItems: selectedTasks,
              wide: wide,
            )
          : const SizedBox.shrink(),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (todo.readOnly && (wide || widget.showPortraitChrome))
          const MeowoReadOnlyBanner(),
        if (wide) ...[
          Builder(
            builder: (context) {
              final compactWide = MediaQuery.sizeOf(context).width < 960;
              return Padding(
                padding: EdgeInsets.fromLTRB(
                  hPad,
                  compactWide ? 12 : 22,
                  hPad,
                  compactWide ? 6 : 10,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            heading,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isMyDayView
                                ? '$today · ${todoCountText(l10n, displayTotalCount)}'
                                : todoCountText(l10n, displayTotalCount),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeowoType.captionStyle(
                              scheme.onSurfaceVariant,
                              tabularFigures: true,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!todo.readOnly && isMyDayView) ...[
                      IconButton(
                        key: const ValueKey('todo-myday-suggestions-btn'),
                        tooltip: l10n.todoSuggestions,
                        onPressed: _openMyDaySuggestions,
                        icon: Icon(
                          Icons.lightbulb_outline_rounded,
                          size: MeowoIconSize.md,
                          color: scheme.primary,
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                    if (!todo.readOnly &&
                        !_showEmbeddedView &&
                        displayTotalCount > 0) ...[
                      IconButton(
                        key: const ValueKey('todo-select-toggle'),
                        tooltip: effectiveSelectionMode
                            ? l10n.close
                            : l10n.select,
                        onPressed: effectiveSelectionMode
                            ? _exitSelectionMode
                            : _enterSelectionMode,
                        icon: Icon(
                          effectiveSelectionMode
                              ? Icons.close_rounded
                              : Icons.checklist_rounded,
                          size: MeowoIconSize.md,
                          color: effectiveSelectionMode ? scheme.primary : null,
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                    _buildCompletionRing(
                      context,
                      completedCount: displayCompletedCount,
                      totalCount: displayTotalCount,
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: compactWide ? 176 : 240,
                      child: _buildSearchField(context),
                    ),
                    if (!todo.readOnly && selectedList != null) ...[
                      const SizedBox(width: 8),
                      MeowoAnchoredMenuButton<String>(
                        tooltip: l10n.more,
                        icon: const Icon(
                          Icons.more_vert,
                          size: MeowoIconSize.md,
                        ),
                        onSelected: (v) =>
                            _handleListMenuAction(v, selectedList),
                        itemBuilder: (context) => _buildListMenuItems(l10n),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ] else if (widget.showPortraitChrome) ...[
          // Portrait standalone fallback: ZERO sidebar/drawer.
          MeowoHomeTopBar(
            workspace: widget.workspace,
            trailingActions: [
              IconButton(
                key: const ValueKey('todo-lists-sheet-btn'),
                tooltip: l10n.todoLists,
                onPressed: _openListsSheet,
                icon: const Icon(
                  Icons.format_list_bulleted_rounded,
                  size: MeowoIconSize.md,
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 4),
            child: _buildSearchField(context),
          ),
          ...portraitHeaderWidgets,
        ],
        if (!embeddedPortraitScroll) selectionHeader,
        Expanded(
          child: embeddedPortraitScroll
              ? Builder(
                  builder: (context) {
                    final pageColor = MeowoSurface.pageColor(scheme);
                    final hasFloatingBottomBar =
                        effectiveSelectionMode ||
                        (!_showEmbeddedView && !todo.readOnly);
                    final effectiveBottomInset =
                        widget.bottomContentInset +
                        (hasFloatingBottomBar ? _portraitBottomBarHeight : 0.0);
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        CustomScrollView(
                          slivers: [
                            SliverToBoxAdapter(
                              child: SizedBox(
                                height:
                                    widget.topContentInset +
                                    _portraitPinnedHeaderHeight,
                              ),
                            ),
                            if (_showEmbeddedView)
                              if (visibleEmbedded.isEmpty)
                                SliverFillRemaining(
                                  hasScrollBody: false,
                                  child: Padding(
                                    padding: const EdgeInsets.all(28),
                                    child: Center(
                                      child: _buildEmbeddedEmptyContent(
                                        context,
                                      ),
                                    ),
                                  ),
                                )
                              else
                                SliverPadding(
                                  key: const ValueKey('todo-embedded-list'),
                                  padding: EdgeInsets.fromLTRB(
                                    hPad,
                                    4,
                                    hPad,
                                    18,
                                  ),
                                  sliver: SliverList.separated(
                                    itemCount: visibleEmbedded.length,
                                    separatorBuilder: (_, _) =>
                                        const SizedBox(height: 8),
                                    itemBuilder: (context, index) =>
                                        _buildEmbeddedTaskCard(
                                          context,
                                          visibleEmbedded[index],
                                        ),
                                  ),
                                )
                            else if (active.isEmpty && completed.isEmpty)
                              SliverToBoxAdapter(
                                child: Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    hPad,
                                    4,
                                    hPad,
                                    16,
                                  ),
                                  child: emptyTasksContent,
                                ),
                              )
                            else
                              ...taskSlivers,
                            SliverToBoxAdapter(
                              child: SizedBox(
                                height: effectiveBottomInset + 12.0,
                              ),
                            ),
                          ],
                        ),
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: ValueListenableBuilder<double>(
                            valueListenable:
                                widget.topHeaderCollapseOffset ??
                                _kZeroTodoHeaderCollapse,
                            child: MeowoHeightReporter(
                              onHeightChanged: (h) {
                                if (!mounted ||
                                    (h - _portraitPinnedHeaderHeight).abs() <=
                                        0.5) {
                                  return;
                                }
                                _setState(
                                  () => _portraitPinnedHeaderHeight = h,
                                );
                              },
                              child: ColoredBox(
                                color: pageColor,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    ...portraitHeaderWidgets,
                                    selectionHeader,
                                  ],
                                ),
                              ),
                            ),
                            builder: (context, collapsePx, child) {
                              final dy = (widget.topContentInset - collapsePx)
                                  .clamp(0.0, widget.topContentInset);
                              return Transform.translate(
                                offset: Offset(0, dy),
                                child: child,
                              );
                            },
                          ),
                        ),
                        if (hasFloatingBottomBar) ...[
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: MeowoBottomScrim(
                              color: pageColor,
                              height: effectiveBottomInset + 20.0,
                            ),
                          ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: widget.bottomContentInset,
                            child: MeowoHeightReporter(
                              onHeightChanged: (h) {
                                if (!mounted ||
                                    (h - _portraitBottomBarHeight).abs() <=
                                        0.5) {
                                  return;
                                }
                                _setState(() => _portraitBottomBarHeight = h);
                              },
                              child: effectiveSelectionMode
                                  ? _buildBatchActionBar(
                                      context,
                                      selectedItems: selectedTasks,
                                      today: today,
                                      wide: wide,
                                      floating: true,
                                    )
                                  : _buildQuickAddBar(
                                      context,
                                      wide: wide,
                                      floating: true,
                                    ),
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                )
              : (_showEmbeddedView
                    ? _buildEmbeddedTasksBody(
                        context,
                        wide: wide,
                        visibleTasks: visibleEmbedded,
                      )
                    : active.isEmpty && completed.isEmpty
                    ? ListView(
                        padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 16),
                        children: [emptyTasksContent],
                      )
                    : CustomScrollView(slivers: taskSlivers)),
        ),
        if (!embeddedPortraitScroll)
          if (effectiveSelectionMode)
            _buildBatchActionBar(
              context,
              selectedItems: selectedTasks,
              today: today,
              wide: wide,
            )
          else if (!_showEmbeddedView)
            _buildQuickAddBar(context, wide: wide),
      ],
    );
  }
}
