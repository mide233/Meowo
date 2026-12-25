import 'dart:convert';

import 'models.dart';

/// Truncates [input] cleanly on Unicode scalar (rune) boundaries so its UTF-8
/// byte length never exceeds [maxBytes]. Safe for CJK and emoji surrogate pairs.
String truncateUtf8Bytes(String input, int maxBytes, {String suffix = '…'}) {
  if (maxBytes <= 0 || input.isEmpty) return '';
  if (utf8.encode(input).length <= maxBytes) return input;
  final suffixBytes = utf8.encode(suffix).length;
  final budget = suffixBytes < maxBytes ? maxBytes - suffixBytes : maxBytes;
  final out = StringBuffer();
  var used = 0;
  for (final rune in input.runes) {
    final s = String.fromCharCode(rune);
    final b = utf8.encode(s).length;
    if (used + b > budget) break;
    out.write(s);
    used += b;
  }
  return suffixBytes < maxBytes ? '${out.toString()}$suffix' : out.toString();
}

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

class SourceRef {
  const SourceRef({
    this.documentId,
    this.documentTitle,
    this.pageIndex,
    this.pageLabel,
    this.excerpt,
    this.memoId,
  });

  final String? documentId;
  final String? documentTitle;
  final int? pageIndex;
  final String? pageLabel;
  final String? excerpt;
  final String? memoId;

  bool get hasDocument => documentId != null && documentId!.isNotEmpty;
  bool get hasMemo => memoId != null && memoId!.isNotEmpty;

  String displayLabel({
    String fallbackTitle = 'Document',
    String Function(String page)? formatPage,
  }) {
    final title = (documentTitle ?? '').trim().isNotEmpty
        ? documentTitle!.trim()
        : fallbackTitle;
    if (pageLabel != null && pageLabel!.trim().isNotEmpty) {
      final p = pageLabel!.trim();
      return '$title · ${formatPage != null ? formatPage(p) : 'p.$p'}';
    }
    if (pageIndex != null && pageIndex! >= 0) {
      final p = '${pageIndex! + 1}';
      return '$title · ${formatPage != null ? formatPage(p) : 'p.$p'}';
    }
    return title;
  }

  Map<String, dynamic> toJson() => {
    if (documentId != null && documentId!.isNotEmpty) 'documentId': documentId,
    if (documentTitle != null && documentTitle!.trim().isNotEmpty)
      'documentTitle': documentTitle!.trim(),
    if (pageIndex != null) 'pageIndex': pageIndex,
    if (pageLabel != null && pageLabel!.trim().isNotEmpty)
      'pageLabel': pageLabel!.trim(),
    if (excerpt != null && excerpt!.trim().isNotEmpty)
      'excerpt': excerpt!.trim(),
    if (memoId != null && memoId!.isNotEmpty) 'memoId': memoId,
  };

  static SourceRef? fromNullableJson(Object? raw) {
    if (raw is! Map) return null;
    final map = asMap(raw);
    final docId = readNullableString(map['documentId']);
    final memoId = readNullableString(map['memoId']);
    if ((docId == null || docId.isEmpty) &&
        (memoId == null || memoId.isEmpty)) {
      return null;
    }
    return SourceRef(
      documentId: docId,
      documentTitle: readNullableString(map['documentTitle']),
      pageIndex: readNullableInt(map['pageIndex']),
      pageLabel: readNullableString(map['pageLabel']),
      excerpt: readNullableString(map['excerpt']),
      memoId: memoId,
    );
  }
}

class MemoTagCount {
  const MemoTagCount({required this.tag, required this.count});

  final String tag;
  final int count;

  factory MemoTagCount.fromJson(Map<String, dynamic> json) => MemoTagCount(
    tag: readString(json['tag']),
    count: readInt(json['count']),
  );
}

/// Extracts Markdown task items (`- [ ] foo` / `* [x] bar`) from [markdown]
/// for automatic To Do substep generation when converting a Memo to a Task.
List<({String title, bool completed})> extractMarkdownChecklistItems(
  String markdown,
) {
  final results = <({String title, bool completed})>[];
  final regex = RegExp(r'^\s*[-*+]\s+\[([ xX])\]\s+(.+?)\s*$');
  for (final line in markdown.split('\n')) {
    final match = regex.firstMatch(line);
    if (match == null) continue;
    final done = match.group(1)!.toLowerCase() == 'x';
    final text = match.group(2)!.trim();
    if (text.isNotEmpty) {
      results.add((title: text, completed: done));
    }
  }
  return results;
}

enum TodoRecurrenceFreq {
  daily('daily'),
  weekdays('weekdays'),
  weekly('weekly'),
  monthly('monthly');

  const TodoRecurrenceFreq(this.wire);
  final String wire;

  static TodoRecurrenceFreq? fromWire(String? raw) {
    for (final v in values) {
      if (v.wire == raw) return v;
    }
    return null;
  }
}

class TodoRecurrence {
  const TodoRecurrence({required this.freq, this.interval = 1});

  final TodoRecurrenceFreq freq;
  final int interval;

  Map<String, dynamic> toJson() => {'freq': freq.wire, 'interval': interval};

  static TodoRecurrence? fromNullableJson(Object? raw) {
    if (raw is! Map) return null;
    final map = asMap(raw);
    final freq = TodoRecurrenceFreq.fromWire(readNullableString(map['freq']));
    if (freq == null) return null;
    final interval = readInt(map['interval'], 1).clamp(1, 365);
    return TodoRecurrence(freq: freq, interval: interval);
  }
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
    this.sourceRef,
    this.recurrence,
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
  final SourceRef? sourceRef;
  final TodoRecurrence? recurrence;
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
    sourceRef: SourceRef.fromNullableJson(json['sourceRef']),
    recurrence: TodoRecurrence.fromNullableJson(json['recurrence']),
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
    this.sourceRef,
    this.tags = const [],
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
  final SourceRef? sourceRef;
  final List<String> tags;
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
    SourceRef? sourceRef,
    List<String>? tags,
    bool? pinned,
    int? updatedAt,
  }) => MemoItemModel(
    id: id,
    documentId: documentId,
    basicMarkdown: basicMarkdown ?? this.basicMarkdown,
    detailMarkdown: detailMarkdown ?? this.detailMarkdown,
    basicAssets: basicAssets ?? this.basicAssets,
    detailAssets: detailAssets ?? this.detailAssets,
    sourceRef: sourceRef ?? this.sourceRef,
    tags: tags ?? this.tags,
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
    sourceRef: SourceRef.fromNullableJson(json['sourceRef']),
    tags: List.unmodifiable(
      asList(json['tags']).map((e) => readString(e)).where((s) => s.isNotEmpty),
    ),
    pinned: readBool(json['pinned']),
    createdAt: readInt(json['createdAt']),
    updatedAt: readInt(json['updatedAt']),
  );
}
