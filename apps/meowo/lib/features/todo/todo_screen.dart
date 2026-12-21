import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/workspace_controller.dart';
import '../../core/models.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../ui/anchored_menu.dart';
import '../../ui/input_dialog.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import 'todo_controller.dart';

const List<int> _kListAccentPalette = [
  0xFF3B82F6,
  0xFF10B981,
  0xFFF59E0B,
  0xFFEF4444,
  0xFF8B5CF6,
  0xFFEC4899,
  0xFF06B6D4,
  0xFF64748B,
];

class TodoScreen extends StatefulWidget {
  const TodoScreen({
    super.key,
    required this.workspace,
    this.topTabsBar,
  });

  final WorkspaceController workspace;
  final Widget? topTabsBar;

  @override
  State<TodoScreen> createState() => _TodoScreenState();
}

class _TodoScreenState extends State<TodoScreen> with WidgetsBindingObserver {
  final TextEditingController _quickAdd = TextEditingController();
  final FocusNode _quickAddFocus = FocusNode();
  final TextEditingController _search = TextEditingController();
  bool _searching = false;
  bool _quickImportant = false;
  bool _quickMyDay = false;
  String? _quickDueDate;
  String? _selectedTaskId;
  late String _lastObservedDay;

  TodoController get todo => widget.workspace.todoController;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastObservedDay = todo.today;
    if (!todo.initialized) {
      todo.refresh();
    }
    _search.text = todo.query;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final nowDay = todo.today;
      if (nowDay != _lastObservedDay) {
        _lastObservedDay = nowDay;
        todo.refresh();
      }
    }
  }

  @override
  void didUpdateWidget(covariant TodoScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspace != widget.workspace) {
      if (!todo.initialized) todo.refresh();
      _search.text = todo.query;
      _selectedTaskId = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _quickAdd.dispose();
    _quickAddFocus.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _guard(FutureOr<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      if (!mounted) return;
      final msg = describeError(context.l10n, error);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  void _submitQuickAdd() {
    final text = _quickAdd.text.trim();
    if (text.isEmpty || todo.readOnly) return;
    final today = todo.today;
    unawaited(
      _guard(() {
        todo.addTask(
          title: text,
          important: _quickImportant ? true : null,
          myDayDate: _quickMyDay ? today : null,
          dueDate: _quickDueDate,
        );
        _quickAdd.clear();
        setState(() {
          _quickImportant = false;
          _quickMyDay = false;
          _quickDueDate = null;
        });
        unawaited(HapticFeedback.lightImpact());
      }),
    );
  }

  Future<void> _showCreateListDialog({TodoListModel? existing}) async {
    final l10n = context.l10n;
    final name = await showTextInputDialog(
      context,
      title: existing == null ? l10n.todoNewList : l10n.todoRenameList,
      initialValue: existing?.name ?? '',
      labelText: l10n.todoListNameHint,
      maxLength: 60,
      maxUtf8Bytes: 120,
      emptyErrorText: l10n.titleRequired,
      confirmLabel: existing == null ? l10n.create : l10n.save,
      selectAllOnFocus: existing != null,
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    await _guard(() {
      if (existing == null) {
        final color =
            _kListAccentPalette[todo.lists.length % _kListAccentPalette.length];
        todo.createList(name: name.trim(), color: color);
      } else {
        todo.updateList(id: existing.id, name: name.trim());
      }
    });
  }

  Future<void> _confirmDeleteList(TodoListModel list) async {
    final l10n = context.l10n;
    final choice = await showMeowoDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.todoDeleteList),
        content: Text(l10n.todoDeleteListConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'keep'),
            child: Text(l10n.todoKeepTasks),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(dialogContext, 'delete'),
            child: Text(l10n.todoDeleteListAndTasks),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    await _guard(() {
      todo.deleteList(list.id, deleteItems: choice == 'delete');
    });
  }

  Future<void> _openTaskDetail(TodoItemModel item, {required bool wide}) async {
    if (wide) {
      setState(() => _selectedTaskId = item.id);
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: MeowoSurface.floatingColor(Theme.of(context).colorScheme),
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
        ),
        child: DraggableScrollableSheet(
          initialChildSize: 0.72,
          minChildSize: 0.45,
          maxChildSize: 0.94,
          expand: false,
          builder: (context, scrollController) => _TodoDetailPanel(
            controller: todo,
            taskId: item.id,
            scrollController: scrollController,
            onClose: () => Navigator.of(sheetContext).pop(),
          ),
        ),
      ),
    );
  }

  String _currentHeading(BuildContext context) {
    final l10n = context.l10n;
    if (todo.filter == TodoSmartFilter.list) {
      return todo.listById(todo.selectedListId)?.name ?? l10n.todoTasks;
    }
    return switch (todo.filter) {
      TodoSmartFilter.myDay => l10n.todoMyDay,
      TodoSmartFilter.important => l10n.todoImportant,
      TodoSmartFilter.planned => l10n.todoPlanned,
      TodoSmartFilter.all => l10n.todoAll,
      TodoSmartFilter.tasks => l10n.todoTasks,
      TodoSmartFilter.list => l10n.todoTasks,
    };
  }

  IconData _currentHeadingIcon() {
    if (todo.filter == TodoSmartFilter.list) return Icons.format_list_bulleted;
    return switch (todo.filter) {
      TodoSmartFilter.myDay => Icons.wb_sunny_outlined,
      TodoSmartFilter.important => Icons.star_outline,
      TodoSmartFilter.planned => Icons.calendar_today_outlined,
      TodoSmartFilter.all => Icons.all_inbox_outlined,
      TodoSmartFilter.tasks => Icons.home_outlined,
      TodoSmartFilter.list => Icons.format_list_bulleted,
    };
  }

  Color _currentAccent(ColorScheme scheme) {
    if (todo.filter == TodoSmartFilter.list) {
      final list = todo.listById(todo.selectedListId);
      if (list?.color != null) return Color(list!.color!);
    }
    return switch (todo.filter) {
      TodoSmartFilter.myDay => scheme.primary,
      TodoSmartFilter.important => scheme.tertiary,
      TodoSmartFilter.planned => scheme.secondary,
      _ => scheme.primary,
    };
  }

  Widget _buildSmartSidebar(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final smartItems = <(TodoSmartFilter, IconData, String, int)>[
      (TodoSmartFilter.myDay, Icons.wb_sunny_outlined, l10n.todoMyDay, todo.counts.myDay),
      (TodoSmartFilter.important, Icons.star_outline, l10n.todoImportant, todo.counts.important),
      (TodoSmartFilter.planned, Icons.calendar_today_outlined, l10n.todoPlanned, todo.counts.planned),
      (TodoSmartFilter.all, Icons.all_inbox_outlined, l10n.todoAll, todo.counts.all),
      (TodoSmartFilter.tasks, Icons.home_outlined, l10n.todoTasks, todo.counts.tasks),
    ];

    return Container(
      width: 248,
      decoration: BoxDecoration(
        color: MeowoSurface.chromeColor(scheme),
        border: Border(
          right: BorderSide(color: MeowoSurface.dividerColor(scheme), width: 0.8),
        ),
      ),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(10, 12, 10, 16),
        children: [
          for (final entry in smartItems)
            _TodoSidebarRow(
              icon: entry.$2,
              label: entry.$3,
              count: entry.$4,
              selected: todo.filter == entry.$1,
              onTap: () => todo.selectSmartFilter(entry.$1),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            child: Divider(height: 1, color: MeowoSurface.dividerColor(scheme)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 4, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.todoLists,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (!todo.readOnly)
                  IconButton(
                    key: const ValueKey('todo-new-list-btn'),
                    tooltip: l10n.todoNewList,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.add, size: 18),
                    onPressed: () => _showCreateListDialog(),
                  ),
              ],
            ),
          ),
          for (final list in todo.lists)
            _TodoSidebarRow(
              icon: Icons.format_list_bulleted,
              accentColor: list.color != null ? Color(list.color!) : null,
              label: list.name,
              count: list.activeCount,
              selected:
                  todo.filter == TodoSmartFilter.list &&
                  todo.selectedListId == list.id,
              onTap: () => todo.selectList(list.id),
              trailing: todo.readOnly
                  ? null
                  : MeowoAnchoredMenuButton<String>(
                      icon: Icon(
                        Icons.more_horiz,
                        size: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                      onSelected: (v) {
                        if (v == 'rename') {
                          unawaited(_showCreateListDialog(existing: list));
                        } else if (v == 'delete') {
                          unawaited(_confirmDeleteList(list));
                        }
                      },
                      itemBuilder: (context) => [
                        PopupMenuItem(
                          value: 'rename',
                          child: Text(l10n.todoRenameList),
                        ),
                        PopupMenuItem(
                          value: 'delete',
                          child: Text(
                            l10n.todoDeleteList,
                            style: TextStyle(color: scheme.error),
                          ),
                        ),
                      ],
                    ),
            ),
        ],
      ),
    );
  }

  Widget _buildFilterChipBar(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final chips = <Widget>[];
    void addSmart(TodoSmartFilter f, IconData icon, String label, int count) {
      final selected = todo.filter == f;
      chips.add(
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: FilterChip(
            key: ValueKey('todo-filter-${f.wire}'),
            selected: selected,
            showCheckmark: false,
            avatar: Icon(
              icon,
              size: 15,
              color: selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
            ),
            label: Text(count > 0 ? '$label · $count' : label),
            onSelected: (_) => todo.selectSmartFilter(f),
          ),
        ),
      );
    }

    addSmart(TodoSmartFilter.myDay, Icons.wb_sunny_outlined, l10n.todoMyDay, todo.counts.myDay);
    addSmart(TodoSmartFilter.important, Icons.star_outline, l10n.todoImportant, todo.counts.important);
    addSmart(TodoSmartFilter.planned, Icons.calendar_today_outlined, l10n.todoPlanned, todo.counts.planned);
    addSmart(TodoSmartFilter.all, Icons.all_inbox_outlined, l10n.todoAll, todo.counts.all);
    addSmart(TodoSmartFilter.tasks, Icons.home_outlined, l10n.todoTasks, todo.counts.tasks);

    for (final list in todo.lists) {
      final selected =
          todo.filter == TodoSmartFilter.list && todo.selectedListId == list.id;
      chips.add(
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: FilterChip(
            key: ValueKey('todo-list-chip-${list.id}'),
            selected: selected,
            showCheckmark: false,
            avatar: Icon(
              Icons.circle,
              size: 10,
              color: list.color != null ? Color(list.color!) : scheme.primary,
            ),
            label: Text(
              list.activeCount > 0 ? '${list.name} · ${list.activeCount}' : list.name,
            ),
            onSelected: (_) => todo.selectList(list.id),
          ),
        ),
      );
    }
    if (!todo.readOnly) {
      chips.add(
        ActionChip(
          key: const ValueKey('todo-new-list-chip'),
          avatar: const Icon(Icons.add, size: 15),
          label: Text(l10n.todoNewList),
          onPressed: () => _showCreateListDialog(),
        ),
      );
    }

    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        children: chips,
      ),
    );
  }

  Widget _buildQuickAddBar(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final accent = _currentAccent(scheme);
    final accentFg =
        ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
            ? Colors.white
            : Colors.black87;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(
        color: MeowoSurface.cardColor(scheme),
        border: Border(
          top: BorderSide(color: MeowoSurface.dividerColor(scheme), width: 0.8),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.add_circle_outline, size: 22, color: accent),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  key: const ValueKey('todo-quick-add-input'),
                  controller: _quickAdd,
                  focusNode: _quickAddFocus,
                  enabled: !todo.readOnly,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _submitQuickAdd(),
                  decoration: InputDecoration(
                    hintText: l10n.todoAddTaskHint,
                    isDense: true,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _quickAdd,
                builder: (context, value, _) => FilledButton(
                  key: const ValueKey('todo-quick-add-submit'),
                  onPressed:
                      (!todo.readOnly && value.text.trim().isNotEmpty)
                          ? _submitQuickAdd
                          : null,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(40, 38),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    backgroundColor: accent,
                    foregroundColor: accentFg,
                  ),
                  child: const Icon(Icons.arrow_upward_rounded, size: 19),
                ),
              ),
            ],
          ),
          if (!todo.readOnly) ...[
            const SizedBox(height: 6),
            SizedBox(
              height: 30,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  _QuickOptionPill(
                    icon: Icons.wb_sunny_outlined,
                    label: l10n.todoMyDay,
                    active: _quickMyDay || todo.filter == TodoSmartFilter.myDay,
                    onTap: () => setState(() => _quickMyDay = !_quickMyDay),
                  ),
                  const SizedBox(width: 6),
                  _QuickOptionPill(
                    icon: Icons.star_outline,
                    label: l10n.todoImportant,
                    active:
                        _quickImportant || todo.filter == TodoSmartFilter.important,
                    onTap: () =>
                        setState(() => _quickImportant = !_quickImportant),
                  ),
                  const SizedBox(width: 6),
                  _QuickOptionPill(
                    icon: Icons.calendar_today_outlined,
                    label: _quickDueDate ?? l10n.todoDueToday,
                    active: _quickDueDate != null,
                    onTap: () => setState(() {
                      _quickDueDate =
                          _quickDueDate == null ? todo.today : null;
                    }),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        final availW = constraints.maxWidth;
        final wide = availW >= 720;
        final inlineDetail = availW >= 980;
        return ListenableBuilder(
          listenable: todo,
          builder: (context, _) {
            final active = todo.activeItems;
            final completed = todo.completedItems;
            final accent = _currentAccent(scheme);
            final currentCustomList = todo.filter == TodoSmartFilter.list
                ? todo.listById(todo.selectedListId)
                : null;
            final selectedTask = _selectedTaskId == null
                ? null
                : todo.items.where((i) => i.id == _selectedTaskId).firstOrNull;
            if (_selectedTaskId != null && selectedTask == null) {
              _selectedTaskId = null;
            }

        final mainColumn = Column(
          children: [
            if (widget.topTabsBar != null) widget.topTabsBar!,
            Padding(
              padding: EdgeInsets.fromLTRB(wide ? 24 : 16, 12, wide ? 20 : 12, 8),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(_currentHeadingIcon(), color: accent, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _currentHeading(context),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (todo.filter == TodoSmartFilter.myDay)
                          Text(
                            todo.today,
                            style: MeowoType.captionStyle(
                              scheme.onSurfaceVariant,
                              tabularFigures: true,
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('todo-search-toggle'),
                    tooltip: l10n.todoSearchHint,
                    icon: Icon(_searching ? Icons.close : Icons.search),
                    onPressed: () {
                      setState(() {
                        _searching = !_searching;
                        if (!_searching) {
                          _search.clear();
                          todo.setQuery('');
                        }
                      });
                    },
                  ),
                  if (currentCustomList != null && !todo.readOnly)
                    MeowoAnchoredMenuButton<String>(
                      icon: const Icon(Icons.more_vert),
                      onSelected: (v) {
                        if (v == 'rename') {
                          unawaited(_showCreateListDialog(existing: currentCustomList));
                        } else if (v == 'delete') {
                          unawaited(_confirmDeleteList(currentCustomList));
                        }
                      },
                      itemBuilder: (context) => [
                        PopupMenuItem(
                          value: 'rename',
                          child: Text(l10n.todoRenameList),
                        ),
                        PopupMenuItem(
                          value: 'delete',
                          child: Text(
                            l10n.todoDeleteList,
                            style: TextStyle(color: scheme.error),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            if (_searching)
              Padding(
                padding: EdgeInsets.fromLTRB(wide ? 24 : 14, 0, wide ? 24 : 14, 8),
                child: TextField(
                  key: const ValueKey('todo-search-input'),
                  controller: _search,
                  autofocus: true,
                  onChanged: todo.setQuery,
                  decoration: InputDecoration(
                    hintText: l10n.todoSearchHint,
                    prefixIcon: const Icon(Icons.search, size: 19),
                    isDense: true,
                  ),
                ),
              ),
            if (!wide) ...[
              _buildFilterChipBar(context),
              const SizedBox(height: 6),
            ],
            Expanded(
              child: active.isEmpty && completed.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.task_alt_outlined,
                              size: 54,
                              color: scheme.outline,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              l10n.todoEmptyTitle,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              l10n.todoEmptyBody,
                              textAlign: TextAlign.center,
                              style: TextStyle(color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                    )
                  : ListView(
                      padding: EdgeInsets.fromLTRB(
                        wide ? 22 : 12,
                        4,
                        wide ? 22 : 12,
                        16,
                      ),
                      children: [
                        for (final item in active)
                          _TodoTaskTile(
                            key: ValueKey('todo-item-${item.id}'),
                            item: item,
                            today: todo.today,
                            listName: todo.filter != TodoSmartFilter.list
                                ? todo.listById(item.listId)?.name
                                : null,
                            selected: inlineDetail && _selectedTaskId == item.id,
                            readOnly: todo.readOnly,
                            onTap: () =>
                                _openTaskDetail(item, wide: inlineDetail),
                            onToggleComplete: () {
                              unawaited(HapticFeedback.selectionClick());
                              unawaited(_guard(() => todo.toggleCompleted(item)));
                            },
                            onToggleImportant: () {
                              unawaited(HapticFeedback.selectionClick());
                              unawaited(_guard(() => todo.toggleImportant(item)));
                            },
                          ),
                        if (completed.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          InkWell(
                            key: const ValueKey('todo-completed-toggle'),
                            borderRadius: BorderRadius.circular(10),
                            onTap: todo.toggleShowCompleted,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 8,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    todo.showCompleted
                                        ? Icons.keyboard_arrow_down
                                        : Icons.keyboard_arrow_right,
                                    size: 18,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    l10n.todoCompletedSection(completed.length),
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (todo.showCompleted)
                            for (final item in completed)
                              _TodoTaskTile(
                                key: ValueKey('todo-item-${item.id}'),
                                item: item,
                                today: todo.today,
                                listName: todo.filter != TodoSmartFilter.list
                                    ? todo.listById(item.listId)?.name
                                    : null,
                                selected:
                                    inlineDetail && _selectedTaskId == item.id,
                                readOnly: todo.readOnly,
                                onTap: () =>
                                    _openTaskDetail(item, wide: inlineDetail),
                                onToggleComplete: () {
                                  unawaited(HapticFeedback.selectionClick());
                                  unawaited(
                                    _guard(() => todo.toggleCompleted(item)),
                                  );
                                },
                                onToggleImportant: () {
                                  unawaited(HapticFeedback.selectionClick());
                                  unawaited(
                                    _guard(() => todo.toggleImportant(item)),
                                  );
                                },
                              ),
                        ],
                      ],
                    ),
            ),
            _buildQuickAddBar(context),
          ],
        );

        return ColoredBox(
          color: MeowoSurface.pageColor(scheme),
          child: Row(
            children: [
              if (wide) _buildSmartSidebar(context),
              Expanded(child: mainColumn),
              if (inlineDetail && selectedTask != null)
                Container(
                  width: 340,
                  decoration: BoxDecoration(
                    color: MeowoSurface.chromeColor(scheme),
                    border: Border(
                      left: BorderSide(
                        color: MeowoSurface.dividerColor(scheme),
                        width: 0.8,
                      ),
                    ),
                  ),
                  child: _TodoDetailPanel(
                    key: ValueKey('todo-detail-${selectedTask.id}'),
                    controller: todo,
                    taskId: selectedTask.id,
                    onClose: () => setState(() => _selectedTaskId = null),
                  ),
                ),
            ],
          ),
        );
          },
        );
      },
    );
  }
}

class _TodoSidebarRow extends StatelessWidget {
  const _TodoSidebarRow({
    required this.icon,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
    this.accentColor,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;
  final Color? accentColor;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Material(
        color: selected
            ? scheme.primaryContainer.withValues(alpha: 0.55)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: SizedBox(
            height: 42,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: 19,
                    color: accentColor ??
                        (selected ? scheme.primary : scheme.onSurfaceVariant),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                        color: selected
                            ? scheme.onSurface
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (count > 0)
                    Text(
                      '$count',
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ?trailing,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickOptionPill extends StatelessWidget {
  const _QuickOptionPill({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: active
          ? scheme.primaryContainer
          : MeowoSurface.blockColor(scheme),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 14,
                color: active ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  color: active ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TodoTaskTile extends StatelessWidget {
  const _TodoTaskTile({
    super.key,
    required this.item,
    required this.today,
    required this.selected,
    required this.readOnly,
    required this.onTap,
    required this.onToggleComplete,
    required this.onToggleImportant,
    this.listName,
  });

  final TodoItemModel item;
  final String today;
  final String? listName;
  final bool selected;
  final bool readOnly;
  final VoidCallback onTap;
  final VoidCallback onToggleComplete;
  final VoidCallback onToggleImportant;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final overdue = item.isOverdue(today);
    final dueToday = item.isDueToday(today);
    final hasMeta =
        listName != null ||
        item.isInMyDay(today) ||
        item.dueDate != null ||
        item.steps.isNotEmpty ||
        item.note.trim().isNotEmpty;

    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Material(
        color: selected
            ? scheme.primaryContainer.withValues(alpha: 0.36)
            : MeowoSurface.cardColor(scheme),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: selected
                ? scheme.primary
                : MeowoSurface.dividerColor(scheme),
            width: selected ? 1.4 : 0.75,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Semantics(
                  button: true,
                  checked: item.completed,
                  label: item.title,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: readOnly ? null : onToggleComplete,
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: AnimatedContainer(
                        duration: MeowoMotion.exitFast,
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: item.completed ? scheme.primary : Colors.transparent,
                          border: Border.all(
                            color: item.completed
                                ? scheme.primary
                                : scheme.outline,
                            width: 1.8,
                          ),
                        ),
                        child: item.completed
                            ? Icon(
                                Icons.check,
                                size: 14,
                                color: scheme.onPrimary,
                              )
                            : null,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w500,
                          decoration: item.completed
                              ? TextDecoration.lineThrough
                              : null,
                          color: item.completed
                              ? scheme.onSurfaceVariant
                              : scheme.onSurface,
                        ),
                      ),
                      if (hasMeta) ...[
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          runSpacing: 3,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (listName != null)
                              Text(
                                listName!,
                                style: MeowoType.captionStyle(
                                  scheme.onSurfaceVariant,
                                ),
                              ),
                            if (item.isInMyDay(today))
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.wb_sunny_outlined,
                                    size: 12,
                                    color: scheme.primary,
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    l10n.todoMyDay,
                                    style: MeowoType.captionStyle(
                                      scheme.primary,
                                    ),
                                  ),
                                ],
                              ),
                            if (item.dueDate != null)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.calendar_today_outlined,
                                    size: 11.5,
                                    color: overdue
                                        ? scheme.error
                                        : (dueToday
                                              ? scheme.primary
                                              : scheme.onSurfaceVariant),
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    overdue
                                        ? '${l10n.todoOverdue} · ${item.dueDate}'
                                        : (dueToday
                                              ? l10n.todoDueToday
                                              : item.dueDate!),
                                    style: MeowoType.captionStyle(
                                      overdue
                                          ? scheme.error
                                          : (dueToday
                                                ? scheme.primary
                                                : scheme.onSurfaceVariant),
                                      tabularFigures: true,
                                    ),
                                  ),
                                ],
                              ),
                            if (item.steps.isNotEmpty)
                              Text(
                                '${item.completedStepCount}/${item.steps.length}',
                                style: MeowoType.captionStyle(
                                  scheme.onSurfaceVariant,
                                  tabularFigures: true,
                                ),
                              ),
                            if (item.note.trim().isNotEmpty)
                              Icon(
                                Icons.notes_outlined,
                                size: 13,
                                color: scheme.onSurfaceVariant,
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  key: ValueKey('todo-star-${item.id}'),
                  tooltip: l10n.todoImportant,
                  visualDensity: VisualDensity.compact,
                  onPressed: readOnly ? null : onToggleImportant,
                  icon: Icon(
                    item.important ? Icons.star : Icons.star_border,
                    size: 20,
                    color: item.important
                        ? scheme.primary
                        : scheme.onSurfaceVariant,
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

class _TodoDetailPanel extends StatefulWidget {
  const _TodoDetailPanel({
    super.key,
    required this.controller,
    required this.taskId,
    required this.onClose,
    this.scrollController,
  });

  final TodoController controller;
  final String taskId;
  final VoidCallback onClose;
  final ScrollController? scrollController;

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
      () => _flushTitleAndNote(fromDispose: false),
    );
  }

  void _runSafely(VoidCallback fn) {
    try {
      fn();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(describeError(context.l10n, error))),
        );
    }
  }

  @override
  void dispose() {
    _saveDebounce?.cancel();
    if (!_deleted) {
      _flushTitleAndNote(fromDispose: true);
    }
    _title.dispose();
    _note.dispose();
    _newStep.dispose();
    super.dispose();
  }

  void _flushTitleAndNote({required bool fromDispose}) {
    final item = _item;
    if (item == null || widget.controller.readOnly || _deleted) return;
    final nextTitle = _title.text.trim();
    final nextNote = _note.text;
    final titleChanged = nextTitle.isNotEmpty && nextTitle != item.title;
    final noteChanged = nextNote != item.note;
    if (!titleChanged && !noteChanged) return;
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
    } catch (error) {
      if (!fromDispose && mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(describeError(context.l10n, error))),
          );
      }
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

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final readOnly = widget.controller.readOnly;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final item = _item;
        if (item == null) {
          return const SizedBox.shrink();
        }
        _syncFromItem(item);
        final now = DateTime.now();
        final today = widget.controller.today;
        final tomorrow = formatIsoDate(DateTime(now.year, now.month, now.day + 1));
        final nextWeek = formatIsoDate(DateTime(now.year, now.month, now.day + 7));
        final createdDate = formatIsoDate(
          DateTime.fromMillisecondsSinceEpoch(item.createdAt),
        );

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.todoTaskDetail,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      _flushTitleAndNote(fromDispose: false);
                      widget.onClose();
                    },
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                controller: widget.scrollController,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: MeowoSurface.cardColor(scheme),
                      borderRadius: BorderRadius.circular(14),
                      border: MeowoSurface.hairlineBorder(context),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              onPressed: readOnly
                                  ? null
                                  : () => _runSafely(() {
                                        _cachedItem = widget.controller
                                            .toggleCompleted(item);
                                      }),
                              icon: Icon(
                                item.completed
                                    ? Icons.check_circle
                                    : Icons.radio_button_unchecked,
                                color: item.completed
                                    ? scheme.primary
                                    : scheme.outline,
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
                                decoration: const InputDecoration(
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  filled: false,
                                  isDense: true,
                                ),
                              ),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              onPressed: readOnly
                                  ? null
                                  : () => _runSafely(() {
                                        _cachedItem = widget.controller
                                            .toggleImportant(item);
                                      }),
                              icon: Icon(
                                item.important ? Icons.star : Icons.star_border,
                                color: item.important
                                    ? scheme.primary
                                    : scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        const Divider(height: 16),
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
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      decoration: step.completed
                                          ? TextDecoration.lineThrough
                                          : null,
                                      color: step.completed
                                          ? scheme.onSurfaceVariant
                                          : scheme.onSurface,
                                    ),
                                  ),
                                ),
                                if (!readOnly)
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    icon: const Icon(Icons.close, size: 16),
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
                              Icon(Icons.add, size: 18, color: scheme.primary),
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
                                  decoration: InputDecoration(
                                    hintText: l10n.todoAddStepHint,
                                    isDense: true,
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    filled: false,
                                  ),
                                ),
                              ),
                              IconButton(
                                key: const ValueKey('todo-add-step-btn'),
                                visualDensity: VisualDensity.compact,
                                icon: Icon(
                                  Icons.check,
                                  size: 18,
                                  color: scheme.primary,
                                ),
                                onPressed: () {
                                  final val = _newStep.text.trim();
                                  if (val.isEmpty) return;
                                  _runSafely(() {
                                    _cachedItem = widget.controller.addStep(
                                      item,
                                      val,
                                    );
                                    _newStep.clear();
                                  });
                                },
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  // My Day toggle card
                  Card(
                    child: ListTile(
                      leading: Icon(
                        Icons.wb_sunny_outlined,
                        color: item.isInMyDay(today)
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                      ),
                      title: Text(
                        item.isInMyDay(today)
                            ? l10n.todoAddedToMyDay
                            : l10n.todoAddToMyDay,
                        style: TextStyle(
                          color: item.isInMyDay(today)
                              ? scheme.primary
                              : scheme.onSurface,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      trailing: item.isInMyDay(today) && !readOnly
                          ? const Icon(Icons.close, size: 18)
                          : null,
                      onTap: readOnly
                          ? null
                          : () => _runSafely(() {
                                _cachedItem = widget.controller.toggleMyDay(
                                  item,
                                );
                              }),
                    ),
                  ),
                  const SizedBox(height: 8),
                  // Due date card
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.calendar_today_outlined,
                                size: 18,
                                color: item.dueDate != null
                                    ? scheme.primary
                                    : scheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  item.dueDate ?? l10n.todoAddDueDate,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w500,
                                    color: item.dueDate != null
                                        ? scheme.primary
                                        : scheme.onSurface,
                                  ),
                                ),
                              ),
                              if (item.dueDate != null && !readOnly)
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  tooltip: l10n.todoClearDate,
                                  icon: const Icon(Icons.close, size: 18),
                                  onPressed: () => _runSafely(() {
                                    _cachedItem = widget.controller.setDueDate(
                                      item,
                                      null,
                                    );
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
                                  label: Text(l10n.todoDueToday),
                                  onPressed: () => _runSafely(() {
                                    _cachedItem = widget.controller.setDueDate(
                                      item,
                                      today,
                                    );
                                  }),
                                ),
                                ActionChip(
                                  label: Text(l10n.todoDueTomorrow),
                                  onPressed: () => _runSafely(() {
                                    _cachedItem = widget.controller.setDueDate(
                                      item,
                                      tomorrow,
                                    );
                                  }),
                                ),
                                ActionChip(
                                  label: Text(l10n.todoDueNextWeek),
                                  onPressed: () => _runSafely(() {
                                    _cachedItem = widget.controller.setDueDate(
                                      item,
                                      nextWeek,
                                    );
                                  }),
                                ),
                                ActionChip(
                                  label: Text(l10n.todoPickDate),
                                  onPressed: () => _pickDueDate(item),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  // Move to list card
                  if (!readOnly && widget.controller.lists.isNotEmpty) ...[
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.todoMoveToList,
                              style: MeowoType.captionStyle(
                                scheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                ChoiceChip(
                                  label: Text(l10n.todoTasks),
                                  selected: item.listId == null,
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
                                    onSelected: (_) => _runSafely(() {
                                      _cachedItem = widget.controller.updateTask(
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
                    const SizedBox(height: 8),
                  ],
                  // Notes card
                  TextField(
                    key: const ValueKey('todo-detail-note-input'),
                    controller: _note,
                    enabled: !readOnly,
                    minLines: 4,
                    maxLines: 10,
                    onChanged: (_) => _scheduleSave(),
                    decoration: InputDecoration(
                      hintText: l10n.todoNoteHint,
                      alignLabelWithHint: true,
                    ),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 8, 12, 10),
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
                      style: MeowoType.captionStyle(scheme.onSurfaceVariant),
                    ),
                  ),
                  if (!readOnly)
                    IconButton(
                      key: const ValueKey('todo-delete-task-btn'),
                      tooltip: l10n.todoDeleteTask,
                      icon: Icon(Icons.delete_outline, color: scheme.error),
                      onPressed: () {
                        _runSafely(() {
                          _saveDebounce?.cancel();
                          _deleted = true;
                          widget.controller.deleteTask(item.id);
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
  }
}
