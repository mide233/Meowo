part of 'todo_screen.dart';

class _TodoDetailPanel extends StatefulWidget {
  const _TodoDetailPanel({
    super.key,
    required this.controller,
    required this.workspace,
    required this.taskId,
    required this.onClose,
    this.onOpenSourceRef,
    this.scrollController,
    this.docked = false,
  });

  final TodoController controller;
  final WorkspaceController workspace;
  final String taskId;
  final VoidCallback onClose;
  final ValueChanged<SourceRef>? onOpenSourceRef;
  final ScrollController? scrollController;
  final bool docked;

  @override
  State<_TodoDetailPanel> createState() => _TodoDetailPanelState();
}

class _TodoDetailPanelState extends State<_TodoDetailPanel> {
  final TextEditingController _title = TextEditingController();
  final TextEditingController _note = TextEditingController();
  final TextEditingController _newStep = TextEditingController();
  Timer? _saveDebounce;
  String? _loadedId;
  TodoItemModel? _cachedItem;
  bool _deleted = false;

  TodoItemModel? get _liveItem => widget.controller.items
      .where((i) => i.id == widget.taskId)
      .firstOrNull;

  TodoItemModel? get _item {
    final live = _liveItem;
    if (live != null) _cachedItem = live;
    return _cachedItem;
  }

  void _syncFromItem(TodoItemModel item) {
    if (_loadedId == item.id) return;
    _loadedId = item.id;
    _cachedItem = item;
    _title.text = item.title;
    _note.text = item.note;
  }

  void _scheduleSave() {
    if (widget.controller.readOnly || _deleted) return;
    _saveDebounce?.cancel();
    _saveDebounce = Timer(
      const Duration(milliseconds: 500),
      () => _flushTitleAndNote(fromDispose: false, restoreEmptyTitle: false),
    );
  }

  void _runSafely(VoidCallback fn) {
    try {
      fn();
    } catch (error) {
      if (!mounted) return;
      showPlainErrorSnackBar(context, error);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.workspace.registerBackgroundFlushHook(_onBackgroundFlush);
  }

  @override
  void didUpdateWidget(covariant _TodoDetailPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspace != widget.workspace) {
      oldWidget.workspace.unregisterBackgroundFlushHook(_onBackgroundFlush);
      widget.workspace.registerBackgroundFlushHook(_onBackgroundFlush);
    }
    if (oldWidget.taskId != widget.taskId) {
      _saveDebounce?.cancel();
      _deleted = false;
      _cachedItem = null;
      _loadedId = null;
      _newStep.clear();
    }
  }

  void _onBackgroundFlush() {
    if (!_flushTitleAndNote(fromDispose: false)) {
      throw StateError('Unable to save todo edits.');
    }
  }

  @override
  void dispose() {
    widget.workspace.unregisterBackgroundFlushHook(_onBackgroundFlush);
    _saveDebounce?.cancel();
    if (!_deleted) {
      _flushTitleAndNote(fromDispose: true);
    }
    _title.dispose();
    _note.dispose();
    _newStep.dispose();
    super.dispose();
  }

  void _requestCloseFromDismiss() {
    if (_deleted || !mounted) return;
    if (_flushTitleAndNote(fromDispose: false)) {
      widget.onClose();
    }
  }

  bool flushBeforeLeave() => _flushTitleAndNote(fromDispose: false);

  void _handleOpenSourceRef(SourceRef ref) {
    if (_deleted || !mounted) return;
    if (!_flushTitleAndNote(fromDispose: false)) return;
    widget.onOpenSourceRef?.call(ref);
  }

  bool _flushTitleAndNote({
    required bool fromDispose,
    bool restoreEmptyTitle = true,
  }) {
    final item = _item;
    if (item == null || widget.controller.readOnly || _deleted) return true;
    final nextTitle = _title.text.trim();
    final nextNote = _note.text;
    final titleChanged = nextTitle.isNotEmpty && nextTitle != item.title;
    final noteChanged = nextNote != item.note;
    if (!fromDispose &&
        restoreEmptyTitle &&
        nextTitle.isEmpty &&
        _title.text != item.title) {
      _title.text = item.title;
    }
    if (!titleChanged && !noteChanged) return true;
    try {
      if (fromDispose) {
        widget.controller.repository.updateTodoItem(
          id: item.id,
          title: titleChanged ? nextTitle : null,
          note: noteChanged ? nextNote : null,
        );
        scheduleMicrotask(widget.controller.refresh);
      } else {
        _cachedItem = widget.controller.updateTask(
          id: item.id,
          title: titleChanged ? nextTitle : null,
          note: noteChanged ? nextNote : null,
        );
      }
      return true;
    } catch (error) {
      if (!fromDispose && mounted) {
        showPlainErrorSnackBar(context, error);
      }
      return false;
    }
  }

  Future<void> _pickDueDate(TodoItemModel item) async {
    final now = DateTime.now();
    final initial = parseIsoDate(item.dueDate) ?? now;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    _runSafely(() {
      _cachedItem = widget.controller.setDueDate(item, formatIsoDate(picked));
    });
  }

  Widget _sectionBox(BuildContext context, {required Widget child}) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: widget.docked
          ? MeowoSurface.cardColor(scheme)
          : MeowoSurface.floatingTileColor(scheme),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(MeowoRadius.md),
        side: BorderSide(
          color: MeowoSurface.dividerColor(scheme),
          width: 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }

  Color? _modalChipBackground(ColorScheme scheme) => widget.docked
      ? null
      : (scheme.brightness == Brightness.dark
            ? MeowoSurface.floatingColor(scheme)
            : MeowoSurface.cardColor(scheme));

  BorderSide? _modalChipSide(ColorScheme scheme) => widget.docked
      ? null
      : BorderSide(color: MeowoSurface.dividerColor(scheme), width: 0.8);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final readOnly = widget.controller.readOnly;

    final content = ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final item = _item;
        if (item == null) {
          return const SizedBox.shrink();
        }
        _syncFromItem(item);
        final now = DateTime.now();
        final today = widget.controller.today;
        final tomorrow = formatIsoDate(
          DateTime(now.year, now.month, now.day + 1),
        );
        final nextWeek = formatIsoDate(
          DateTime(now.year, now.month, now.day + 7),
        );
        final createdDate = formatIsoDate(
          DateTime.fromMillisecondsSinceEpoch(item.createdAt),
        );

        return Column(
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: MeowoControl.inspectorHeaderHeight,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        l10n.todoTaskDetail,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    IconButton(
                      tooltip: l10n.close,
                      constraints: MeowoControl.toolbarIconConstraints,
                      icon: const Icon(Icons.close, size: MeowoIconSize.md),
                      onPressed: () {
                        if (_flushTitleAndNote(fromDispose: false)) {
                          widget.onClose();
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: MeowoSurface.dividerColor(scheme)),
            Expanded(
              child: ListView(
                controller: widget.scrollController,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                children: [
                  _sectionBox(
                    context,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              IconButton(
                                tooltip: item.completed
                                    ? l10n.todoMarkIncomplete
                                    : l10n.todoMarkComplete,
                                constraints:
                                    MeowoControl.toolbarIconConstraints,
                                visualDensity: VisualDensity.compact,
                                onPressed: readOnly
                                    ? null
                                    : () => _runSafely(() {
                                          _cachedItem = widget.controller
                                              .toggleCompleted(item);
                                        }),
                                icon: MeowoIconSwap(
                                  child: Icon(
                                    item.completed
                                        ? Icons.check_circle
                                        : Icons.radio_button_unchecked,
                                    key: ValueKey(item.completed),
                                    size: MeowoIconSize.md,
                                    color: item.completed
                                        ? scheme.primary
                                        : scheme.outline,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: TextField(
                                  controller: _title,
                                  enabled: !readOnly,
                                  maxLines: null,
                                  style: Theme.of(context).textTheme.titleMedium
                                      ?.copyWith(
                                        decoration: item.completed
                                            ? TextDecoration.lineThrough
                                            : null,
                                      ),
                                  onChanged: (_) => _scheduleSave(),
                                  onSubmitted: (_) =>
                                      _flushTitleAndNote(fromDispose: false),
                                  decoration:
                                      MeowoSurface.borderlessInputDecoration(),
                                ),
                              ),
                              IconButton(
                                tooltip: l10n.todoImportant,
                                constraints:
                                    MeowoControl.toolbarIconConstraints,
                                visualDensity: VisualDensity.compact,
                                onPressed: readOnly
                                    ? null
                                    : () => _runSafely(() {
                                          _cachedItem = widget.controller
                                              .toggleImportant(item);
                                        }),
                                icon: MeowoIconSwap(
                                  child: Icon(
                                    item.important
                                        ? Icons.star
                                        : Icons.star_border,
                                    key: ValueKey(item.important),
                                    size: MeowoIconSize.md,
                                    color: item.important
                                        ? scheme.primary
                                        : scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Divider(
                            height: 16,
                            color: MeowoSurface.dividerColor(scheme),
                          ),
                          for (final step in item.steps)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Row(
                                children: [
                                  Checkbox(
                                    value: step.completed,
                                    visualDensity: VisualDensity.compact,
                                    onChanged: readOnly
                                        ? null
                                        : (_) => _runSafely(() {
                                              _cachedItem = widget.controller
                                                  .toggleStep(item, step.id);
                                            }),
                                  ),
                                  Expanded(
                                    child: Text(
                                      step.title,
                                      style: MeowoType.bodyStyle(
                                        step.completed
                                            ? scheme.onSurfaceVariant
                                            : scheme.onSurface,
                                      ).copyWith(
                                        decoration: step.completed
                                            ? TextDecoration.lineThrough
                                            : null,
                                      ),
                                    ),
                                  ),
                                  if (!readOnly)
                                    IconButton(
                                      tooltip: l10n.delete,
                                      constraints:
                                          MeowoControl.cardIconConstraints,
                                      visualDensity: VisualDensity.compact,
                                      icon: const Icon(
                                        Icons.close,
                                        size: MeowoIconSize.xs,
                                      ),
                                      onPressed: () => _runSafely(() {
                                        _cachedItem = widget.controller
                                            .deleteStep(item, step.id);
                                      }),
                                    ),
                                ],
                              ),
                            ),
                          if (!readOnly)
                            Row(
                              children: [
                                Icon(
                                  Icons.add,
                                  size: MeowoIconSize.sm,
                                  color: scheme.primary,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: TextField(
                                    key: const ValueKey('todo-add-step-input'),
                                    controller: _newStep,
                                    textInputAction: TextInputAction.done,
                                    onSubmitted: (val) {
                                      if (val.trim().isEmpty) return;
                                      _runSafely(() {
                                        _cachedItem = widget.controller.addStep(
                                          item,
                                          val,
                                        );
                                        _newStep.clear();
                                      });
                                    },
                                    style: MeowoType.bodyStyle(
                                      scheme.onSurface,
                                    ),
                                    decoration:
                                        MeowoSurface.borderlessInputDecoration(
                                          hintText: l10n.todoAddStepHint,
                                          hintStyle: MeowoType.bodyStyle(
                                            scheme.onSurfaceVariant,
                                          ),
                                        ),
                                  ),
                                ),
                                ValueListenableBuilder<TextEditingValue>(
                                  valueListenable: _newStep,
                                  builder: (context, value, _) {
                                    final canAdd = value.text.trim().isNotEmpty;
                                    return IconButton(
                                      key: const ValueKey('todo-add-step-btn'),
                                      tooltip: l10n.todoAddStepHint,
                                      constraints:
                                          MeowoControl.cardIconConstraints,
                                      visualDensity: VisualDensity.compact,
                                      icon: Icon(
                                        Icons.check,
                                        size: MeowoIconSize.sm,
                                        color: canAdd
                                            ? scheme.primary
                                            : scheme.onSurfaceVariant
                                                  .withValues(alpha: 0.40),
                                      ),
                                      onPressed: canAdd
                                          ? () {
                                              final val = _newStep.text.trim();
                                              if (val.isEmpty) return;
                                              _runSafely(() {
                                                _cachedItem = widget.controller
                                                    .addStep(item, val);
                                                _newStep.clear();
                                              });
                                            }
                                          : null,
                                    );
                                  },
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  _sectionBox(
                    context,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.vertical(
                              top: Radius.circular(MeowoRadius.md),
                            ),
                          ),
                          leading: Icon(
                            Icons.wb_sunny_outlined,
                            size: MeowoIconSize.sm,
                            color: item.isInMyDay(today)
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                          title: Text(
                            item.isInMyDay(today)
                                ? l10n.todoAddedToMyDay
                                : l10n.todoAddToMyDay,
                            style: MeowoType.bodyStyle(
                              item.isInMyDay(today)
                                  ? scheme.primary
                                  : scheme.onSurface,
                              weight: FontWeight.w500,
                            ),
                          ),
                          trailing: item.isInMyDay(today) && !readOnly
                              ? const Icon(Icons.close, size: MeowoIconSize.xs)
                              : null,
                          onTap: readOnly
                              ? null
                              : () => _runSafely(() {
                                    _cachedItem = widget.controller.toggleMyDay(
                                      item,
                                    );
                                  }),
                        ),
                        Divider(
                          height: 1,
                          indent: 14,
                          endIndent: 14,
                          color: MeowoSurface.dividerColor(scheme),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 12, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.calendar_today_outlined,
                                    size: MeowoIconSize.sm,
                                    color: item.dueDate != null
                                        ? scheme.primary
                                        : scheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      item.dueDate ?? l10n.todoAddDueDate,
                                      style: MeowoType.bodyStyle(
                                        item.dueDate != null
                                            ? scheme.primary
                                            : scheme.onSurface,
                                        weight: FontWeight.w500,
                                        tabularFigures: true,
                                      ),
                                    ),
                                  ),
                                  if (item.dueDate != null && !readOnly)
                                    IconButton(
                                      constraints:
                                          MeowoControl.cardIconConstraints,
                                      visualDensity: VisualDensity.compact,
                                      tooltip: l10n.todoClearDate,
                                      icon: const Icon(
                                        Icons.close,
                                        size: MeowoIconSize.xs,
                                      ),
                                      onPressed: () => _runSafely(() {
                                        _cachedItem = widget.controller
                                            .setDueDate(item, null);
                                      }),
                                    ),
                                ],
                              ),
                              if (!readOnly) ...[
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    ActionChip(
                                      backgroundColor: _modalChipBackground(
                                        scheme,
                                      ),
                                      side: _modalChipSide(scheme),
                                      label: Text(l10n.todoDueToday),
                                      onPressed: () => _runSafely(() {
                                        _cachedItem = widget.controller
                                            .setDueDate(item, today);
                                      }),
                                    ),
                                    ActionChip(
                                      backgroundColor: _modalChipBackground(
                                        scheme,
                                      ),
                                      side: _modalChipSide(scheme),
                                      label: Text(l10n.todoDueTomorrow),
                                      onPressed: () => _runSafely(() {
                                        _cachedItem = widget.controller
                                            .setDueDate(item, tomorrow);
                                      }),
                                    ),
                                    ActionChip(
                                      backgroundColor: _modalChipBackground(
                                        scheme,
                                      ),
                                      side: _modalChipSide(scheme),
                                      label: Text(l10n.todoDueNextWeek),
                                      onPressed: () => _runSafely(() {
                                        _cachedItem = widget.controller
                                            .setDueDate(item, nextWeek);
                                      }),
                                    ),
                                    ActionChip(
                                      backgroundColor: _modalChipBackground(
                                        scheme,
                                      ),
                                      side: _modalChipSide(scheme),
                                      label: Text(l10n.todoPickDate),
                                      onPressed: () => _pickDueDate(item),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (!readOnly || item.recurrence != null) ...[
                    _sectionBox(
                      context,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.repeat_rounded,
                                  size: MeowoIconSize.sm,
                                  color: item.recurrence != null
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  l10n.todoRepeat,
                                  style: MeowoType.captionStyle(
                                    scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                ChoiceChip(
                                  key: const ValueKey('todo-repeat-none'),
                                  backgroundColor: _modalChipBackground(scheme),
                                  side: item.recurrence == null
                                      ? null
                                      : _modalChipSide(scheme),
                                  label: Text(l10n.todoRepeatNone),
                                  selected: item.recurrence == null,
                                  onSelected: readOnly
                                      ? null
                                      : (_) => _runSafely(() {
                                          _cachedItem = widget.controller
                                              .setRecurrence(item, null);
                                        }),
                                ),
                                for (final freq in TodoRecurrenceFreq.values)
                                  ChoiceChip(
                                    key: ValueKey('todo-repeat-${freq.wire}'),
                                    backgroundColor: _modalChipBackground(
                                      scheme,
                                    ),
                                    side: item.recurrence?.freq == freq
                                        ? null
                                        : _modalChipSide(scheme),
                                    label: Text(switch (freq) {
                                      TodoRecurrenceFreq.daily =>
                                        l10n.todoRepeatDaily,
                                      TodoRecurrenceFreq.weekdays =>
                                        l10n.todoRepeatWeekdays,
                                      TodoRecurrenceFreq.weekly =>
                                        l10n.todoRepeatWeekly,
                                      TodoRecurrenceFreq.monthly =>
                                        l10n.todoRepeatMonthly,
                                    }),
                                    selected: item.recurrence?.freq == freq,
                                    onSelected: readOnly
                                        ? null
                                        : (_) => _runSafely(() {
                                            _cachedItem = widget.controller
                                                .setRecurrence(
                                                  item,
                                                  TodoRecurrence(freq: freq),
                                                );
                                          }),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (item.sourceRef != null &&
                      widget.onOpenSourceRef != null) ...[
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: SourceRefChip(
                        sourceRef: item.sourceRef!,
                        onTap: () => _handleOpenSourceRef(item.sourceRef!),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (!readOnly && widget.controller.lists.isNotEmpty) ...[
                    _sectionBox(
                      context,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.todoMoveToList,
                              style: MeowoType.captionStyle(
                                scheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                ChoiceChip(
                                  label: Text(l10n.todoTasks),
                                  selected: item.listId == null,
                                  backgroundColor: _modalChipBackground(scheme),
                                  side: item.listId == null
                                      ? null
                                      : _modalChipSide(scheme),
                                  onSelected: (_) => _runSafely(() {
                                    _cachedItem = widget.controller.updateTask(
                                      id: item.id,
                                      clearListId: true,
                                    );
                                  }),
                                ),
                                for (final list in widget.controller.lists)
                                  ChoiceChip(
                                    label: Text(list.name),
                                    selected: item.listId == list.id,
                                    backgroundColor:
                                        _modalChipBackground(scheme),
                                    side: item.listId == list.id
                                        ? null
                                        : _modalChipSide(scheme),
                                    onSelected: (_) => _runSafely(() {
                                      _cachedItem = widget.controller
                                          .updateTask(
                                            id: item.id,
                                            listId: list.id,
                                          );
                                    }),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  _sectionBox(
                    context,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: TextField(
                        key: const ValueKey('todo-detail-note-input'),
                        controller: _note,
                        enabled: !readOnly,
                        minLines: 4,
                        maxLines: 10,
                        onChanged: (_) => _scheduleSave(),
                        style: MeowoType.bodyStyle(scheme.onSurface),
                        decoration: MeowoSurface.borderlessInputDecoration(
                          hintText: l10n.todoNoteHint,
                          hintStyle: MeowoType.bodyStyle(
                            scheme.onSurfaceVariant,
                          ),
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Container(
              padding: EdgeInsets.fromLTRB(
                16,
                8,
                12,
                widget.docked ? 10 : 10 + MediaQuery.paddingOf(context).bottom,
              ),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(
                    color: MeowoSurface.dividerColor(scheme),
                    width: 0.8,
                  ),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.todoCreatedOn(createdDate),
                      style: MeowoType.captionStyle(
                        scheme.onSurfaceVariant,
                        tabularFigures: true,
                      ),
                    ),
                  ),
                  if (!readOnly)
                    IconButton(
                      key: const ValueKey('todo-delete-task-btn'),
                      constraints: MeowoControl.toolbarIconConstraints,
                      tooltip: l10n.todoDeleteTask,
                      icon: Icon(
                        Icons.delete_outline,
                        size: MeowoIconSize.md,
                        color: scheme.error,
                      ),
                      onPressed: () async {
                        final ok = await showMeowoDialog<bool>(
                          context: context,
                          builder: (dialogContext) => AlertDialog(
                            title: Text(l10n.todoDeleteTask),
                            content: Text(item.title),
                            actions: [
                              TextButton(
                                onPressed: () =>
                                    Navigator.pop(dialogContext, false),
                                child: Text(l10n.cancel),
                              ),
                              FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor:
                                      Theme.of(dialogContext).colorScheme.error,
                                  foregroundColor: Theme.of(dialogContext)
                                      .colorScheme
                                      .onError,
                                ),
                                onPressed: () =>
                                    Navigator.pop(dialogContext, true),
                                child: Text(l10n.delete),
                              ),
                            ],
                          ),
                        );
                        if (ok != true || !mounted) return;
                        _runSafely(() {
                          widget.controller.deleteTask(item.id);
                          _saveDebounce?.cancel();
                          _deleted = true;
                          widget.onClose();
                        });
                      },
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
    if (!widget.docked && !readOnly) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          _requestCloseFromDismiss();
        },
        child: content,
      );
    }
    return content;
  }
}
