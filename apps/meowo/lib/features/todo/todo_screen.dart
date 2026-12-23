import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/workspace_controller.dart';
import '../../core/models.dart';
import '../../l10n/count_text.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../ui/anchored_menu.dart';
import '../../ui/controls.dart';
import '../../ui/home_chrome.dart';
import '../../ui/input_dialog.dart';
import '../../ui/motion.dart';
import '../../ui/source_ref_chip.dart';
import '../../ui/surfaces.dart';
import '../../ui/swipe_action_tile.dart';
import '../../ui/tokens.dart';
import 'embedded_task_harvester.dart';
import 'todo_controller.dart';

const List<int> _kListDotPalette = [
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
    this.showPortraitChrome = true,
    this.showWideSidebar = true,
    this.openListsSignal,
    this.topContentInset = 0.0,
    this.topHeaderCollapseOffset,
    this.bottomContentInset = 0.0,
  });

  final WorkspaceController workspace;
  final Widget? topTabsBar;
  final bool showPortraitChrome;
  final bool showWideSidebar;
  final Listenable? openListsSignal;
  final double topContentInset;
  final ValueListenable<double>? topHeaderCollapseOffset;
  final double bottomContentInset;

  @override
  State<TodoScreen> createState() => TodoScreenState();
}

final ValueNotifier<double> _kZeroTodoHeaderCollapse = ValueNotifier<double>(0.0);

class TodoScreenState extends State<TodoScreen> with WidgetsBindingObserver {
  final TextEditingController _quickAdd = TextEditingController();
  final FocusNode _quickAddFocus = FocusNode();
  final TextEditingController _search = TextEditingController();
  Timer? _searchDebounce;
  bool _quickAddFocused = false;
  bool _quickImportant = false;
  bool _quickMyDay = false;
  String? _quickDueDate;
  String? _selectedTaskId;
  bool _selectionMode = false;
  final Set<String> _selectedIds = {};
  late String _lastObservedDay;
  double _portraitPinnedHeaderHeight = 88.0;
  double _portraitBottomBarHeight = 76.0;
  bool get _showEmbeddedView => todo.showEmbeddedTasks;
  set _showEmbeddedView(bool value) => todo.setShowEmbeddedTasks(value);
  List<EmbeddedMarkdownTask> _allEmbeddedTasks = const [];
  EmbeddedTaskHarvestCache get _harvestCache =>
      widget.workspace.embeddedTaskCache;
  int _harvestGeneration = 0;
  bool _togglingEmbedded = false;

  TodoController get todo => widget.workspace.todoController;

  bool handleBack() {
    if (_selectionMode) {
      _exitSelectionMode();
      return true;
    }
    if (_selectedTaskId != null) {
      setState(() => _selectedTaskId = null);
      return true;
    }
    return false;
  }

  bool get _isTodoSurfaceVisible {
    final ws = widget.workspace;
    return ws.activeTab == null && ws.homeSection == HomeSection.todo;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastObservedDay = todo.today;
    if (!todo.initialized) {
      todo.refresh();
    }
    _search.text = todo.query;
    _quickAddFocus.addListener(_onQuickAddFocusChanged);
    widget.openListsSignal?.addListener(_onExternalOpenLists);
    widget.workspace.addListener(_onWorkspaceChanged);
    widget.workspace.memoController.addListener(_onMemoChanged);
    _lastShowEmbeddedTasks = todo.showEmbeddedTasks;
    todo.addListener(_onTodoControllerChanged);
    _refreshEmbeddedTasks();
  }

  bool _lastShowEmbeddedTasks = false;

  void _onTodoControllerChanged() {
    if (!mounted) return;
    final show = todo.showEmbeddedTasks;
    if (show && !_lastShowEmbeddedTasks) {
      _lastShowEmbeddedTasks = true;
      _refreshEmbeddedTasks();
    } else {
      _lastShowEmbeddedTasks = show;
    }
  }

  void _onWorkspaceChanged() {
    if (!mounted) return;
    // Never run SQLite harvesting while TodoScreen is hidden inside the root
    // IndexedStack (e.g. while user is drawing in Editor or browsing Library)!
    if (!_isTodoSurfaceVisible) {
      return;
    }
    _refreshEmbeddedTasks();
  }

  void _onMemoChanged() {
    if (!mounted) return;
    if (!_isTodoSurfaceVisible) {
      return;
    }
    _refreshEmbeddedTasks();
  }

  void _refreshEmbeddedTasks() {
    final ws = widget.workspace;
    final gen = ++_harvestGeneration;
    unawaited(() async {
      List<EmbeddedMarkdownTask> harvested;
      try {
        harvested = await harvestEmbeddedTasksNative(ws);
      } catch (_) {
        if (!mounted || gen != _harvestGeneration || ws != widget.workspace) {
          return;
        }
        harvested = harvestWorkspaceEmbeddedTasks(
          workspace: ws,
          cache: _harvestCache,
        );
      }
      if (!mounted || gen != _harvestGeneration || ws != widget.workspace) {
        return;
      }
      setState(() {
        _allEmbeddedTasks = harvested;
      });
      todo.setOpenEmbeddedTasksCount(_openEmbeddedCount);
    }());
  }

  int get _openEmbeddedCount =>
      _allEmbeddedTasks.where((t) => !t.completed).length;

  List<EmbeddedMarkdownTask> _visibleEmbeddedTasks(AppLocalizations l10n) =>
      filterEmbeddedTasks(
        _allEmbeddedTasks,
        todo.query,
        untitledFallback: l10n.untitled,
        memoFallback: l10n.memoTitle,
      );

  Future<void> _toggleEmbeddedTask(EmbeddedMarkdownTask task) async {
    if (_togglingEmbedded || todo.readOnly) return;
    _togglingEmbedded = true;
    try {
      await _guard(() async {
        final ok = await toggleEmbeddedMarkdownTask(
          workspace: widget.workspace,
          task: task,
          cache: _harvestCache,
        );
        if (ok) {
          unawaited(HapticFeedback.selectionClick());
        }
        // Always refresh even on stale-index mismatch so UI snaps to latest!
        _refreshEmbeddedTasks();
      });
    } finally {
      _togglingEmbedded = false;
    }
  }

  Future<void> _openEmbeddedSource(EmbeddedMarkdownTask task) async {
    final ok = await openEmbeddedTaskSource(
      workspace: widget.workspace,
      task: task,
    );
    if (!ok && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(context.l10n.sourceLinkOpenFailed)),
        );
    }
  }

  void _onExternalOpenLists() {
    if (mounted) unawaited(_openListsSheet());
  }

  void _onQuickAddFocusChanged() {
    if (!mounted) return;
    final focused = _quickAddFocus.hasFocus;
    if (focused != _quickAddFocused) {
      setState(() => _quickAddFocused = focused);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final nowDay = todo.today;
      if (nowDay != _lastObservedDay) {
        _lastObservedDay = nowDay;
        todo.refresh();
      }
      _refreshEmbeddedTasks();
    }
  }

  @override
  void didUpdateWidget(covariant TodoScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.openListsSignal != widget.openListsSignal) {
      oldWidget.openListsSignal?.removeListener(_onExternalOpenLists);
      widget.openListsSignal?.addListener(_onExternalOpenLists);
    }
      if (oldWidget.workspace != widget.workspace) {
      oldWidget.workspace.todoController.removeListener(_onTodoControllerChanged);
      oldWidget.workspace.removeListener(_onWorkspaceChanged);
      oldWidget.workspace.memoController.removeListener(_onMemoChanged);
      widget.workspace.addListener(_onWorkspaceChanged);
      widget.workspace.memoController.addListener(_onMemoChanged);
      _lastShowEmbeddedTasks = todo.showEmbeddedTasks;
      todo.addListener(_onTodoControllerChanged);
      _harvestCache.clear();
      if (!todo.initialized) todo.refresh();
      _search.text = todo.query;
      _selectedTaskId = null;
      _showEmbeddedView = false;
      _refreshEmbeddedTasks();
    }
  }

  @override
  void dispose() {
    todo.removeListener(_onTodoControllerChanged);
    widget.workspace.removeListener(_onWorkspaceChanged);
    widget.workspace.memoController.removeListener(_onMemoChanged);
    widget.openListsSignal?.removeListener(_onExternalOpenLists);
    WidgetsBinding.instance.removeObserver(this);
    _searchDebounce?.cancel();
    _quickAddFocus.removeListener(_onQuickAddFocusChanged);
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
            _kListDotPalette[todo.lists.length % _kListDotPalette.length];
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

  Future<bool> _confirmDeleteTask(TodoItemModel item) async {
    final l10n = context.l10n;
    final ok = await showMeowoDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.todoDeleteTask),
        content: Text(item.title, maxLines: 3, overflow: TextOverflow.ellipsis),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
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
    if (ok != true || !mounted) return false;
    await _guard(() {
      todo.deleteTask(item.id);
      if (_selectedTaskId == item.id) {
        setState(() => _selectedTaskId = null);
      }
    });
    return true;
  }

  /// FlClash-style adaptive sheet replacing the portrait sidebar/drawer so
  /// users can jump to any smart view or manage custom lists in one tap.
  Future<void> _openListsSheet() async {
    FocusManager.instance.primaryFocus?.unfocus();
    await showMeowoAdaptiveSheet<void>(
      context: context,
      initialChildSize: 0.62,
      minChildSize: 0.38,
      maxChildSize: 0.88,
      maxDialogHeight: 540,
      builder: (sheetContext, scrollController) => ListenableBuilder(
        listenable: todo,
        builder: (context, _) {
          final l10n = context.l10n;
          final scheme = Theme.of(context).colorScheme;
          return Column(
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: MeowoControl.inspectorHeaderHeight,
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 8, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.todoLists,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (!todo.readOnly)
                        TextButton.icon(
                          key: const ValueKey('todo-sheet-new-list'),
                          onPressed: () {
                            Navigator.of(sheetContext).pop();
                            unawaited(_showCreateListDialog());
                          },
                          icon: const Icon(
                            Icons.add,
                            size: MeowoIconSize.sm,
                          ),
                          label: Text(l10n.todoNewList),
                        ),
                      IconButton(
                        tooltip: l10n.close,
                        constraints: MeowoControl.toolbarIconConstraints,
                        icon: const Icon(Icons.close, size: MeowoIconSize.md),
                        onPressed: () => Navigator.of(sheetContext).pop(),
                      ),
                    ],
                  ),
                ),
              ),
              Divider(height: 1, color: MeowoSurface.dividerColor(scheme)),
              Expanded(
                child: _buildNavigationList(
                  context,
                  scrollController: scrollController,
                  showCreateButton: false,
                  onAfterSelect: () => Navigator.of(sheetContext).pop(),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _openMyDaySuggestions() async {
    FocusManager.instance.primaryFocus?.unfocus();
    await showMeowoAdaptiveSheet<void>(
      context: context,
      initialChildSize: 0.62,
      minChildSize: 0.38,
      maxChildSize: 0.88,
      maxDialogHeight: 540,
      builder: (sheetContext, scrollController) => ListenableBuilder(
        listenable: todo,
        builder: (context, _) {
          final l10n = context.l10n;
          final scheme = Theme.of(context).colorScheme;
          final suggestions = todo.myDaySuggestions();
          return Column(
            key: const ValueKey('todo-suggestions-sheet'),
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: MeowoControl.inspectorHeaderHeight,
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 8, 0),
                  child: Row(
                    children: [
                      Icon(
                        Icons.lightbulb_outline_rounded,
                        size: MeowoIconSize.md,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          l10n.todoSuggestions,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      IconButton(
                        tooltip: l10n.close,
                        constraints: MeowoControl.toolbarIconConstraints,
                        icon: const Icon(Icons.close, size: MeowoIconSize.md),
                        onPressed: () => Navigator.of(sheetContext).pop(),
                      ),
                    ],
                  ),
                ),
              ),
              Divider(height: 1, color: MeowoSurface.dividerColor(scheme)),
              Expanded(
                child: suggestions.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.wb_sunny_outlined,
                                size: 42,
                                color: scheme.outline,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                l10n.todoSuggestionsEmpty,
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView.separated(
                        controller: scrollController,
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 20),
                        itemCount: suggestions.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (context, index) {
                          final item = suggestions[index];
                          return Material(
                            key: ValueKey('todo-suggestion-${item.id}'),
                            color: MeowoSurface.cardColor(scheme),
                            borderRadius: BorderRadius.circular(MeowoRadius.md),
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(
                                  MeowoRadius.md,
                                ),
                                border: MeowoSurface.hairlineBorder(context),
                              ),
                              child: ListTile(
                                dense: true,
                                leading: Icon(
                                  item.important
                                      ? Icons.star_rounded
                                      : Icons.radio_button_unchecked,
                                  size: 18,
                                  color: item.important
                                      ? scheme.primary
                                      : scheme.outline,
                                ),
                                title: Text(
                                  item.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: item.dueDate != null
                                    ? Text(item.dueDate!)
                                    : null,
                                trailing: IconButton.filledTonal(
                                  key: ValueKey(
                                    'todo-suggestion-add-${item.id}',
                                  ),
                                  tooltip: l10n.todoAddToMyDay,
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () {
                                    unawaited(HapticFeedback.selectionClick());
                                    unawaited(
                                      _guard(() => todo.toggleMyDay(item)),
                                    );
                                  },
                                  icon: const Icon(Icons.add, size: 18),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _openSourceRef(SourceRef ref) async {
    final ok = await widget.workspace.openSourceRef(ref);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(context.l10n.sourceLinkOpenFailed)),
        );
    }
  }

  Future<void> _openTaskDetail(
    TodoItemModel item, {
    required bool inlineDetail,
  }) async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (inlineDetail) {
      setState(() => _selectedTaskId = item.id);
      return;
    }
    await showMeowoAdaptiveSheet<void>(
      context: context,
      initialChildSize: 0.74,
      minChildSize: 0.45,
      maxChildSize: 0.94,
      builder: (sheetContext, scrollController) => _TodoDetailPanel(
        key: ValueKey('todo-detail-sheet-${item.id}'),
        controller: todo,
        taskId: item.id,
        scrollController: scrollController,
        onOpenSourceRef: (ref) {
          Navigator.of(sheetContext).pop();
          unawaited(_openSourceRef(ref));
        },
        onClose: () => Navigator.of(sheetContext).pop(),
      ),
    );
  }

  String _currentHeading(BuildContext context) {
    final l10n = context.l10n;
    if (_showEmbeddedView) return l10n.todoFromNotes;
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
    if (_showEmbeddedView) return Icons.checklist_rtl_rounded;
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

  int _primarySelectedIndex() {
    if (_showEmbeddedView) return 5;
    if (todo.filter == TodoSmartFilter.list) return -1;
    return switch (todo.filter) {
      TodoSmartFilter.myDay => 0,
      TodoSmartFilter.important => 1,
      TodoSmartFilter.planned => 2,
      TodoSmartFilter.all => 3,
      TodoSmartFilter.tasks => 4,
      TodoSmartFilter.list => -1,
    };
  }

  Widget _buildSearchField(BuildContext context) {
    final l10n = context.l10n;
    return MeowoPillSearchField(
      fieldKey: const ValueKey('todo-search-input'),
      controller: _search,
      hintText: l10n.todoSearchHint,
      clearTooltip: l10n.clearSelection,
      onChanged: (value) {
        _searchDebounce?.cancel();
        _searchDebounce = Timer(const Duration(milliseconds: 180), () {
          if (mounted) unawaited(todo.setQueryAsync(value));
        });
      },
      onClear: () {
        _searchDebounce?.cancel();
        _search.clear();
        unawaited(todo.setQueryAsync(''));
      },
    );
  }

  Widget _buildNavigationList(
    BuildContext context, {
    ScrollController? scrollController,
    bool showCreateButton = true,
    VoidCallback? onAfterSelect,
  }) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final counts = todo.counts;
    const double stride = MeowoControl.sidebarRowHeight;
    final selectedIdx = _primarySelectedIndex();

    void selectSmart(TodoSmartFilter filter) {
      unawaited(HapticFeedback.selectionClick());
      if (_showEmbeddedView) setState(() => _showEmbeddedView = false);
      todo.selectSmartFilter(filter);
      onAfterSelect?.call();
    }

    return ListView(
      controller: scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      children: [
        Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _TodoNavTile(
                  icon: Icons.wb_sunny_outlined,
                  activeIcon: Icons.wb_sunny,
                  label: l10n.todoMyDay,
                  count: counts.myDay,
                  selected: selectedIdx == 0,
                  height: stride,
                  onTap: () => selectSmart(TodoSmartFilter.myDay),
                ),
                _TodoNavTile(
                  icon: Icons.star_outline,
                  activeIcon: Icons.star,
                  label: l10n.todoImportant,
                  count: counts.important,
                  selected: selectedIdx == 1,
                  height: stride,
                  onTap: () => selectSmart(TodoSmartFilter.important),
                ),
                _TodoNavTile(
                  icon: Icons.calendar_today_outlined,
                  activeIcon: Icons.calendar_today,
                  label: l10n.todoPlanned,
                  count: counts.planned,
                  selected: selectedIdx == 2,
                  height: stride,
                  onTap: () => selectSmart(TodoSmartFilter.planned),
                ),
                _TodoNavTile(
                  icon: Icons.all_inbox_outlined,
                  activeIcon: Icons.all_inbox,
                  label: l10n.todoAll,
                  count: counts.all,
                  selected: selectedIdx == 3,
                  height: stride,
                  onTap: () => selectSmart(TodoSmartFilter.all),
                ),
                _TodoNavTile(
                  icon: Icons.home_outlined,
                  activeIcon: Icons.home,
                  label: l10n.todoTasks,
                  count: counts.tasks,
                  selected: selectedIdx == 4,
                  height: stride,
                  onTap: () => selectSmart(TodoSmartFilter.tasks),
                ),
                _TodoNavTile(
                  icon: Icons.checklist_rtl_outlined,
                  activeIcon: Icons.checklist_rtl_rounded,
                  label: l10n.todoFromNotes,
                  count: _openEmbeddedCount,
                  selected: selectedIdx == 5,
                  height: stride,
                  onTap: () {
                    unawaited(HapticFeedback.selectionClick());
                    setState(() => _showEmbeddedView = true);
                    _refreshEmbeddedTasks();
                    onAfterSelect?.call();
                  },
                ),
              ],
            ),
            MeowoSidebarIndicator(
              selectedIndex: selectedIdx,
              stride: stride,
              startInset: 0,
              indicatorWidth: 3.0,
              indicatorHeight: 18.0,
            ),
          ],
        ),
        if (todo.lists.isNotEmpty || showCreateButton) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.todoLists,
                  style: TextStyle(
                    fontSize: MeowoType.badge,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              if (!todo.readOnly && showCreateButton)
                IconButton(
                  tooltip: l10n.todoNewList,
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    onAfterSelect?.call();
                    unawaited(_showCreateListDialog());
                  },
                  icon: const Icon(
                    Icons.playlist_add,
                    size: MeowoIconSize.md,
                  ),
                ),
            ],
          ),
          if (todo.lists.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 8, 12),
              child: InkWell(
                borderRadius: BorderRadius.circular(MeowoRadius.sm),
                onTap: todo.readOnly
                    ? null
                    : () {
                        onAfterSelect?.call();
                        unawaited(_showCreateListDialog());
                      },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.add_circle_outline,
                        size: MeowoIconSize.xs,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        l10n.todoNewList,
                        style: MeowoType.captionStyle(
                          scheme.primary,
                          weight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            for (final list in todo.lists)
              _TodoNavTile(
                icon: Icons.format_list_bulleted,
                activeIcon: Icons.format_list_bulleted,
                dotColor: list.color != null
                    ? Color(list.color!)
                    : scheme.primary,
                label: list.name,
                count: list.activeCount,
                selected:
                    !_showEmbeddedView &&
                    todo.filter == TodoSmartFilter.list &&
                    todo.selectedListId == list.id,
                height: stride,
                onTap: () {
                  unawaited(HapticFeedback.selectionClick());
                  if (_showEmbeddedView) {
                    setState(() => _showEmbeddedView = false);
                  }
                  todo.selectList(list.id);
                  onAfterSelect?.call();
                },
                trailing: todo.readOnly
                    ? null
                    : MeowoAnchoredMenuButton<String>(
                        tooltip: l10n.more,
                        icon: Icon(
                          Icons.more_horiz,
                          size: MeowoIconSize.sm,
                          color: scheme.onSurfaceVariant,
                        ),
                        iconConstraints: MeowoControl.cardIconConstraints,
                        padding: EdgeInsets.zero,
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
                            child: MeowoMenuRow(
                              icon: Icons.drive_file_rename_outline,
                              label: l10n.todoRenameList,
                            ),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: MeowoMenuRow(
                              icon: Icons.delete_outline,
                              label: l10n.todoDeleteList,
                              destructive: true,
                            ),
                          ),
                        ],
                      ),
              ),
        ],
      ],
    );
  }

  Widget _buildWideSidebar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: MeowoSurface.chromeColor(scheme),
      child: Container(
        width: 252,
        decoration: BoxDecoration(
          border: Border(
            right: BorderSide(
              color: MeowoSurface.dividerColor(scheme),
              width: 0.8,
            ),
          ),
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 20, 14, 12),
              child: Row(
                children: [
                  const MeowoLogo(),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      context.l10n.appTitle,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: _buildNavigationList(context)),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(10),
              child: ListTile(
                shape: MeowoSurface.superellipse(MeowoRadius.sm),
                leading: const Icon(Icons.settings_outlined),
                title: Text(context.l10n.settings),
                dense: true,
                onTap: () => showMeowoSettingsDialog(context, widget.workspace),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompactFilterStrip(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final counts = todo.counts;

    Widget chip({
      required IconData icon,
      required String label,
      required int count,
      required bool selected,
      required VoidCallback onTap,
      Color? dotColor,
    }) {
      return Padding(
        padding: const EdgeInsetsDirectional.only(end: 6),
        child: MeowoPressScale(
          child: Material(
            color: selected
                ? scheme.primaryContainer
                : MeowoSurface.cardColor(scheme),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(MeowoRadius.pill),
              side: BorderSide(
                color: selected
                    ? scheme.primary.withValues(alpha: 0.35)
                    : MeowoSurface.dividerColor(scheme),
                width: 0.8,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () {
                unawaited(HapticFeedback.selectionClick());
                onTap();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (dotColor != null)
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: dotColor,
                          shape: BoxShape.circle,
                        ),
                      )
                    else
                      Icon(
                        icon,
                        size: MeowoIconSize.xs,
                        color: selected
                            ? scheme.onPrimaryContainer
                            : scheme.onSurfaceVariant,
                      ),
                    const SizedBox(width: 5),
                    Text(
                      count > 0 ? '$label · $count' : label,
                      style: MeowoType.captionStyle(
                        selected
                            ? scheme.onPrimaryContainer
                            : scheme.onSurface,
                        weight: selected ? FontWeight.w600 : FontWeight.w500,
                        tabularFigures: true,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final chipStripHeight = MediaQuery.textScalerOf(
      context,
    ).scale(36.0).clamp(36.0, 64.0);
    return SizedBox(
      height: chipStripHeight,
      child: MeowoHorizontalFade(
        fadeColor: MeowoSurface.pageColor(scheme),
        leadingWidth: 20,
        trailingWidth: 26,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsetsDirectional.fromSTEB(14, 2, 26, 2),
          children: [
          chip(
            icon: Icons.wb_sunny_outlined,
            label: l10n.todoMyDay,
            count: counts.myDay,
            selected: !_showEmbeddedView && todo.filter == TodoSmartFilter.myDay,
            onTap: () {
              if (_showEmbeddedView) setState(() => _showEmbeddedView = false);
              todo.selectSmartFilter(TodoSmartFilter.myDay);
            },
          ),
          chip(
            icon: Icons.checklist_rtl_rounded,
            label: l10n.todoFromNotes,
            count: _openEmbeddedCount,
            selected: _showEmbeddedView,
            onTap: () {
              setState(() => _showEmbeddedView = true);
              _refreshEmbeddedTasks();
            },
          ),
          chip(
            icon: Icons.star_outline,
            label: l10n.todoImportant,
            count: counts.important,
            selected:
                !_showEmbeddedView && todo.filter == TodoSmartFilter.important,
            onTap: () {
              if (_showEmbeddedView) setState(() => _showEmbeddedView = false);
              todo.selectSmartFilter(TodoSmartFilter.important);
            },
          ),
          chip(
            icon: Icons.calendar_today_outlined,
            label: l10n.todoPlanned,
            count: counts.planned,
            selected:
                !_showEmbeddedView && todo.filter == TodoSmartFilter.planned,
            onTap: () {
              if (_showEmbeddedView) setState(() => _showEmbeddedView = false);
              todo.selectSmartFilter(TodoSmartFilter.planned);
            },
          ),
          chip(
            icon: Icons.all_inbox_outlined,
            label: l10n.todoAll,
            count: counts.all,
            selected: !_showEmbeddedView && todo.filter == TodoSmartFilter.all,
            onTap: () {
              if (_showEmbeddedView) setState(() => _showEmbeddedView = false);
              todo.selectSmartFilter(TodoSmartFilter.all);
            },
          ),
          chip(
            icon: Icons.home_outlined,
            label: l10n.todoTasks,
            count: counts.tasks,
            selected:
                !_showEmbeddedView && todo.filter == TodoSmartFilter.tasks,
            onTap: () {
              if (_showEmbeddedView) setState(() => _showEmbeddedView = false);
              todo.selectSmartFilter(TodoSmartFilter.tasks);
            },
          ),
          for (final list in todo.lists)
            chip(
              icon: Icons.format_list_bulleted,
              dotColor: list.color != null ? Color(list.color!) : scheme.primary,
              label: list.name,
              count: list.activeCount,
              selected:
                  !_showEmbeddedView &&
                  todo.filter == TodoSmartFilter.list &&
                  todo.selectedListId == list.id,
              onTap: () {
                if (_showEmbeddedView) {
                  setState(() => _showEmbeddedView = false);
                }
                todo.selectList(list.id);
              },
            ),
          ],
        ),
      ),
    );
  }

  double _paneHPad(BuildContext context, {required bool wide}) {
    if (!wide) return 14;
    return MediaQuery.sizeOf(context).width < 960 ? 16 : 28;
  }

  Widget _buildQuickAddBar(
    BuildContext context, {
    required bool wide,
    bool floating = false,
  }) {
    if (todo.readOnly) return const SizedBox.shrink();
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final isLight = scheme.brightness == Brightness.light;
    final today = todo.today;
    final hPad = _paneHPad(context, wide: wide);
    final showOptions =
        _quickAddFocused ||
        _quickMyDay ||
        _quickImportant ||
        _quickDueDate != null;

    return Padding(
      padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        decoration: BoxDecoration(
          color: floating
              ? MeowoSurface.floatingColor(
                  scheme,
                ).withValues(alpha: isLight ? 0.94 : 0.92)
              : MeowoSurface.cardColor(scheme),
          borderRadius: BorderRadius.circular(22),
          border: MeowoSurface.hairlineBorder(context, strong: true),
          boxShadow: MeowoSurface.elevatedShadows(context, floating: floating),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MeowoReveal(
              visible: showOptions,
              slideOffset: const Offset(0, 0.2),
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _QuickOptionPill(
                          icon: Icons.wb_sunny_outlined,
                          label: l10n.todoMyDay,
                          active:
                              _quickMyDay ||
                              todo.filter == TodoSmartFilter.myDay,
                          onTap: () =>
                              setState(() => _quickMyDay = !_quickMyDay),
                        ),
                        const SizedBox(width: 6),
                        _QuickOptionPill(
                          icon: _quickImportant
                              ? Icons.star
                              : Icons.star_border,
                          label: l10n.todoImportant,
                          active:
                              _quickImportant ||
                              todo.filter == TodoSmartFilter.important,
                          onTap: () => setState(
                            () => _quickImportant = !_quickImportant,
                          ),
                        ),
                        const SizedBox(width: 6),
                        _QuickOptionPill(
                          icon: Icons.calendar_today_outlined,
                          label: _quickDueDate == null
                              ? l10n.todoDueToday
                              : _quickDueDate!,
                          active: _quickDueDate != null,
                          onTap: () => setState(() {
                            _quickDueDate =
                                _quickDueDate == null ? today : null;
                          }),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Row(
              children: [
                Icon(
                  Icons.add_circle_outline,
                  size: MeowoIconSize.md,
                  color: scheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const ValueKey('todo-quick-add-input'),
                    controller: _quickAdd,
                    focusNode: _quickAddFocus,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submitQuickAdd(),
                    style: MeowoType.bodyStyle(scheme.onSurface),
                    decoration: InputDecoration(
                      hintText: l10n.todoAddTaskHint,
                      hintStyle: MeowoType.bodyStyle(scheme.onSurfaceVariant),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 8),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _quickAdd,
                  builder: (context, value, _) {
                    final canSubmit = value.text.trim().isNotEmpty;
                    return MeowoPressScale(
                      enabled: canSubmit,
                      child: FilledButton(
                        key: const ValueKey('todo-quick-add-submit'),
                        onPressed: canSubmit ? _submitQuickAdd : null,
                        style: FilledButton.styleFrom(
                          shape: const CircleBorder(),
                          minimumSize: const Size(38, 38),
                          padding: EdgeInsets.zero,
                        ),
                        child: const Icon(
                          Icons.arrow_upward_rounded,
                          size: MeowoIconSize.md,
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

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
      EmbeddedTaskSourceKind.canvasCard
          when task.documentKind == DocumentKind.infinite =>
        Icons.account_tree_outlined,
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

    final hPad = _paneHPad(context, wide: wide);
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
    setState(() {
      _selectionMode = true;
      _selectedTaskId = null;
      if (initialId != null) _selectedIds.add(initialId);
    });
  }

  void _exitSelectionMode() {
    if (!_selectionMode && _selectedIds.isEmpty) return;
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
    });
  }

  void _toggleSelectTask(String id) {
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      if (!_selectedIds.remove(id)) {
        _selectedIds.add(id);
      }
    });
  }

  Future<void> _confirmBatchDeleteTasks(List<TodoItemModel> selected) async {
    if (selected.isEmpty) return;
    final l10n = context.l10n;
    final ok = await showMeowoDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.todoDeleteTask),
        content: Text(l10n.todoDeleteSelectedConfirm(selected.length)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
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
    if (ok != true || !mounted) return;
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
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final allSelected =
        allVisible.isNotEmpty && selectedItems.length == allVisible.length;
    final hPad = _paneHPad(context, wide: wide);
    return Padding(
      padding: EdgeInsets.fromLTRB(hPad, 2, hPad, 6),
      child: Container(
        key: const ValueKey('todo-selection-header'),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: scheme.primaryContainer.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(MeowoRadius.md),
          border: Border.all(
            color: scheme.primary.withValues(alpha: 0.35),
            width: 0.85,
          ),
        ),
        child: Row(
          children: [
            IconButton(
              key: const ValueKey('todo-select-close'),
              tooltip: l10n.close,
              visualDensity: VisualDensity.compact,
              onPressed: _exitSelectionMode,
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                l10n.selectedCount(selectedItems.length),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeowoType.labelStyle(
                  scheme.onSurface,
                  weight: FontWeight.w600,
                  tabularFigures: true,
                ),
              ),
            ),
            TextButton(
              key: const ValueKey('todo-select-all'),
              onPressed: allVisible.isEmpty
                  ? null
                  : () {
                      setState(() {
                        if (allSelected) {
                          _selectedIds.clear();
                        } else {
                          _selectedIds
                            ..clear()
                            ..addAll(allVisible.map((i) => i.id));
                        }
                      });
                    },
              child: Text(allSelected ? l10n.clearSelection : l10n.selectAll),
            ),
          ],
        ),
      ),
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
    final scheme = Theme.of(context).colorScheme;
    final isLight = scheme.brightness == Brightness.light;
    final hPad = _paneHPad(context, wide: wide);
    final hasSelection = selectedItems.isNotEmpty;
    final shouldComplete = selectedItems.any((i) => !i.completed);
    final shouldImportant = selectedItems.any((i) => !i.important);
    final shouldAddMyDay = selectedItems.any((i) => !i.isInMyDay(today));

    Widget actionBtn({
      required Key key,
      required IconData icon,
      required String label,
      required VoidCallback? onPressed,
      bool destructive = false,
    }) {
      final fg = destructive ? scheme.error : scheme.onSurface;
      return TextButton.icon(
        key: key,
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: fg,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        ),
        icon: Icon(icon, size: MeowoIconSize.sm),
        label: Text(label),
      );
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 8),
      child: Container(
        key: const ValueKey('todo-batch-bar'),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: floating
              ? MeowoSurface.floatingColor(
                  scheme,
                ).withValues(alpha: isLight ? 0.94 : 0.92)
              : MeowoSurface.cardColor(scheme),
          borderRadius: BorderRadius.circular(20),
          border: MeowoSurface.hairlineBorder(context, strong: true),
          boxShadow: MeowoSurface.elevatedShadows(context, floating: floating),
        ),
        child: MeowoHorizontalFade(
          fadeColor: MeowoSurface.cardColor(scheme),
          leadingWidth: 14,
          trailingWidth: 20,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
            children: [
              actionBtn(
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
              actionBtn(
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
              actionBtn(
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
              actionBtn(
                key: const ValueKey('todo-batch-move'),
                icon: Icons.drive_file_move_outlined,
                label: l10n.todoMoveToList,
                onPressed: !hasSelection
                    ? null
                    : () => unawaited(_showBatchMoveListSheet(selectedItems)),
              ),
              actionBtn(
                key: const ValueKey('todo-batch-delete'),
                icon: Icons.delete_outline,
                label: l10n.delete,
                destructive: true,
                onPressed: !hasSelection
                    ? null
                    : () => unawaited(_confirmBatchDeleteTasks(selectedItems)),
              ),
              ],
            ),
          ),
        ),
      ),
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

    final hPad = _paneHPad(context, wide: wide);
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
                onSelected: (v) {
                  if (v == 'rename') {
                    unawaited(_showCreateListDialog(existing: selectedList));
                  } else if (v == 'delete') {
                    unawaited(_confirmDeleteList(selectedList));
                  }
                },
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: 'rename',
                    child: MeowoMenuRow(
                      icon: Icons.drive_file_rename_outline,
                      label: l10n.todoRenameList,
                    ),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: MeowoMenuRow(
                      icon: Icons.delete_outline,
                      label: l10n.todoDeleteList,
                      destructive: true,
                    ),
                  ),
                ],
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
                          duration: MeowoMotion.exitFast,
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
                        onSelected: (v) {
                          if (v == 'rename') {
                            unawaited(
                              _showCreateListDialog(existing: selectedList),
                            );
                          } else if (v == 'delete') {
                            unawaited(_confirmDeleteList(selectedList));
                          }
                        },
                        itemBuilder: (context) => [
                          PopupMenuItem(
                            value: 'rename',
                            child: MeowoMenuRow(
                              icon: Icons.drive_file_rename_outline,
                              label: l10n.todoRenameList,
                            ),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: MeowoMenuRow(
                              icon: Icons.delete_outline,
                              label: l10n.todoDeleteList,
                              destructive: true,
                            ),
                          ),
                        ],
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
                                setState(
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
                            height: effectiveBottomInset + 20.0,
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      pageColor.withValues(alpha: 0.0),
                                      pageColor.withValues(alpha: 0.58),
                                      pageColor.withValues(alpha: 0.90),
                                    ],
                                    stops: const [0.0, 0.55, 1.0],
                                  ),
                                ),
                              ),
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
                                setState(() => _portraitBottomBarHeight = h);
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

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: todo,
      builder: (context, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final availW = constraints.maxWidth;
            final wide = !widget.showWideSidebar ||
                (widget.showPortraitChrome && availW >= 720);
            final inlineDetail = wide && availW >= 980;
            final selectedTask = _selectedTaskId == null
                ? null
                : todo.items
                    .where((i) => i.id == _selectedTaskId)
                    .firstOrNull;

            return ColoredBox(
              color: MeowoSurface.pageColor(scheme),
              child: Row(
                children: [
                  if (wide && widget.showWideSidebar) _buildWideSidebar(context),
                  Expanded(
                    child: _buildMainColumn(
                      context,
                      wide: wide,
                      inlineDetail: inlineDetail,
                    ),
                  ),
                  if (inlineDetail && !_showEmbeddedView && selectedTask != null)
                    Container(
                      width: 352,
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
                        docked: true,
                        onOpenSourceRef: (ref) =>
                            unawaited(_openSourceRef(ref)),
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

class _TodoNavTile extends StatelessWidget {
  const _TodoNavTile({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.count,
    required this.selected,
    required this.height,
    required this.onTap,
    this.dotColor,
    this.trailing,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final int count;
  final bool selected;
  final double height;
  final VoidCallback onTap;
  final Color? dotColor;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: height,
      child: Material(
        color: selected
            ? scheme.primaryContainer.withValues(alpha: 0.52)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(MeowoRadius.sm),
        child: InkWell(
          borderRadius: BorderRadius.circular(MeowoRadius.sm),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                if (dotColor != null)
                  SizedBox(
                    width: MeowoIconSize.md,
                    child: Center(
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: dotColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  )
                else
                  Icon(
                    selected ? activeIcon : icon,
                    size: MeowoIconSize.sm,
                    color: selected ? scheme.primary : scheme.onSurfaceVariant,
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeowoType.labelStyle(
                      selected ? scheme.onSurface : scheme.onSurfaceVariant,
                      weight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
                if (count > 0)
                  Text(
                    '$count',
                    style: MeowoType.captionStyle(
                      scheme.onSurfaceVariant,
                      tabularFigures: true,
                    ),
                  ),
                ?trailing,
              ],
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
      color: active ? scheme.primaryContainer : MeowoSurface.blockColor(scheme),
      borderRadius: BorderRadius.circular(MeowoRadius.pill),
      child: InkWell(
        borderRadius: BorderRadius.circular(MeowoRadius.pill),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: MeowoIconSize.xs,
                color: active
                    ? scheme.onPrimaryContainer
                    : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              Text(
                label,
                style: MeowoType.captionStyle(
                  active ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
                  weight: active ? FontWeight.w600 : FontWeight.w500,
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
    this.multiSelectMode = false,
    this.multiSelected = false,
    required this.readOnly,
    required this.onTap,
    this.onLongPress,
    required this.onToggleComplete,
    required this.onToggleImportant,
    this.onOpenSourceRef,
    this.list,
  });

  final TodoItemModel item;
  final String today;
  final TodoListModel? list;
  final bool selected;
  final bool multiSelectMode;
  final bool multiSelected;
  final bool readOnly;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback onToggleComplete;
  final VoidCallback onToggleImportant;
  final VoidCallback? onOpenSourceRef;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final overdue = item.isOverdue(today);
    final dueToday = item.isDueToday(today);
    final highlighted = selected || multiSelected;
    final hasMeta =
        list != null ||
        item.isInMyDay(today) ||
        item.dueDate != null ||
        item.recurrence != null ||
        item.steps.isNotEmpty ||
        item.note.trim().isNotEmpty ||
        item.sourceRef != null;

    return MeowoPressScale(
      child: Material(
        color: highlighted
            ? scheme.primaryContainer.withValues(alpha: 0.36)
            : MeowoSurface.cardColor(scheme),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MeowoRadius.md),
          side: BorderSide(
            color: highlighted
                ? scheme.primary
                : MeowoSurface.dividerColor(scheme),
            width: highlighted ? 1.4 : 0.75,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (multiSelectMode)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Icon(
                      multiSelected
                          ? Icons.check_box_rounded
                          : Icons.check_box_outline_blank_rounded,
                      size: 20,
                      color: multiSelected
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                  )
                else
                  Semantics(
                  button: true,
                  checked: item.completed,
                  label: item.title,
                  child: InkResponse(
                    radius: 20,
                    onTap: readOnly ? null : onToggleComplete,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: MeowoIconSwap(
                        child: Container(
                          key: ValueKey(item.completed),
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: item.completed
                                ? scheme.primary
                                : Colors.transparent,
                            border: Border.all(
                              color: item.completed
                                  ? scheme.primary
                                  : scheme.outline,
                              width: 1.75,
                            ),
                          ),
                          child: item.completed
                              ? Icon(
                                  Icons.check,
                                  size: 13,
                                  color: scheme.onPrimary,
                                )
                              : null,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: MeowoType.bodyStyle(
                          item.completed
                              ? scheme.onSurfaceVariant
                              : scheme.onSurface,
                          weight: FontWeight.w500,
                        ).copyWith(
                          decoration: item.completed
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                      if (hasMeta) ...[
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          runSpacing: 3,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (list != null)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: list!.color != null
                                          ? Color(list!.color!)
                                          : scheme.primary,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    list!.name,
                                    style: MeowoType.captionStyle(
                                      scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            if (item.isInMyDay(today))
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.wb_sunny_outlined,
                                    size: 13,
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
                                    size: 12,
                                    color: overdue
                                        ? scheme.error
                                        : (dueToday
                                            ? scheme.primary
                                            : scheme.onSurfaceVariant),
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    dueToday
                                        ? l10n.todoDueToday
                                        : item.dueDate!,
                                    style: MeowoType.captionStyle(
                                      overdue
                                          ? scheme.error
                                          : (dueToday
                                              ? scheme.primary
                                              : scheme.onSurfaceVariant),
                                      weight: overdue
                                          ? FontWeight.w600
                                          : FontWeight.w500,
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
                            if (item.recurrence != null)
                              Icon(
                                Icons.repeat_rounded,
                                size: 13,
                                color: scheme.primary,
                              ),
                            if (item.note.trim().isNotEmpty)
                              Icon(
                                Icons.notes_rounded,
                                size: 14,
                                color: scheme.onSurfaceVariant,
                              ),
                            if (item.sourceRef != null &&
                                onOpenSourceRef != null)
                              SourceRefChip(
                                sourceRef: item.sourceRef!,
                                onTap: onOpenSourceRef!,
                                compact: true,
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  tooltip: l10n.todoImportant,
                  constraints: MeowoControl.cardIconConstraints,
                  visualDensity: VisualDensity.compact,
                  onPressed: readOnly ? null : onToggleImportant,
                  icon: MeowoIconSwap(
                    child: Icon(
                      item.important ? Icons.star : Icons.star_border,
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
    this.onOpenSourceRef,
    this.scrollController,
    this.docked = false,
  });

  final TodoController controller;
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

  Widget _sectionBox(BuildContext context, {required Widget child}) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: widget.docked
            ? MeowoSurface.cardColor(scheme)
            : MeowoSurface.floatingTileColor(scheme),
        borderRadius: BorderRadius.circular(MeowoRadius.md),
        border: MeowoSurface.hairlineBorder(context),
      ),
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
                        _flushTitleAndNote(fromDispose: false);
                        widget.onClose();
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
                                    decoration: InputDecoration(
                                      hintText: l10n.todoAddStepHint,
                                      hintStyle: MeowoType.bodyStyle(
                                        scheme.onSurfaceVariant,
                                      ),
                                      isDense: true,
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      filled: false,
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
                        onTap: () => widget.onOpenSourceRef!(item.sourceRef!),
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
                        decoration: InputDecoration(
                          hintText: l10n.todoNoteHint,
                          hintStyle: MeowoType.bodyStyle(
                            scheme.onSurfaceVariant,
                          ),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          filled: false,
                          isDense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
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
