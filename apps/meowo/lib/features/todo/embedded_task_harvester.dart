import 'dart:math' as math;
import 'dart:ui';

import '../../app/workspace_controller.dart';
import '../../core/models.dart';
import '../../data/save_batch.dart';
import '../editor/editor_controller.dart';
import '../editor/markdown_text.dart';
import '../outline/outline_markdown_codec.dart';

/// Origin of a Markdown `- [ ]` / `- [x]` task harvested across the workspace.
enum EmbeddedTaskSourceKind { canvasCard, outlinePage, memoBasic, memoDetail }

/// A live, bidirectional Markdown checklist task harvested from a Note,
/// Infinite Study Board card, Book Note page, or IM Memo.
class EmbeddedMarkdownTask {
  const EmbeddedMarkdownTask({
    required this.key,
    required this.sourceKind,
    required this.title,
    required this.completed,
    required this.taskIndex,
    required this.sourceTitle,
    required this.updatedAt,
    this.documentId,
    this.documentKind,
    this.pageIndex,
    this.pageId,
    this.elementId,
    this.worldCenter,
    this.memoId,
  });

  final String key;
  final EmbeddedTaskSourceKind sourceKind;
  final String title;
  final bool completed;

  /// 0-based task ordinal matching [toggleMarkdownTaskAt] in `markdown_text.dart`.
  final int taskIndex;

  /// Source title, or empty string when untitled/standalone memo (localized at
  /// render time so locale switches stay instant and accurate).
  final String sourceTitle;
  final int updatedAt;
  final String? documentId;
  final DocumentKind? documentKind;
  final int? pageIndex;
  final String? pageId;
  final String? elementId;
  final Offset? worldCenter;
  final String? memoId;

  bool get isMemo =>
      sourceKind == EmbeddedTaskSourceKind.memoBasic ||
      sourceKind == EmbeddedTaskSourceKind.memoDetail;
}

/// Bounded in-memory per-document harvest cache keyed by
/// `(workspaceEpoch, doc.id, doc.updatedAt)` so unchanged closed documents are
/// never re-opened/re-scanned on subsequent refreshes or single-task toggles!
class EmbeddedTaskHarvestCache {
  int _epoch = -1;
  final Map<String, ({int updatedAt, List<EmbeddedMarkdownTask> tasks})>
  _byDocId = {};

  void clear() {
    _epoch = -1;
    _byDocId.clear();
  }

  void invalidateDoc(String docId) => _byDocId.remove(docId);

  void _ensureEpoch(int epoch) {
    if (_epoch != epoch) {
      _epoch = epoch;
      _byDocId.clear();
    }
  }

  List<EmbeddedMarkdownTask>? get(int epoch, String docId, int updatedAt) {
    _ensureEpoch(epoch);
    final entry = _byDocId[docId];
    if (entry != null && entry.updatedAt == updatedAt) return entry.tasks;
    return null;
  }

  void put(
    int epoch,
    String docId,
    int updatedAt,
    List<EmbeddedMarkdownTask> tasks,
  ) {
    _ensureEpoch(epoch);
    if (_byDocId.length > 96) {
      _byDocId.remove(_byDocId.keys.first);
    }
    _byDocId[docId] = (updatedAt: updatedAt, tasks: List.unmodifiable(tasks));
  }
}

final RegExp _kTaskLineRegex = RegExp(
  r'^(\s*(?:>\s*)*(?:[-*+]|\d+[.)])\s+\[)([ xX])(\](?=[ \t]))(.*)$',
);

/// Extracts all GFM `- [ ]` / `- [x]` checklist tasks from [markdown] using
/// exact 1:1 ordinal indexing parity with [toggleMarkdownTaskAt] (skipping
/// fenced code blocks).
List<({int taskIndex, String text, bool completed})>
extractIndexedMarkdownTasks(String markdown) {
  if (!markdown.contains('[')) return const [];
  final lines = markdown.split('\n');
  final result = <({int taskIndex, String text, bool completed})>[];
  var seen = 0;
  final fence = MarkdownFenceTracker();
  for (final line in lines) {
    if (fence.shouldSkip(line.trimLeft())) continue;
    final match = _kTaskLineRegex.firstMatch(line);
    if (match == null) continue;
    final completed = match.group(2)!.toLowerCase() == 'x';
    final text = (match.group(4) ?? '').trim();
    if (text.isNotEmpty) {
      result.add((taskIndex: seen, text: text, completed: completed));
    }
    seen++;
  }
  return result;
}

/// Verifies that the task at [taskIndex] still matches [expectedCompleted] and
/// [expectedText] before toggling so stale indexes can never mutate the wrong
/// line. Returns `null` on mismatch or no-op.
String? toggleVerifiedMarkdownTaskAt(
  String markdown,
  int taskIndex, {
  required bool expectedCompleted,
  required String expectedText,
}) {
  if (taskIndex < 0) return null;
  final current = extractIndexedMarkdownTasks(markdown);
  for (final item in current) {
    if (item.taskIndex == taskIndex) {
      if (item.completed != expectedCompleted ||
          item.text != expectedText.trim()) {
        return null;
      }
      final next = toggleMarkdownTaskAt(markdown, taskIndex);
      return next == markdown ? null : next;
    }
  }
  return null;
}

void _harvestPageTasks({
  required List<EmbeddedMarkdownTask> out,
  required PageModel page,
  required String documentId,
  required DocumentKind documentKind,
  required String documentTitle,
  required int pageIndex,
  required int updatedAt,
  required int maxTasks,
}) {
  if (out.length >= maxTasks) return;

  for (final layer in page.layers) {
    if (!layer.visible) continue;
    for (final el in layer.elements) {
      if (out.length >= maxTasks) return;
      if (el is! TextElement || !el.markdown.contains('[')) continue;
      for (final t in extractIndexedMarkdownTasks(el.markdown)) {
        if (out.length >= maxTasks) return;
        out.add(
          EmbeddedMarkdownTask(
            key: 'doc:$documentId:${page.id}:${el.id}:${t.taskIndex}',
            sourceKind: EmbeddedTaskSourceKind.canvasCard,
            title: t.text,
            completed: t.completed,
            taskIndex: t.taskIndex,
            sourceTitle: documentTitle,
            updatedAt: updatedAt,
            documentId: documentId,
            documentKind: documentKind,
            pageIndex: pageIndex,
            pageId: page.id,
            elementId: el.id,
            worldCenter: el.visualBounds.center,
          ),
        );
      }
    }
  }
}

/// Filters harvested [tasks] in memory by [query] (matching task title or
/// source title) with zero SQLite reads.
List<EmbeddedMarkdownTask> filterEmbeddedTasks(
  List<EmbeddedMarkdownTask> tasks,
  String query, {
  String untitledFallback = '',
  String memoFallback = '',
}) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return tasks;
  return [
    for (final t in tasks)
      if (t.title.toLowerCase().contains(needle) ||
          (t.sourceTitle.isNotEmpty
                  ? t.sourceTitle
                  : (t.isMemo ? memoFallback : untitledFallback))
              .toLowerCase()
              .contains(needle))
        t,
  ];
}

/// Harvests bounded `- [ ]` / `- [x]` tasks across open tabs, recent Notes,
/// Infinite Study Boards, Book note/annotated pages, and Memos.
///
/// 100% read-only safe: never mutates SQLite or settings. When [cache] is
/// supplied, unchanged closed documents are served in O(1) without re-opening.
List<EmbeddedMarkdownTask> harvestWorkspaceEmbeddedTasks({
  required WorkspaceController workspace,
  String query = '',
  EmbeddedTaskHarvestCache? cache,
  int maxDocuments = 36,
  int maxPagesPerDoc = 16,
  int maxMemos = 80,
  int maxTasks = 150,
}) {
  final out = <EmbeddedMarkdownTask>[];
  final epoch = workspace.workspaceEpoch;
  final openTabByDocId = {
    for (final tab in workspace.tabs)
      if (!tab.isDisposed) tab.documentId: tab,
  };

  // 1. Scan active non-deleted documents (most recently updated first).
  List<DocumentSummary> docs;
  try {
    docs = workspace.allActiveDocuments.isNotEmpty
        ? List<DocumentSummary>.of(workspace.allActiveDocuments)
        : workspace.repository.listDocuments(trash: false);
  } catch (_) {
    docs = const [];
  }
  docs.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  var scannedDocs = 0;
  for (final doc in docs) {
    if (out.length >= maxTasks || scannedDocs >= maxDocuments) break;
    if (doc.isDeleted) continue;
    scannedDocs++;

    final docTitle = doc.title.trim();
    final openTab = openTabByDocId[doc.id];
    if (doc.kind == DocumentKind.outline) {
      final outlineCtrl = openTab?.outlineController;
      try {
        final pages = workspace.repository.listOutlinePages(doc.id);
        final activePageId = outlineCtrl?.activePage?.id;
        for (final p in pages.take(maxPagesPerDoc)) {
          if (out.length >= maxTasks) break;
          final md = (outlineCtrl != null && activePageId == p.id)
              ? serializeOutlineBlocks(outlineCtrl.blocks)
              : workspace.repository.getOutlinePage(doc.id, p.id).contentMarkdown;
          if (!md.contains('[')) continue;
          final label = p.title.trim().isNotEmpty
              ? '$docTitle · ${p.title.trim()}'
              : docTitle;
          for (final t in extractIndexedMarkdownTasks(md)) {
            if (out.length >= maxTasks) break;
            out.add(
              EmbeddedMarkdownTask(
                key: 'outline:${doc.id}:${p.id}:${t.taskIndex}',
                sourceKind: EmbeddedTaskSourceKind.outlinePage,
                title: t.text,
                completed: t.completed,
                taskIndex: t.taskIndex,
                sourceTitle: label,
                updatedAt: p.updatedAt,
                documentId: doc.id,
                documentKind: DocumentKind.outline,
                pageId: p.id,
              ),
            );
          }
        }
      } catch (_) {}
      continue;
    }
    if (openTab != null) {
      final activePage = openTab.page;
      final activeIdx = openTab.pageIndex;
      final pageLimit = math.min(openTab.pages.length, maxPagesPerDoc);
      for (var i = 0; i < pageLimit; i++) {
        if (out.length >= maxTasks) break;
        final summary = openTab.pages[i];
        PageModel? model;
        if (activePage != null && i == activeIdx && activePage.id == summary.id) {
          model = activePage;
        } else {
          model = openTab.peekReaderPage(i);
          if (model == null &&
              (summary.annotationCount > 0 ||
                  doc.kind == DocumentKind.infinite)) {
            try {
              model = workspace.repository.getPage(doc.id, pageIndex: i);
            } catch (_) {
              model = null;
            }
          }
        }
        if (model == null) continue;
        _harvestPageTasks(
          out: out,
          page: model,
          documentId: doc.id,
          documentKind: doc.kind,
          documentTitle: docTitle,
          pageIndex: i,
          updatedAt: doc.updatedAt,
          maxTasks: maxTasks,
        );
      }
      continue;
    }

    // Closed document: check O(1) harvest cache first!
    final cached = cache?.get(epoch, doc.id, doc.updatedAt);
    if (cached != null) {
      for (final t in cached) {
        if (out.length >= maxTasks) break;
        out.add(t);
      }
      continue;
    }

    try {
      final docTasks = <EmbeddedMarkdownTask>[];
      final opened = workspace.repository.openDocument(doc.id);
      var scannedPages = 0;
      for (var i = 0; i < opened.pages.length; i++) {
        if (docTasks.length >= maxTasks || scannedPages >= maxPagesPerDoc) {
          break;
        }
        final summary = opened.pages[i];
        if (summary.annotationCount == 0 &&
            doc.kind != DocumentKind.infinite) {
          continue;
        }
        scannedPages++;
        final model = workspace.repository.getPage(doc.id, pageIndex: i);
        _harvestPageTasks(
          out: docTasks,
          page: model,
          documentId: doc.id,
          documentKind: doc.kind,
          documentTitle: docTitle,
          pageIndex: i,
          updatedAt: doc.updatedAt,
          maxTasks: maxTasks,
        );
      }
      cache?.put(epoch, doc.id, doc.updatedAt, docTasks);
      for (final t in docTasks) {
        if (out.length >= maxTasks) break;
        out.add(t);
      }
    } catch (_) {
      // Skip unreadable/corrupt individual docs cleanly.
    }
  }

  // 2. Scan recent IM Memos.
  if (out.length < maxTasks) {
    try {
      final memos = workspace.memoController.initialized
          ? workspace.memoController.memos
          : workspace.repository.listMemos(limit: maxMemos).memos;
      for (final memo in memos.take(maxMemos)) {
        if (out.length >= maxTasks) break;
        final label = (memo.sourceRef?.documentTitle?.trim().isNotEmpty ?? false)
            ? memo.sourceRef!.documentTitle!.trim()
            : '';
        if (memo.basicMarkdown.contains('[')) {
          for (final t in extractIndexedMarkdownTasks(memo.basicMarkdown)) {
            if (out.length >= maxTasks) break;
            out.add(
              EmbeddedMarkdownTask(
                key: 'memo:${memo.id}:basic:${t.taskIndex}',
                sourceKind: EmbeddedTaskSourceKind.memoBasic,
                title: t.text,
                completed: t.completed,
                taskIndex: t.taskIndex,
                sourceTitle: label,
                updatedAt: memo.updatedAt,
                memoId: memo.id,
              ),
            );
          }
        }
        if (memo.detailMarkdown.contains('[')) {
          for (final t in extractIndexedMarkdownTasks(memo.detailMarkdown)) {
            if (out.length >= maxTasks) break;
            out.add(
              EmbeddedMarkdownTask(
                key: 'memo:${memo.id}:detail:${t.taskIndex}',
                sourceKind: EmbeddedTaskSourceKind.memoDetail,
                title: t.text,
                completed: t.completed,
                taskIndex: t.taskIndex,
                sourceTitle: label,
                updatedAt: memo.updatedAt,
                memoId: memo.id,
              ),
            );
          }
        }
      }
    } catch (_) {}
  }

  // Open tasks first (newest updated first), then completed tasks.
  out.sort((a, b) {
    if (a.completed != b.completed) return a.completed ? 1 : -1;
    return b.updatedAt.compareTo(a.updatedAt);
  });
  return query.trim().isEmpty ? out : filterEmbeddedTasks(out, query);
}

/// Harvests Markdown `- [ ]` / `- [x]` tasks using the native read-only
/// `embedded_tasks` index (`harvest_embedded_tasks`), overlaying live dirty
/// open tabs so unsaved edits appear immediately without opening closed docs or
/// mutating `last_opened_at`.
Future<List<EmbeddedMarkdownTask>> harvestEmbeddedTasksNative(
  WorkspaceController workspace, {
  bool includeCompleted = true,
  int limit = 200,
}) async {
  final rows = await workspace.repository.harvestEmbeddedTasksAsync(
    includeCompleted: includeCompleted,
    limit: limit,
  );

  final openTabByDocId = <String, EditorController>{
    for (final tab in workspace.tabs)
      if (!tab.isDisposed) tab.documentId: tab,
  };
  final dirtyCanvasDocIds = <String>{
    for (final entry in openTabByDocId.entries)
      if (entry.value.kind != DocumentKind.outline &&
          entry.value.hasUnsavedChanges)
        entry.key,
  };
  final dirtyOutlinePageKeys = <String>{};
  final docKindById = <String, DocumentKind>{
    for (final doc in workspace.allActiveDocuments) doc.id: doc.kind,
    for (final entry in openTabByDocId.entries) entry.key: entry.value.kind,
  };
  final memoById = <String, MemoItemModel>{
    if (workspace.memoController.initialized)
      for (final m in workspace.memoController.memos) m.id: m,
  };

  final out = <EmbeddedMarkdownTask>[];

  // 1a. Overlay live unsaved active Outline pages (other pages stay from DB).
  for (final entry in openTabByDocId.entries) {
    final tab = entry.value;
    final outline = tab.outlineController;
    if (tab.isDisposed || outline == null || outline.isDisposed) continue;
    final activePage = outline.activePage;
    if (!outline.hasUnsavedChanges || activePage == null) continue;
    dirtyOutlinePageKeys.add('${entry.key}:${activePage.id}');
    final docTitle = tab.meta.title.trim();
    final pageTitle = activePage.title.trim();
    final label = pageTitle.isNotEmpty ? '$docTitle · $pageTitle' : docTitle;
    final md = serializeOutlineBlocks(outline.blocks);
    for (final t in extractIndexedMarkdownTasks(md)) {
      if (out.length >= limit) break;
      if (!includeCompleted && t.completed) continue;
      out.add(
        EmbeddedMarkdownTask(
          key: 'outline:${entry.key}:${activePage.id}:${t.taskIndex}',
          sourceKind: EmbeddedTaskSourceKind.outlinePage,
          title: t.text,
          completed: t.completed,
          taskIndex: t.taskIndex,
          sourceTitle: label,
          updatedAt: activePage.summary.updatedAt,
          documentId: entry.key,
          documentKind: DocumentKind.outline,
          pageId: activePage.id,
        ),
      );
    }
  }

  // 1b. Overlay live unsaved open canvas/book tabs.
  for (final docId in dirtyCanvasDocIds) {
    final tab = openTabByDocId[docId];
    if (tab == null || tab.isDisposed) continue;
    final docTitle = tab.meta.title.trim();
    final activePage = tab.page;
    final activeIdx = tab.pageIndex;
    final pageLimit = math.min(tab.pages.length, 16);
    for (var i = 0; i < pageLimit; i++) {
      if (out.length >= limit) break;
      final summary = tab.pages[i];
      PageModel? model;
      if (activePage != null && i == activeIdx && activePage.id == summary.id) {
        model = activePage;
      } else {
        model = tab.peekReaderPage(i);
        if (model == null &&
            (summary.annotationCount > 0 ||
                tab.kind == DocumentKind.infinite)) {
          try {
            model = workspace.repository.getPage(docId, pageIndex: i);
          } catch (_) {
            model = null;
          }
        }
      }
      if (model == null) continue;
      _harvestPageTasks(
        out: out,
        page: model,
        documentId: docId,
        documentKind: tab.kind,
        documentTitle: docTitle,
        pageIndex: i,
        updatedAt: tab.meta.updatedAt,
        maxTasks: limit,
      );
    }
  }

  // 2. Map native read-only index rows (skipping dirty open tabs already overlaid).
  for (final row in rows) {
    if (out.length >= limit) break;
    final rawSourceKind = readString(row['sourceKind']);
    final sourceId = readString(row['sourceId']);
    final title = readString(row['title']).trim();
    if (sourceId.isEmpty || title.isEmpty) continue;
    final completed = readBool(row['completed']);
    if (!includeCompleted && completed) continue;
    final taskIndex = readInt(row['taskIndex'], -1);
    if (taskIndex < 0) continue;
    final updatedAt = readInt(row['updatedAt']);

    if (rawSourceKind == 'memo') {
      final memo = memoById[sourceId];
      var kind = EmbeddedTaskSourceKind.memoBasic;
      var localTaskIndex = taskIndex;
      var sourceTitle = '';
      if (memo != null) {
        sourceTitle =
            (memo.sourceRef?.documentTitle?.trim().isNotEmpty ?? false)
            ? memo.sourceRef!.documentTitle!.trim()
            : '';
        final basicCount = extractIndexedMarkdownTasks(
          memo.basicMarkdown,
        ).length;
        if (taskIndex >= basicCount) {
          kind = EmbeddedTaskSourceKind.memoDetail;
          localTaskIndex = taskIndex - basicCount;
        }
      }
      out.add(
        EmbeddedMarkdownTask(
          key:
              'memo:$sourceId:${kind == EmbeddedTaskSourceKind.memoDetail ? 'detail' : 'basic'}:$localTaskIndex',
          sourceKind: kind,
          title: title,
          completed: completed,
          taskIndex: localTaskIndex,
          sourceTitle: sourceTitle,
          updatedAt: updatedAt,
          memoId: sourceId,
        ),
      );
      continue;
    }

    final docId = readNullableString(row['documentId']);
    if (docId == null || docId.isEmpty) continue;
    final pageIndex = row['pageIndex'] is num
        ? (row['pageIndex'] as num).toInt()
        : null;
    final docTitle = readString(row['documentTitle']).trim();
    final docKind = docKindById[docId] ?? DocumentKind.paged;

    if (rawSourceKind == 'outline_page') {
      if (dirtyOutlinePageKeys.contains('$docId:$sourceId')) continue;
      final opTitle = readString(row['outlinePageTitle']).trim();
      final label = opTitle.isNotEmpty ? '$docTitle · $opTitle' : docTitle;
      out.add(
        EmbeddedMarkdownTask(
          key: 'outline:$docId:$sourceId:$taskIndex',
          sourceKind: EmbeddedTaskSourceKind.outlinePage,
          title: title,
          completed: completed,
          taskIndex: taskIndex,
          sourceTitle: label,
          updatedAt: updatedAt,
          documentId: docId,
          documentKind: DocumentKind.outline,
          pageId: sourceId,
        ),
      );
      continue;
    }

    if (dirtyCanvasDocIds.contains(docId)) continue;

    if (rawSourceKind == 'element_text') {
      final openTab = openTabByDocId[docId];
      String? resolvedPageId;
      if (openTab != null &&
          pageIndex != null &&
          pageIndex >= 0 &&
          pageIndex < openTab.pages.length) {
        resolvedPageId = openTab.pages[pageIndex].id;
      }
      out.add(
        EmbeddedMarkdownTask(
          key: 'doc:$docId:${resolvedPageId ?? pageIndex ?? 0}:$sourceId:$taskIndex',
          sourceKind: EmbeddedTaskSourceKind.canvasCard,
          title: title,
          completed: completed,
          taskIndex: taskIndex,
          sourceTitle: docTitle,
          updatedAt: updatedAt,
          documentId: docId,
          documentKind: docKind,
          pageIndex: pageIndex,
          pageId: resolvedPageId,
          elementId: sourceId,
        ),
      );
    }
  }

  out.sort((a, b) {
    if (a.completed != b.completed) return a.completed ? 1 : -1;
    return b.updatedAt.compareTo(a.updatedAt);
  });
  return out;
}

/// Atomically toggles a harvested [EmbeddedMarkdownTask] (`- [ ]` <-> `- [x]`)
/// directly inside its originating Note, Infinite Study Board card, or IM Memo!
Future<bool> toggleEmbeddedMarkdownTask({
  required WorkspaceController workspace,
  required EmbeddedMarkdownTask task,
  EmbeddedTaskHarvestCache? cache,
}) async {
  if (workspace.readOnly) return false;

  // 1. Memo source.
  if (task.isMemo && task.memoId != null) {
    MemoItemModel? memo;
    for (final m in workspace.memoController.memos) {
      if (m.id == task.memoId) {
        memo = m;
        break;
      }
    }
    if (memo == null) {
      try {
        memo = workspace.repository.getMemo(task.memoId!);
      } catch (_) {
        return false;
      }
    }
    if (task.sourceKind == EmbeddedTaskSourceKind.memoBasic) {
      final next = toggleVerifiedMarkdownTaskAt(
        memo.basicMarkdown,
        task.taskIndex,
        expectedCompleted: task.completed,
        expectedText: task.title,
      );
      if (next != null) {
        workspace.memoController.updateMemo(id: memo.id, basicMarkdown: next);
        return true;
      }
      // Native index stores combined (basic + detail) task ordinals when
      // memoController wasn't initialized yet; safely verify against detail.
      final basicCount = extractIndexedMarkdownTasks(memo.basicMarkdown).length;
      final detailIdx = task.taskIndex - basicCount;
      final nextDetail = toggleVerifiedMarkdownTaskAt(
        memo.detailMarkdown,
        detailIdx,
        expectedCompleted: task.completed,
        expectedText: task.title,
      );
      if (nextDetail == null) return false;
      workspace.memoController.updateMemo(
        id: memo.id,
        detailMarkdown: nextDetail,
      );
      return true;
    } else {
      final next = toggleVerifiedMarkdownTaskAt(
        memo.detailMarkdown,
        task.taskIndex,
        expectedCompleted: task.completed,
        expectedText: task.title,
      );
      if (next == null) return false;
      workspace.memoController.updateMemo(id: memo.id, detailMarkdown: next);
      return true;
    }
  }

  // 2. Document source (Outline page / Note / Infinite Study Board / Book note page).
  final docId = task.documentId;
  final pageId = task.pageId;
  if (docId == null) return false;

  if (task.sourceKind == EmbeddedTaskSourceKind.outlinePage) {
    if (pageId == null || pageId.isEmpty) return false;
    EditorController? openTab;
    for (final tab in workspace.tabs) {
      if (!tab.isDisposed && tab.documentId == docId) {
        openTab = tab;
        break;
      }
    }
    final outlineCtrl = openTab?.outlineController;
    if (outlineCtrl != null && !outlineCtrl.isDisposed) {
      final ok = await outlineCtrl.toggleTaskByIndex(
        pageId: pageId,
        taskIndex: task.taskIndex,
        expectedCompleted: task.completed,
        expectedText: task.title,
      );
      if (ok) cache?.invalidateDoc(docId);
      return ok;
    }
    final page = workspace.repository.getOutlinePage(docId, pageId);
    final toggled = toggleVerifiedMarkdownTaskAt(
      page.contentMarkdown,
      task.taskIndex,
      expectedCompleted: task.completed,
      expectedText: task.title,
    );
    if (toggled == null) return false;
    workspace.repository.updateOutlinePage(
      docId,
      pageId,
      contentMarkdown: toggled,
    );
    cache?.invalidateDoc(docId);
    return true;
  }

  final pageIndex = task.pageIndex;
  if (pageIndex == null) return false;

  // If the document is already open in a live EditorController tab:
  EditorController? openTab;
  for (final tab in workspace.tabs) {
    if (!tab.isDisposed && tab.documentId == docId) {
      openTab = tab;
      break;
    }
  }
  if (openTab != null) {
    final activePage = openTab.page;
    final matchesActive =
        activePage != null &&
        (pageId != null
            ? activePage.id == pageId
            : openTab.pageIndex == pageIndex);
    if (matchesActive) {
      final ok = openTab.toggleEmbeddedTaskAt(
        pageId: activePage.id,
        elementId: task.elementId,
        taskIndex: task.taskIndex,
        expectedCompleted: task.completed,
        expectedText: task.title,
      );
      if (!ok) return false;
      final flushed = await openTab.flush();
      if (flushed) cache?.invalidateDoc(docId);
      return flushed;
    }
    // Flush any pending edits on the open tab before updating another page.
    final flushed = await openTab.flush();
    if (!flushed) return false;
  }

  // Closed document or non-active page: atomic read -> verify -> diffPage -> saveDocument!
  final before = workspace.repository.getPage(docId, pageIndex: pageIndex);
  if (pageId != null && before.id != pageId) return false;
  final elementId = task.elementId;
  if (elementId == null) return false;
  PageModel? after;
  {
    var updated = false;
    final nextLayers = <PageLayer>[];
    for (final layer in before.layers) {
      if (!layer.visible || layer.locked) {
        nextLayers.add(layer);
        continue;
      }
      var layerChanged = false;
      final nextElements = <CanvasElement>[];
      for (final el in layer.elements) {
        if (el.id == elementId && el is TextElement) {
          final nextMd = toggleVerifiedMarkdownTaskAt(
            el.markdown,
            task.taskIndex,
            expectedCompleted: task.completed,
            expectedText: task.title,
          );
          if (nextMd != null) {
            nextElements.add(el.copyWith(markdown: nextMd));
            layerChanged = true;
            updated = true;
            continue;
          }
        }
        nextElements.add(el);
      }
      nextLayers.add(
        layerChanged ? layer.copyWith(elements: nextElements) : layer,
      );
    }
    if (updated) {
      after = before.copyWith(layers: nextLayers);
    }
  }
  if (after == null) return false;
  final batch = diffPage(before, after);
  if (batch.isEmpty) return false;
  workspace.repository.saveDocument(docId, batch);
  cache?.invalidateDoc(docId);
  // Keep any open tab's _pageCache 100% synchronized so switching back to that
  // non-active page never serves a stale unchecked checkbox!
  if (openTab != null && !openTab.isDisposed) {
    openTab.syncExternalPage(after);
  }
  return true;
}

/// Jumps directly from To Do straight into the originating Note, Infinite Study
/// Board card (unfolding Mindmap ancestors & focusing camera!), or Memo!
Future<bool> openEmbeddedTaskSource({
  required WorkspaceController workspace,
  required EmbeddedMarkdownTask task,
}) async {
  if (task.isMemo && task.memoId != null) {
    return workspace.openSourceRef(SourceRef(memoId: task.memoId));
  }
  if (task.documentId == null) return false;
  final ok = await workspace.openSourceRef(
    SourceRef(
      documentId: task.documentId,
      documentTitle: task.sourceTitle,
      pageIndex: task.pageIndex,
    ),
  );
  if (!ok) return false;
  final active = workspace.activeTab;
  if (active != null && !active.isDisposed && active.documentId == task.documentId) {
    if (task.sourceKind == EmbeddedTaskSourceKind.outlinePage &&
        task.pageId != null &&
        task.pageId!.isNotEmpty) {
      final outline = active.outlineController;
      if (outline != null && !outline.isDisposed) {
        if (outline.loading || outline.activePage == null) {
          await outline.initialize(initialPageId: task.pageId!);
        } else {
          await outline.selectPage(task.pageId!);
        }
      }
      return true;
    }
    if (task.elementId != null) {
      final el = active.page?.elementById(task.elementId!);
      if (el != null) {
        active.requestFocusWorldPoint(
          el.visualBounds.center,
          minZoom: active.meta.isInfinite ? 0.95 : 1.4,
        );
        return true;
      }
    }
    if (task.worldCenter != null) {
      active.requestFocusWorldPoint(
        task.worldCenter!,
        minZoom: active.meta.isInfinite ? 0.95 : 1.4,
      );
    }
  }
  return true;
}
