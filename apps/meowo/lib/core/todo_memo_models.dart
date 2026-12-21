import 'models.dart';

String formatIsoDate(DateTime date) {
  final y = date.year.toString().padLeft(4, '0');
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

DateTime? parseIsoDate(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.length != 10 || trimmed[4] != '-' || trimmed[7] != '-') {
    return null;
  }
  final y = int.tryParse(trimmed.substring(0, 4));
  final m = int.tryParse(trimmed.substring(5, 7));
  final d = int.tryParse(trimmed.substring(8, 10));
  if (y == null || m == null || d == null) return null;
  final dt = DateTime(y, m, d);
  if (dt.year != y || dt.month != m || dt.day != d) return null;
  return dt;
}

enum TodoSmartFilter {
  myDay('my_day'),
  important('important'),
  planned('planned'),
  all('all'),
  tasks('tasks'),
  list('list');

  const TodoSmartFilter(this.wire);
  final String wire;
}

class TodoStep {
  const TodoStep({
    required this.id,
    required this.title,
    required this.completed,
  });

  final String id;
  final String title;
  final bool completed;

  TodoStep copyWith({String? id, String? title, bool? completed}) => TodoStep(
    id: id ?? this.id,
    title: title ?? this.title,
    completed: completed ?? this.completed,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'completed': completed,
  };

  factory TodoStep.fromJson(Map<String, dynamic> json) => TodoStep(
    id: readString(json['id']),
    title: readString(json['title']),
    completed: readBool(json['completed']),
  );
}

class TodoListModel {
  const TodoListModel({
    required this.id,
    required this.name,
    this.color,
    this.icon,
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
    this.activeCount = 0,
  });

  final String id;
  final String name;
  final int? color;
  final String? icon;
  final int sortOrder;
  final int createdAt;
  final int updatedAt;
  final int activeCount;

  factory TodoListModel.fromJson(Map<String, dynamic> json) => TodoListModel(
    id: readString(json['id']),
    name: readString(json['name']),
    color: readNullableInt(json['color']),
    icon: readNullableString(json['icon']),
    sortOrder: readInt(json['sortOrder']),
    createdAt: readInt(json['createdAt']),
    updatedAt: readInt(json['updatedAt']),
    activeCount: readInt(json['activeCount']),
  );
}

class TodoCounts {
  const TodoCounts({
    this.all = 0,
    this.myDay = 0,
    this.important = 0,
    this.planned = 0,
    this.tasks = 0,
  });

  final int all;
  final int myDay;
  final int important;
  final int planned;
  final int tasks;

  factory TodoCounts.fromJson(Map<String, dynamic> json) => TodoCounts(
    all: readInt(json['all']),
    myDay: readInt(json['myDay']),
    important: readInt(json['important']),
    planned: readInt(json['planned']),
    tasks: readInt(json['tasks']),
  );
}

class TodoItemModel {
  const TodoItemModel({
    required this.id,
    this.listId,
    required this.title,
    this.completed = false,
    this.completedAt,
    this.important = false,
    this.myDayDate,
    this.dueDate,
    this.note = '',
    this.steps = const [],
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String? listId;
  final String title;
  final bool completed;
  final int? completedAt;
  final bool important;
  final String? myDayDate;
  final String? dueDate;
  final String note;
  final List<TodoStep> steps;
  final int sortOrder;
  final int createdAt;
  final int updatedAt;

  bool isInMyDay(String today) => myDayDate == today;

  bool isOverdue(String today) =>
      !completed && dueDate != null && dueDate!.compareTo(today) < 0;

  bool isDueToday(String today) => dueDate == today;

  int get completedStepCount => steps.where((s) => s.completed).length;

  factory TodoItemModel.fromJson(Map<String, dynamic> json) => TodoItemModel(
    id: readString(json['id']),
    listId: readNullableString(json['listId']),
    title: readString(json['title']),
    completed: readBool(json['completed']),
    completedAt: readNullableInt(json['completedAt']),
    important: readBool(json['important']),
    myDayDate: readNullableString(json['myDayDate']),
    dueDate: readNullableString(json['dueDate']),
    note: readString(json['note']),
    steps: List.unmodifiable(
      asList(json['steps']).map((e) => TodoStep.fromJson(asMap(e))),
    ),
    sortOrder: readInt(json['sortOrder']),
    createdAt: readInt(json['createdAt']),
    updatedAt: readInt(json['updatedAt']),
  );
}

class TodoListResult {
  const TodoListResult({required this.items, required this.counts});

  final List<TodoItemModel> items;
  final TodoCounts counts;
}

class MemoAssetRef {
  const MemoAssetRef({
    required this.assetId,
    required this.name,
    required this.mime,
    required this.size,
    required this.isImage,
  });

  final String assetId;
  final String name;
  final String mime;
  final int size;
  final bool isImage;

  Map<String, dynamic> toJson() => {
    'assetId': assetId,
    'name': name,
    'mime': mime,
    'size': size,
    'isImage': isImage,
  };

  factory MemoAssetRef.fromJson(Map<String, dynamic> json) => MemoAssetRef(
    assetId: readString(json['assetId']),
    name: readString(json['name']),
    mime: readString(json['mime'], 'application/octet-stream'),
    size: readInt(json['size']),
    isImage: readBool(json['isImage']),
  );
}

class MemoItemModel {
  const MemoItemModel({
    required this.id,
    required this.documentId,
    this.basicMarkdown = '',
    this.detailMarkdown = '',
    this.basicAssets = const [],
    this.detailAssets = const [],
    this.pinned = false,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String documentId;
  final String basicMarkdown;
  final String detailMarkdown;
  final List<MemoAssetRef> basicAssets;
  final List<MemoAssetRef> detailAssets;
  final bool pinned;
  final int createdAt;
  final int updatedAt;

  bool get hasDetail =>
      detailMarkdown.trim().isNotEmpty || detailAssets.isNotEmpty;

  List<MemoAssetRef> get basicImages =>
      basicAssets.where((a) => a.isImage).toList(growable: false);

  List<MemoAssetRef> get basicFiles =>
      basicAssets.where((a) => !a.isImage).toList(growable: false);

  List<MemoAssetRef> get detailImages =>
      detailAssets.where((a) => a.isImage).toList(growable: false);

  List<MemoAssetRef> get detailFiles =>
      detailAssets.where((a) => !a.isImage).toList(growable: false);

  MemoItemModel copyWith({
    String? basicMarkdown,
    String? detailMarkdown,
    List<MemoAssetRef>? basicAssets,
    List<MemoAssetRef>? detailAssets,
    bool? pinned,
    int? updatedAt,
  }) => MemoItemModel(
    id: id,
    documentId: documentId,
    basicMarkdown: basicMarkdown ?? this.basicMarkdown,
    detailMarkdown: detailMarkdown ?? this.detailMarkdown,
    basicAssets: basicAssets ?? this.basicAssets,
    detailAssets: detailAssets ?? this.detailAssets,
    pinned: pinned ?? this.pinned,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  factory MemoItemModel.fromJson(Map<String, dynamic> json) => MemoItemModel(
    id: readString(json['id']),
    documentId: readString(json['documentId']),
    basicMarkdown: readString(json['basicMarkdown']),
    detailMarkdown: readString(json['detailMarkdown']),
    basicAssets: List.unmodifiable(
      asList(json['basicAssets']).map((e) => MemoAssetRef.fromJson(asMap(e))),
    ),
    detailAssets: List.unmodifiable(
      asList(json['detailAssets']).map((e) => MemoAssetRef.fromJson(asMap(e))),
    ),
    pinned: readBool(json['pinned']),
    createdAt: readInt(json['createdAt']),
    updatedAt: readInt(json['updatedAt']),
  );
}
