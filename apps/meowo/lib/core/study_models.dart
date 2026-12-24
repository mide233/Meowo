import 'models.dart';

/// A document mentioning the active document via `[[Wiki-Link]]`.
class WikiLinkMentionDoc {
  const WikiLinkMentionDoc({
    required this.id,
    required this.title,
    required this.kind,
    required this.updatedAt,
    this.outlinePageId,
    this.outlinePageTitle,
  });

  final String id;
  final String title;
  final DocumentKind kind;
  final int updatedAt;
  final String? outlinePageId;
  final String? outlinePageTitle;

  factory WikiLinkMentionDoc.fromJson(Map<String, dynamic> json) {
    final rawKind = readString(json['kind'], 'paged');
    final kind = switch (rawKind) {
      'book' => DocumentKind.book,
      'infinite' => DocumentKind.infinite,
      'outline' => DocumentKind.outline,
      _ => DocumentKind.paged,
    };
    final opId = readNullableString(json['outlinePageId']);
    final opTitle = readNullableString(json['outlinePageTitle']);
    return WikiLinkMentionDoc(
      id: readString(json['id']),
      title: readString(json['title'], 'Untitled'),
      kind: kind,
      updatedAt: readInt(json['updatedAt']),
      outlinePageId: (opId != null && opId.isNotEmpty) ? opId : null,
      outlinePageTitle: (opTitle != null && opTitle.isNotEmpty) ? opTitle : null,
    );
  }
}

/// Bidirectional knowledge backlinks aggregated for a single document (and
/// optional page) across Memos, Todo tasks, and `[[Wiki-Link]]` mentions.
class DocumentBacklinks {
  const DocumentBacklinks({
    required this.memos,
    required this.todos,
    this.mentioningDocuments = const [],
    required this.memoCount,
    required this.todoCount,
    this.mentionCount = 0,
  });

  static const DocumentBacklinks empty = DocumentBacklinks(
    memos: [],
    todos: [],
    mentioningDocuments: [],
    memoCount: 0,
    todoCount: 0,
    mentionCount: 0,
  );

  final List<MemoItemModel> memos;
  final List<TodoItemModel> todos;
  final List<WikiLinkMentionDoc> mentioningDocuments;
  final int memoCount;
  final int todoCount;
  final int mentionCount;

  int get totalCount => memoCount + todoCount + mentionCount;
  bool get isEmpty => totalCount == 0;

  factory DocumentBacklinks.fromJson(Map<String, dynamic> json) {
    final counts = json['counts'] is Map
        ? asMap(json['counts'])
        : const <String, dynamic>{};
    final memos = [
      for (final raw in asList(json['memos']))
        MemoItemModel.fromJson(asMap(raw)),
    ];
    final todos = [
      for (final raw in asList(json['todos']))
        TodoItemModel.fromJson(asMap(raw)),
    ];
    final mentions = [
      for (final raw in asList(json['mentioningDocuments']))
        WikiLinkMentionDoc.fromJson(asMap(raw)),
    ];
    return DocumentBacklinks(
      memos: List<MemoItemModel>.unmodifiable(memos),
      todos: List<TodoItemModel>.unmodifiable(todos),
      mentioningDocuments: List<WikiLinkMentionDoc>.unmodifiable(mentions),
      memoCount: readInt(json['totalMemos'] ?? counts['memos'], memos.length),
      todoCount: readInt(json['totalTodos'] ?? counts['todos'], todos.length),
      mentionCount: readInt(
        json['totalMentions'] ?? counts['mentions'],
        mentions.length,
      ),
    );
  }
}

/// Read-only SQLite integrity & storage breakdown snapshot for the local workspace.
class WorkspaceHealthModel {
  const WorkspaceHealthModel({
    required this.ok,
    required this.integrityMessages,
    required this.schemaVersion,
    required this.orphanDocumentFiles,
    required this.documentsCount,
    required this.booksCount,
    required this.notesCount,
    required this.trashCount,
    required this.memosCount,
    required this.todosCount,
    required this.catalogDbBytes,
    required this.catalogWalBytes,
    required this.booksBytes,
    required this.notesBytes,
  });

  final bool ok;
  final List<String> integrityMessages;
  final int schemaVersion;
  final int orphanDocumentFiles;
  final int documentsCount;
  final int booksCount;
  final int notesCount;
  final int trashCount;
  final int memosCount;
  final int todosCount;
  final int catalogDbBytes;
  final int catalogWalBytes;
  final int booksBytes;
  final int notesBytes;

  int get catalogBytes => catalogDbBytes + catalogWalBytes;
  int get totalBytes => catalogBytes + booksBytes + notesBytes;

  factory WorkspaceHealthModel.fromJson(Map<String, dynamic> json) {
    final counts = json['counts'] is Map
        ? asMap(json['counts'])
        : const <String, dynamic>{};
    final bytes = json['bytes'] is Map
        ? asMap(json['bytes'])
        : const <String, dynamic>{};
    return WorkspaceHealthModel(
      ok: readBool(json['ok'], true),
      integrityMessages: [
        for (final m in asList(json['integrityMessages'])) readString(m),
      ],
      schemaVersion: readInt(json['schemaVersion'], 3),
      orphanDocumentFiles: readInt(json['orphanDocumentFiles']),
      documentsCount: readInt(counts['documents']),
      booksCount: readInt(counts['books']),
      notesCount: readInt(counts['notes']),
      trashCount: readInt(counts['trash']),
      memosCount: readInt(counts['memos']),
      todosCount: readInt(counts['todos']),
      catalogDbBytes: readInt(bytes['catalogDb']),
      catalogWalBytes: readInt(bytes['catalogWal']),
      booksBytes: readInt(bytes['booksTotal']),
      notesBytes: readInt(bytes['notesTotal']),
    );
  }
}

class WorkspaceOptimizeResult {
  const WorkspaceOptimizeResult({
    required this.ok,
    required this.beforeWalBytes,
    required this.afterWalBytes,
    required this.reclaimedBytes,
  });

  final bool ok;
  final int beforeWalBytes;
  final int afterWalBytes;
  final int reclaimedBytes;

  factory WorkspaceOptimizeResult.fromJson(Map<String, dynamic> json) =>
      WorkspaceOptimizeResult(
        ok: readBool(json['ok'], true),
        beforeWalBytes: readInt(json['beforeWalBytes']),
        afterWalBytes: readInt(json['afterWalBytes']),
        reclaimedBytes: readInt(json['reclaimedBytes']),
      );
}

class WorkspaceBackupExportResult {
  const WorkspaceBackupExportResult({
    required this.path,
    required this.size,
    required this.documentCount,
    required this.entryCount,
  });

  final String path;
  final int size;
  final int documentCount;
  final int entryCount;

  factory WorkspaceBackupExportResult.fromJson(Map<String, dynamic> json) {
    final path = json['path'];
    final size = json['size'];
    if (path is! String || path.isEmpty) {
      throw const FormatException('export_workspace_backup missing path');
    }
    if (size is! int || size < 0) {
      throw const FormatException('export_workspace_backup invalid size');
    }
    return WorkspaceBackupExportResult(
      path: path,
      size: size,
      documentCount: readInt(json['documentCount']),
      entryCount: readInt(json['entryCount']),
    );
  }
}

class WorkspaceBackupInfo {
  const WorkspaceBackupInfo({
    required this.valid,
    required this.version,
    required this.schemaVersion,
    required this.createdAtMs,
    required this.documentCount,
    required this.totalBytes,
    this.error,
  });

  final bool valid;
  final int version;
  final int schemaVersion;
  final int createdAtMs;
  final int documentCount;
  final int totalBytes;
  final String? error;

  factory WorkspaceBackupInfo.fromJson(Map<String, dynamic> json) =>
      WorkspaceBackupInfo(
        valid: readBool(json['valid'], false),
        version: readInt(json['version']),
        schemaVersion: readInt(json['schemaVersion']),
        createdAtMs: readInt(json['createdAtMs']),
        documentCount: readInt(json['documentCount']),
        totalBytes: readInt(json['totalBytes']),
        error: json['error'] is String ? json['error'] as String : null,
      );
}

class WorkspaceBackupRestoreResult {
  const WorkspaceBackupRestoreResult({
    required this.restored,
    required this.documentCount,
    required this.schemaVersion,
    required this.archivePath,
  });

  final bool restored;
  final int documentCount;
  final int schemaVersion;
  final String archivePath;

  factory WorkspaceBackupRestoreResult.fromJson(Map<String, dynamic> json) =>
      WorkspaceBackupRestoreResult(
        restored: readBool(json['restored'], false),
        documentCount: readInt(json['documentCount']),
        schemaVersion: readInt(json['schemaVersion']),
        archivePath: readString(json['archivePath']),
      );
}
