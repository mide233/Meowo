import 'dart:math' as math;

import 'models.dart';

/// Spaced-repetition flashcard scheduled via FSRS-5 or SM-2 with optional
/// [SourceRef] deep-linking back to the exact PDF/EPUB page or Memo it came from.
class FlashcardModel {
  const FlashcardModel({
    required this.id,
    required this.frontMarkdown,
    required this.backMarkdown,
    this.deck = '',
    this.sourceRef,
    this.ease = 2.5,
    this.intervalDays = 0,
    this.repetitions = 0,
    required this.dueAt,
    this.lastReviewedAt,
    required this.createdAt,
    required this.updatedAt,
    this.stability = 0.0,
    this.difficulty = 0.0,
    this.fsrsState = 0,
  });

  final String id;
  final String frontMarkdown;
  final String backMarkdown;
  final String deck;
  final SourceRef? sourceRef;
  final double ease;
  final int intervalDays;
  final int repetitions;
  final int dueAt;
  final int? lastReviewedAt;
  final int createdAt;
  final int updatedAt;
  final double stability;
  final double difficulty;
  final int fsrsState;

  static const List<double> _fsrsW = <double>[
    0.40255, 1.18385, 3.173, 15.69105, 7.1949, 0.5345, 1.4604,
    0.0046, 1.54575, 0.1192, 1.01925, 1.9395, 0.11, 0.29605,
    2.2698, 0.2315, 2.9898, 0.51655, 0.6621,
  ];
  static const double _fsrsFactor = 19.0 / 81.0;

  bool isDueAt(int nowMs) => dueAt <= nowMs;

  /// Effective FSRS-5 memory stability in days (bootstrapped from SM-2 when
  /// the card has not yet been reviewed under FSRS-5).
  double get effectiveStability {
    if (stability > 0 && stability.isFinite) return stability;
    if (repetitions > 0) return math.max(0.5, intervalDays.toDouble());
    return 0.0;
  }

  /// Current recall probability `R(t, S)` in `[0.0, 1.0]`, or `null` for New cards.
  double? retrievabilityAt({int? nowMs}) {
    final s = effectiveStability;
    if (s <= 0 || lastReviewedAt == null) return null;
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final elapsedDays = now > lastReviewedAt!
        ? (now - lastReviewedAt!) / 86400000.0
        : 0.0;
    return math
        .pow(1.0 + _fsrsFactor * (elapsedDays / s), -0.5)
        .toDouble()
        .clamp(0.0, 1.0);
  }

  static String _formatIntervalDays(int days) {
    final capped = days.clamp(1, 3650);
    if (capped >= 365) {
      final y = (capped / 365.0).toStringAsFixed(1);
      return '${y}y';
    }
    if (capped >= 30) {
      final mo = (capped / 30.0).round();
      return '${mo}mo';
    }
    return '${capped}d';
  }

  /// Pure preview of the next SM-2 interval shown on the 4 rating buttons.
  String previewIntervalLabel(int rating) {
    if (rating == 1) return '10m';
    final int days;
    if (rating == 2) {
      days = repetitions == 0
          ? 1
          : math.max(1, (intervalDays * 1.2).round());
    } else if (rating == 3) {
      if (repetitions == 0) {
        days = 1;
      } else if (repetitions == 1) {
        days = 6;
      } else {
        days = math.max(intervalDays + 1, (intervalDays * ease).round());
      }
    } else {
      if (repetitions == 0) {
        days = 4;
      } else if (repetitions == 1) {
        days = 10;
      } else {
        final nextEase = math.min(3.5, ease + 0.15);
        days = math.max(
          intervalDays + 2,
          (intervalDays * nextEase * 1.3).round(),
        );
      }
    }
    return _formatIntervalDays(days);
  }

  /// Pure preview of the next FSRS-5 interval matching native `fsrs.cpp` 1:1.
  String previewFsrsIntervalLabel(
    int rating, {
    double desiredRetention = 0.90,
    int? nowMs,
  }) {
    final g = rating.clamp(1, 4);
    if (g == 1) return '10m';
    final ret = desiredRetention.isFinite
        ? desiredRetention.clamp(0.80, 0.95)
        : 0.90;
    int nextInterval(double s) {
      final raw = (s / _fsrsFactor) * (math.pow(ret, -2.0) - 1.0);
      if (!raw.isFinite || raw < 1.0) return 1;
      return raw.round().clamp(1, 3650);
    }

    double curS = stability;
    double curD = difficulty;
    int curState = fsrsState;
    if (!curS.isFinite ||
        curS <= 0 ||
        !curD.isFinite ||
        curD <= 0 ||
        curState <= 0) {
      if (repetitions > 0) {
        final safeIvl = intervalDays.clamp(0, 3650);
        final safeEase = ease.isFinite ? ease.clamp(1.3, 3.5) : 2.5;
        curS = math.max(0.5, safeIvl.toDouble());
        curD = (10.0 - ((safeEase - 1.3) / 2.2) * 7.0).clamp(1.0, 10.0);
        curState = 2;
      } else {
        final initS = _fsrsW[g - 1].clamp(0.1, 36500.0);
        return _formatIntervalDays(nextInterval(initS));
      }
    }

    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final elapsed = (lastReviewedAt != null && now > lastReviewedAt!)
        ? (now - lastReviewedAt!) / 86400000.0
        : 0.0;
    final rNow = math
        .pow(1.0 + _fsrsFactor * (elapsed / curS), -0.5)
        .toDouble()
        .clamp(0.0, 1.0);
    final initD4 = (_fsrsW[4] - math.exp(_fsrsW[5] * 3) + 1.0).clamp(1.0, 10.0);
    final deltaD = -_fsrsW[6] * (g - 3);
    final dampedD = curD + deltaD * ((10.0 - curD) / 9.0);
    final nextD = (_fsrsW[7] * initD4 + (1.0 - _fsrsW[7]) * dampedD)
        .clamp(1.0, 10.0);

    final double nextS;
    if (elapsed < 1.0) {
      nextS = (curS * math.exp(_fsrsW[17] * (g - 3 + _fsrsW[18])))
          .clamp(0.1, 36500.0);
    } else {
      final hardPenalty = g == 2 ? _fsrsW[15] : 1.0;
      final easyBonus = g == 4 ? _fsrsW[16] : 1.0;
      final growth = math.exp(_fsrsW[8]) *
          (11.0 - nextD) *
          math.pow(curS, -_fsrsW[9]) *
          (math.exp(_fsrsW[10] * (1.0 - rNow)) - 1.0) *
          hardPenalty *
          easyBonus;
      nextS = (curS * (growth + 1.0)).clamp(0.1, 36500.0);
    }
    return _formatIntervalDays(nextInterval(nextS));
  }

  factory FlashcardModel.fromJson(Map<String, dynamic> json) => FlashcardModel(
    id: readString(json['id']),
    frontMarkdown: readString(json['frontMarkdown']),
    backMarkdown: readString(json['backMarkdown']),
    deck: readString(json['deck']),
    sourceRef: SourceRef.fromNullableJson(json['sourceRef']),
    ease: readDouble(json['ease'], 2.5),
    intervalDays: readInt(json['intervalDays']),
    repetitions: readInt(json['repetitions']),
    dueAt: readInt(json['dueAt']),
    lastReviewedAt: readNullableInt(json['lastReviewedAt']),
    createdAt: readInt(json['createdAt']),
    updatedAt: readInt(json['updatedAt']),
    stability: readDouble(json['stability'], 0.0),
    difficulty: readDouble(json['difficulty'], 0.0),
    fsrsState: readInt(json['fsrsState']),
  );
}

class FlashcardDeckSummary {
  const FlashcardDeckSummary({
    required this.deck,
    required this.total,
    required this.due,
  });

  final String deck;
  final int total;
  final int due;

  factory FlashcardDeckSummary.fromJson(Map<String, dynamic> json) =>
      FlashcardDeckSummary(
        deck: readString(json['deck']),
        total: readInt(json['total']),
        due: readInt(json['due']),
      );
}

class FlashcardListResult {
  const FlashcardListResult({
    required this.flashcards,
    required this.dueCount,
    required this.totalCount,
    required this.decks,
  });

  final List<FlashcardModel> flashcards;
  final int dueCount;
  final int totalCount;
  final List<FlashcardDeckSummary> decks;
}

class StudyDayActivity {
  const StudyDayActivity({required this.dayIso, required this.count});

  final String dayIso;
  final int count;

  factory StudyDayActivity.fromJson(Map<String, dynamic> json) =>
      StudyDayActivity(
        dayIso: readString(json['dayIso']),
        count: readInt(json['count']),
      );
}

class StudyHeatmapDiagnostics {
  const StudyHeatmapDiagnostics({
    required this.totalCount,
    required this.masteredCount,
    required this.learningCount,
    required this.newOrLapsedCount,
    required this.forecast7Days,
    this.avgRetrievability,
  });

  final int totalCount;
  final int masteredCount;
  final int learningCount;
  final int newOrLapsedCount;
  final List<int> forecast7Days;
  final int? avgRetrievability;

  int get maxForecastBucket {
    var m = 0;
    for (final v in forecast7Days) {
      if (v > m) m = v;
    }
    return m;
  }

  factory StudyHeatmapDiagnostics.fromJson(Map<String, dynamic> json) {
    final rawForecast = asList(json['forecast7Days']);
    final forecast = <int>[
      for (var i = 0; i < 7; i++)
        i < rawForecast.length ? readInt(rawForecast[i]) : 0,
    ];
    return StudyHeatmapDiagnostics(
      totalCount: readInt(json['totalCount']),
      masteredCount: readInt(json['masteredCount']),
      learningCount: readInt(json['learningCount']),
      newOrLapsedCount: readInt(json['newOrLapsedCount']),
      forecast7Days: List.unmodifiable(forecast),
      avgRetrievability: readNullableInt(json['avgRetrievability']),
    );
  }
}

class StudyHeatmapModel {
  const StudyHeatmapModel({
    required this.days,
    required this.streakDays,
    required this.totalReviews,
    required this.dueFlashcards,
    required this.totalFlashcards,
    this.diagnostics,
  });

  final List<StudyDayActivity> days;
  final int streakDays;
  final int totalReviews;
  final int dueFlashcards;
  final int totalFlashcards;
  final StudyHeatmapDiagnostics? diagnostics;

  factory StudyHeatmapModel.fromJson(Map<String, dynamic> json) {
    final rawDiag = json['diagnostics'];
    return StudyHeatmapModel(
      days: [
        for (final raw in asList(json['days']))
          StudyDayActivity.fromJson(asMap(raw)),
      ],
      streakDays: readInt(json['streakDays']),
      totalReviews: readInt(json['totalReviews']),
      dueFlashcards: readInt(json['dueFlashcards']),
      totalFlashcards: readInt(json['totalFlashcards']),
      diagnostics: rawDiag is Map
          ? StudyHeatmapDiagnostics.fromJson(asMap(rawDiag))
          : null,
    );
  }
}

class ApkgImportResult {
  const ApkgImportResult({
    required this.importedCount,
    required this.skippedCount,
    required this.deckNames,
  });

  final int importedCount;
  final int skippedCount;
  final List<String> deckNames;

  factory ApkgImportResult.fromJson(Map<String, dynamic> json) =>
      ApkgImportResult(
        importedCount: readInt(json['importedCount']),
        skippedCount: readInt(json['skippedCount']),
        deckNames: [
          for (final raw in asList(json['deckNames'])) readString(raw),
        ],
      );
}

class ApkgExportResult {
  const ApkgExportResult({
    required this.path,
    required this.size,
    required this.exportedCount,
  });

  final String path;
  final int size;
  final int exportedCount;

  factory ApkgExportResult.fromJson(Map<String, dynamic> json) {
    final path = json['path'];
    final size = json['size'];
    if (path is! String || path.isEmpty) {
      throw const FormatException('export_apkg missing path');
    }
    if (size is! int || size < 0) {
      throw const FormatException('export_apkg invalid size');
    }
    return ApkgExportResult(
      path: path,
      size: size,
      exportedCount: readInt(json['exportedCount']),
    );
  }
}

/// Bidirectional knowledge backlinks aggregated for a single document (and
/// A document mentioning the active document via `[[Wiki-Link]]`.
class WikiLinkMentionDoc {
  const WikiLinkMentionDoc({
    required this.id,
    required this.title,
    required this.kind,
    required this.updatedAt,
  });

  final String id;
  final String title;
  final DocumentKind kind;
  final int updatedAt;

  factory WikiLinkMentionDoc.fromJson(Map<String, dynamic> json) {
    final rawKind = readString(json['kind'], 'paged');
    final kind = switch (rawKind) {
      'book' => DocumentKind.book,
      'infinite' => DocumentKind.infinite,
      _ => DocumentKind.paged,
    };
    return WikiLinkMentionDoc(
      id: readString(json['id']),
      title: readString(json['title'], 'Untitled'),
      kind: kind,
      updatedAt: readInt(json['updatedAt']),
    );
  }
}

/// optional page) across Flashcards, Memos, Todo tasks, and `[[Wiki-Link]]` mentions.
class DocumentBacklinks {
  const DocumentBacklinks({
    required this.flashcards,
    required this.memos,
    required this.todos,
    this.mentioningDocuments = const [],
    required this.flashcardCount,
    required this.dueFlashcardCount,
    required this.memoCount,
    required this.todoCount,
    this.mentionCount = 0,
  });

  static const DocumentBacklinks empty = DocumentBacklinks(
    flashcards: [],
    memos: [],
    todos: [],
    mentioningDocuments: [],
    flashcardCount: 0,
    dueFlashcardCount: 0,
    memoCount: 0,
    todoCount: 0,
    mentionCount: 0,
  );

  final List<FlashcardModel> flashcards;
  final List<MemoItemModel> memos;
  final List<TodoItemModel> todos;
  final List<WikiLinkMentionDoc> mentioningDocuments;
  final int flashcardCount;
  final int dueFlashcardCount;
  final int memoCount;
  final int todoCount;
  final int mentionCount;

  int get totalCount => flashcardCount + memoCount + todoCount + mentionCount;
  bool get isEmpty => totalCount == 0;

  factory DocumentBacklinks.fromJson(Map<String, dynamic> json) {
    final counts = json['counts'] is Map ? asMap(json['counts']) : const <String, dynamic>{};
    final cards = [
      for (final raw in asList(json['flashcards']))
        FlashcardModel.fromJson(asMap(raw)),
    ];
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
      flashcards: List<FlashcardModel>.unmodifiable(cards),
      memos: List<MemoItemModel>.unmodifiable(memos),
      todos: List<TodoItemModel>.unmodifiable(todos),
      mentioningDocuments: List<WikiLinkMentionDoc>.unmodifiable(mentions),
      flashcardCount: readInt(counts['flashcards'], cards.length),
      dueFlashcardCount: readInt(counts['dueFlashcards'], 0),
      memoCount: readInt(counts['memos'], memos.length),
      todoCount: readInt(counts['todos'], todos.length),
      mentionCount: readInt(counts['mentions'], mentions.length),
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
    required this.flashcardsCount,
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
  final int flashcardsCount;
  final int memosCount;
  final int todosCount;
  final int catalogDbBytes;
  final int catalogWalBytes;
  final int booksBytes;
  final int notesBytes;

  int get catalogBytes => catalogDbBytes + catalogWalBytes;
  int get totalBytes => catalogBytes + booksBytes + notesBytes;

  factory WorkspaceHealthModel.fromJson(Map<String, dynamic> json) {
    final counts = json['counts'] is Map ? asMap(json['counts']) : const <String, dynamic>{};
    final bytes = json['bytes'] is Map ? asMap(json['bytes']) : const <String, dynamic>{};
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
      flashcardsCount: readInt(counts['flashcards']),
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

enum KnowledgeGraphNodeKind { book, note, memo, tag, deck }

enum KnowledgeGraphEdgeKind { wikilink, sourceRef, tag, flashcard }

class KnowledgeGraphNode {
  const KnowledgeGraphNode({
    required this.id,
    required this.entityId,
    required this.kind,
    required this.label,
    required this.weight,
    required this.degree,
  });

  final String id;
  final String entityId;
  final KnowledgeGraphNodeKind kind;
  final String label;
  final int weight;
  final int degree;

  static KnowledgeGraphNodeKind _parseKind(Object? raw) => switch (raw) {
    'book' => KnowledgeGraphNodeKind.book,
    'note' => KnowledgeGraphNodeKind.note,
    'memo' => KnowledgeGraphNodeKind.memo,
    'tag' => KnowledgeGraphNodeKind.tag,
    'deck' => KnowledgeGraphNodeKind.deck,
    _ => KnowledgeGraphNodeKind.note,
  };

  factory KnowledgeGraphNode.fromJson(Map<String, dynamic> json) =>
      KnowledgeGraphNode(
        id: readString(json['id']),
        entityId: readString(json['entityId']),
        kind: _parseKind(json['kind']),
        label: readString(json['label']),
        weight: readInt(json['weight'], 1),
        degree: readInt(json['degree']),
      );
}

class KnowledgeGraphEdge {
  const KnowledgeGraphEdge({
    required this.source,
    required this.target,
    required this.kind,
  });

  final String source;
  final String target;
  final KnowledgeGraphEdgeKind kind;

  static KnowledgeGraphEdgeKind _parseKind(Object? raw) => switch (raw) {
    'wikilink' => KnowledgeGraphEdgeKind.wikilink,
    'sourceRef' => KnowledgeGraphEdgeKind.sourceRef,
    'tag' => KnowledgeGraphEdgeKind.tag,
    'flashcard' => KnowledgeGraphEdgeKind.flashcard,
    _ => KnowledgeGraphEdgeKind.sourceRef,
  };

  factory KnowledgeGraphEdge.fromJson(Map<String, dynamic> json) =>
      KnowledgeGraphEdge(
        source: readString(json['source']),
        target: readString(json['target']),
        kind: _parseKind(json['kind']),
      );
}

class KnowledgeGraphModel {
  const KnowledgeGraphModel({
    required this.nodes,
    required this.edges,
    required this.truncated,
  });

  static const KnowledgeGraphModel empty = KnowledgeGraphModel(
    nodes: [],
    edges: [],
    truncated: false,
  );

  final List<KnowledgeGraphNode> nodes;
  final List<KnowledgeGraphEdge> edges;
  final bool truncated;

  factory KnowledgeGraphModel.fromJson(Map<String, dynamic> json) {
    final nodes = [
      for (final raw in asList(json['nodes']))
        KnowledgeGraphNode.fromJson(asMap(raw)),
    ];
    final edges = [
      for (final raw in asList(json['edges']))
        KnowledgeGraphEdge.fromJson(asMap(raw)),
    ];
    return KnowledgeGraphModel(
      nodes: List<KnowledgeGraphNode>.unmodifiable(nodes),
      edges: List<KnowledgeGraphEdge>.unmodifiable(edges),
      truncated: readBool(json['truncated'], false),
    );
  }
}
