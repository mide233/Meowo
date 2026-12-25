import 'package:flutter/foundation.dart';

import '../../core/ids.dart';
import '../../core/models.dart';
import '../../data/repository.dart';

class TodoController extends ChangeNotifier {
  TodoController({required this.repository, this.readOnly = false});

  final MeowoRepository repository;
  final bool readOnly;

  bool _disposed = false;
  bool _initialized = false;
  int _refreshGen = 0;
  bool showCompleted = true;
  bool showEmbeddedTasks = false;

  TodoSmartFilter filter = TodoSmartFilter.myDay;
  String? selectedListId;
  String query = '';

  List<TodoListModel> lists = const [];
  List<TodoItemModel> _items = const [];
  List<TodoItemModel>? _cachedActiveItems;
  List<TodoItemModel>? _cachedCompletedItems;
  TodoCounts counts = const TodoCounts();

  List<TodoItemModel> get items => _items;
  set items(List<TodoItemModel> next) {
    _items = next;
    _cachedActiveItems = null;
    _cachedCompletedItems = null;
  }

  void _ensureSplitItems() {
    if (_cachedActiveItems != null && _cachedCompletedItems != null) return;
    final active = <TodoItemModel>[];
    final completed = <TodoItemModel>[];
    for (final item in _items) {
      if (item.completed) {
        completed.add(item);
      } else {
        active.add(item);
      }
    }
    _cachedActiveItems = List<TodoItemModel>.unmodifiable(active);
    _cachedCompletedItems = List<TodoItemModel>.unmodifiable(completed);
  }

  bool get initialized => _initialized;
  String get today => formatIsoDate(DateTime.now());
  int _openEmbeddedTasksCount = 0;
  int get openEmbeddedTasksCount => _openEmbeddedTasksCount;

  void setOpenEmbeddedTasksCount(int count) {
    final safe = count < 0 ? 0 : count;
    if (_openEmbeddedTasksCount == safe) return;
    _openEmbeddedTasksCount = safe;
    _notify();
  }

  List<TodoItemModel> get activeItems {
    _ensureSplitItems();
    return _cachedActiveItems!;
  }

  List<TodoItemModel> get completedItems {
    _ensureSplitItems();
    return _cachedCompletedItems!;
  }

  TodoListModel? listById(String? id) {
    if (id == null) return null;
    for (final list in lists) {
      if (list.id == id) return list;
    }
    return null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void refresh() {
    if (_disposed) return;
    _refreshGen++;
    lists = repository.listTodoLists();
    if (filter == TodoSmartFilter.list && listById(selectedListId) == null) {
      filter = TodoSmartFilter.tasks;
      selectedListId = null;
    }
    final result = repository.listTodoItems(
      filter: filter,
      listId: selectedListId,
      today: today,
      query: query,
      includeCompleted: true,
    );
    items = result.items;
    counts = result.counts;
    _initialized = true;
    _notify();
  }

  /// Off-UI-thread worker refresh used for live search queries so SQLite
  /// full-text/JSON scans never stall the 16.6ms UI frame budget.
  Future<void> refreshAsync() async {
    if (_disposed) return;
    final gen = ++_refreshGen;
    final nextLists = await repository.listTodoListsAsync();
    if (_disposed || gen != _refreshGen) return;
    var nextFilter = filter;
    var nextListId = selectedListId;
    if (nextFilter == TodoSmartFilter.list &&
        !nextLists.any((l) => l.id == nextListId)) {
      nextFilter = TodoSmartFilter.tasks;
      nextListId = null;
    }
    final result = await repository.listTodoItemsAsync(
      filter: nextFilter,
      listId: nextListId,
      today: today,
      query: query,
      includeCompleted: true,
    );
    if (_disposed || gen != _refreshGen) return;
    lists = nextLists;
    filter = nextFilter;
    selectedListId = nextListId;
    items = result.items;
    counts = result.counts;
    _initialized = true;
    _notify();
  }

  void setShowEmbeddedTasks(bool value) {
    if (showEmbeddedTasks == value) return;
    showEmbeddedTasks = value;
    _notify();
  }

  void selectSmartFilter(TodoSmartFilter next) {
    showEmbeddedTasks = false;
    filter = next;
    if (next != TodoSmartFilter.list) selectedListId = null;
    refresh();
  }

  void selectList(String listId) {
    showEmbeddedTasks = false;
    filter = TodoSmartFilter.list;
    selectedListId = listId;
    refresh();
  }

  void setQuery(String value) {
    if (query == value) return;
    query = value;
    refresh();
  }

  Future<void> setQueryAsync(String value) async {
    if (query == value) return;
    query = value;
    await refreshAsync();
  }

  Future<void> selectSmartFilterAndQueryAsync(
    TodoSmartFilter next,
    String value,
  ) async {
    showEmbeddedTasks = false;
    filter = next;
    if (next != TodoSmartFilter.list) selectedListId = null;
    query = value;
    await refreshAsync();
  }

  void toggleShowCompleted() {
    showCompleted = !showCompleted;
    _notify();
  }

  TodoListModel createList({required String name, int? color, String? icon}) {
    final created = repository.createTodoList(
      name: name,
      color: color,
      icon: icon,
    );
    filter = TodoSmartFilter.list;
    selectedListId = created.id;
    refresh();
    return created;
  }

  TodoListModel updateList({
    required String id,
    String? name,
    int? color,
    bool clearColor = false,
    String? icon,
    bool clearIcon = false,
  }) {
    final updated = repository.updateTodoList(
      id: id,
      name: name,
      color: color,
      clearColor: clearColor,
      icon: icon,
      clearIcon: clearIcon,
    );
    refresh();
    return updated;
  }

  void deleteList(String id, {bool deleteItems = false}) {
    repository.deleteTodoList(id, deleteItems: deleteItems);
    if (selectedListId == id) {
      filter = TodoSmartFilter.tasks;
      selectedListId = null;
    }
    refresh();
  }

  TodoItemModel addTask({
    required String title,
    String? listId,
    bool? important,
    String? myDayDate,
    String? dueDate,
    String note = '',
    List<TodoStep> steps = const [],
    SourceRef? sourceRef,
  }) {
    final effectiveListId =
        listId ?? (filter == TodoSmartFilter.list ? selectedListId : null);
    final effectiveImportant =
        important ?? (filter == TodoSmartFilter.important);
    final effectiveMyDay = myDayDate != null
        ? (myDayDate.isEmpty ? null : myDayDate)
        : (filter == TodoSmartFilter.myDay ? today : null);
    final effectiveDue =
        dueDate ?? (filter == TodoSmartFilter.planned ? today : null);
    final created = repository.createTodoItem(
      title: title,
      listId: effectiveListId,
      important: effectiveImportant,
      myDayDate: effectiveMyDay,
      dueDate: effectiveDue,
      note: note,
      steps: steps,
      sourceRef: sourceRef,
    );
    refresh();
    return created;
  }

  /// Creates a linked To Do item from a [MemoItemModel], automatically turning
  /// any Markdown `- [ ]` checklist lines into interactive [TodoStep]s.
  TodoItemModel createTaskFromMemo(
    MemoItemModel memo, {
    required String fallbackTitle,
  }) {
    final combined = [
      if (memo.basicMarkdown.trim().isNotEmpty) memo.basicMarkdown.trim(),
      if (memo.detailMarkdown.trim().isNotEmpty) memo.detailMarkdown.trim(),
    ].join('\n\n');
    final extracted = extractMarkdownChecklistItems(combined);
    final steps = [
      for (final item in extracted.take(100))
        TodoStep(
          id: IdGenerator.next(),
          title: truncateUtf8Bytes(item.title, 280),
          completed: item.completed,
        ),
    ];
    String title = '';
    for (final rawLine in combined.split('\n')) {
      final cleaned = rawLine
          .replaceFirst(RegExp(r'^\s*(?:[#>*+-]|\d+\.)+\s*'), '')
          .replaceFirst(RegExp(r'^\[[ xX]\]\s*'), '')
          .trim();
      if (cleaned.isNotEmpty) {
        title = truncateUtf8Bytes(cleaned, 420);
        break;
      }
    }
    if (title.isEmpty) title = truncateUtf8Bytes(fallbackTitle, 420);
    final ref = SourceRef(
      memoId: memo.id,
      documentId: memo.sourceRef?.documentId,
      documentTitle: truncateUtf8Bytes(
        memo.sourceRef?.documentTitle ?? title,
        240,
      ),
      pageIndex: memo.sourceRef?.pageIndex,
      pageLabel: memo.sourceRef?.pageLabel,
    );
    return addTask(
      title: title,
      myDayDate: today,
      note: truncateUtf8Bytes(combined, 60000),
      steps: steps,
      sourceRef: ref,
    );
  }

  TodoItemModel toggleCompleted(TodoItemModel item) {
    final nextCompleted = !item.completed;
    // If checking off a due-today/overdue task while viewing My Day, stamp
    // myDayDate=today so it stays visible under My Day -> Completed instead of
    // vanishing from the list.
    final stampMyDay =
        nextCompleted && filter == TodoSmartFilter.myDay && !item.isInMyDay(today);
    final updated = repository.updateTodoItem(
      id: item.id,
      completed: nextCompleted,
      myDayDate: stampMyDay ? today : null,
      today: today,
    );
    refresh();
    return updated;
  }

  TodoItemModel setRecurrence(TodoItemModel item, TodoRecurrence? recurrence) {
    final updated = repository.updateTodoItem(
      id: item.id,
      recurrence: recurrence,
      clearRecurrence: recurrence == null,
    );
    refresh();
    return updated;
  }

  void reorderActiveItems(int oldIndex, int newIndex) {
    if (readOnly || _disposed) return;
    final active = List<TodoItemModel>.of(activeItems);
    if (oldIndex < 0 || oldIndex >= active.length) return;
    var target = newIndex;
    if (target > oldIndex) target -= 1;
    target = target.clamp(0, active.length - 1);
    if (target == oldIndex) return;
    final moved = active.removeAt(oldIndex);
    active.insert(target, moved);
    repository.reorderTodoItems([for (final item in active) item.id]);
    refresh();
  }

  /// Returns incomplete tasks not currently scheduled in My Day, prioritizing
  /// overdue and starred tasks for the My Day Suggestions adaptive sheet.
  List<TodoItemModel> _filterMyDaySuggestions(
    Iterable<TodoItemModel> allIncomplete,
    String currentDay,
  ) {
    final candidates = [
      for (final item in allIncomplete)
        if (!item.isInMyDay(currentDay) &&
            !(item.dueDate != null && item.dueDate!.compareTo(currentDay) <= 0))
          item,
    ];
    candidates.sort((a, b) {
      if (a.important != b.important) return a.important ? -1 : 1;
      return b.createdAt.compareTo(a.createdAt);
    });
    return candidates.take(25).toList(growable: false);
  }

  List<TodoItemModel> myDaySuggestions() {
    final currentDay = today;
    final allIncomplete = repository.listTodoItems(
      filter: TodoSmartFilter.all,
      today: currentDay,
      includeCompleted: false,
    );
    return _filterMyDaySuggestions(allIncomplete.items, currentDay);
  }

  Future<List<TodoItemModel>> myDaySuggestionsAsync() async {
    final currentDay = today;
    final allIncomplete = await repository.listTodoItemsAsync(
      filter: TodoSmartFilter.all,
      today: currentDay,
      includeCompleted: false,
    );
    if (_disposed) return const [];
    return _filterMyDaySuggestions(allIncomplete.items, currentDay);
  }

  TodoItemModel toggleImportant(TodoItemModel item) {
    final updated = repository.updateTodoItem(
      id: item.id,
      important: !item.important,
    );
    refresh();
    return updated;
  }

  TodoItemModel toggleMyDay(TodoItemModel item) {
    final inMyDay = item.isInMyDay(today);
    final updated = repository.updateTodoItem(
      id: item.id,
      myDayDate: inMyDay ? null : today,
      clearMyDayDate: inMyDay,
    );
    refresh();
    return updated;
  }

  TodoItemModel setDueDate(TodoItemModel item, String? dueDate) {
    final updated = repository.updateTodoItem(
      id: item.id,
      dueDate: dueDate,
      clearDueDate: dueDate == null,
    );
    refresh();
    return updated;
  }

  TodoItemModel updateTask({
    required String id,
    String? title,
    String? listId,
    bool clearListId = false,
    bool? completed,
    bool? important,
    String? myDayDate,
    bool clearMyDayDate = false,
    String? dueDate,
    bool clearDueDate = false,
    String? note,
    List<TodoStep>? steps,
  }) {
    final updated = repository.updateTodoItem(
      id: id,
      title: title,
      listId: listId,
      clearListId: clearListId,
      completed: completed,
      important: important,
      myDayDate: myDayDate,
      clearMyDayDate: clearMyDayDate,
      dueDate: dueDate,
      clearDueDate: clearDueDate,
      note: note,
      steps: steps,
    );
    refresh();
    return updated;
  }

  TodoItemModel addStep(TodoItemModel item, String stepTitle) {
    final trimmed = stepTitle.trim();
    if (trimmed.isEmpty) return item;
    final nextSteps = [
      ...item.steps,
      TodoStep(id: IdGenerator.next(), title: trimmed, completed: false),
    ];
    return updateTask(id: item.id, steps: nextSteps);
  }

  TodoItemModel toggleStep(TodoItemModel item, String stepId) {
    final nextSteps = [
      for (final s in item.steps)
        if (s.id == stepId) s.copyWith(completed: !s.completed) else s,
    ];
    return updateTask(id: item.id, steps: nextSteps);
  }

  TodoItemModel deleteStep(TodoItemModel item, String stepId) {
    final nextSteps = item.steps.where((s) => s.id != stepId).toList();
    return updateTask(id: item.id, steps: nextSteps);
  }

  void deleteTask(String id) {
    repository.deleteTodoItem(id);
    refresh();
  }

  TodoItemModel? itemById(String id) {
    for (final item in items) {
      if (item.id == id) return item;
    }
    return null;
  }

  void batchSetCompleted(Iterable<String> ids, bool completed) {
    if (_disposed || readOnly) return;
    var mutated = false;
    try {
      for (final id in ids) {
        final existing = itemById(id);
        if (existing != null && existing.completed == completed) continue;
        final stampMyDay =
            completed &&
            filter == TodoSmartFilter.myDay &&
            (existing == null || !existing.isInMyDay(today));
        repository.updateTodoItem(
          id: id,
          completed: completed,
          myDayDate: stampMyDay ? today : null,
          today: today,
        );
        mutated = true;
      }
    } finally {
      if (mutated) refresh();
    }
  }

  void batchSetImportant(Iterable<String> ids, bool important) {
    if (_disposed || readOnly) return;
    var mutated = false;
    try {
      for (final id in ids) {
        final existing = itemById(id);
        if (existing != null && existing.important == important) continue;
        repository.updateTodoItem(id: id, important: important);
        mutated = true;
      }
    } finally {
      if (mutated) refresh();
    }
  }

  void batchSetMyDay(Iterable<String> ids, bool inMyDay) {
    if (_disposed || readOnly) return;
    var mutated = false;
    try {
      for (final id in ids) {
        final existing = itemById(id);
        if (existing != null && existing.isInMyDay(today) == inMyDay) continue;
        repository.updateTodoItem(
          id: id,
          myDayDate: inMyDay ? today : null,
          clearMyDayDate: !inMyDay,
        );
        mutated = true;
      }
    } finally {
      if (mutated) refresh();
    }
  }

  void batchMoveToList(Iterable<String> ids, String? listId) {
    if (_disposed || readOnly) return;
    var mutated = false;
    try {
      for (final id in ids) {
        final existing = itemById(id);
        if (existing != null && existing.listId == listId) continue;
        repository.updateTodoItem(
          id: id,
          listId: listId,
          clearListId: listId == null,
        );
        mutated = true;
      }
    } finally {
      if (mutated) refresh();
    }
  }

  void batchDelete(Iterable<String> ids) {
    if (_disposed || readOnly) return;
    var mutated = false;
    try {
      for (final id in ids) {
        repository.deleteTodoItem(id);
        mutated = true;
      }
    } finally {
      if (mutated) refresh();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
