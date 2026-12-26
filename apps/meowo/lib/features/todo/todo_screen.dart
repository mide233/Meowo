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
import '../../ui/batch_action_bar.dart';
import '../../ui/confirm_dialog.dart';
import '../../ui/error_feedback.dart';
import '../../ui/home_chrome.dart';
import '../../ui/input_dialog.dart';
import '../../ui/motion.dart';
import '../../ui/source_ref_chip.dart';
import '../../ui/surfaces.dart';
import '../../ui/swipe_action_tile.dart';
import '../../ui/tokens.dart';
import 'embedded_task_harvester.dart';
import 'todo_controller.dart';

part 'todo_widgets.dart';
part 'todo_detail_panel.dart';
part 'todo_sections.dart';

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
  final GlobalKey<_TodoDetailPanelState> _dockedDetailKey =
      GlobalKey<_TodoDetailPanelState>();
  final TextEditingController _quickAdd = TextEditingController();
  final FocusNode _quickAddFocus = FocusNode();
  final TextEditingController _search = TextEditingController();
  Timer? _searchDebounce;
  bool _quickAddFocused = false;
  bool? _quickImportant;
  bool? _quickMyDay;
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
    if (!(_searchDebounce?.isActive ?? false) && _search.text != todo.query) {
      final q = todo.query;
      _search.value = TextEditingValue(
        text: q,
        selection: TextSelection.collapsed(offset: q.length),
      );
    }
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
      showPlainSnackBar(context, context.l10n.sourceLinkOpenFailed);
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
    if (!oldWidget.showPortraitChrome && widget.showPortraitChrome) {
      final query = todo.query;
      if (_search.text != query) {
        _search.value = TextEditingValue(
          text: query,
          selection: TextSelection.collapsed(offset: query.length),
        );
      }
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

  Future<void> _guard(FutureOr<void> Function() action) =>
      guardWithErrorSnackBar(context, action);

  void _submitQuickAdd() {
    final text = _quickAdd.text.trim();
    if (text.isEmpty || todo.readOnly) return;
    final today = todo.today;
    final effectiveMyDay = _quickMyDay == null
        ? null
        : (_quickMyDay! ? today : '');
    unawaited(
      _guard(() {
        todo.addTask(
          title: text,
          important: _quickImportant,
          myDayDate: effectiveMyDay,
          dueDate: _quickDueDate,
        );
        _quickAdd.clear();
        setState(() {
          _quickImportant = null;
          _quickMyDay = null;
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

  void _handleListMenuAction(String value, TodoListModel list) {
    if (value == 'rename') {
      unawaited(_showCreateListDialog(existing: list));
    } else if (value == 'delete') {
      unawaited(_confirmDeleteList(list));
    }
  }

  List<PopupMenuEntry<String>> _buildListMenuItems(AppLocalizations l10n) {
    return [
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
    ];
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
    final ok = await showConfirmDialog(
      context,
      title: l10n.todoDeleteTask,
      content: Text(item.title, maxLines: 3, overflow: TextOverflow.ellipsis),
      confirmLabel: l10n.delete,
    );
    if (!ok || !mounted) return false;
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
    await showMeowoListSheet<void>(
      context: context,
      builder: (sheetContext, scrollController) => ListenableBuilder(
        listenable: todo,
        builder: (context, _) {
          final l10n = context.l10n;
          final scheme = Theme.of(context).colorScheme;
          return Column(
            children: [
              MeowoSheetHeader(
                title: l10n.todoLists,
                onClose: () => Navigator.of(sheetContext).pop(),
                action: todo.readOnly
                    ? null
                    : TextButton.icon(
                        key: const ValueKey('todo-sheet-new-list'),
                        onPressed: () {
                          Navigator.of(sheetContext).pop();
                          unawaited(_showCreateListDialog());
                        },
                        icon: const Icon(Icons.add, size: MeowoIconSize.sm),
                        label: Text(l10n.todoNewList),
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
    await showMeowoListSheet<void>(
      context: context,
      builder: (sheetContext, scrollController) => _MyDaySuggestionsSheet(
        todo: todo,
        scrollController: scrollController,
        onAdd: (item) => _guard(() => todo.toggleMyDay(item)),
      ),
    );
  }

  Future<void> _openSourceRef(SourceRef ref) async {
    final ok = await widget.workspace.openSourceRef(ref);
    if (!ok && mounted) {
      showPlainSnackBar(context, context.l10n.sourceLinkOpenFailed);
    }
  }

  bool _flushDockedDetailIfOpen() =>
      _dockedDetailKey.currentState?.flushBeforeLeave() ?? true;

  Future<void> _openTaskDetail(
    TodoItemModel item, {
    required bool inlineDetail,
  }) async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (inlineDetail) {
      if (_selectedTaskId != null && _selectedTaskId != item.id) {
        if (!_flushDockedDetailIfOpen()) return;
      }
      setState(() => _selectedTaskId = item.id);
      return;
    }
    await showMeowoAdaptiveSheet<void>(
      context: context,
      initialChildSize: 0.74,
      minChildSize: 0.45,
      maxChildSize: 0.94,
      enableDrag: false,
      builder: (sheetContext, scrollController) => _TodoDetailPanel(
        key: ValueKey('todo-detail-sheet-${item.id}'),
        controller: todo,
        workspace: widget.workspace,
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
      clearTooltip: l10n.searchClear,
      onChanged: (value) {
        _searchDebounce?.cancel();
        _searchDebounce = Timer(const Duration(milliseconds: 180), () {
          if (mounted) {
            unawaited(_guard(() => todo.setQueryAsync(value)));
          }
        });
      },
      onClear: () {
        _searchDebounce?.cancel();
        _search.clear();
        unawaited(_guard(() => todo.setQueryAsync('')));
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
      if (!_flushDockedDetailIfOpen()) return;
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
                    if (!_flushDockedDetailIfOpen()) return;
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
                  if (!_flushDockedDetailIfOpen()) return;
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
                        onSelected: (v) => _handleListMenuAction(v, list),
                        itemBuilder: (context) => _buildListMenuItems(l10n),
                      ),
              ),
        ],
      ],
    );
  }

  Widget _buildWideSidebar(BuildContext context) {
    return MeowoWideSidebar(
      navigation: _buildNavigationList(context),
      onSettingsTap: () =>
          showMeowoSettingsDialog(context, widget.workspace),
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
              if (!_flushDockedDetailIfOpen()) return;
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
              if (!_flushDockedDetailIfOpen()) return;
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
              if (!_flushDockedDetailIfOpen()) return;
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
              if (!_flushDockedDetailIfOpen()) return;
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
              if (!_flushDockedDetailIfOpen()) return;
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
              if (!_flushDockedDetailIfOpen()) return;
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
                if (!_flushDockedDetailIfOpen()) return;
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

  Widget _buildQuickAddBar(
    BuildContext context, {
    required bool wide,
    bool floating = false,
  }) {
    if (todo.readOnly) return const SizedBox.shrink();
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final today = todo.today;
    final hPad = paneHorizontalPadding(context, wide: wide);
    final showOptions =
        _quickAddFocused ||
        _quickMyDay != null ||
        _quickImportant != null ||
        _quickDueDate != null;

    return Padding(
      padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        decoration: MeowoSurface.actionBarDecoration(
          context,
          scheme,
          floating: floating,
          radius: 22,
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
                          floating: floating,
                          active:
                              _quickMyDay ??
                              (todo.filter == TodoSmartFilter.myDay),
                          onTap: () => setState(() {
                            final cur =
                                _quickMyDay ??
                                (todo.filter == TodoSmartFilter.myDay);
                            _quickMyDay = !cur;
                          }),
                        ),
                        const SizedBox(width: 6),
                        _QuickOptionPill(
                          icon: (_quickImportant ??
                                  (todo.filter == TodoSmartFilter.important))
                              ? Icons.star
                              : Icons.star_border,
                          label: l10n.todoImportant,
                          floating: floating,
                          active:
                              _quickImportant ??
                              (todo.filter == TodoSmartFilter.important),
                          onTap: () => setState(() {
                            final cur =
                                _quickImportant ??
                                (todo.filter == TodoSmartFilter.important);
                            _quickImportant = !cur;
                          }),
                        ),
                        const SizedBox(width: 6),
                        _QuickOptionPill(
                          icon: Icons.calendar_today_outlined,
                          label: _quickDueDate == null
                              ? l10n.todoDueToday
                              : _quickDueDate!,
                          floating: floating,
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
                Expanded(
                  child: TextField(
                    key: const ValueKey('todo-quick-add-input'),
                    controller: _quickAdd,
                    focusNode: _quickAddFocus,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submitQuickAdd(),
                    style: MeowoType.bodyStyle(scheme.onSurface),
                    decoration: MeowoSurface.borderlessInputDecoration(
                      hintText: l10n.todoAddTaskHint,
                      hintStyle: MeowoType.bodyStyle(scheme.onSurfaceVariant),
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
                          fixedSize: const Size(38, 38),
                          minimumSize: const Size(38, 38),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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

  void _setState(VoidCallback fn) => setState(fn);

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
                      child: KeyedSubtree(
                        key: ValueKey('todo-detail-${selectedTask.id}'),
                        child: _TodoDetailPanel(
                          key: _dockedDetailKey,
                          controller: todo,
                          workspace: widget.workspace,
                          taskId: selectedTask.id,
                          docked: true,
                          onOpenSourceRef: (ref) =>
                              unawaited(_openSourceRef(ref)),
                          onClose: () => setState(() => _selectedTaskId = null),
                        ),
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

class _MyDaySuggestionsSheet extends StatefulWidget {
  const _MyDaySuggestionsSheet({
    required this.todo,
    required this.scrollController,
    required this.onAdd,
  });

  final TodoController todo;
  final ScrollController? scrollController;
  final Future<void> Function(TodoItemModel item) onAdd;

  @override
  State<_MyDaySuggestionsSheet> createState() => _MyDaySuggestionsSheetState();
}

class _MyDaySuggestionsSheetState extends State<_MyDaySuggestionsSheet> {
  List<TodoItemModel>? _suggestions;
  Object? _error;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    widget.todo.addListener(_load);
    _load();
  }

  @override
  void didUpdateWidget(covariant _MyDaySuggestionsSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.todo != widget.todo) {
      oldWidget.todo.removeListener(_load);
      widget.todo.addListener(_load);
      _suggestions = null;
      _error = null;
      _load();
    }
  }

  @override
  void dispose() {
    widget.todo.removeListener(_load);
    super.dispose();
  }

  void _load() {
    final generation = ++_loadGeneration;
    widget.todo.myDaySuggestionsAsync().then((items) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _suggestions = items;
        _error = null;
      });
    }).catchError((Object error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _suggestions = null;
        _error = error;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final suggestions = _suggestions;
    Widget body;
    if (suggestions == null) {
      body = Center(
        child: _error == null
            ? const CircularProgressIndicator()
            : Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      describeError(l10n, _error!),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: () {
                        setState(() {
                          _error = null;
                          _suggestions = null;
                        });
                        _load();
                      },
                      child: Text(l10n.retry),
                    ),
                  ],
                ),
              ),
      );
    } else if (suggestions.isEmpty) {
      body = Center(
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
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
    } else {
      body = ListView.separated(
        controller: widget.scrollController,
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 20),
        itemCount: suggestions.length,
        separatorBuilder: (_, _) => const SizedBox(height: 6),
        itemBuilder: (context, index) {
          final item = suggestions[index];
          return Material(
            key: ValueKey('todo-suggestion-${item.id}'),
            color: Theme.of(context).brightness == Brightness.dark
                ? MeowoSurface.floatingTileColor(scheme)
                : MeowoSurface.cardColor(scheme),
            borderRadius: BorderRadius.circular(MeowoRadius.md),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(MeowoRadius.md),
                border: MeowoSurface.hairlineBorder(context),
              ),
              child: ListTile(
                dense: true,
                leading: Icon(
                  item.important
                      ? Icons.star_rounded
                      : Icons.radio_button_unchecked,
                  size: 18,
                  color: item.important ? scheme.primary : scheme.outline,
                ),
                title: Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: item.dueDate != null ? Text(item.dueDate!) : null,
                trailing: IconButton.filledTonal(
                  key: ValueKey('todo-suggestion-add-${item.id}'),
                  tooltip: l10n.todoAddToMyDay,
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    unawaited(HapticFeedback.selectionClick());
                    unawaited(widget.onAdd(item));
                  },
                  icon: const Icon(Icons.add, size: 18),
                ),
              ),
            ),
          );
        },
      );
    }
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
                    style: Theme.of(
                      context,
                    ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                IconButton(
                  tooltip: l10n.close,
                  constraints: MeowoControl.toolbarIconConstraints,
                  icon: const Icon(Icons.close, size: MeowoIconSize.md),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
        ),
        Divider(height: 1, color: MeowoSurface.dividerColor(scheme)),
        Expanded(child: body),
      ],
    );
  }
}
