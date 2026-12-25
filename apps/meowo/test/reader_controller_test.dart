import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/errors.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/export_models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/data/save_batch.dart';
import 'package:meowo/features/editor/editor_controller.dart';

RenderedRgbaBytes _testRgba() => (
  pixels: Uint8List.fromList(List<int>.filled(16, 200)),
  width: 2,
  height: 2,
  stride: 8,
);

Future<void> _pump() async {
  for (var i = 0; i < 4; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

PageModel _pageModel(
  String id,
  int index, {
  bool note = false,
  int? sourceIndex,
  String textContent = '',
  List<CanvasElement> elements = const [],
  List<PageLayer>? layers,
}) {
  return PageModel(
    id: id,
    index: index,
    width: 300,
    height: 400,
    background: PageBackground.blank,
    isNotePage: note,
    sourceIndex: sourceIndex,
    sourceAssetId: null,
    textContent: textContent,
    layers: layers ??
        [
          PageLayer(
            id: '$id-layer',
            index: 0,
            name: '',
            visible: true,
            locked: false,
            opacity: 1,
            elements: elements,
          ),
        ],
  );
}

PageTextLine _line(String text, {double top = 10, double fontSize = 12}) {
  final chars = <PageTextChar>[];
  var x = 10.0;
  for (final rune in text.runes) {
    final c = String.fromCharCode(rune);
    chars.add(
      PageTextChar(
        c: c,
        quad: TextQuad(
          ul: Offset(x, top),
          ur: Offset(x + 10, top),
          ll: Offset(x, top + fontSize),
          lr: Offset(x + 10, top + fontSize),
        ),
      ),
    );
    x += 10;
  }
  return PageTextLine(
    text: text,
    bbox: Rect.fromLTRB(10, top, x, top + fontSize),
    fontSize: fontSize,
    chars: chars,
  );
}

Offset _charCenter(PageTextLine line, int index) => line.chars[index].quad.center;

StrokeElement _stroke(String id, {double x = 0, double y = 0}) => StrokeElement(
  id: id,
  color: const Color(0xFF000000),
  width: 2,
  opacity: 1,
  highlighter: false,
  points: [
    StrokePoint(Offset(x, y)),
    StrokePoint(Offset(x + 100, y)),
  ],
);

Future<({EditorController controller, _FakeRepository repository})>
_liveEraseSetup({List<PageModel>? pages}) async {
  final ctx = _setup(
    kind: DocumentKind.paged,
    pages:
        pages ??
        [
          _pageModel(
            'p0',
            0,
            elements: [_stroke('s1'), _stroke('s2', y: 50)],
          ),
          _pageModel(
            'p1',
            1,
            elements: [
              const TextElement(
                id: 't1',
                x: 0,
                y: 0,
                w: 10,
                h: 10,
                markdown: 'x',
              ),
            ],
          ),
        ],
  );
  await ctx.controller.initialize();
  ctx.controller.setTool(EditorTool.eraser);
  ctx.controller.setEraserMode(EraserMode.stroke);
  ctx.controller.eraseBegin();
  ctx.controller.eraseAt(const Offset(50, 0));
  expect(ctx.controller.currentSummary.annotationCount, 1);
  return (controller: ctx.controller, repository: ctx.repository);
}

class _FakeRepository implements MeowoRepository {
  _FakeRepository({
    required DocumentOpenResult opened,
    required List<PageModel> pages,
    this.readOnly = false,
    Map<String, String>? settings,
  }) : _opened = opened,
       settings = {...?settings} {
    for (final page in pages) {
      _models[page.id] = page;
    }
    _summaries = List.of(opened.pages);
  }

  final DocumentOpenResult _opened;
  final Map<String, PageModel> _models = {};
  late final List<PageSummary> _summaries;
  @override
  final bool readOnly;
  final Map<String, String> settings;

  @override
  MeowoCore get core => throw UnimplementedError();

  @override
  String get libraryRoot => '';

  @override
  bool get supportsNativeRgbaRender => rgbaHandler != null;

  @override
  void dispose() {}

  @override
  Future<RenderedRgbaBytes?> renderBookPageRgba(
    String documentId,
    int pageIndex, {
    required double scale,
    int clipX = 0,
    int clipY = 0,
    int clipW = 0,
    int clipH = 0,
  }) async {
    rgbaRequests.add(pageIndex);
    final handler = rgbaHandler;
    if (handler != null) return handler(pageIndex);
    return null;
  }

  @override
  Future<RenderedRgbaBytes?> renderEpubReflowRgba(
    String documentId,
    int pageIndex, {
    required double width,
    required double height,
    required double fontSize,
    required double scale,
  }) async {
    return null;
  }

  @override
  Future<void> evictBookSession([String? documentId]) async {}

  @override
  Future<ImportResult> importDocument(
    String path, {
    String? title,
    String? folderId,
  }) => throw UnimplementedError();

  final List<String> settingReads = [];
  final List<({String key, String? value})> settingWrites = [];
  Object? setSettingError;
  final Set<String> failingGetKeys = {};

  bool failSave = false;
  final List<SaveBatch> savedBatches = [];
  int _updatedAt = 1000;

  int getPageCalls = 0;
  bool failGetPage = false;
  final Set<String> failingPageIds = {};

  final List<int> rgbaRequests = [];
  Future<RenderedRgbaBytes?> Function(int pageIndex)? rgbaHandler;

  int readerInfoCalls = 0;
  Future<BookReaderInfo> Function()? readerInfoHandler;

  final List<List<int>> readerDataRequests = [];
  Future<BookPageReaderBatch> Function(List<int> pageIndexes)?
      readerDataHandler;

  final List<String> searchQueries = [];
  Future<BookSearchResult> Function(String query)? searchHandler;

  int _bookPageCount() => _opened.document.book?.pageCount ?? 0;

  @override
  WorkspaceInfo workspaceInfo() => throw UnimplementedError();

  @override
  List<DocumentSummary> listDocuments({
    bool trash = false,
    bool favorites = false,
    String? folderId,
    String? query,
    String sort = 'updated',
  }) =>
      throw UnimplementedError();

  @override
  Future<List<DocumentSummary>> listDocumentsAsync({
    bool trash = false,
    bool favorites = false,
    String? folderId,
    String? query,
    String sort = 'updated',
  }) async =>
      throw UnimplementedError();

  @override
  List<DocumentSummary> search(String query) => throw UnimplementedError();

  @override
  DocumentOpenResult createDocument({
    required String title,
    required DocumentKind kind,
    String paperPreset = 'A4',
    bool landscape = false,
    PageBackground background = PageBackground.blank,
    String? folderId,
  }) =>
      throw UnimplementedError();

  @override
  DocumentOpenResult openDocument(String id) => _opened;

  @override
  int saveDocument(String documentId, SaveBatch batch) {
    if (failSave) {
      throw MeowoException('storage_failed', 'Unable to save');
    }
    savedBatches.add(batch);
    return ++_updatedAt;
  }

  @override
  ({
    String title,
    int updatedAt,
    int updatedWikiLinks,
    List<String> updatedDocumentIds,
  }) renameDocument(String id, String title) =>
      throw UnimplementedError();

  @override
  bool toggleFavorite(String id) => throw UnimplementedError();

  @override
  void moveDocument(String id, String? folderId) => throw UnimplementedError();

  @override
  void deleteDocument(String id) => throw UnimplementedError();

  @override
  void restoreDocument(String id) => throw UnimplementedError();

  @override
  void purgeDocument(String id) => throw UnimplementedError();

  @override
  int bulkDocumentAction(
    Iterable<String> ids,
    String action, {
    String? folderId,
  }) =>
      throw UnimplementedError();

  @override
  List<String> bulkPurgeDocuments(Iterable<String> ids) =>
      throw UnimplementedError();

  @override
  List<String> emptyTrash() => throw UnimplementedError();

  @override
  List<FolderInfo> listFolders() => throw UnimplementedError();

  @override
  Future<List<FolderInfo>> listFoldersAsync() async => throw UnimplementedError();

  @override
  FolderInfo createFolder(String name, {String? parentId}) =>
      throw UnimplementedError();

  @override
  void renameFolder(String id, String name) => throw UnimplementedError();

  @override
  void deleteFolder(String id) => throw UnimplementedError();

  @override
  String? getSetting(String key) {
    settingReads.add(key);
    if (failingGetKeys.contains(key)) {
      throw MeowoException('storage_failed', 'Unable to read setting');
    }
    return settings[key];
  }

  @override
  void setSetting(String key, String? value) {
    settingWrites.add((key: key, value: value));
    final error = setSettingError;
    if (error != null) throw error;
    if (value == null) {
      settings.remove(key);
    } else {
      settings[key] = value;
    }
  }

  @override
  Future<Map<String, String>> listSettings({String prefix = ''}) async =>
      throw UnimplementedError();

  @override
  Map<String, String> listSettingsSync({String prefix = ''}) => const {};

  @override
  Future<PageModel> getPageAsync(
    String documentId, {
    String? pageId,
    int? pageIndex,
  }) async =>
      getPage(documentId, pageId: pageId, pageIndex: pageIndex);

  @override
  PageModel getPage(String documentId, {String? pageId, int? pageIndex}) {
    getPageCalls++;
    if (failGetPage) {
      throw MeowoException('invalid_document_format', 'Corrupt page');
    }
    if (pageId != null && failingPageIds.contains(pageId)) {
      throw MeowoException('invalid_document_format', 'Corrupt page');
    }
    String? resolved = pageId;
    if (resolved == null && pageIndex != null) {
      if (pageIndex >= 0 && pageIndex < _summaries.length) {
        resolved = _summaries[pageIndex].id;
      }
    }
    final model = resolved == null ? null : _models[resolved];
    if (model == null) {
      throw MeowoException('page_not_found', 'Page not found');
    }
    return model;
  }

  @override
  Future<AssetInfo> addAssetFromFile(
    String documentId,
    String sourcePath, {
    String? name,
    String? mime,
    String kind = 'attachment',
  }) async =>
      throw UnimplementedError();

  @override
  ({String path, int size, String mime}) extractAsset(
    String documentId,
    String assetId,
    String targetPath,
  ) =>
      throw UnimplementedError();

  @override
  Future<({String path, int size, String mime})> extractAssetAsync(
    String documentId,
    String assetId,
    String targetPath,
  ) async =>
      throw UnimplementedError();

  @override
  AssetInfo assetInfo(String documentId, String assetId) =>
      throw UnimplementedError();

  @override
  List<AssetInfo> listAssets(String documentId) =>
      throw UnimplementedError();

  @override
  Future<List<AssetInfo>> listAssetsAsync(String documentId) async =>
      throw UnimplementedError();

  @override
  void deleteAsset(String documentId, String assetId) {}

  @override
  Future<void> deleteAssetAsync(String documentId, String assetId) async =>
      throw UnimplementedError();

  @override
  Future<ExportDocumentResult> exportDocument(
    String id,
    String targetPath, {
    bool overwrite = false,
  }) async =>
      throw UnimplementedError();

  @override
  Future<ExportDocumentResult> exportMarkdown(
    String documentId,
    String targetPath, {
    bool overwrite = false,
  }) async =>
      throw UnimplementedError();

  @override
  Future<ProbeInfo> probeBook(String path, {String password = ''}) async =>
      throw UnimplementedError();

  @override
  Future<ImportResult> importBook(
    String path, {
    String password = '',
    String? title,
    String progressPath = '',
    bool preRenderSnapshots = false,
  }) async =>
      throw UnimplementedError();

  @override
  Future<ImportResult> importMarkdown(
    String path, {
    String? title,
    String progressPath = '',
  }) async =>
      throw UnimplementedError();

  @override
  Future<void> unlockBookSession(String documentId, String password) async {}

  @override
  Future<BookIndexStatus> indexBookPagesStep(
    String documentId, {
    int batchSize = 16,
  }) async => BookIndexStatus(
    documentId: documentId,
    status: 'done',
    indexedPages: _bookPageCount(),
    totalPages: _bookPageCount(),
    done: true,
  );

  @override
  Future<BookIndexStatus> getBookIndexStatus(String documentId) async =>
      BookIndexStatus(
        documentId: documentId,
        status: 'done',
        indexedPages: _bookPageCount(),
        totalPages: _bookPageCount(),
        done: true,
      );

  @override
  Future<ExportDocumentResult> exportOriginalBook(
    String documentId,
    String targetPath, {
    bool overwrite = false,
  }) async => (path: targetPath, size: 0);

  @override
  Future<List<EpubAnnotationModel>> listEpubAnnotations(
    String documentId,
  ) async => const [];

  @override
  Future<EpubAnnotationModel> upsertEpubAnnotation(
    EpubAnnotationModel annotation,
  ) async => annotation;

  @override
  Future<void> deleteEpubAnnotation(String id) async {}

  @override
  Future<ImportResult> bakeEpubToPdf(
    String documentId, {
    double width = 595.28,
    double height = 841.89,
    double fontSize = 14.0,
    String? title,
    String? folderId,
  }) async => throw UnimplementedError();

  @override
  Future<Map<String, dynamic>> workspaceBootstrapAsync({
    String sort = 'updated',
  }) async => const {};

  @override
  Future<List<Map<String, dynamic>>> harvestEmbeddedTasksAsync({
    bool includeCompleted = true,
    int limit = 200,
  }) async => const [];

  @override
  Future<void> touchDocumentOpenedAsync(String documentId) async {}

  @override
  Future<Map<String, dynamic>> gcBlobsAsync() async => const {};

  @override
  Future<Map<String, dynamic>> evictBlobsLruAsync({
    int targetFreeBytes = 512 * 1024 * 1024,
  }) async => const {};

  @override
  Future<Map<String, dynamic>> syncPackDeltaAsync({
    int sinceSeq = 0,
  }) async => const {};

  @override
  Future<Map<String, dynamic>> syncApplyDeltaAsync(
    Map<String, dynamic> delta, {
    int lastSyncedLocalSeq = 0,
  }) async => const {};

  @override
  Future<Map<String, dynamic>> syncStatusAsync() async => const {};

  @override
  Future<BookReaderInfo> getBookReaderInfo(String documentId) {
    readerInfoCalls++;
    final handler = readerInfoHandler;
    if (handler != null) return handler();
    return Future.value(
      BookReaderInfo(
        available: true,
        reason: '',
        pageCount: _bookPageCount(),
        outline: const [],
      ),
    );
  }

  @override
  Future<BookPageReaderBatch> getBookPageReaderData(
    String documentId,
    List<int> pageIndexes,
  ) {
    final requested = List<int>.of(pageIndexes);
    readerDataRequests.add(requested);
    final handler = readerDataHandler;
    if (handler != null) return handler(requested);
    return Future.value(
      BookPageReaderBatch(
        pages: [
          for (final index in requested)
            BookPageReaderData(index: index, width: 300, height: 400),
        ],
        failures: const [],
      ),
    );
  }

  @override
  Future<BookSearchResult> searchBookText(String documentId, String query) {
    searchQueries.add(query);
    final handler = searchHandler;
    if (handler != null) return handler(query);
    return Future.value(BookSearchResult(query: query));
  }

  @override
  Future<EpubReflowPage> getEpubReflowPage(
    String documentId, {
    required int pageIndex,
    required double width,
    required double height,
    required double fontSize,
  }) async =>
      throw UnimplementedError();

  @override
  void publishTempFile(
    String tempPath,
    String targetPath, {
    bool overwrite = false,
  }) =>
      throw UnimplementedError();

  @override
  Future<PdfExportResult> exportPdf({
    required String documentId,
    required String targetPath,
    required List<int> pageIndexes,
    required String overlayDir,
    required String progressPath,
    required String cancelPath,
    bool overwrite = false,
    bool preserveTextLayer = false,
    StudyTapeExportMode studyTapeMode = StudyTapeExportMode.covered,
    Map<String, dynamic>? region,
    Map<String, Map<String, dynamic>>? regionsByPage,
  }) async =>
      throw UnimplementedError();

  @override
  List<TodoListModel> listTodoLists() => const [];

  @override
  Future<List<TodoListModel>> listTodoListsAsync() async => listTodoLists();

  @override
  TodoListModel createTodoList({
    required String name,
    int? color,
    String? icon,
    int sortOrder = 0,
  }) => throw UnimplementedError();

  @override
  TodoListModel updateTodoList({
    required String id,
    String? name,
    int? color,
    bool clearColor = false,
    String? icon,
    bool clearIcon = false,
    int? sortOrder,
  }) => throw UnimplementedError();

  @override
  void deleteTodoList(String id, {bool deleteItems = false}) =>
      throw UnimplementedError();

  @override
  TodoListResult listTodoItems({
    TodoSmartFilter filter = TodoSmartFilter.all,
    String? listId,
    String? today,
    String? query,
    bool includeCompleted = true,
  }) => const TodoListResult(items: [], counts: TodoCounts());

  @override
  TodoItemModel createTodoItem({
    required String title,
    String? listId,
    bool important = false,
    String? myDayDate,
    String? dueDate,
    String note = '',
    List<TodoStep> steps = const [],
    SourceRef? sourceRef,
    TodoRecurrence? recurrence,
  }) => throw UnimplementedError();

  @override
  TodoItemModel updateTodoItem({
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
    SourceRef? sourceRef,
    bool clearSourceRef = false,
    TodoRecurrence? recurrence,
    bool clearRecurrence = false,
    String? today,
    int? sortOrder,
  }) => throw UnimplementedError();

  @override
  void reorderTodoItems(List<String> orderedIds) {}

  @override
  void deleteTodoItem(String id) => throw UnimplementedError();

  @override
  Future<TodoListResult> listTodoItemsAsync({
    TodoSmartFilter filter = TodoSmartFilter.all,
    String? listId,
    String? today,
    String? query,
    bool includeCompleted = true,
  }) async => const TodoListResult(items: [], counts: TodoCounts());

  @override
  Future<({List<MemoItemModel> memos, int total, bool hasMore})> listMemosAsync({
    String? query,
    String? tag,
    bool pinnedOnly = false,
    int limit = 200,
    int offset = 0,
  }) async => (memos: const <MemoItemModel>[], total: 0, hasMore: false);

  @override
  ({List<MemoItemModel> memos, int total, bool hasMore}) listMemos({
    String? query,
    String? tag,
    bool pinnedOnly = false,
    int limit = 200,
    int offset = 0,
  }) => (memos: const [], total: 0, hasMore: false);

  @override
  List<MemoTagCount> listMemoTags() => const [];

  @override
  Future<List<MemoTagCount>> listMemoTagsAsync() async => const [];

  @override
  Future<List<DocumentSummary>> searchDocumentsAsync(
    String query, {
    bool includeSnippets = true,
  }) async => const [];

  @override
  MemoItemModel getMemo(String id) => throw UnimplementedError();

  @override
  MemoItemModel createMemo({
    String basicMarkdown = '',
    String detailMarkdown = '',
    List<MemoAssetRef> basicAssets = const [],
    List<MemoAssetRef> detailAssets = const [],
    SourceRef? sourceRef,
    bool pinned = false,
  }) => throw UnimplementedError();

  @override
  MemoItemModel updateMemo({
    required String id,
    String? basicMarkdown,
    String? detailMarkdown,
    List<MemoAssetRef>? basicAssets,
    List<MemoAssetRef>? detailAssets,
    SourceRef? sourceRef,
    bool clearSourceRef = false,
    bool? pinned,
  }) => throw UnimplementedError();

  @override
  Future<MemoItemModel> updateMemoAsync({
    required String id,
    String? basicMarkdown,
    String? detailMarkdown,
    List<MemoAssetRef>? basicAssets,
    List<MemoAssetRef>? detailAssets,
    SourceRef? sourceRef,
    bool clearSourceRef = false,
    bool? pinned,
  }) async => updateMemo(
    id: id,
    basicMarkdown: basicMarkdown,
    detailMarkdown: detailMarkdown,
    basicAssets: basicAssets,
    detailAssets: detailAssets,
    sourceRef: sourceRef,
    clearSourceRef: clearSourceRef,
    pinned: pinned,
  );

  @override
  void deleteMemo(String id) => throw UnimplementedError();

  @override
  ({String id, String title}) promoteMemoToNote(
    String id, {
    String? title,
    String? folderId,
  }) => throw UnimplementedError();

  @override
  DocumentBacklinks listDocumentBacklinks(
    String documentId, {
    int? pageIndex,
    String? pageTitle,
    String? excludeOutlinePageId,
    int limit = 50,
    int? nowMs,
  }) =>
      DocumentBacklinks.empty;

  @override
  Future<DocumentBacklinks> listDocumentBacklinksAsync(
    String documentId, {
    int? pageIndex,
    String? pageTitle,
    String? excludeOutlinePageId,
    int limit = 50,
    int? nowMs,
  }) async =>
      DocumentBacklinks.empty;

  @override
  List<OutlinePageSummary> listOutlinePages(
    String documentId, {
    bool includeTrashed = false,
    bool includeArchived = false,
    bool includeTemplates = false,
  }) => const [];

  @override
  Future<List<OutlinePageSummary>> listOutlinePagesAsync(
    String documentId, {
    bool includeTrashed = false,
    bool includeArchived = false,
    bool includeTemplates = false,
  }) async => const [];

  @override
  OutlinePage getOutlinePage(String documentId, String pageId) =>
      throw UnimplementedError();

  @override
  Future<OutlinePage> getOutlinePageAsync(String documentId, String pageId) =>
      throw UnimplementedError();

  @override
  OutlinePage createOutlinePage(
    String documentId, {
    String? parentId,
    String title = '',
    String icon = '',
    String? coverJson,
    String contentMarkdown = '',
    bool isTemplate = false,
    bool pinned = false,
    String? afterPageId,
  }) => throw UnimplementedError();

  @override
  ({int updatedAt, int wordCount, String excerpt}) updateOutlinePage(
    String documentId,
    String pageId, {
    String? title,
    String? icon,
    String? coverJson,
    bool clearCover = false,
    String? contentMarkdown,
    bool? pinned,
    bool? isTemplate,
  }) => throw UnimplementedError();

  @override
  Future<({int updatedAt, int wordCount, String excerpt})> updateOutlinePageAsync(
    String documentId,
    String pageId, {
    String? title,
    String? icon,
    String? coverJson,
    bool clearCover = false,
    String? contentMarkdown,
    bool? pinned,
    bool? isTemplate,
  }) => throw UnimplementedError();

  @override
  ({String? parentId, String sortKey, int updatedAt}) moveOutlinePage(
    String documentId,
    String pageId, {
    String? newParentId,
    String? beforePageId,
    String? afterPageId,
  }) => throw UnimplementedError();

  @override
  OutlinePage duplicateOutlinePage(
    String documentId,
    String pageId, {
    bool includeChildren = true,
  }) => throw UnimplementedError();

  @override
  Future<OutlinePage> duplicateOutlinePageAsync(
    String documentId,
    String pageId, {
    bool includeChildren = true,
  }) => throw UnimplementedError();

  @override
  void trashOutlinePage(String documentId, String pageId) {}

  @override
  void restoreOutlinePage(String documentId, String pageId) {}

  @override
  void purgeOutlinePage(String documentId, String pageId) {}

  @override
  Future<void> purgeOutlinePageAsync(String documentId, String pageId) async {}

  @override
  int? archiveOutlinePage(
    String documentId,
    String pageId, {
    required bool archived,
  }) => null;

  @override
  Future<List<OutlineSearchHit>> searchOutlinePagesAsync(
    String documentId,
    String query, {
    int limit = 50,
  }) async => const [];

  @override
  OutlineExportTreeResult exportOutlineMarkdownTree(
    String documentId,
    String targetDir, {
    bool overwrite = false,
  }) => throw UnimplementedError();

  @override
  Future<OutlineExportTreeResult> exportOutlineMarkdownTreeAsync(
    String documentId,
    String targetDir, {
    bool overwrite = false,
  }) => throw UnimplementedError();

  @override
  OutlineImportTreeResult importOutlineMarkdownTree(
    String sourceDir, {
    String? documentId,
    String? folderId,
    String? title,
  }) => throw UnimplementedError();

  @override
  Future<OutlineImportTreeResult> importOutlineMarkdownTreeAsync(
    String sourceDir, {
    String? documentId,
    String? folderId,
    String? title,
  }) => throw UnimplementedError();

  @override
  WorkspaceHealthModel getWorkspaceHealth() => const WorkspaceHealthModel(
    ok: true,
    integrityMessages: ['ok'],
    schemaVersion: 3,
    orphanDocumentFiles: 0,
    documentsCount: 0,
    booksCount: 0,
    notesCount: 0,
    trashCount: 0,
    memosCount: 0,
    todosCount: 0,
    catalogDbBytes: 0,
    catalogWalBytes: 0,
    booksBytes: 0,
    notesBytes: 0,
  );

  @override
  Future<WorkspaceHealthModel> getWorkspaceHealthAsync() async =>
      getWorkspaceHealth();

  @override
  WorkspaceOptimizeResult optimizeWorkspace() =>
      const WorkspaceOptimizeResult(
        ok: true,
        beforeWalBytes: 0,
        afterWalBytes: 0,
        reclaimedBytes: 0,
      );

  @override
  Future<WorkspaceOptimizeResult> optimizeWorkspaceAsync() async =>
      optimizeWorkspace();

  @override
  Future<WorkspaceBackupExportResult> exportWorkspaceBackupAsync(
    String targetPath, {
    bool overwrite = false,
  }) async => WorkspaceBackupExportResult(
    path: targetPath,
    size: 0,
    documentCount: 0,
    entryCount: 1,
  );

  @override
  Future<WorkspaceBackupInfo> inspectWorkspaceBackupAsync(
    String sourcePath,
  ) async => const WorkspaceBackupInfo(
    valid: true,
    version: 1,
    schemaVersion: 3,
    createdAtMs: 0,
    documentCount: 0,
    totalBytes: 0,
  );

  @override
  Future<void> resetRenderWorker() async {}

  @override
  WorkspaceBackupRestoreResult restoreWorkspaceBackup(String sourcePath) =>
      const WorkspaceBackupRestoreResult(
        restored: true,
        documentCount: 0,
        schemaVersion: 3,
        archivePath: '',
      );
}

({
  EditorController controller,
  _FakeRepository repository,
  List<PageModel> pages,
})
_setup({
  required DocumentKind kind,
  required List<PageModel> pages,
  bool readOnly = false,
  Map<String, String>? settings,
  bool supportsVector = true,
}) {
  final sourceCount = pages.where((page) => !page.isNotePage).length;
  final document = DocumentMeta(
    id: 'doc-1',
    title: 'Doc',
    kind: kind,
    createdAt: 0,
    updatedAt: 0,
    paper: PaperSpec.forRequest(),
    brushes: BrushSettings.defaults(),
    book: kind == DocumentKind.book
        ? BookInfo(
            format: 'pdf',
            mime: 'application/pdf',
            assetId: 'source',
            pageCount: sourceCount,
            title: 'Book',
            author: '',
            vector: supportsVector ? 'svg' : 'raster',
            vectorFallbackReason: supportsVector ? '' : 'encrypted_pdf',
            encrypted: !supportsVector,
          )
        : null,
  );
  final opened = DocumentOpenResult(
    document: document,
    pages: [for (final page in pages) page.summary],
  );
  final repository = _FakeRepository(
    opened: opened,
    pages: pages,
    readOnly: readOnly,
    settings: settings,
  );
  final controller = EditorController(
    repository: repository,
    opened: opened,
    readOnly: readOnly,
  );
  return (controller: controller, repository: repository, pages: pages);
}

List<PageModel> _sourcePages(int count) => [
  for (var i = 0; i < count; i++)
    _pageModel('source-$i', i, sourceIndex: i),
];

void main() {
  test('reader info is lazy, deduped, cached, refreshable and dispose safe', () async {
    final ctx = _setup(kind: DocumentKind.book, pages: _sourcePages(2));
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    await controller.initialize();
    expect(controller.readerInfo, isNull);
    expect(controller.readerInfoLoading, isFalse);
    expect(ctx.repository.readerInfoCalls, 0);

    final completer = Completer<BookReaderInfo>();
    ctx.repository.readerInfoHandler = () => completer.future;
    final first = controller.loadReaderInfo();
    final second = controller.loadReaderInfo();
    expect(ctx.repository.readerInfoCalls, 1);
    expect(controller.readerInfoLoading, isTrue);
    expect(controller.readerInfoError, isNull);
    final info = BookReaderInfo(
      available: true,
      pageCount: 2,
      outline: [
        BookOutlineNode(
          title: 'Chapter',
          pageIndex: 1,
          children: [BookOutlineNode(title: 'Link', uri: 'https://example.com')],
        ),
      ],
    );
    completer.complete(info);
    await Future.wait([first, second]);
    expect(ctx.repository.readerInfoCalls, 1);
    expect(controller.readerInfoLoading, isFalse);
    expect(controller.readerInfo?.outline.single.pageIndex, 1);
    expect(controller.readerInfo?.outline.single.children.single.uri, 'https://example.com');

    await controller.loadReaderInfo();
    expect(ctx.repository.readerInfoCalls, 1);

    ctx.repository.readerInfoHandler = () async => BookReaderInfo(available: false, reason: 'epub_fixed_page');
    await controller.loadReaderInfo(refresh: true);
    expect(ctx.repository.readerInfoCalls, 2);
    expect(controller.readerInfo?.available, isFalse);
    expect(controller.readerInfo?.reason, 'epub_fixed_page');

    ctx.repository.readerInfoHandler = () => throw MeowoException('source_open_failed', 'bad');
    await controller.loadReaderInfo(refresh: true);
    expect(controller.readerInfoError, 'source_open_failed');
    expect(controller.readerInfoLoading, isFalse);
  });

  test('dispose during reader info load does not notify or throw', () async {
    final ctx = _setup(kind: DocumentKind.book, pages: _sourcePages(1));
    final controller = ctx.controller;
    await controller.initialize();
    final completer = Completer<BookReaderInfo>();
    ctx.repository.readerInfoHandler = () => completer.future;
    var notifications = 0;
    controller.addListener(() => notifications++);
    final future = controller.loadReaderInfo();
    expect(controller.readerInfoLoading, isTrue);
    final beforeDispose = notifications;
    controller.dispose();
    completer.complete(BookReaderInfo(available: true, pageCount: 1));
    await future;
    await _pump();
    expect(notifications, beforeDispose);
  });

  test('page reader data prefetches neighbors and discards stale generations', () async {
    final ctx = _setup(kind: DocumentKind.book, pages: _sourcePages(4));
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    final firstCompleter = Completer<BookPageReaderBatch>();
    final secondCompleter = Completer<BookPageReaderBatch>();
    var call = 0;
    ctx.repository.readerDataHandler = (requested) {
      call++;
      if (call == 1) return firstCompleter.future;
      if (call == 2) return secondCompleter.future;
      return Future.value(
        BookPageReaderBatch(
          pages: [
            for (final index in requested)
              BookPageReaderData(
                index: index,
                width: 300,
                height: 400,
                lines: [_line('Page $index')],
              ),
          ],
        ),
      );
    };
    await controller.initialize();
    expect(ctx.repository.readerDataRequests, [
      [0, 1],
    ]);
    expect(controller.textLayerLoading, isTrue);
    expect(controller.currentTextLines, isEmpty);
    final firstFuture = controller.loadCurrentPageReaderData();

    // Navigate before the first request finishes; its result must be discarded.
    await controller.goToPage(2);
    expect(controller.pageIndex, 2);
    expect(ctx.repository.readerDataRequests, [
      [0, 1],
      [1, 2, 3],
    ]);
    expect(controller.textLayerLoading, isTrue);
    firstCompleter.complete(
      BookPageReaderBatch(
        pages: [
          BookPageReaderData(index: 0, width: 300, height: 400, lines: [_line('Old 0')]),
          BookPageReaderData(index: 1, width: 300, height: 400, lines: [_line('Old 1')]),
        ],
      ),
    );
    await firstFuture;
    await _pump();
    expect(controller.currentTextLines, isEmpty);
    expect(controller.textLayerLoading, isTrue);

    secondCompleter.complete(
      BookPageReaderBatch(
        pages: [
          for (final index in [1, 2, 3])
            BookPageReaderData(
              index: index,
              width: 300,
              height: 400,
              lines: [_line('New $index')],
            ),
        ],
      ),
    );
    await controller.loadCurrentPageReaderData();
    expect(controller.textLayerLoading, isFalse);
    expect(controller.currentTextLines.single.text, 'New 2');

    // Page 0 was never cached from the stale request, so returning requests it again.
    await controller.goToPage(0);
    await controller.loadCurrentPageReaderData();
    expect(ctx.repository.readerDataRequests.last, contains(0));
    expect(controller.currentTextLines.single.text, 'Page 0');
  });

  test('prefetch skips neighbors already cached, respects LRU bound and records failures', () async {
    final ctx = _setup(kind: DocumentKind.book, pages: _sourcePages(16));
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    ctx.repository.readerDataHandler = (requested) async {
      return BookPageReaderBatch(
        pages: [
          for (final index in requested)
            BookPageReaderData(
              index: index,
              width: 300,
              height: 400,
              lines: [_line('Page $index')],
            ),
        ],
      );
    };
    await controller.initialize();
    await controller.loadCurrentPageReaderData();
    await _pump();
    expect(ctx.repository.readerDataRequests.first, [0, 1]);
    await controller.goToPage(1);
    await _pump();
    // Page 0 and 1 are cached; only neighbor 2 is requested.
    expect(ctx.repository.readerDataRequests.last, [2]);
    for (var i = 2; i <= 15; i++) {
      await controller.goToPage(i);
      await controller.loadCurrentPageReaderData();
      await _pump();
    }
    await controller.goToPage(0);
    await controller.loadCurrentPageReaderData();
    await _pump();
    expect(ctx.repository.readerDataRequests.last, contains(0));

    final failCtx = _setup(kind: DocumentKind.book, pages: _sourcePages(2));
    addTearDown(failCtx.controller.dispose);
    final failController = failCtx.controller;
    failCtx.repository.readerDataHandler = (requested) async {
      return BookPageReaderBatch(
        pages: [
          BookPageReaderData(
            index: 0,
            width: 300,
            height: 400,
            lines: [_line('Zero')],
          ),
        ],
        failures: const [BookPageFailure(index: 1, error: 'text_layer_too_large')],
      );
    };
    await failController.initialize();
    await failController.loadCurrentPageReaderData();
    expect(failController.currentTextLines.single.text, 'Zero');
    final requestsBefore = failCtx.repository.readerDataRequests.length;
    await failController.goToPage(1);
    await failController.loadCurrentPageReaderData();
    expect(failController.currentTextLines, isEmpty);
    expect(failController.currentTextLayerError, 'text_layer_too_large');
    expect(failController.textLayerLoading, isFalse);
    expect(failCtx.repository.readerDataRequests.length, requestsBefore);
  });

  test('vector_unavailable text layer is silent and stops retrying', () async {
    final ctx = _setup(kind: DocumentKind.book, pages: _sourcePages(2));
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    ctx.repository.readerDataHandler = (_) => Future.error(
      MeowoException('vector_unavailable', 'not vector'),
    );
    await controller.initialize();
    await controller.loadCurrentPageReaderData();
    expect(controller.currentTextLines, isEmpty);
    expect(controller.currentTextLayerError, isNull);
    expect(controller.textLayerLoading, isFalse);
    final requests = ctx.repository.readerDataRequests.length;
    await controller.goToPage(1);
    await controller.loadCurrentPageReaderData();
    expect(ctx.repository.readerDataRequests.length, requests);
  });

  test('text selection spans lines, supports reverse drag and clears appropriately', () async {
    final pages = [
      _pageModel('source-0', 0, sourceIndex: 0),
      _pageModel('source-1', 1, sourceIndex: 1),
    ];
    final ctx = _setup(kind: DocumentKind.book, pages: pages);
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    final line1 = _line('Hello', top: 10);
    final line2 = _line('World', top: 30);
    ctx.repository.readerDataHandler = (requested) async => BookPageReaderBatch(
      pages: [
        for (final index in requested)
          index == 0
              ? BookPageReaderData(
                  index: 0,
                  width: 300,
                  height: 400,
                  lines: [line1, line2],
                )
              : BookPageReaderData(index: index, width: 300, height: 400),
      ],
    );
    await controller.initialize();
    await controller.loadCurrentPageReaderData();
    await _pump();
    final pageBefore = controller.page;
    final notificationsBefore = controller.hasUnsavedChanges;
    controller.setTool(EditorTool.textSelect);
    expect(controller.beginTextSelection(_charCenter(line1, 1)), isTrue);
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText, 'e');
    expect(controller.selectionAnchor, isNotNull);
    expect(controller.selectionFocus, isNotNull);
    expect(controller.extendTextSelection(_charCenter(line2, 1)), isTrue);
    expect(controller.selectedText, 'ello\nWo');
    expect(controller.selectedTextQuads.length, 6);

    // Reverse drag produces the same reading-order text and quads.
    expect(controller.beginTextSelection(_charCenter(line2, 1)), isTrue);
    expect(controller.extendTextSelection(_charCenter(line1, 1)), isTrue);
    expect(controller.selectedText, 'ello\nWo');
    expect(controller.selectedTextQuads.length, 6);

    expect(controller.selectWordAt(_charCenter(line1, 1)), isTrue);
    expect(controller.selectedText, 'Hello');

    // Tolerance near a character still hits it.
    expect(
      controller.beginTextSelection(_charCenter(line1, 0) + const Offset(0, 2)),
      isTrue,
    );

    expect(identical(controller.page, pageBefore), isTrue);
    expect(controller.hasUnsavedChanges, notificationsBefore);
    expect(controller.canUndo, isFalse);
    expect(ctx.repository.savedBatches, isEmpty);

    controller.setTool(EditorTool.hand);
    expect(controller.hasTextSelection, isFalse);
    expect(controller.selectedText, '');

    controller.setTool(EditorTool.textSelect);
    expect(controller.beginTextSelection(_charCenter(line1, 0)), isTrue);
    await controller.goToPage(1);
    expect(controller.hasTextSelection, isFalse);

    await controller.goToPage(0);
    await controller.loadCurrentPageReaderData();
    await _pump();
    controller.setTool(EditorTool.textSelect);
    expect(controller.beginTextSelection(_charCenter(line1, 0)), isTrue);
    controller.setReaderMode(false);
    expect(controller.hasTextSelection, isFalse);
    controller.setReaderMode(true);
  });

  test('read-only allows text selection, search and reads but never writes settings', () async {
    final pages = _sourcePages(2);
    final line = _line('Selectable');
    final ctx = _setup(
      kind: DocumentKind.book,
      pages: pages,
      readOnly: true,
      settings: {
        readingSettingKey('doc-1'): jsonEncode({'v': 1, 'pageId': 'source-1', 'pageIndex': 1}),
      },
    );
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    ctx.repository.readerDataHandler = (requested) async => BookPageReaderBatch(
      pages: [
        for (final index in requested)
          BookPageReaderData(
            index: index,
            width: 300,
            height: 400,
            lines: index == 1 ? [line] : const [],
          ),
      ],
    );
    await controller.initialize();
    expect(controller.pageIndex, 1);
    expect(controller.readerMode, isTrue);
    expect(controller.tool, EditorTool.hand);
    await controller.loadCurrentPageReaderData();
    await _pump();
    controller.setTool(EditorTool.textSelect);
    expect(controller.tool, EditorTool.textSelect);
    expect(controller.beginTextSelection(_charCenter(line, 0)), isTrue);
    expect(controller.selectedText, 'S');
    await controller.goToPage(0);
    expect(controller.pageIndex, 0);
    expect(controller.toggleBookmark('source-0'), 'workspace_read_only');
    expect(controller.setBookmarkLabel('source-0', 'x'), 'workspace_read_only');
    expect(controller.removeBookmark('source-0'), 'workspace_read_only');
    expect(ctx.repository.settingWrites, isEmpty);
    await controller.searchInBook('Selectable');
    expect(controller.bookSearchStatus, BookSearchStatus.ready);
    expect(ctx.repository.settingWrites, isEmpty);
  });

  test('book search handles generation, mapping with note pages, navigation and errors', () async {
    final pages = [
      _pageModel('source-0', 0, sourceIndex: 0),
      _pageModel('note-1', 1, note: true),
      _pageModel('source-1', 2, sourceIndex: 1),
    ];
    final ctx = _setup(kind: DocumentKind.book, pages: pages);
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    final queries = <String, Completer<BookSearchResult>>{};
    ctx.repository.searchHandler = (query) {
      final completer = Completer<BookSearchResult>();
      queries[query] = completer;
      return completer.future;
    };
    await controller.initialize();
    expect(controller.bookSearchStatus, BookSearchStatus.idle);

    final search1 = controller.searchInBook('  Hello  ');
    expect(controller.bookSearchQuery, 'Hello');
    expect(controller.bookSearchStatus, BookSearchStatus.loading);
    expect(controller.bookSearchResult, isNull);
    expect(controller.bookSearchError, isNull);
    final search2 = controller.searchInBook('World');
    expect(ctx.repository.searchQueries, ['Hello', 'World']);
    queries['Hello']!.complete(
      BookSearchResult(
        query: 'Hello',
        matches: [
          BookSearchMatch(
            pageIndex: 0,
            snippet: 'Hello',
            quads: [
              TextQuad(
                ul: const Offset(0, 0),
                ur: const Offset(1, 0),
                ll: const Offset(0, 1),
                lr: const Offset(1, 1),
              ),
            ],
          ),
          BookSearchMatch(
            pageIndex: 1,
            snippet: 'Hello two',
            quads: [
              TextQuad(
                ul: const Offset(0, 0),
                ur: const Offset(1, 0),
                ll: const Offset(0, 1),
                lr: const Offset(1, 1),
              ),
            ],
          ),
        ],
      ),
    );
    await search1;
    await _pump();
    expect(controller.bookSearchStatus, BookSearchStatus.loading);
    expect(controller.bookSearchResult, isNull);
    expect(controller.bookSearchError, isNull);
    // The older completion is stale: only the newer query may set state.
    queries['World']!.complete(
      BookSearchResult(
        query: 'World',
        matches: [
          BookSearchMatch(pageIndex: 0, snippet: 'World'),
          BookSearchMatch(pageIndex: 1, snippet: 'World two'),
          BookSearchMatch(pageIndex: 1, snippet: 'World three'),
        ],
        truncated: true,
      ),
    );
    await search2;
    expect(controller.bookSearchQuery, 'World');
    expect(controller.bookSearchStatus, BookSearchStatus.ready);
    expect(controller.bookSearchResult?.matches.length, 3);
    expect(controller.bookSearchResult?.truncated, isTrue);
    expect(controller.activeSearchMatchIndex, -1);
    expect(controller.currentPageSearchMatches.length, 1);

    expect(await controller.nextSearchMatch(), isTrue);
    expect(controller.activeSearchMatchIndex, 0);
    expect(controller.page!.id, 'source-0');
    expect(await controller.nextSearchMatch(), isTrue);
    expect(controller.activeSearchMatchIndex, 1);
    // Source page index 1 maps to document page 2 because of the note page.
    expect(controller.pageIndex, 2);
    expect(controller.page!.id, 'source-1');
    expect(controller.currentPageSearchMatches.length, 2);
    expect(await controller.nextSearchMatch(), isTrue);
    expect(controller.activeSearchMatchIndex, 2);
    expect(controller.pageIndex, 2);
    expect(await controller.nextSearchMatch(forward: true), isTrue);
    expect(controller.activeSearchMatchIndex, 0);
    expect(controller.pageIndex, 0);
    expect(await controller.nextSearchMatch(forward: false), isTrue);
    expect(controller.activeSearchMatchIndex, 2);
    expect(controller.pageIndex, 2);

    // Reordering the note page changes the dynamic source mapping.
    expect(controller.reorderPage(1, 2), isTrue);
    expect(controller.pages.map((page) => page.id), ['source-0', 'source-1', 'note-1']);
    expect(await controller.goToSearchMatch(1), isTrue);
    expect(controller.pageIndex, 1);
    expect(controller.page!.id, 'source-1');
    expect(await controller.goToSearchMatch(99), isFalse);
    expect(await controller.goToSearchMatch(-1), isFalse);

    // Empty query clears; stale completion after clear is ignored.
    final search3 = controller.searchInBook('Pending');
    controller.clearBookSearch();
    expect(controller.bookSearchStatus, BookSearchStatus.idle);
    expect(controller.bookSearchQuery, '');
    expect(controller.bookSearchResult, isNull);
    queries['Pending']!.complete(BookSearchResult(query: 'Pending'));
    await search3;
    await _pump();
    expect(controller.bookSearchStatus, BookSearchStatus.idle);

    final search4 = controller.searchInBook('Error');
    queries['Error']!.completeError(MeowoException('vector_unavailable', 'no'));
    await search4;
    expect(controller.bookSearchStatus, BookSearchStatus.error);
    expect(controller.bookSearchError, 'vector_unavailable');
    expect(controller.bookSearchResult, isNull);

    await controller.searchInBook('   ');
    expect(controller.bookSearchStatus, BookSearchStatus.idle);

    // A failed save blocks search navigation and preserves pending state.
    final okCtx = _setup(kind: DocumentKind.book, pages: _sourcePages(2));
    addTearDown(okCtx.controller.dispose);
    final okController = okCtx.controller;
    okCtx.repository.searchHandler = (query) async => BookSearchResult(
      query: query,
      matches: [
        BookSearchMatch(pageIndex: 0, snippet: 'a'),
        BookSearchMatch(pageIndex: 1, snippet: 'b'),
      ],
    );
    await okController.initialize();
    await okController.searchInBook('a');
    okController.addStroke(
      const [Offset(0, 0), Offset(10, 10)],
      const [1, 1],
      false,
    );
    okCtx.repository.failSave = true;
    expect(await okController.goToSearchMatch(1), isFalse);
    expect(okController.pageIndex, 0);
    expect(okController.activeSearchMatchIndex, -1);
    expect(okController.saveStatus, SaveStatus.failed);
    expect(okController.hasUnsavedChanges, isTrue);
  });

  test('stored-text search results with empty quads navigate and respect save failures', () async {
    final pages = [
      _pageModel('source-0', 0, sourceIndex: 0),
      _pageModel('note-1', 1, note: true),
      _pageModel('source-1', 2, sourceIndex: 1),
    ];
    final ctx = _setup(kind: DocumentKind.book, pages: pages);
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    ctx.repository.searchHandler = (query) async => BookSearchResult(
      query: query,
      mode: BookSearchMode.storedText,
      matches: [
        BookSearchMatch(pageIndex: 0, snippet: 'Hello ...'),
        BookSearchMatch(pageIndex: 1, snippet: '... Hello'),
      ],
    );
    await controller.initialize();
    await controller.searchInBook('Hello');
    expect(controller.bookSearchStatus, BookSearchStatus.ready);
    expect(controller.bookSearchResult?.mode, BookSearchMode.storedText);
    expect(controller.bookSearchResult?.textOnly, isTrue);
    expect(controller.bookSearchResult?.matches, hasLength(2));
    expect(
      controller.bookSearchResult!.matches.every((match) => match.quads.isEmpty),
      isTrue,
    );
    expect(controller.currentPageSearchMatches, hasLength(1));
    expect(controller.hasUnsavedChanges, isFalse);
    expect(controller.saveStatus, SaveStatus.saved);

    expect(await controller.nextSearchMatch(), isTrue);
    expect(controller.activeSearchMatchIndex, 0);
    expect(controller.pageIndex, 0);
    expect(await controller.nextSearchMatch(), isTrue);
    expect(controller.activeSearchMatchIndex, 1);
    expect(controller.pageIndex, 2);
    expect(controller.page!.id, 'source-1');
    expect(controller.currentPageSearchMatches, hasLength(1));
    expect(await controller.nextSearchMatch(), isTrue);
    expect(controller.activeSearchMatchIndex, 0);
    expect(controller.pageIndex, 0);
    expect(await controller.nextSearchMatch(forward: false), isTrue);
    expect(controller.activeSearchMatchIndex, 1);
    expect(controller.pageIndex, 2);
    expect(controller.hasUnsavedChanges, isFalse);

    // Navigating back with pending edits still flushes; a failed save blocks it.
    expect(await controller.goToSearchMatch(0), isTrue);
    expect(controller.pageIndex, 0);
    controller.addStroke(
      const [Offset(0, 0), Offset(10, 10)],
      const [1, 1],
      false,
    );
    ctx.repository.failSave = true;
    expect(await controller.goToSearchMatch(1), isFalse);
    expect(controller.pageIndex, 0);
    expect(controller.activeSearchMatchIndex, 0);
    expect(controller.saveStatus, SaveStatus.failed);
    expect(controller.hasUnsavedChanges, isTrue);
  });

  test('search dispose safety and non-book handling', () async {
    final ctx = _setup(kind: DocumentKind.book, pages: _sourcePages(1));
    final controller = ctx.controller;
    await controller.initialize();
    final completer = Completer<BookSearchResult>();
    ctx.repository.searchHandler = (_) => completer.future;
    var notifications = 0;
    controller.addListener(() => notifications++);
    final future = controller.searchInBook('abc');
    final before = notifications;
    controller.dispose();
    completer.complete(BookSearchResult(query: 'abc'));
    await future;
    await _pump();
    expect(notifications, before);

    final pagedCtx = _setup(
      kind: DocumentKind.paged,
      pages: [_pageModel('p0', 0)],
    );
    addTearDown(pagedCtx.controller.dispose);
    await pagedCtx.controller.initialize();
    await pagedCtx.controller.searchInBook('abc');
    expect(pagedCtx.controller.bookSearchStatus, BookSearchStatus.error);
    expect(pagedCtx.controller.bookSearchError, 'not_a_book');
    pagedCtx.controller.clearBookSearch();
    expect(pagedCtx.controller.bookSearchStatus, BookSearchStatus.idle);
  });

  test('search navigation generation increments on successful navigation and active re-selection', () async {
    final ctx = _setup(kind: DocumentKind.book, pages: _sourcePages(3));
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    ctx.repository.searchHandler = (query) async => BookSearchResult(
      query: query,
      matches: [
        BookSearchMatch(pageIndex: 0, snippet: 'a'),
        BookSearchMatch(pageIndex: 1, snippet: 'a'),
        BookSearchMatch(pageIndex: 2, snippet: 'a'),
      ],
    );
    await controller.initialize();
    expect(controller.searchNavigationGeneration, 0);
    await controller.searchInBook('a');
    expect(controller.searchNavigationGeneration, 0);
    var expected = 0;
    expect(await controller.goToSearchMatch(0), isTrue);
    expect(controller.searchNavigationGeneration, ++expected);
    expect(controller.activeSearchMatchIndex, 0);
    // Re-selecting the already-active match still produces a new token.
    expect(await controller.goToSearchMatch(0), isTrue);
    expect(controller.searchNavigationGeneration, ++expected);
    expect(controller.activeSearchMatchIndex, 0);
    expect(await controller.nextSearchMatch(), isTrue);
    expect(controller.searchNavigationGeneration, ++expected);
    expect(controller.activeSearchMatchIndex, 1);
    expect(await controller.nextSearchMatch(), isTrue);
    expect(controller.searchNavigationGeneration, ++expected);
    expect(controller.activeSearchMatchIndex, 2);
    // Invalid navigation and cleared searches do not advance the token.
    expect(await controller.goToSearchMatch(99), isFalse);
    expect(controller.searchNavigationGeneration, expected);
    controller.clearBookSearch();
    expect(await controller.goToSearchMatch(0), isFalse);
    expect(controller.searchNavigationGeneration, expected);
    expect(controller.activeSearchMatchIndex, -1);
  });

  test('page reorder creates minimal pageOrder batch with undo/redo and save failure', () async {
    final element = const TextElement(
      id: 'text-0',
      x: 10,
      y: 10,
      w: 80,
      h: 40,
      markdown: 'hi',
    );
    final layerB = PageLayer(
      id: 'p0-layer-b',
      index: 1,
      name: 'B',
      visible: true,
      locked: false,
      opacity: 1,
      elements: [element],
    );
    final p0 = _pageModel(
      'p0',
      0,
      layers: [
        PageLayer(
          id: 'p0-layer',
          index: 0,
          name: '',
          visible: true,
          locked: false,
          opacity: 1,
          elements: const [],
        ),
        layerB,
      ],
    );
    final pages = [
      p0,
      _pageModel('p1', 1),
      _pageModel('p2', 2),
    ];
    final ctx = _setup(kind: DocumentKind.paged, pages: pages);
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    await controller.initialize();
    controller.selectLayer('p0-layer-b');
    controller.setTool(EditorTool.select);
    expect(controller.selectAt(const Offset(20, 20)), isTrue);
    expect(controller.selectedIds, {'text-0'});
    expect(controller.canReorderPage(0), isTrue);
    expect(controller.canReorderPage(3), isFalse);
    expect(controller.canReorderPage(-1), isFalse);
    expect(controller.reorderPage(0, 0), isFalse);
    expect(controller.reorderPage(-1, 2), isFalse);
    expect(controller.reorderPage(0, 9), isFalse);

    expect(controller.reorderPage(0, 2), isTrue);
    expect(controller.pages.map((page) => page.id), ['p1', 'p2', 'p0']);
    expect(controller.pages[2].index, 2);
    expect(controller.page!.id, 'p0');
    expect(controller.page!.index, 2);
    expect(controller.pageIndex, 2);
    expect(controller.activeLayerId, 'p0-layer-b');
    expect(controller.selectedIds, {'text-0'});
    expect(controller.hasUnsavedChanges, isTrue);
    expect(ctx.repository.savedBatches, isEmpty);

    expect(await controller.flush(), isTrue);
    final forward = ctx.repository.savedBatches.single;
    expect(forward.pageOrder, ['p1', 'p2', 'p0']);
    expect(forward.upsertPages, isEmpty);
    expect(forward.upsertLayers, isEmpty);
    expect(forward.upsertElements, isEmpty);
    expect(forward.deletePages, isEmpty);
    final request = forward.toRequest('doc-1');
    expect(request.containsKey('pageOrder'), isTrue);
    expect(request.containsKey('upsertPages'), isFalse);
    expect(request.containsKey('upsertElements'), isFalse);

    controller.undo();
    expect(controller.pages.map((page) => page.id), ['p0', 'p1', 'p2']);
    expect(controller.page!.id, 'p0');
    expect(controller.page!.index, 0);
    expect(controller.pageIndex, 0);
    expect(controller.activeLayerId, 'p0-layer-b');
    expect(controller.selectedIds, {'text-0'});
    expect(await controller.flush(), isTrue);
    expect(ctx.repository.savedBatches.last.pageOrder, ['p0', 'p1', 'p2']);

    controller.redo();
    expect(controller.pages.map((page) => page.id), ['p1', 'p2', 'p0']);
    expect(controller.page!.id, 'p0');
    expect(controller.page!.index, 2);
    expect(controller.pageIndex, 2);
    expect(controller.activeLayerId, 'p0-layer-b');
    expect(controller.selectedIds, {'text-0'});

    ctx.repository.failSave = true;
    expect(controller.reorderPage(2, 0), isTrue);
    expect(controller.pages.map((page) => page.id), ['p0', 'p1', 'p2']);
    expect(await controller.flush(), isFalse);
    expect(controller.saveStatus, SaveStatus.failed);
    expect(controller.hasUnsavedChanges, isTrue);
    expect(controller.page!.id, 'p0');
    ctx.repository.failSave = false;
    controller.retrySave();
    expect(controller.saveStatus, SaveStatus.saved);
    expect(ctx.repository.savedBatches.last.pageOrder, ['p0', 'p1', 'p2']);

    expect(controller.canReorderPage(0), isTrue);
    controller.dispose();
    expect(controller.canReorderPage(0), isFalse);
    expect(controller.reorderPage(0, 1), isFalse);
  });

  test('book reorder only moves note pages and preserves source order', () async {
    final pages = [
      _pageModel('source-0', 0, sourceIndex: 0),
      _pageModel('note-1', 1, note: true),
      _pageModel('source-1', 2, sourceIndex: 1),
    ];
    final ctx = _setup(kind: DocumentKind.book, pages: pages);
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    await controller.initialize();
    expect(controller.canReorderPage(0), isFalse);
    expect(controller.canReorderPage(1), isTrue);
    expect(controller.canReorderPage(2), isFalse);
    expect(controller.reorderPage(0, 2), isFalse);
    expect(controller.reorderPage(2, 0), isFalse);
    expect(controller.pages.map((page) => page.id), ['source-0', 'note-1', 'source-1']);

    expect(controller.reorderPage(1, 2), isTrue);
    expect(controller.pages.map((page) => page.id), ['source-0', 'source-1', 'note-1']);
    expect(controller.reorderPage(2, 0), isTrue);
    expect(controller.pages.map((page) => page.id), ['note-1', 'source-0', 'source-1']);
    expect(
      controller.pages.where((page) => !page.isNotePage).map((page) => page.id),
      ['source-0', 'source-1'],
    );
    expect(await controller.goToSourcePage(1), isTrue);
    expect(controller.page!.id, 'source-1');
    expect(controller.pageIndex, 2);
    expect(await controller.goToSourcePage(9), isFalse);
    expect(await controller.goToBookLink(const BookLink(
      rect: Rect.zero,
      uri: 'https://example.com',
      external: true,
    )), isFalse);
    expect(await controller.goToBookLink(const BookLink(
      rect: Rect.zero,
      pageIndex: 0,
    )), isTrue);
    expect(controller.page!.id, 'source-0');

    final infiniteCtx = _setup(
      kind: DocumentKind.infinite,
      pages: [_pageModel('inf-0', 0)],
    );
    addTearDown(infiniteCtx.controller.dispose);
    await infiniteCtx.controller.initialize();
    expect(infiniteCtx.controller.canReorderPage(0), isFalse);
    expect(infiniteCtx.controller.reorderPage(0, 1), isFalse);
  });

  test('reader mode defaults for books, resumes saved position with fallbacks and write failures do not block', () async {
    final pagedCtx = _setup(
      kind: DocumentKind.paged,
      pages: [_pageModel('p0', 0), _pageModel('p1', 1)],
    );
    addTearDown(pagedCtx.controller.dispose);
    await pagedCtx.controller.initialize();
    expect(pagedCtx.controller.readerMode, isFalse);
    expect(pagedCtx.controller.tool, EditorTool.pen);
    expect(
      pagedCtx.repository.settingReads.any((key) => key.startsWith('reading.')),
      isFalse,
    );

    final cases = <String, int>{
      '': 0,
      jsonEncode({'v': 1, 'pageId': 'source-2', 'pageIndex': 0}): 2,
      jsonEncode({'v': 1, 'pageId': 'missing', 'pageIndex': 1}): 1,
      jsonEncode({'v': 1, 'pageId': 'missing', 'pageIndex': 99}): 0,
      '{bad json': 0,
      jsonEncode({'v': 2, 'pageId': 'source-2', 'pageIndex': 2}): 0,
    };
    for (final entry in cases.entries) {
      final ctx = _setup(
        kind: DocumentKind.book,
        pages: _sourcePages(3),
        settings: entry.key.isEmpty
            ? null
            : {readingSettingKey('doc-1'): entry.key},
      );
      addTearDown(ctx.controller.dispose);
      await ctx.controller.initialize();
      expect(ctx.controller.readerMode, isTrue, reason: entry.key);
      expect(ctx.controller.tool, EditorTool.hand, reason: entry.key);
      expect(ctx.controller.pageIndex, entry.value, reason: entry.key);
      expect(
        ctx.repository.settingWrites.where((write) => write.key.startsWith('reading.')),
        isEmpty,
        reason: entry.key,
      );
    }

    // Writable navigation writes reading progress; storage failure is silent.
    final ctx = _setup(kind: DocumentKind.book, pages: _sourcePages(3));
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    await controller.initialize();
    await controller.goToPage(1);
    expect(controller.pageIndex, 1);
    final readingWrites = ctx.repository.settingWrites
        .where((write) => write.key == readingSettingKey('doc-1'))
        .toList();
    expect(readingWrites.length, 1);
    final saved = decodeReadingPosition(readingWrites.single.value);
    expect(saved?.pageId, 'source-1');
    expect(saved?.pageIndex, 1);

    ctx.repository.setSettingError = MeowoException('storage_failed', 'disk full');
    await controller.goToPage(2);
    expect(controller.pageIndex, 2);
    expect(controller.saveStatus, SaveStatus.saved);
    expect(controller.hasUnsavedChanges, isFalse);
    expect(controller.notice.value, isNull);
    ctx.repository.setSettingError = null;

    expect(controller.addPageAfterCurrent(), isTrue);
    expect(controller.pages[3].isNotePage, isTrue);
    final lastWrite = ctx.repository.settingWrites.last;
    expect(lastWrite.key, readingSettingKey('doc-1'));
    final notePosition = decodeReadingPosition(lastWrite.value);
    expect(notePosition?.pageId, controller.page!.id);
    expect(notePosition?.pageIndex, controller.pageIndex);

    controller.setReaderMode(false);
    expect(controller.readerMode, isFalse);
    controller.setReaderMode(true);
    expect(controller.readerMode, isTrue);
  });

  test('bookmarks load defensively, enforce caps/labels, rollback failures and prune on delete', () async {
    final pages = [for (var i = 0; i < 45; i++) _pageModel('p$i', i)];
    final corrupt = _setup(
      kind: DocumentKind.paged,
      pages: pages,
      settings: {bookmarksSettingKey('doc-1'): '{"v":1,"marks":[{"p":1'},
    );
    addTearDown(corrupt.controller.dispose);
    await corrupt.controller.initialize();
    expect(corrupt.controller.bookmarks, isEmpty);
    expect(corrupt.repository.settingWrites, isEmpty);

    final raw = jsonEncode({
      'v': 1,
      'marks': [
        {'p': 'p0', 'label': '  First  '},
        {'p': 'p0', 'label': 'duplicate'},
        {'p': 'missing', 'label': 'orphan'},
        {'p': 'p1', 'label': 'a' * 41},
        {'p': 'p2', 'label': 'Second'},
      ],
    });
    final ctx = _setup(
      kind: DocumentKind.paged,
      pages: pages,
      settings: {bookmarksSettingKey('doc-1'): raw},
    );
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    await controller.initialize();
    expect(controller.bookmarks, [
      const BookmarkEntry(pageId: 'p0', label: 'First'),
      const BookmarkEntry(pageId: 'p2', label: 'Second'),
    ]);
    expect(controller.isPageBookmarked('p0'), isTrue);
    expect(controller.isCurrentPageBookmarked, isTrue);
    expect(ctx.repository.settingWrites, isEmpty);

    expect(controller.toggleBookmark('p0'), isNull);
    expect(controller.isPageBookmarked('p0'), isFalse);
    expect(controller.toggleBookmark('p0'), isNull);

    expect(controller.setBookmarkLabel('p0', '  Read  '), isNull);
    expect(
      controller.bookmarks.firstWhere((entry) => entry.pageId == 'p0').label,
      'Read',
    );
    final writesBeforeInvalid = ctx.repository.settingWrites.length;
    expect(controller.setBookmarkLabel('p0', 'a' * 41), 'invalid_bookmark_label');
    expect(controller.setBookmarkLabel('p0', '😀' * 31), 'invalid_bookmark_label');
    expect(controller.setBookmarkLabel('p0', '字' * 41), 'invalid_bookmark_label');
    expect(ctx.repository.settingWrites.length, writesBeforeInvalid);
    expect(
      controller.bookmarks.firstWhere((entry) => entry.pageId == 'p0').label,
      'Read',
    );
    expect(controller.setBookmarkLabel('p0', '   '), isNull);
    expect(
      controller.bookmarks.firstWhere((entry) => entry.pageId == 'p0').label,
      '',
    );
    expect(controller.setBookmarkLabel('p0', '😀' * 30), isNull);
    expect(
      controller.bookmarks.firstWhere((entry) => entry.pageId == 'p0').label,
      '😀' * 30,
    );
    expect(controller.setBookmarkLabel('p0', '字' * 40), isNull);
    expect(
      controller.bookmarks.firstWhere((entry) => entry.pageId == 'p0').label,
      '字' * 40,
    );
    expect(controller.setBookmarkLabel('missing', 'x'), 'bookmark_not_found');
    expect(controller.toggleBookmark('nope'), 'page_not_found');

    // Storage failure leaves in-memory state untouched.
    ctx.repository.setSettingError = MeowoException('storage_failed', 'fail');
    expect(controller.removeBookmark('p0'), 'storage_failed');
    expect(controller.isPageBookmarked('p0'), isTrue);
    expect(controller.setBookmarkLabel('p0', 'new'), 'storage_failed');
    expect(
      controller.bookmarks.firstWhere((entry) => entry.pageId == 'p0').label,
      '字' * 40,
    );
    expect(controller.toggleBookmark('p0'), 'storage_failed');
    expect(controller.isPageBookmarked('p0'), isTrue);
    ctx.repository.setSettingError = Exception('unexpected');
    expect(controller.setBookmarkLabel('p0', 'new'), 'storage_failed');
    ctx.repository.setSettingError = null;

    expect(controller.removeBookmark('p0'), isNull);
    expect(controller.isPageBookmarked('p0'), isFalse);
    expect(controller.removeBookmark('p0'), isNull);

    // 40-bookmark cap.
    final capCtx = _setup(kind: DocumentKind.paged, pages: pages);
    addTearDown(capCtx.controller.dispose);
    await capCtx.controller.initialize();
    for (var i = 0; i < maxBookmarkCount; i++) {
      expect(capCtx.controller.toggleBookmark('p$i'), isNull);
    }
    expect(capCtx.controller.bookmarks.length, maxBookmarkCount);
    final writesAtCap = capCtx.repository.settingWrites.length;
    expect(capCtx.controller.toggleBookmark('p40'), 'bookmark_limit_reached');
    expect(capCtx.controller.bookmarks.length, maxBookmarkCount);
    expect(capCtx.repository.settingWrites.length, writesAtCap);

    // 4096-byte encoded cap (before hitting 40 entries).
    final byteCtx = _setup(kind: DocumentKind.paged, pages: pages);
    addTearDown(byteCtx.controller.dispose);
    await byteCtx.controller.initialize();
    String? byteError;
    for (var i = 0; i < 35; i++) {
      final added = byteCtx.controller.toggleBookmark('p$i');
      if (added != null) {
        byteError = added;
        break;
      }
      final labeled = byteCtx.controller.setBookmarkLabel('p$i', '😀' * 30);
      if (labeled != null) {
        byteError = labeled;
        // Failed label update must keep the existing label.
        expect(byteCtx.controller.bookmarks.firstWhere((b) => b.pageId == 'p$i').label, '');
        break;
      }
    }
    expect(byteError, 'bookmark_limit_reached');
    expect(byteCtx.controller.bookmarks.length, lessThan(maxBookmarkCount));
    final encoded = encodeBookmarks(byteCtx.controller.bookmarks);
    expect(encoded, isNotNull);

    // Prune orphan bookmarks when deleting a note page, best effort write.
    final bookPages = [
      _pageModel('source-0', 0, sourceIndex: 0),
      _pageModel('note-1', 1, note: true),
      _pageModel('source-1', 2, sourceIndex: 1),
    ];
    final bookCtx = _setup(
      kind: DocumentKind.book,
      pages: bookPages,
      settings: {
        bookmarksSettingKey('doc-1'): jsonEncode({
          'v': 1,
          'marks': [
            {'p': 'note-1', 'label': 'Note'},
            {'p': 'source-1', 'label': 'Keep'},
          ],
        }),
      },
    );
    addTearDown(bookCtx.controller.dispose);
    final book = bookCtx.controller;
    await book.initialize();
    await book.goToPage(1);
    expect(book.isCurrentPageBookmarked, isTrue);
    expect(book.deleteCurrentPage(), isTrue);
    expect(book.pages.map((page) => page.id), ['source-0', 'source-1']);
    expect(book.bookmarks.map((entry) => entry.pageId), ['source-1']);
    final bookmarkWrite = bookCtx.repository.settingWrites.lastWhere(
      (write) => write.key == bookmarksSettingKey('doc-1'),
    );
    expect(decodeBookmarks(bookmarkWrite.value).map((entry) => entry.pageId), ['source-1']);
    // Write failure during cleanup does not break page deletion.
    final failPages = [
      _pageModel('source-0', 0, sourceIndex: 0),
      _pageModel('note-1', 1, note: true),
      _pageModel('source-1', 2, sourceIndex: 1),
    ];
    final failCtx = _setup(
      kind: DocumentKind.book,
      pages: failPages,
      settings: {
        bookmarksSettingKey('doc-1'): jsonEncode({
          'v': 1,
          'marks': [
            {'p': 'note-1', 'label': 'Note'},
          ],
        }),
      },
    );
    addTearDown(failCtx.controller.dispose);
    await failCtx.controller.initialize();
    await failCtx.controller.goToPage(1);
    failCtx.repository.setSettingError = MeowoException('storage_failed', 'no');
    expect(failCtx.controller.deleteCurrentPage(), isTrue);
    expect(failCtx.controller.pageIndex, 1);
    expect(failCtx.controller.bookmarks, isEmpty);
    expect(failCtx.controller.hasUnsavedChanges, isTrue);
    failCtx.repository.setSettingError = null;

    // reloadBookmarks refreshes from storage and prunes/dedupes.
    ctx.repository.settings[bookmarksSettingKey('doc-1')] = raw;
    await controller.reloadBookmarks();
    expect(controller.bookmarks.map((entry) => entry.pageId), ['p0', 'p2']);

    // Read-only loads bookmarks but rejects mutations.
    final roCtx = _setup(
      kind: DocumentKind.paged,
      pages: pages,
      readOnly: true,
      settings: {bookmarksSettingKey('doc-1'): raw},
    );
    addTearDown(roCtx.controller.dispose);
    await roCtx.controller.initialize();
    expect(roCtx.controller.bookmarks.map((entry) => entry.pageId), ['p0', 'p2']);
    expect(roCtx.controller.toggleBookmark('p3'), 'workspace_read_only');
    expect(roCtx.controller.setBookmarkLabel('p0', 'x'), 'workspace_read_only');
    expect(roCtx.controller.removeBookmark('p0'), 'workspace_read_only');
    expect(roCtx.controller.bookmarks.length, 2);
    expect(roCtx.repository.settingWrites, isEmpty);
  });

  test('note pages skip source text data and dispose ignores late page data', () async {
    final pages = [
      _pageModel('source-0', 0, sourceIndex: 0),
      _pageModel('note-1', 1, note: true),
    ];
    final ctx = _setup(kind: DocumentKind.book, pages: pages);
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    ctx.repository.readerDataHandler = (requested) async => BookPageReaderBatch(
      pages: [
        for (final index in requested)
          BookPageReaderData(
            index: index,
            width: 300,
            height: 400,
            lines: [_line('Source $index')],
          ),
      ],
    );
    await controller.initialize();
    await controller.loadCurrentPageReaderData();
    expect(controller.currentSourceIndex, 0);
    expect(controller.currentTextLines.single.text, 'Source 0');
    final requests = ctx.repository.readerDataRequests.length;
    await controller.goToPage(1);
    expect(controller.currentSourceIndex, isNull);
    expect(controller.currentTextLines, isEmpty);
    expect(controller.currentBookLinks, isEmpty);
    expect(controller.textLayerLoading, isFalse);
    expect(ctx.repository.readerDataRequests.length, requests);

    final pendingCtx = _setup(kind: DocumentKind.book, pages: _sourcePages(2));
    final pending = pendingCtx.controller;
    final completer = Completer<BookPageReaderBatch>();
    pendingCtx.repository.readerDataHandler = (_) => completer.future;
    await pending.initialize();
    expect(pending.textLayerLoading, isTrue);
    var notifications = 0;
    pending.addListener(() => notifications++);
    pending.dispose();
    completer.complete(
      BookPageReaderBatch(
        pages: [
          BookPageReaderData(index: 0, width: 300, height: 400, lines: [_line('Late')]),
        ],
      ),
    );
    await _pump();
    expect(notifications, 0);
  });

  test('full reader cache keeps current page during neighbor prefetch and retries after invalidation', () async {
    final ctx = _setup(kind: DocumentKind.book, pages: _sourcePages(14));
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    ctx.repository.readerDataHandler = (requested) async {
      return BookPageReaderBatch(
        pages: [
          for (final index in requested)
            BookPageReaderData(
              index: index,
              width: 300,
              height: 400,
              lines: [_line('Page $index')],
              links: index == 1
                  ? const [BookLink(rect: Rect.fromLTRB(0, 0, 10, 10), pageIndex: 0)]
                  : const [],
            ),
        ],
      );
    };
    await controller.initialize();
    await controller.loadCurrentPageReaderData();
    await _pump();
    for (var i = 1; i <= 11; i++) {
      await controller.goToPage(i);
      await _pump();
    }
    expect(controller.pageIndex, 11);
    expect(ctx.repository.readerDataRequests, isNotEmpty);

    // Page 1 is the LRU-oldest cached entry; neighbor 0 is missing.
    await controller.goToPage(1);
    expect(controller.pageIndex, 1);
    expect(controller.textLayerLoading, isFalse);
    expect(controller.currentTextLines.map((line) => line.text), ['Page 1']);
    expect(controller.currentBookLinks, isNotEmpty);
    await _pump();
    expect(controller.currentTextLines.map((line) => line.text), ['Page 1']);
    expect(controller.currentBookLinks, isNotEmpty);
    await controller.loadCurrentPageReaderData();
    expect(controller.currentTextLines.map((line) => line.text), ['Page 1']);

    // Invalidate the cache through reader info, then retry when available again.
    ctx.repository.readerInfoHandler = () async => BookReaderInfo(
      available: false,
      reason: 'source_unavailable',
      pageCount: 14,
    );
    await controller.loadReaderInfo(refresh: true);
    expect(controller.currentTextLines, isEmpty);
    final requestsBeforeRetry = ctx.repository.readerDataRequests.length;
    ctx.repository.readerInfoHandler = () async => BookReaderInfo(
      available: true,
      pageCount: 14,
    );
    await controller.loadReaderInfo(refresh: true);
    await _pump();
    expect(ctx.repository.readerDataRequests.length, greaterThan(requestsBeforeRetry));
    expect(controller.currentTextLines.map((line) => line.text), ['Page 1']);
  });

  test('vector_unavailable during neighbor prefetch clears cache and selection and notifies', () async {
    final ctx = _setup(kind: DocumentKind.book, pages: _sourcePages(4));
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    final neighborCompleter = Completer<BookPageReaderBatch>();
    var call = 0;
    ctx.repository.readerDataHandler = (requested) {
      call++;
      if (call == 1) {
        return Future.value(
          BookPageReaderBatch(
            pages: [
              for (final index in requested)
                BookPageReaderData(
                  index: index,
                  width: 300,
                  height: 400,
                  lines: [_line('Page $index')],
                  links: index == 1
                      ? const [BookLink(rect: Rect.fromLTRB(0, 0, 10, 10), pageIndex: 0)]
                      : const [],
                ),
            ],
          ),
        );
      }
      return neighborCompleter.future;
    };
    await controller.initialize();
    await controller.loadCurrentPageReaderData();
    await _pump();
    await controller.goToPage(1);
    expect(controller.textLayerLoading, isFalse);
    controller.setTool(EditorTool.textSelect);
    final line = controller.currentTextLines.single;
    expect(controller.beginTextSelection(line.chars.first.quad.center), isTrue);
    expect(controller.hasTextSelection, isTrue);

    var notifications = 0;
    controller.addListener(() => notifications++);
    neighborCompleter.completeError(MeowoException('vector_unavailable', 'no'));
    await _pump();
    expect(notifications, greaterThan(0));
    expect(controller.hasTextSelection, isFalse);
    expect(controller.currentTextLines, isEmpty);
    expect(controller.currentBookLinks, isEmpty);
    expect(controller.textLayerLoading, isFalse);

    final requestCount = ctx.repository.readerDataRequests.length;
    await controller.goToPage(2);
    await controller.loadCurrentPageReaderData();
    expect(ctx.repository.readerDataRequests.length, requestCount);
  });

  test('live erase then structural operations keeps summaries, models and batches consistent', () async {
    // Reorder.
    var harness = await _liveEraseSetup();
    addTearDown(harness.controller.dispose);
    var controller = harness.controller;
    var repo = harness.repository;
    expect(controller.reorderPage(0, 1), isTrue);
    expect(controller.pages.map((page) => page.id), ['p1', 'p0']);
    expect(controller.page!.id, 'p0');
    expect(controller.pageIndex, 1);
    expect(controller.pages[1].annotationCount, 1);
    expect(controller.page!.annotationCount, 1);
    expect(controller.page!.layers.first.elements.map((element) => element.id), ['s2']);
    expect(await controller.flush(), isTrue);
    final reorderBatch = repo.savedBatches.single;
    expect(reorderBatch.pageOrder, ['p1', 'p0']);
    expect(reorderBatch.deleteElements, contains('s1'));
    expect(reorderBatch.elementOrder['p0-layer'], ['s2']);
    controller.undo();
    expect(controller.pages.map((page) => page.id), ['p0', 'p1']);
    expect(controller.page!.id, 'p0');
    expect(controller.pageIndex, 0);
    expect(controller.pages[0].annotationCount, 1);
    expect(controller.page!.annotationCount, 1);
    controller.undo();
    expect(controller.pages[0].annotationCount, 2);
    expect(controller.page!.annotationCount, 2);
    expect(controller.page!.layers.first.elements, hasLength(2));

    // Add page.
    harness = await _liveEraseSetup();
    addTearDown(harness.controller.dispose);
    controller = harness.controller;
    repo = harness.repository;
    expect(controller.addPageAfterCurrent(), isTrue);
    expect(controller.pages.map((page) => page.id).first, 'p0');
    final addedPageId = controller.pages[1].id;
    expect(controller.pages[0].annotationCount, 1);
    expect(controller.pages[1].annotationCount, 0);
    controller.undo();
    expect(controller.pages.map((page) => page.id), ['p0', 'p1']);
    expect(controller.page!.id, 'p0');
    expect(controller.pages[0].annotationCount, 1);
    expect(controller.page!.annotationCount, 1);
    controller.undo();
    expect(controller.pages[0].annotationCount, 2);
    expect(controller.page!.annotationCount, 2);
    expect(await controller.flush(), isTrue);
    final addUndoBatch = repo.savedBatches.last;
    expect(addUndoBatch.deletePages, contains(addedPageId));
    expect(addUndoBatch.upsertElements.keys, contains('s1'));
    expect(addUndoBatch.elementOrder.values.single, ['s1', 's2']);
    expect(addUndoBatch.pageOrder, ['p0', 'p1']);

    // Duplicate page.
    harness = await _liveEraseSetup();
    addTearDown(harness.controller.dispose);
    controller = harness.controller;
    expect(controller.duplicateCurrentPage(), isTrue);
    expect(controller.pages, hasLength(3));
    expect(controller.pages[0].annotationCount, 1);
    expect(controller.pages[1].annotationCount, 1);
    expect(controller.page!.layers.first.elements.single.id, isNot('s2'));
    controller.undo();
    expect(controller.pages, hasLength(2));
    expect(controller.page!.id, 'p0');
    expect(controller.pages[0].annotationCount, 1);
    controller.undo();
    expect(controller.pages[0].annotationCount, 2);
    expect(controller.page!.annotationCount, 2);

    // Delete page.
    harness = await _liveEraseSetup();
    addTearDown(harness.controller.dispose);
    controller = harness.controller;
    expect(controller.deleteCurrentPage(), isTrue);
    expect(controller.pages.map((page) => page.id), ['p1']);
    controller.undo();
    expect(controller.pages.map((page) => page.id), ['p0', 'p1']);
    expect(controller.page!.id, 'p0');
    expect(controller.pages[0].annotationCount, 1);
    expect(controller.page!.annotationCount, 1);
    expect(controller.page!.layers.first.elements.map((element) => element.id), ['s2']);
    controller.undo();
    expect(controller.pages[0].annotationCount, 2);
    expect(controller.page!.layers.first.elements, hasLength(2));
  });

  test('live erase updates summary counts across many elements and page switches', () async {
    final texts = [
      for (var i = 0; i < 400; i++)
        TextElement(
          id: 't$i',
          x: (i % 50) * 5,
          y: 200,
          w: 10,
          h: 10,
          markdown: 'x',
        ),
    ];
    final ctx = _setup(
      kind: DocumentKind.paged,
      pages: [
        _pageModel(
          'p0',
          0,
          elements: [...texts, _stroke('s1'), _stroke('s2', y: 50)],
        ),
        _pageModel('p1', 1),
      ],
    );
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    await controller.initialize();
    expect(controller.currentSummary.annotationCount, 402);
    controller.setTool(EditorTool.eraser);
    controller.setEraserMode(EraserMode.stroke);
    controller.eraseBegin();
    controller.eraseAt(const Offset(50, 0));
    expect(controller.currentSummary.annotationCount, 401);
    controller.eraseAt(const Offset(50, 50));
    expect(controller.currentSummary.annotationCount, 400);
    controller.eraseEnd();
    expect(controller.currentSummary.annotationCount, 400);
    expect(controller.page!.annotationCount, 400);
    expect(await controller.flush(), isTrue);
    expect(ctx.repository.savedBatches.last.deleteElements, containsAll(['s1', 's2']));
    await controller.goToPage(1);
    expect(controller.pageIndex, 1);
    await controller.goToPage(0);
    expect(controller.pages[0].annotationCount, 400);
    expect(controller.page!.annotationCount, 400);
  });

  test('deleting a bookmarked note page and undoing restores the bookmark', () async {
    final pages = [
      _pageModel('source-0', 0, sourceIndex: 0),
      _pageModel('note-1', 1, note: true),
      _pageModel('source-1', 2, sourceIndex: 1),
    ];
    final settings = {
      bookmarksSettingKey('doc-1'): jsonEncode({
        'v': 1,
        'marks': [
          {'p': 'note-1', 'label': 'Note'},
          {'p': 'source-1', 'label': 'Keep'},
        ],
      }),
    };
    final ctx = _setup(
      kind: DocumentKind.book,
      pages: pages,
      settings: {...settings},
    );
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    await controller.initialize();
    await controller.goToPage(1);
    expect(controller.bookmarks.map((entry) => entry.pageId), ['note-1', 'source-1']);
    expect(controller.deleteCurrentPage(), isTrue);
    expect(controller.pages.map((page) => page.id), ['source-0', 'source-1']);
    expect(controller.bookmarks.map((entry) => entry.pageId), ['source-1']);
    expect(
      decodeBookmarks(ctx.repository.settings[bookmarksSettingKey('doc-1')])
          .map((entry) => entry.pageId),
      ['source-1'],
    );

    controller.undo();
    expect(controller.pages.map((page) => page.id), ['source-0', 'note-1', 'source-1']);
    expect(controller.bookmarks.map((entry) => entry.pageId), ['note-1', 'source-1']);
    expect(controller.bookmarks.first.label, 'Note');
    expect(
      decodeBookmarks(ctx.repository.settings[bookmarksSettingKey('doc-1')])
          .map((entry) => entry.pageId),
      ['note-1', 'source-1'],
    );

    controller.redo();
    expect(controller.pages.map((page) => page.id), ['source-0', 'source-1']);
    expect(controller.bookmarks.map((entry) => entry.pageId), ['source-1']);
    expect(
      decodeBookmarks(ctx.repository.settings[bookmarksSettingKey('doc-1')])
          .map((entry) => entry.pageId),
      ['source-1'],
    );
    controller.undo();
    expect(controller.bookmarks.map((entry) => entry.pageId), ['note-1', 'source-1']);
    expect(
      decodeBookmarks(ctx.repository.settings[bookmarksSettingKey('doc-1')])
          .map((entry) => entry.pageId),
      ['note-1', 'source-1'],
    );

    // Restore write failure still restores memory and does not break undo.
    final failCtx = _setup(
      kind: DocumentKind.book,
      pages: pages,
      settings: {...settings},
    );
    addTearDown(failCtx.controller.dispose);
    await failCtx.controller.initialize();
    await failCtx.controller.goToPage(1);
    expect(failCtx.controller.deleteCurrentPage(), isTrue);
    failCtx.repository.setSettingError = MeowoException('storage_failed', 'no');
    failCtx.controller.undo();
    expect(failCtx.controller.pages.map((page) => page.id), ['source-0', 'note-1', 'source-1']);
    expect(failCtx.controller.bookmarks.map((entry) => entry.pageId), ['note-1', 'source-1']);
    expect(
      decodeBookmarks(failCtx.repository.settings[bookmarksSettingKey('doc-1')])
          .map((entry) => entry.pageId),
      ['source-1'],
    );
  });

  test('reorder with unflushed edits merges tasks and undo/redo stay consistent', () async {
    final ctx = _setup(
      kind: DocumentKind.paged,
      pages: [
        _pageModel('p0', 0),
        _pageModel('p1', 1),
        _pageModel('p2', 2),
      ],
    );
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    await controller.initialize();
    controller.addStroke(
      const [Offset(0, 0), Offset(10, 10)],
      const [1, 1],
      false,
    );
    final strokeId = controller.page!.layers.first.elements.single.id;
    expect(controller.pages[0].annotationCount, 1);
    expect(controller.reorderPage(0, 2), isTrue);
    expect(controller.pages.map((page) => page.id), ['p1', 'p2', 'p0']);
    expect(controller.page!.id, 'p0');
    expect(controller.pageIndex, 2);
    expect(controller.pages[2].annotationCount, 1);
    expect(await controller.flush(), isTrue);
    final batch = ctx.repository.savedBatches.single;
    expect(batch.pageOrder, ['p1', 'p2', 'p0']);
    expect(batch.upsertElements.keys, [strokeId]);

    controller.undo();
    expect(controller.pages.map((page) => page.id), ['p0', 'p1', 'p2']);
    expect(controller.page!.id, 'p0');
    expect(controller.pageIndex, 0);
    expect(controller.pages[0].annotationCount, 1);
    controller.undo();
    expect(controller.pages[0].annotationCount, 0);
    expect(controller.page!.layers.first.elements, isEmpty);
    expect(await controller.flush(), isTrue);
    final undoBatch = ctx.repository.savedBatches.last;
    expect(undoBatch.pageOrder, ['p0', 'p1', 'p2']);
    expect(undoBatch.deleteElements, contains(strokeId));
  });

  test('reorder undo after a failed save preserves pending and saves corrected order', () async {
    final ctx = _setup(
      kind: DocumentKind.paged,
      pages: [
        _pageModel('p0', 0),
        _pageModel('p1', 1),
        _pageModel('p2', 2),
      ],
    );
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    await controller.initialize();
    expect(controller.reorderPage(0, 2), isTrue);
    ctx.repository.failSave = true;
    expect(await controller.flush(), isFalse);
    expect(controller.saveStatus, SaveStatus.failed);
    expect(controller.hasUnsavedChanges, isTrue);
    controller.undo();
    expect(controller.pages.map((page) => page.id), ['p0', 'p1', 'p2']);
    expect(controller.page!.id, 'p0');
    expect(controller.pageIndex, 0);
    expect(controller.hasUnsavedChanges, isTrue);
    expect(await controller.flush(), isFalse);
    expect(controller.hasUnsavedChanges, isTrue);
    expect(controller.saveStatus, SaveStatus.failed);
    ctx.repository.failSave = false;
    expect(await controller.flush(), isTrue);
    expect(controller.hasUnsavedChanges, isFalse);
    expect(controller.saveStatus, SaveStatus.saved);
    expect(ctx.repository.savedBatches.last.pageOrder, ['p0', 'p1', 'p2']);
  });

  test('read-only and disposed controllers reject page reorder', () async {
    final ctx = _setup(
      kind: DocumentKind.paged,
      pages: [_pageModel('p0', 0), _pageModel('p1', 1)],
      readOnly: true,
    );
    final controller = ctx.controller;
    await controller.initialize();
    expect(controller.canReorderPage(0), isFalse);
    expect(controller.canReorderPage(1), isFalse);
    expect(controller.reorderPage(0, 1), isFalse);
    expect(controller.notice.value, 'workspace_read_only');
    expect(controller.pages.map((page) => page.id), ['p0', 'p1']);
    expect(ctx.repository.settingWrites, isEmpty);
    controller.dispose();
    expect(controller.canReorderPage(0), isFalse);
    expect(controller.reorderPage(0, 1), isFalse);
  });

  test('source page and link navigation return false on save failure without corrupting state', () async {
    final ctx = _setup(
      kind: DocumentKind.book,
      pages: _sourcePages(2),
    );
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    await controller.initialize();
    controller.addStroke(
      const [Offset(0, 0), Offset(10, 10)],
      const [1, 1],
      false,
    );
    final activeLayer = controller.activeLayerId;
    ctx.repository.failSave = true;
    expect(await controller.goToSourcePage(1), isFalse);
    expect(controller.pageIndex, 0);
    expect(controller.page!.id, 'source-0');
    expect(controller.activeLayerId, activeLayer);
    expect(controller.saveStatus, SaveStatus.failed);
    expect(controller.hasUnsavedChanges, isTrue);
    expect(
      await controller.goToBookLink(
        const BookLink(rect: Rect.zero, pageIndex: 1),
      ),
      isFalse,
    );
    expect(controller.pageIndex, 0);
    expect(controller.page!.id, 'source-0');
    expect(controller.hasUnsavedChanges, isTrue);
    expect(
      await controller.goToBookLink(
        const BookLink(
          rect: Rect.zero,
          uri: 'https://example.com',
          external: true,
        ),
      ),
      isFalse,
    );
    expect(controller.pageIndex, 0);
    expect(await controller.goToSourcePage(99), isFalse);
    expect(controller.pageIndex, 0);

    ctx.repository.failSave = false;
    expect(await controller.flush(), isTrue);
    expect(
      await controller.goToBookLink(
        const BookLink(rect: Rect.zero, pageIndex: 1),
      ),
      isTrue,
    );
    expect(controller.pageIndex, 1);
    expect(controller.page!.id, 'source-1');
  });

  test('reader info refresh ignores older in-flight completions and errors', () async {
    final ctx = _setup(kind: DocumentKind.book, pages: _sourcePages(1));
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    await controller.initialize();
    final first = Completer<BookReaderInfo>();
    final second = Completer<BookReaderInfo>();
    var calls = 0;
    ctx.repository.readerInfoHandler = () {
      calls++;
      return calls == 1 ? first.future : second.future;
    };
    final f1 = controller.loadReaderInfo();
    expect(ctx.repository.readerInfoCalls, 1);
    expect(controller.readerInfoLoading, isTrue);
    final f2 = controller.loadReaderInfo(refresh: true);
    expect(ctx.repository.readerInfoCalls, 2);
    expect(controller.readerInfoLoading, isTrue);
    first.complete(
      BookReaderInfo(available: true, pageCount: 1, reason: 'old'),
    );
    expect(await f1, isNull);
    await _pump();
    expect(controller.readerInfo, isNull);
    expect(controller.readerInfoLoading, isTrue);
    expect(controller.readerInfoError, isNull);
    second.complete(
      BookReaderInfo(available: true, pageCount: 1, reason: 'new'),
    );
    final secondResult = await f2;
    expect(secondResult?.reason, 'new');
    expect(controller.readerInfo?.reason, 'new');
    expect(controller.readerInfoLoading, isFalse);

    final third = Completer<BookReaderInfo>();
    final fourth = Completer<BookReaderInfo>();
    var raceCalls = 0;
    ctx.repository.readerInfoHandler = () {
      raceCalls++;
      return raceCalls == 1 ? third.future : fourth.future;
    };
    final f3 = controller.loadReaderInfo(refresh: true);
    final f4 = controller.loadReaderInfo(refresh: true);
    third.completeError(MeowoException('source_open_failed', 'old fail'));
    expect(await f3, isNull);
    await _pump();
    expect(controller.readerInfoError, isNull);
    expect(controller.readerInfoLoading, isTrue);
    expect(controller.readerInfo?.reason, 'new');
    fourth.complete(
      BookReaderInfo(available: true, pageCount: 1, reason: 'newer'),
    );
    final fourthResult = await f4;
    expect(fourthResult?.reason, 'newer');
    expect(controller.readerInfo?.reason, 'newer');
    expect(controller.readerInfoLoading, isFalse);
  });

  test('page summary annotationCount stays in sync with live element edits and undo', () async {
    final ctx = _setup(
      kind: DocumentKind.paged,
      pages: [_pageModel('p0', 0)],
    );
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    await controller.initialize();
    expect(controller.pages.single.annotationCount, 0);
    controller.addStroke(
      const [Offset(0, 0), Offset(10, 10)],
      const [1, 1],
      false,
    );
    expect(controller.pages.single.annotationCount, 1);
    controller.undo();
    expect(controller.pages.single.annotationCount, 0);
    controller.redo();
    expect(controller.pages.single.annotationCount, 1);
    expect(controller.page!.summary.annotationCount, 1);
  });

  test('reader layout defaults, loads, persists best effort, ignores read-only writes and non-books', () async {
    for (final raw in ['corrupt', 'paged ', 'SCROLL', '']) {
      final ctx = _setup(
        kind: DocumentKind.book,
        pages: _sourcePages(2),
        settings: {readerLayoutSettingKey: raw},
      );
      addTearDown(ctx.controller.dispose);
      await ctx.controller.initialize();
      expect(ctx.controller.readerLayout, ReaderLayout.paged, reason: raw);
      expect(
        ctx.repository.settingReads,
        contains(readerLayoutSettingKey),
      );
    }

    final savedCtx = _setup(
      kind: DocumentKind.book,
      pages: _sourcePages(2),
      settings: {readerLayoutSettingKey: 'scroll'},
    );
    addTearDown(savedCtx.controller.dispose);
    await savedCtx.controller.initialize();
    expect(savedCtx.controller.readerLayout, ReaderLayout.scroll);
    expect(savedCtx.controller.readerMode, isTrue);
    expect(savedCtx.controller.tool, EditorTool.hand);

    final writable = _setup(kind: DocumentKind.book, pages: _sourcePages(2));
    addTearDown(writable.controller.dispose);
    await writable.controller.initialize();
    expect(writable.controller.readerLayout, ReaderLayout.paged);
    writable.controller.setReaderLayout(ReaderLayout.scroll);
    expect(writable.controller.readerLayout, ReaderLayout.scroll);
    expect(
      writable.repository.settingWrites.last,
      (key: readerLayoutSettingKey, value: 'scroll'),
    );
    writable.repository.setSettingError = MeowoException('storage_failed', 'disk');
    writable.controller.setReaderLayout(ReaderLayout.paged);
    expect(writable.controller.readerLayout, ReaderLayout.paged);
    expect(writable.repository.settingWrites.last, (
      key: readerLayoutSettingKey,
      value: 'paged',
    ));
    writable.repository.setSettingError = null;

    final readOnly = _setup(
      kind: DocumentKind.book,
      pages: _sourcePages(2),
      readOnly: true,
    );
    addTearDown(readOnly.controller.dispose);
    await readOnly.controller.initialize();
    readOnly.controller.setReaderLayout(ReaderLayout.scroll);
    expect(readOnly.controller.readerLayout, ReaderLayout.scroll);
    readOnly.controller.setReaderLayout(ReaderLayout.paged);
    expect(readOnly.controller.readerLayout, ReaderLayout.paged);
    expect(readOnly.repository.settingWrites, isEmpty);

    final paged = _setup(
      kind: DocumentKind.paged,
      pages: [_pageModel('p0', 0)],
    );
    addTearDown(paged.controller.dispose);
    await paged.controller.initialize();
    paged.controller.setReaderLayout(ReaderLayout.scroll);
    expect(paged.controller.readerLayout, ReaderLayout.paged);
    expect(paged.repository.settingWrites, isEmpty);
  });

  test('reader layout switch preserves pending/history, clears scroll-incompatible state and blocks failed saves', () async {
    final line = _line('Selectable');
    final ctx = _setup(kind: DocumentKind.book, pages: _sourcePages(2));
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    ctx.repository.readerDataHandler = (requested) async => BookPageReaderBatch(
      pages: [
        for (final index in requested)
          BookPageReaderData(
            index: index,
            width: 300,
            height: 400,
            lines: index == 0 ? [line] : const [],
          ),
      ],
    );
    await controller.initialize();
    await controller.loadCurrentPageReaderData();
    await _pump();
    controller.setTool(EditorTool.textSelect);
    expect(controller.beginTextSelection(_charCenter(line, 0)), isTrue);
    expect(controller.hasTextSelection, isTrue);

    // A pending edit/history entry must survive layout switching untouched;
    // entering scroll is rejected until the caller flushes the batch.
    controller.addStroke(
      const [Offset(5, 5), Offset(20, 20)],
      const [1, 1],
      false,
    );
    controller.setTool(EditorTool.select);
    controller.selectAll();
    expect(controller.hasSelection, isTrue);
    expect(controller.hasUnsavedChanges, isTrue);
    expect(controller.canUndo, isTrue);

    controller.setReaderLayout(ReaderLayout.scroll);
    expect(controller.readerLayout, ReaderLayout.paged);
    expect(controller.tool, EditorTool.select);
    expect(controller.hasTextSelection, isFalse);
    expect(controller.hasSelection, isTrue);
    expect(controller.hasUnsavedChanges, isTrue);
    expect(controller.canUndo, isTrue);
    expect(ctx.repository.savedBatches, isEmpty);

    expect(await controller.flush(), isTrue);
    expect(ctx.repository.savedBatches, hasLength(1));
    expect(controller.hasUnsavedChanges, isFalse);

    controller.setReaderLayout(ReaderLayout.scroll);
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(controller.tool, EditorTool.hand);
    expect(controller.hasTextSelection, isFalse);
    expect(controller.hasSelection, isFalse);
    expect(controller.hasUnsavedChanges, isFalse);
    expect(controller.canUndo, isTrue);
    expect(ctx.repository.savedBatches, hasLength(1));

    controller.setReaderLayout(ReaderLayout.paged);
    expect(controller.readerLayout, ReaderLayout.paged);
    expect(ctx.repository.savedBatches, hasLength(1));

    // Selecting text from scroll stays in scroll without writing the layout.
    controller.setReaderLayout(ReaderLayout.scroll);
    final layoutWritesBeforeSelect = ctx.repository.settingWrites.length;
    controller.setTool(EditorTool.textSelect);
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(controller.tool, EditorTool.textSelect);
    expect(ctx.repository.settingWrites.length, layoutWritesBeforeSelect);

    // Save failures block entering scroll until the batch commits.
    controller.setReaderLayout(ReaderLayout.paged);
    controller.setTool(EditorTool.hand);
    controller.addStroke(
      const [Offset(1, 1), Offset(12, 12)],
      const [1, 1],
      false,
    );
    ctx.repository.failSave = true;
    expect(await controller.flush(), isFalse);
    expect(controller.saveStatus, SaveStatus.failed);
    final pendingCount = controller.hasUnsavedChanges;
    expect(pendingCount, isTrue);
    controller.setReaderLayout(ReaderLayout.scroll);
    expect(controller.readerLayout, ReaderLayout.paged);
    expect(controller.hasUnsavedChanges, isTrue);
    ctx.repository.failSave = false;
    controller.retrySave();
    expect(controller.saveStatus, SaveStatus.saved);
    controller.setReaderLayout(ReaderLayout.scroll);
    expect(controller.readerLayout, ReaderLayout.scroll);
  });

  test('scroll text select stays in scroll, supports selection handles and clears on state changes', () async {
    final line1 = _line('Hello', top: 10);
    final line2 = _line('World', top: 30);
    final page2Line = _line('Second', top: 12);
    final ctx = _setup(
      kind: DocumentKind.book,
      pages: [
        _pageModel('source-0', 0, sourceIndex: 0),
        _pageModel('source-1', 1, sourceIndex: 1),
      ],
    );
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    ctx.repository.readerDataHandler = (requested) async => BookPageReaderBatch(
      pages: [
        for (final index in requested)
          BookPageReaderData(
            index: index,
            width: 300,
            height: 400,
            lines: index == 0 ? [line1, line2] : [page2Line],
          ),
      ],
    );
    await controller.initialize();
    await controller.loadCurrentPageReaderData();
    await _pump();
    controller.setReaderLayout(ReaderLayout.scroll);
    final writesBeforeSelect = ctx.repository.settingWrites.length;
    final batchesBeforeSelect = ctx.repository.savedBatches.length;
    controller.setTool(EditorTool.textSelect);
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(controller.tool, EditorTool.textSelect);
    expect(ctx.repository.settingWrites.length, writesBeforeSelect);

    // Non-scroll tools (shape/select) stay rejected in continuous scroll,
    // while writable ink tools (pen/highlighter/eraser) are supported.
    controller.setTool(EditorTool.shape);
    expect(controller.tool, EditorTool.textSelect);
    expect(controller.readerLayout, ReaderLayout.scroll);
    controller.setTool(EditorTool.pen);
    expect(controller.tool, EditorTool.pen);
    controller.setTool(EditorTool.textSelect);
    expect(controller.tool, EditorTool.textSelect);

    expect(controller.beginTextSelection(_charCenter(line1, 1)), isTrue);
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText, 'e');
    expect(controller.selectionAnchor, isNotNull);
    expect(controller.selectionFocus, isNotNull);
    expect(controller.extendTextSelection(_charCenter(line2, 1)), isTrue);
    expect(controller.selectedText, 'ello\nWo');
    expect(controller.selectedTextQuads.length, 6);

    // Reverse drag produces the same reading order.
    expect(controller.beginTextSelection(_charCenter(line2, 1)), isTrue);
    expect(controller.extendTextSelection(_charCenter(line1, 1)), isTrue);
    expect(controller.selectedText, 'ello\nWo');
    expect(controller.selectedTextQuads.length, 6);

    expect(controller.selectWordAt(_charCenter(line1, 1)), isTrue);
    expect(controller.selectedText, 'Hello');
    expect(controller.selectionStart, isNotNull);
    expect(controller.selectionEnd, isNotNull);
    expect(
      controller.setSelectionHandle(
        start: true,
        pagePoint: _charCenter(line1, 0),
      ),
      isTrue,
    );
    expect(
      controller.setSelectionHandle(
        start: false,
        pagePoint: _charCenter(line1, 1),
      ),
      isTrue,
    );
    expect(controller.selectedText, 'He');

    expect(ctx.repository.savedBatches.length, batchesBeforeSelect);
    expect(ctx.repository.settingWrites.length, writesBeforeSelect);
    expect(controller.hasUnsavedChanges, isFalse);
    expect(controller.canUndo, isFalse);
    expect(controller.canRedo, isFalse);

    controller.setTool(EditorTool.hand);
    expect(controller.hasTextSelection, isFalse);
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(controller.tool, EditorTool.hand);
    expect(ctx.repository.settingWrites.length, writesBeforeSelect);

    // Page navigation clears the selection while staying in scroll.
    controller.setTool(EditorTool.textSelect);
    expect(controller.beginTextSelection(_charCenter(line1, 0)), isTrue);
    await controller.goToPage(1);
    expect(controller.pageIndex, 1);
    expect(controller.hasTextSelection, isFalse);
    expect(controller.readerLayout, ReaderLayout.scroll);

    await controller.goToPage(0);
    controller.setTool(EditorTool.textSelect);
    expect(controller.beginTextSelection(_charCenter(line1, 0)), isTrue);
    expect(controller.hasTextSelection, isTrue);

    // Switching layouts clears the selection in both directions.
    controller.setReaderLayout(ReaderLayout.paged);
    expect(controller.readerLayout, ReaderLayout.paged);
    expect(controller.hasTextSelection, isFalse);
    expect(controller.beginTextSelection(_charCenter(line1, 0)), isTrue);
    expect(controller.hasTextSelection, isTrue);
    controller.setReaderLayout(ReaderLayout.scroll);
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(controller.tool, EditorTool.hand);
    expect(controller.hasTextSelection, isFalse);
  });

  test('scroll text selection is read-only safe and writes nothing', () async {
    final line = _line('Readonly');
    final ctx = _setup(
      kind: DocumentKind.book,
      pages: _sourcePages(2),
      readOnly: true,
      settings: {readerLayoutSettingKey: 'scroll'},
    );
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    ctx.repository.readerDataHandler = (requested) async => BookPageReaderBatch(
      pages: [
        for (final index in requested)
          BookPageReaderData(
            index: index,
            width: 300,
            height: 400,
            lines: index == 0 ? [line] : const [],
          ),
      ],
    );
    await controller.initialize();
    await controller.loadCurrentPageReaderData();
    await _pump();
    expect(controller.readOnly, isTrue);
    expect(controller.readerLayout, ReaderLayout.scroll);
    controller.setTool(EditorTool.textSelect);
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(controller.tool, EditorTool.textSelect);
    controller.setTool(EditorTool.pen);
    expect(controller.tool, EditorTool.textSelect);

    expect(controller.selectWordAt(_charCenter(line, 1)), isTrue);
    expect(controller.selectedText, 'Readonly');
    expect(controller.selectedTextQuads, hasLength(8));
    expect(
      controller.setSelectionHandle(
        start: false,
        pagePoint: _charCenter(line, 1),
      ),
      isTrue,
    );
    expect(controller.selectedText, 'Re');
    expect(
      (await controller.ensureReaderTextLinesForPageIndex(1)),
      isEmpty,
    );
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(controller.readerTextLinesForDocumentPage(0).single.text, 'Readonly');

    await controller.goToPage(1);
    expect(controller.pageIndex, 1);
    expect(controller.hasTextSelection, isFalse);
    expect(controller.readerLayout, ReaderLayout.scroll);
    controller.setReaderLayout(ReaderLayout.paged);
    expect(controller.readerLayout, ReaderLayout.paged);
    expect(ctx.repository.settingWrites, isEmpty);
    expect(ctx.repository.savedBatches, isEmpty);
  });

  test('ensureReaderTextLinesForPageIndex loads once, caches, bounds and handles failures', () async {
    final pages = <PageModel>[
      _pageModel('source-0', 0, sourceIndex: 0),
      _pageModel('note-1', 1, note: true),
      for (var i = 1; i <= 14; i++)
        _pageModel('source-$i', i + 1, sourceIndex: i),
    ];
    final ctx = _setup(kind: DocumentKind.book, pages: pages);
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    final requests = <List<int>>[];
    final held = <int, Completer<BookPageReaderBatch>>{};
    final holdSources = <int>{};
    final batchFailureSources = <int>{};
    final errorSources = <int>{};
    ctx.repository.readerDataHandler = (requested) async {
      requests.add(List<int>.of(requested));
      if (requested.length == 1) {
        final index = requested.single;
        if (holdSources.contains(index)) {
          final completer = Completer<BookPageReaderBatch>();
          held[index] = completer;
          return completer.future;
        }
        if (batchFailureSources.contains(index)) {
          return BookPageReaderBatch(
            pages: const [],
            failures: [
              BookPageFailure(index: index, error: 'page_reader_failed'),
            ],
          );
        }
        if (errorSources.contains(index)) {
          throw StateError('boom $index');
        }
      }
      return BookPageReaderBatch(
        pages: [
          for (final index in requested)
            BookPageReaderData(
              index: index,
              width: 300,
              height: 400,
              lines: [_line('Source $index')],
            ),
        ],
      );
    };
    await controller.initialize();
    await _pump();
    await controller.loadCurrentPageReaderData();
    await _pump();
    expect(controller.readerTextLinesForDocumentPage(0).single.text, 'Source 0');
    requests.clear();

    // Note pages, bounds and source count bounds are skipped safely.
    expect(controller.readerTextLinesForDocumentPage(1), isEmpty);
    expect(await controller.ensureReaderTextLinesForPageIndex(1), isEmpty);
    expect(await controller.ensureReaderTextLinesForPageIndex(-1), isEmpty);
    expect(await controller.ensureReaderTextLinesForPageIndex(99), isEmpty);
    expect(controller.readerTextLinesForDocumentPage(99), isEmpty);
    expect(requests, isEmpty);

    // Concurrent calls share a single in-flight request and cache the result.
    holdSources.add(6);
    final first = controller.ensureReaderTextLinesForPageIndex(7);
    final second = controller.ensureReaderTextLinesForPageIndex(7);
    expect(requests, [
      [6],
    ]);
    expect(first, same(second));
    held[6]!.complete(
      BookPageReaderBatch(
        pages: [
          BookPageReaderData(
            index: 6,
            width: 300,
            height: 400,
            lines: [_line('Source 6')],
          ),
        ],
      ),
    );
    final results = await Future.wait([first, second]);
    expect(results[0].single.text, 'Source 6');
    expect(results[1].single.text, 'Source 6');
    expect(controller.readerTextLinesForDocumentPage(7).single.text, 'Source 6');
    expect(await controller.ensureReaderTextLinesForPageIndex(7), hasLength(1));
    expect(requests, hasLength(1));
    holdSources.remove(6);

    // Batch failures and thrown errors are marked failed and not retried.
    batchFailureSources.add(7);
    expect(await controller.ensureReaderTextLinesForPageIndex(8), isEmpty);
    expect(requests.last, [7]);
    expect(await controller.ensureReaderTextLinesForPageIndex(8), isEmpty);
    expect(requests, hasLength(2));
    expect(controller.readerTextLinesForDocumentPage(8), isEmpty);

    errorSources.add(8);
    expect(await controller.ensureReaderTextLinesForPageIndex(9), isEmpty);
    expect(requests.last, [8]);
    expect(await controller.ensureReaderTextLinesForPageIndex(9), isEmpty);
    expect(requests, hasLength(3));
    expect(controller.readerTextLinesForDocumentPage(9), isEmpty);

    // The reader text cache stays bounded while protecting the current page.
    for (final documentIndex in [2, 3, 4, 5, 6, 10, 11, 12, 13, 14, 15]) {
      await controller.ensureReaderTextLinesForPageIndex(documentIndex);
    }
    expect(controller.debugReaderTextCacheLength, lessThanOrEqualTo(12));
    expect(controller.readerTextLinesForDocumentPage(0).single.text, 'Source 0');
  });

  test('ensureReaderTextLinesForPageIndex reuses an in-flight current-page batch', () async {
    final ctx = _setup(kind: DocumentKind.book, pages: _sourcePages(3));
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    final gate = Completer<BookPageReaderBatch>();
    final requests = <List<int>>[];
    ctx.repository.readerDataHandler = (requested) {
      requests.add(List<int>.of(requested));
      if (requests.length == 1) return gate.future;
      return Future.value(
        BookPageReaderBatch(
          pages: [
            for (final index in requested)
              BookPageReaderData(
                index: index,
                width: 300,
                height: 400,
                lines: [_line('Fresh $index')],
              ),
          ],
        ),
      );
    };
    await controller.initialize();
    expect(requests, [
      [0, 1],
    ]);
    expect(controller.textLayerLoading, isTrue);
    final ensure0 = controller.ensureReaderTextLinesForPageIndex(0);
    final ensure1 = controller.ensureReaderTextLinesForPageIndex(1);
    expect(requests, hasLength(1));
    expect(controller.readerTextLinesForDocumentPage(0), isEmpty);
    gate.complete(
      BookPageReaderBatch(
        pages: [
          BookPageReaderData(
            index: 0,
            width: 300,
            height: 400,
            lines: [_line('Batch 0')],
          ),
          BookPageReaderData(
            index: 1,
            width: 300,
            height: 400,
            lines: [_line('Batch 1')],
          ),
        ],
      ),
    );
    final results = await Future.wait([ensure0, ensure1]);
    expect(results[0].single.text, 'Batch 0');
    expect(results[1].single.text, 'Batch 1');
    expect(requests, hasLength(1));
    expect(controller.readerTextLinesForDocumentPage(0).single.text, 'Batch 0');
    expect(controller.readerTextLinesForDocumentPage(1).single.text, 'Batch 1');
    expect(
      (await controller.ensureReaderTextLinesForPageIndex(0)).single.text,
      'Batch 0',
    );
    expect(requests, hasLength(1));
  });

  test('ensureReaderTextLinesForPageIndex discards stale generations and is dispose safe', () async {
    final genCtx = _setup(
      kind: DocumentKind.book,
      pages: _sourcePages(4),
    );
    addTearDown(genCtx.controller.dispose);
    final genController = genCtx.controller;
    final genRequests = <List<int>>[];
    final held = <int, Completer<BookPageReaderBatch>>{};
    genCtx.repository.readerDataHandler = (requested) {
      genRequests.add(List<int>.of(requested));
      if (requested.length == 1 && held.containsKey(requested.single)) {
        return held[requested.single]!.future;
      }
      return Future.value(
        BookPageReaderBatch(
          pages: [
            for (final index in requested)
              BookPageReaderData(
                index: index,
                width: 300,
                height: 400,
                lines: [_line('Gen $index')],
              ),
          ],
        ),
      );
    };
    await genController.initialize();
    await _pump();
    await genController.loadCurrentPageReaderData();
    await _pump();
    genRequests.clear();
    held[3] = Completer<BookPageReaderBatch>();
    final stale = genController.ensureReaderTextLinesForPageIndex(3);
    expect(genRequests, [
      [3],
    ]);
    await genController.goToPage(1);
    held[3]!.complete(
      BookPageReaderBatch(
        pages: [
          BookPageReaderData(
            index: 3,
            width: 300,
            height: 400,
            lines: [_line('Stale 3')],
          ),
        ],
      ),
    );
    expect(await stale, isEmpty);
    expect(genController.readerTextLinesForDocumentPage(3), isEmpty);
    held.clear();
    expect(
      (await genController.ensureReaderTextLinesForPageIndex(3)).single.text,
      'Gen 3',
    );

    final disposeCtx = _setup(
      kind: DocumentKind.book,
      pages: _sourcePages(4),
    );
    final disposeController = disposeCtx.controller;
    final completer = Completer<BookPageReaderBatch>();
    disposeCtx.repository.readerDataHandler = (requested) {
      if (requested.length == 1 && requested.single == 3) {
        return completer.future;
      }
      return Future.value(
        BookPageReaderBatch(
          pages: [
            for (final index in requested)
              BookPageReaderData(
                index: index,
                width: 300,
                height: 400,
                lines: [_line('Dispose $index')],
              ),
          ],
        ),
      );
    };
    await disposeController.initialize();
    await _pump();
    await disposeController.loadCurrentPageReaderData();
    await _pump();
    final pending = disposeController.ensureReaderTextLinesForPageIndex(3);
    var notifications = 0;
    disposeController.addListener(() => notifications++);
    disposeController.dispose();
    completer.complete(
      BookPageReaderBatch(
        pages: [
          BookPageReaderData(
            index: 3,
            width: 300,
            height: 400,
            lines: [_line('Late')],
          ),
        ],
      ),
    );
    expect(await pending, isEmpty);
    expect(notifications, 0);
    expect(await disposeController.ensureReaderTextLinesForPageIndex(2), isEmpty);
  });

  test('ensureReaderTextLinesForPageIndex handles vector_unavailable by clearing selection and disabling retries', () async {
    final line = _line('Current');
    final ctx = _setup(
      kind: DocumentKind.book,
      pages: _sourcePages(4),
    );
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    ctx.repository.readerDataHandler = (requested) async {
      if (requested.length == 1 && requested.single == 3) {
        throw MeowoException('vector_unavailable', 'no text');
      }
      return BookPageReaderBatch(
        pages: [
          for (final index in requested)
            BookPageReaderData(
              index: index,
              width: 300,
              height: 400,
              lines: index == 0 ? [line] : [_line('Page $index')],
            ),
        ],
      );
    };
    await controller.initialize();
    await controller.loadCurrentPageReaderData();
    await _pump();
    controller.setTool(EditorTool.textSelect);
    expect(controller.beginTextSelection(_charCenter(line, 1)), isTrue);
    expect(controller.hasTextSelection, isTrue);
    var notifications = 0;
    controller.addListener(() => notifications++);
    expect(await controller.ensureReaderTextLinesForPageIndex(3), isEmpty);
    expect(notifications, greaterThan(0));
    expect(controller.hasTextSelection, isFalse);
    expect(controller.currentTextLines, isEmpty);
    expect(controller.readerTextLinesForDocumentPage(0), isEmpty);
    final requestsBefore = ctx.repository.readerDataRequests.length;
    expect(await controller.ensureReaderTextLinesForPageIndex(2), isEmpty);
    expect(ctx.repository.readerDataRequests.length, requestsBefore);
  });

  test('scroll text selection clears on reader mode and page structure changes', () async {
    final line = _line('Structure');
    final pages = [
      _pageModel('source-0', 0, sourceIndex: 0),
      _pageModel('note-1', 1, note: true),
      _pageModel('source-1', 2, sourceIndex: 1),
      _pageModel('note-2', 3, note: true),
    ];
    final ctx = _setup(kind: DocumentKind.book, pages: pages);
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    ctx.repository.readerDataHandler = (requested) async => BookPageReaderBatch(
      pages: [
        for (final index in requested)
          BookPageReaderData(
            index: index,
            width: 300,
            height: 400,
            lines: index == 0 ? [line] : const [],
          ),
      ],
    );
    await controller.initialize();
    await controller.loadCurrentPageReaderData();
    await _pump();
    controller.setReaderLayout(ReaderLayout.scroll);
    controller.setTool(EditorTool.textSelect);
    expect(controller.selectWordAt(_charCenter(line, 1)), isTrue);

    controller.setReaderMode(false);
    expect(controller.hasTextSelection, isFalse);
    controller.setReaderMode(true);
    expect(controller.readerLayout, ReaderLayout.scroll);
    controller.setTool(EditorTool.textSelect);
    expect(controller.selectWordAt(_charCenter(line, 1)), isTrue);

    expect(controller.reorderPage(1, 2), isTrue);
    expect(controller.hasTextSelection, isFalse);
    controller.undo();
    expect(controller.hasTextSelection, isFalse);
    controller.setTool(EditorTool.textSelect);
    expect(controller.selectWordAt(_charCenter(line, 1)), isTrue);

    expect(controller.addPageAfterCurrent(), isTrue);
    expect(controller.hasTextSelection, isFalse);
    await controller.goToPage(0);
    controller.setTool(EditorTool.textSelect);
    expect(controller.beginTextSelection(_charCenter(line, 0)), isTrue);
    controller.dispose();
    expect(controller.hasTextSelection, isFalse);
  });

  test('syncReaderScrollPage updates anchor without saves, async loads missing pages and retains page on failure', () async {
    final pages = _sourcePages(6);
    final ctx = _setup(kind: DocumentKind.book, pages: pages);
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    await controller.initialize();
    controller.setReaderLayout(ReaderLayout.scroll);
    expect(await controller.loadReaderPageModel(2), isNotNull);
    expect(controller.peekReaderPage(2)?.id, 'source-2');

    var notifications = 0;
    controller.addListener(() => notifications++);

    expect(controller.syncReaderScrollPage(2), isTrue);
    expect(controller.pageIndex, 2);
    expect(controller.page?.id, 'source-2');
    expect(notifications, 1);
    expect(controller.hasUnsavedChanges, isFalse);
    expect(ctx.repository.savedBatches, isEmpty);
    final readingWrites = ctx.repository.settingWrites
        .where((write) => write.key == readingSettingKey('doc-1'))
        .toList();
    expect(readingWrites, hasLength(1));
    expect(decodeReadingPosition(readingWrites.single.value)?.pageIndex, 2);
    expect(ctx.repository.savedBatches, isEmpty);

    // Same-page sync is lightweight and does not notify or write again.
    expect(controller.syncReaderScrollPage(2), isTrue);
    expect(notifications, 1);
    expect(
      ctx.repository.settingWrites
          .where((write) => write.key == readingSettingKey('doc-1'))
          .length,
      1,
    );

    // Missing model loads asynchronously and applies when ready.
    expect(controller.peekReaderPage(3), isNull);
    expect(controller.syncReaderScrollPage(3), isFalse);
    expect(controller.pageIndex, 2);
    await _pump();
    expect(controller.pageIndex, 3);
    expect(controller.page?.id, 'source-3');
    expect(controller.peekReaderPage(3)?.id, 'source-3');
    expect(ctx.repository.savedBatches, isEmpty);
    expect(
      decodeReadingPosition(
        ctx.repository.settingWrites
            .where((write) => write.key == readingSettingKey('doc-1'))
            .last
            .value,
      )?.pageIndex,
      3,
    );

    // Loading failure keeps the current page and does not fake progress.
    ctx.repository.failingPageIds.add(pages[4].id);
    final writesBeforeFailure = ctx.repository.settingWrites.length;
    expect(controller.syncReaderScrollPage(4), isFalse);
    await _pump();
    expect(controller.pageIndex, 3);
    expect(controller.page?.id, 'source-3');
    expect(ctx.repository.settingWrites.length, writesBeforeFailure);
    ctx.repository.failingPageIds.clear();

    // Out of range is ignored.
    expect(controller.syncReaderScrollPage(-1), isFalse);
    expect(controller.syncReaderScrollPage(99), isFalse);
    expect(controller.pageIndex, 3);

    // Failed save state retains the current readable page.
    controller.addStroke(
      const [Offset(0, 0), Offset(10, 10)],
      const [1, 1],
      false,
    );
    ctx.repository.failSave = true;
    ctx.repository.savedBatches.clear();
    expect(await controller.flush(), isFalse);
    expect(controller.saveStatus, SaveStatus.failed);
    expect(controller.syncReaderScrollPage(1), isFalse);
    expect(controller.pageIndex, 3);
    expect(ctx.repository.savedBatches, isEmpty);
    ctx.repository.failSave = false;
    controller.retrySave();

    final readOnly = _setup(
      kind: DocumentKind.book,
      pages: _sourcePages(3),
      readOnly: true,
      settings: {readerLayoutSettingKey: 'scroll'},
    );
    addTearDown(readOnly.controller.dispose);
    await readOnly.controller.initialize();
    expect(await readOnly.controller.loadReaderPageModel(2), isNotNull);
    expect(readOnly.controller.syncReaderScrollPage(2), isTrue);
    expect(readOnly.controller.pageIndex, 2);
    expect(readOnly.repository.settingWrites, isEmpty);
    expect(readOnly.repository.savedBatches, isEmpty);

    final disposed = _setup(kind: DocumentKind.book, pages: _sourcePages(2));
    await disposed.controller.initialize();
    disposed.controller.dispose();
    expect(disposed.controller.syncReaderScrollPage(1), isFalse);
    expect(await disposed.controller.loadReaderPageModel(1), isNull);
  });

  test('updateReaderWindow bounds page models, ignores non-scroll/non-book/duplicate updates and is dispose safe', () async {
    final pages = _sourcePages(25);
    final ctx = _setup(kind: DocumentKind.book, pages: pages);
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    await controller.initialize();
    controller.updateReaderWindow([1, 2, 3], anchorIndex: 1);
    expect(controller.debugReaderWindowUpdates, 0);
    controller.setReaderLayout(ReaderLayout.scroll);
    controller.updateReaderWindow([for (var i = 1; i <= 20; i++) i], anchorIndex: 5);
    expect(controller.debugReaderWindowUpdates, 1);
    expect(controller.debugReaderWindow, [for (var i = 1; i <= 20; i++) i]);
    expect(controller.debugReaderAnchorIndex, 5);
    await _pump();
    expect(controller.debugReaderPageLoads, 20);
    expect(controller.debugReaderPageCacheLength, lessThanOrEqualTo(16));
    expect(controller.peekReaderPage(0), isNotNull);
    expect(controller.peekReaderPage(20), isNotNull);
    expect(controller.pageIndex, 0);

    controller.updateReaderWindow([for (var i = 1; i <= 20; i++) i], anchorIndex: 5);
    expect(controller.debugReaderWindowUpdates, 1);

    controller.updateReaderWindow(const [-1, 99], anchorIndex: 99);
    expect(controller.debugReaderWindow, [24]);
    expect(controller.debugReaderAnchorIndex, 24);
    expect(controller.debugReaderWindowUpdates, 2);
    await _pump();
    expect(controller.peekReaderPage(24), isNotNull);

    final paged = _setup(
      kind: DocumentKind.paged,
      pages: [_pageModel('p0', 0), _pageModel('p1', 1)],
    );
    addTearDown(paged.controller.dispose);
    await paged.controller.initialize();
    paged.controller.updateReaderWindow(const [0, 1], anchorIndex: 0);
    expect(paged.controller.debugReaderWindowUpdates, 0);

    controller.dispose();
    controller.updateReaderWindow(const [0], anchorIndex: 0);
    expect(controller.peekReaderPage(0), isNull);
  });

  test('scroll raster batches coalesce one in-flight request, cap cache and skip notes/encrypted books', () async {
    final pages = _sourcePages(10);
    final ctx = _setup(kind: DocumentKind.book, pages: pages);
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    await controller.initialize();
    controller.setReaderLayout(ReaderLayout.scroll);
    ctx.repository.rgbaRequests.clear();
    final first = Completer<RenderedRgbaBytes?>();
    var calls = 0;
    ctx.repository.rgbaHandler = (pageIndex) {
      calls++;
      if (calls == 1) return first.future;
      return Future.value(_testRgba());
    };

    controller.updateReaderWindow(const [0, 1, 2], anchorIndex: 0);
    expect(ctx.repository.rgbaRequests, [0]);
    expect(controller.debugReaderVectorBatchRequests, 1);
    expect(controller.debugReaderVectorInFlight, 1);

    controller.updateReaderWindow(const [3, 4], anchorIndex: 3);
    expect(ctx.repository.rgbaRequests, hasLength(1));
    expect(controller.debugReaderVectorBatchRequests, 1);
    expect(controller.debugReaderVectorInFlight, 1);

    first.complete(_testRgba());
    for (var i = 0; i < 40; i++) {
      await _pump();
      if (controller.debugReaderVectorInFlight == 0 &&
          controller.readerRasterForPage(pages[3].id) != null &&
          controller.readerRasterForPage(pages[4].id) != null) {
        break;
      }
    }
    expect(ctx.repository.rgbaRequests, containsAll([0, 3, 4]));
    expect(controller.debugReaderVectorInFlight, 0);
    expect(controller.readerRasterForPage(pages[3].id), isNotNull);
    expect(controller.readerRasterForPage(pages[4].id), isNotNull);
    expect(controller.debugReaderScrollVectorActiveCount, lessThanOrEqualTo(5));
    expect(controller.debugReaderScrollVectorCachedCount, lessThanOrEqualTo(6));

    // A wide window is limited to five active desired pages and total cache 6.
    ctx.repository.rgbaHandler = (_) async => _testRgba();
    controller.updateReaderWindow(
      [for (var i = 0; i < 10; i++) i],
      anchorIndex: 0,
    );
    for (var i = 0; i < 40; i++) {
      await _pump();
      if (controller.debugReaderScrollVectorActiveCount == 5) break;
    }
    expect(controller.debugReaderScrollVectorActiveCount, 5);
    expect(controller.debugReaderScrollVectorCachedCount, lessThanOrEqualTo(6));
    final requestsBefore = ctx.repository.rgbaRequests.length;
    controller.updateReaderWindow(
      [for (var i = 5; i < 10; i++) i],
      anchorIndex: 5,
    );
    for (var i = 0; i < 40; i++) {
      await _pump();
      if (controller.debugReaderVectorInFlight == 0 &&
          controller.debugReaderScrollVectorActiveCount == 5) {
        break;
      }
    }
    expect(ctx.repository.rgbaRequests.length, greaterThanOrEqualTo(requestsBefore));
    expect(controller.debugReaderScrollVectorActiveCount, lessThanOrEqualTo(5));
    expect(controller.debugReaderScrollVectorCachedCount, lessThanOrEqualTo(6));

    // Missing RGBA pages are marked unavailable and not retried.
    final missingCtx = _setup(kind: DocumentKind.book, pages: _sourcePages(3));
    addTearDown(missingCtx.controller.dispose);
    await missingCtx.controller.initialize();
    missingCtx.controller.setReaderLayout(ReaderLayout.scroll);
    missingCtx.repository.rgbaRequests.clear();
    missingCtx.repository.rgbaHandler = (pageIndex) async =>
        pageIndex == 0 ? _testRgba() : null;
    missingCtx.controller.updateReaderWindow(const [0, 1], anchorIndex: 0);
    for (var i = 0; i < 30; i++) {
      await _pump();
      if (missingCtx.controller.debugReaderVectorInFlight == 0 &&
          missingCtx.controller.readerRasterForPage('source-0') != null) {
        break;
      }
    }
    expect(missingCtx.controller.readerRasterForPage('source-0'), isNotNull);
    expect(missingCtx.controller.debugReaderScrollVectorUnavailable('source-1'), isTrue);
    final requestCount = missingCtx.repository.rgbaRequests.length;
    missingCtx.controller.updateReaderWindow(const [0, 1], anchorIndex: 1);
    await _pump();
    expect(missingCtx.repository.rgbaRequests.length, requestCount);

    // Encrypted book never requests RGBA; note pages skip RGBA.
    final raster = _setup(
      kind: DocumentKind.book,
      pages: _sourcePages(2),
      supportsVector: false,
    );
    addTearDown(raster.controller.dispose);
    await raster.controller.initialize();
    raster.controller.setReaderLayout(ReaderLayout.scroll);
    raster.repository.rgbaHandler = (_) async => _testRgba();
    raster.controller.updateReaderWindow(const [0, 1], anchorIndex: 0);
    await _pump();
    expect(raster.repository.rgbaRequests, isEmpty);

    final withNote = _setup(
      kind: DocumentKind.book,
      pages: [
        _pageModel('source-0', 0, sourceIndex: 0),
        _pageModel('note-1', 1, note: true),
        _pageModel('source-1', 2, sourceIndex: 1),
      ],
    );
    addTearDown(withNote.controller.dispose);
    await withNote.controller.initialize();
    withNote.controller.setReaderLayout(ReaderLayout.scroll);
    withNote.repository.rgbaRequests.clear();
    withNote.repository.rgbaHandler = (_) async => _testRgba();
    withNote.controller.updateReaderWindow(const [0, 1, 2], anchorIndex: 1);
    for (var i = 0; i < 30; i++) {
      await _pump();
      if (withNote.controller.debugReaderScrollVectorActiveCount == 2) break;
    }
    expect(withNote.repository.rgbaRequests, [0, 1]);
  });

  test('scroll raster cache stays isolated from paged cache and stale/dispose completions are discarded', () async {
    final ctx = _setup(kind: DocumentKind.book, pages: _sourcePages(4));
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    ctx.repository.rgbaHandler = (_) async => _testRgba();
    await controller.initialize();
    for (var i = 0; i < 30; i++) {
      await _pump();
      if (controller.currentRaster != null) break;
    }
    expect(controller.currentRaster, isNotNull);
    expect(controller.debugReaderPagedVectorActiveCount, 1);
    expect(controller.debugReaderPagedVectorCachedCount, lessThanOrEqualTo(4));

    controller.setReaderLayout(ReaderLayout.scroll);
    controller.updateReaderWindow(const [0, 1, 2, 3], anchorIndex: 0);
    for (var i = 0; i < 40; i++) {
      await _pump();
      if (controller.readerRasterForPage('source-3') != null) break;
    }
    expect(controller.debugReaderPagedVectorCachedCount, lessThanOrEqualTo(4));
    expect(controller.debugReaderScrollVectorActiveCount, lessThanOrEqualTo(5));
    expect(controller.debugReaderScrollVectorCachedCount, lessThanOrEqualTo(6));

    controller.setReaderLayout(ReaderLayout.paged);
    expect(controller.debugReaderScrollVectorActiveCount, 0);
    expect(controller.debugReaderScrollVectorCachedCount, lessThanOrEqualTo(6));
    for (var i = 0; i < 30; i++) {
      await _pump();
      if (controller.currentRaster != null) break;
    }
    expect(controller.currentRaster, isNotNull);
    expect(controller.debugReaderPagedVectorCachedCount, lessThanOrEqualTo(4));

    final staleCtx = _setup(kind: DocumentKind.book, pages: _sourcePages(2));
    final stale = staleCtx.controller;
    await stale.initialize();
    stale.setReaderLayout(ReaderLayout.scroll);
    final pending = Completer<RenderedRgbaBytes?>();
    staleCtx.repository.rgbaHandler = (_) => pending.future;
    stale.updateReaderWindow(const [0, 1], anchorIndex: 0);
    stale.dispose();
    pending.complete(_testRgba());
    await _pump();
    expect(stale.readerRasterForPage('source-0'), isNull);
  });

  test('reader links map source pages through note pages and stay safe for empty/out-of-range pages', () async {
    final pages = [
      _pageModel('source-0', 0, sourceIndex: 0),
      _pageModel('note-1', 1, note: true),
      _pageModel('source-1', 2, sourceIndex: 1),
    ];
    final ctx = _setup(kind: DocumentKind.book, pages: pages);
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    ctx.repository.readerDataHandler = (requested) async => BookPageReaderBatch(
      pages: [
        for (final index in requested)
          BookPageReaderData(
            index: index,
            width: 300,
            height: 400,
            links: [
              BookLink(
                rect: const Rect.fromLTRB(10, 10, 50, 30),
                pageIndex: index == 0 ? 1 : null,
                external: index == 1,
                uri: index == 1 ? 'https://example.com' : '',
              ),
            ],
          ),
      ],
    );
    await controller.initialize();
    await controller.loadCurrentPageReaderData();
    await _pump();
    expect(controller.readerLinksForDocumentPage(0), hasLength(1));
    expect(controller.readerLinksForDocumentPage(0).single.pageIndex, 1);
    expect(controller.readerLinksForDocumentPage(1), isEmpty);
    expect(controller.readerLinksForDocumentPage(2), hasLength(1));
    expect(controller.readerLinksForDocumentPage(2).single.external, isTrue);
    expect(controller.readerLinksForDocumentPage(-1), isEmpty);
    expect(controller.readerLinksForDocumentPage(99), isEmpty);
  });

  test('scroll APIs are inert outside active book continuous reading', () async {
    final ctx = _setup(kind: DocumentKind.book, pages: _sourcePages(4));
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    await controller.initialize();
    expect(controller.readerMode, isTrue);
    expect(controller.readerLayout, ReaderLayout.paged);
    ctx.repository.rgbaRequests.clear();
    final loadsBefore = controller.debugReaderPageLoads;
    controller.updateReaderWindow(const [1, 2], anchorIndex: 1);
    expect(controller.debugReaderWindowUpdates, 0);
    expect(controller.debugReaderPageLoads, loadsBefore);
    expect(controller.syncReaderScrollPage(1), isFalse);
    expect(controller.pageIndex, 0);
    expect(ctx.repository.rgbaRequests, isEmpty);

    controller.setReaderLayout(ReaderLayout.scroll);
    controller.updateReaderWindow(const [0, 1], anchorIndex: 0);
    await _pump();
    expect(controller.debugReaderWindowUpdates, 1);
    controller.setReaderMode(false);
    await _pump();
    ctx.repository.rgbaRequests.clear();
    controller.setReaderMode(false);
    expect(controller.syncReaderScrollPage(1), isFalse);
    expect(controller.pageIndex, 0);
    final windowUpdates = controller.debugReaderWindowUpdates;
    final loads = controller.debugReaderPageLoads;
    controller.updateReaderWindow(const [2, 3], anchorIndex: 2);
    await _pump();
    expect(controller.debugReaderWindowUpdates, windowUpdates);
    expect(controller.debugReaderPageLoads, loads);
    expect(ctx.repository.rgbaRequests, isEmpty);
    expect(controller.debugReaderScrollVectorActiveCount, 0);
    expect(controller.debugReaderScrollVectorCachedCount, 0);

    final paged = _setup(kind: DocumentKind.book, pages: _sourcePages(3));
    addTearDown(paged.controller.dispose);
    await paged.controller.initialize();
    paged.controller.updateReaderWindow(const [1, 2], anchorIndex: 1);
    expect(paged.controller.debugReaderWindowUpdates, 0);
    expect(paged.controller.syncReaderScrollPage(1), isFalse);
    expect(paged.controller.pageIndex, 0);
  });

  test('leaving reader mode from scroll schedules the paged current raster', () async {
    final ctx = _setup(kind: DocumentKind.book, pages: _sourcePages(3));
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    await controller.initialize();
    ctx.repository.rgbaHandler = (_) async => _testRgba();
    controller.setReaderLayout(ReaderLayout.scroll);
    await controller.loadReaderPageModel(1);
    expect(controller.syncReaderScrollPage(1), isTrue);
    expect(controller.pageIndex, 1);
    ctx.repository.rgbaRequests.clear();
    expect(controller.currentRaster, isNull);
    controller.setReaderMode(false);
    expect(controller.readerMode, isFalse);
    for (var i = 0; i < 30; i++) {
      await _pump();
      if (controller.currentRaster != null) break;
    }
    expect(ctx.repository.rgbaRequests, contains(1));
    expect(controller.currentRaster, isNotNull);
    expect(controller.debugReaderPagedVectorActiveCount, greaterThanOrEqualTo(1));
    expect(controller.debugReaderScrollVectorActiveCount, 0);
  });

  test('loadReaderPageModel cancellation avoids FFI loads and dedupes active waiters', () async {
    final ctx = _setup(kind: DocumentKind.book, pages: _sourcePages(4));
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    await controller.initialize();
    final getPageBefore = ctx.repository.getPageCalls;
    final loadsBefore = controller.debugReaderPageLoads;
    final cancelled = controller.loadReaderPageModel(1, shouldLoad: () => false);
    expect(await cancelled, isNull);
    await _pump();
    expect(controller.debugReaderPageLoads, loadsBefore);
    expect(controller.debugReaderCancelledLoads, 1);
    expect(ctx.repository.getPageCalls, getPageBefore);
    expect(controller.peekReaderPage(1), isNull);

    final first = controller.loadReaderPageModel(
      1,
      shouldLoad: () => false,
    );
    final second = controller.loadReaderPageModel(1);
    final results = await Future.wait([first, second]);
    expect(results[0]?.id, 'source-1');
    expect(results[1]?.id, 'source-1');
    expect(controller.debugReaderPageLoads, loadsBefore + 1);
    expect(ctx.repository.getPageCalls, getPageBefore + 1);

    final stale = controller.loadReaderPageModel(2, shouldLoad: () => false);
    expect(await stale, isNull);
    await _pump();
    expect(controller.peekReaderPage(2), isNull);
    expect(controller.debugReaderCancelledLoads, 2);
    final fresh = await controller.loadReaderPageModel(2);
    expect(fresh?.id, 'source-2');
    expect(controller.peekReaderPage(2)?.id, 'source-2');

    ctx.repository.failingPageIds.add('source-3');
    final failedLoads = controller.debugReaderPageLoads;
    expect(await controller.loadReaderPageModel(3), isNull);
    expect(controller.debugReaderPageLoads, failedLoads + 1);
    expect(controller.peekReaderPage(3), isNull);
    ctx.repository.failingPageIds.clear();
    expect((await controller.loadReaderPageModel(3))?.id, 'source-3');
  });

  test('flush and dispose commit pending scroll anchor candidates quietly', () async {
    final ctx = _setup(kind: DocumentKind.book, pages: _sourcePages(3));
    final controller = ctx.controller;
    await controller.initialize();
    controller.setReaderLayout(ReaderLayout.scroll);
    await controller.loadReaderPageModel(1);
    await controller.loadReaderPageModel(2);
    var notifications = 0;
    controller.addListener(() => notifications++);
    controller.noteReaderScrollAnchor(1);
    expect(await controller.flush(), isTrue);
    expect(controller.pageIndex, 1);
    expect(controller.page?.id, 'source-1');
    expect(notifications, 0);
    expect(ctx.repository.savedBatches, isEmpty);
    final flushPosition = decodeReadingPosition(
      ctx.repository.getSetting(readingSettingKey('doc-1')),
    );
    expect(flushPosition?.pageIndex, 1);
    expect(flushPosition?.pageId, 'source-1');

    controller.noteReaderScrollAnchor(2);
    controller.dispose();
    final disposedPosition = decodeReadingPosition(
      ctx.repository.getSetting(readingSettingKey('doc-1')),
    );
    expect(disposedPosition?.pageIndex, 2);
    expect(disposedPosition?.pageId, 'source-2');
  });

  test('custom page labels cache reader info, clear on refresh/error/dispose and remap after notes', () async {
    final ctx = _setup(
      kind: DocumentKind.book,
      pages: [
        _pageModel('source-0', 0, sourceIndex: 0),
        _pageModel('source-1', 1, sourceIndex: 1),
        _pageModel('note', 2, note: true),
        _pageModel('source-2', 3, sourceIndex: 2),
      ],
    );
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    await controller.initialize();
    expect(controller.readerInfo, isNull);
    expect(ctx.repository.readerInfoCalls, 0);
    expect(controller.customPageLabelForDocumentIndex(0), isNull);
    expect(controller.pageLabelOrNumber(0), '1');
    expect(controller.pageLabelOrNumber(2), '3');
    expect(controller.pageLabelOrNumber(3), '4');
    expect(controller.customPageLabelForDocumentIndex(-1), isNull);
    expect(controller.customPageLabelForDocumentIndex(4), isNull);
    final settingWritesBefore = ctx.repository.settingWrites.length;
    final savedBefore = ctx.repository.savedBatches.length;

    ctx.repository.readerInfoHandler = () async => BookReaderInfo(
      available: true,
      pageCount: 3,
      pageLabels: const ['  Cover  ', 'iv', 'A'],
    );
    await controller.loadReaderInfo();
    expect(ctx.repository.readerInfoCalls, 1);
    expect(controller.readerInfo?.pageLabels, ['  Cover  ', 'iv', 'A']);
    expect(controller.customPageLabelForDocumentIndex(0), 'Cover');
    expect(controller.customPageLabelForDocumentIndex(1), 'iv');
    expect(controller.customPageLabelForDocumentIndex(2), isNull);
    expect(controller.customPageLabelForDocumentIndex(3), 'A');
    expect(controller.pageLabelOrNumber(0), 'Cover');
    expect(controller.pageLabelOrNumber(1), 'iv');
    expect(controller.pageLabelOrNumber(2), '3');
    expect(controller.pageLabelOrNumber(3), 'A');
    // Repeated label lookups never trigger repository reads or writes.
    for (var i = 0; i < 5; i++) {
      controller.customPageLabelForDocumentIndex(i % 4);
      controller.pageLabelOrNumber(i % 4);
    }
    expect(ctx.repository.readerInfoCalls, 1);
    expect(ctx.repository.settingWrites.length, settingWritesBefore);
    expect(ctx.repository.savedBatches.length, savedBefore);
    await controller.loadReaderInfo();
    expect(ctx.repository.readerInfoCalls, 1);

    // A refresh clears labels immediately; duplicates and invalid labels fall
    // back to numeric document page numbers.
    final pending = Completer<BookReaderInfo>();
    ctx.repository.readerInfoHandler = () => pending.future;
    final refreshFuture = controller.loadReaderInfo(refresh: true);
    expect(ctx.repository.readerInfoCalls, 2);
    expect(controller.readerInfoLoading, isTrue);
    expect(controller.customPageLabelForDocumentIndex(0), isNull);
    expect(controller.pageLabelOrNumber(0), '1');
    pending.complete(
      BookReaderInfo(
        available: true,
        pageCount: 3,
        pageLabels: const [' X ', 'X', 'bad\tlabel'],
      ),
    );
    await refreshFuture;
    expect(controller.readerInfoError, isNull);
    for (var i = 0; i < 4; i++) {
      expect(controller.customPageLabelForDocumentIndex(i), isNull);
      expect(controller.pageLabelOrNumber(i), '${i + 1}');
    }

    // Unavailable reader info ignores any labels.
    ctx.repository.readerInfoHandler = () async => BookReaderInfo(
      available: false,
      reason: 'encrypted_pdf',
      pageCount: 3,
      pageLabels: const ['a', 'b', 'c'],
    );
    await controller.loadReaderInfo(refresh: true);
    expect(controller.readerInfo?.available, isFalse);
    expect(controller.customPageLabelForDocumentIndex(0), isNull);
    expect(controller.pageLabelOrNumber(3), '4');

    // Errors clear labels without retaining stale custom names.
    ctx.repository.readerInfoHandler = () =>
        throw MeowoException('source_open_failed', 'bad');
    await controller.loadReaderInfo(refresh: true);
    expect(controller.readerInfoError, 'source_open_failed');
    expect(controller.customPageLabelForDocumentIndex(0), isNull);
    expect(controller.pageLabelOrNumber(0), '1');

    ctx.repository.readerInfoHandler = () async => BookReaderInfo(
      available: true,
      pageCount: 3,
      pageLabels: const ['I', 'II', 'III'],
    );
    await controller.loadReaderInfo(refresh: true);
    expect(controller.readerInfoError, isNull);
    expect(controller.customPageLabelForDocumentIndex(0), 'I');
    expect(controller.customPageLabelForDocumentIndex(1), 'II');
    expect(controller.customPageLabelForDocumentIndex(2), isNull);
    expect(controller.customPageLabelForDocumentIndex(3), 'III');

    // Inserting a note page shifts document indexes while source labels stay
    // attached to their source pages.
    expect(await controller.goToPage(0), isTrue);
    expect(controller.addPageAfterCurrent(), isTrue);
    expect(controller.pages.map((page) => page.isNotePage).toList(), [
      false,
      true,
      false,
      true,
      false,
    ]);
    expect(controller.customPageLabelForDocumentIndex(0), 'I');
    expect(controller.customPageLabelForDocumentIndex(1), isNull);
    expect(controller.customPageLabelForDocumentIndex(2), 'II');
    expect(controller.customPageLabelForDocumentIndex(3), isNull);
    expect(controller.customPageLabelForDocumentIndex(4), 'III');
    expect(controller.pageLabelOrNumber(1), '2');
    expect(controller.pageLabelOrNumber(2), 'II');

    controller.dispose();
    expect(controller.customPageLabelForDocumentIndex(0), isNull);
    expect(controller.pageLabelOrNumber(0), '1');
  });

  test('custom page labels work read-only with zero writes and extra calls', () async {
    final ctx = _setup(
      kind: DocumentKind.book,
      pages: [
        _pageModel('source-0', 0, sourceIndex: 0),
        _pageModel('note', 1, note: true),
        _pageModel('source-1', 2, sourceIndex: 1),
      ],
      readOnly: true,
    );
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    await controller.initialize();
    expect(controller.readOnly, isTrue);
    final settingWritesBefore = ctx.repository.settingWrites.length;
    final savedBefore = ctx.repository.savedBatches.length;
    expect(ctx.repository.readerInfoCalls, 0);
    expect(controller.pageLabelOrNumber(0), '1');

    ctx.repository.readerInfoHandler = () async => BookReaderInfo(
      available: true,
      pageCount: 2,
      pageLabels: const ['iv', 'v'],
    );
    await controller.loadReaderInfo();
    expect(controller.customPageLabelForDocumentIndex(0), 'iv');
    expect(controller.customPageLabelForDocumentIndex(1), isNull);
    expect(controller.customPageLabelForDocumentIndex(2), 'v');
    expect(controller.pageLabelOrNumber(0), 'iv');
    expect(controller.pageLabelOrNumber(1), '2');
    expect(controller.pageLabelOrNumber(2), 'v');
    expect(ctx.repository.readerInfoCalls, 1);
    expect(ctx.repository.settingWrites.length, settingWritesBefore);
    expect(ctx.repository.savedBatches.length, savedBefore);
  });

  test('custom page labels are ignored for non-book documents', () async {
    final ctx = _setup(
      kind: DocumentKind.paged,
      pages: [_pageModel('p0', 0), _pageModel('p1', 1)],
    );
    addTearDown(ctx.controller.dispose);
    final controller = ctx.controller;
    await controller.initialize();
    expect(await controller.loadReaderInfo(), isNull);
    expect(ctx.repository.readerInfoCalls, 0);
    expect(controller.customPageLabelForDocumentIndex(0), isNull);
    expect(controller.pageLabelOrNumber(0), '1');
    expect(controller.pageLabelOrNumber(1), '2');
  });

  test(
    'ensureForegroundResources reloads page raster after releaseBackgroundResources',
    () async {
      final ctx = _setup(
        kind: DocumentKind.book,
        pages: [_pageModel('source-0', 0, sourceIndex: 0)],
      );
      addTearDown(ctx.controller.dispose);
      var rgbaCalls = 0;
      ctx.repository.rgbaHandler = (_) async {
        rgbaCalls++;
        return _testRgba();
      };
      await ctx.controller.initialize();
      for (var i = 0; i < 40 && ctx.controller.currentRaster == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(rgbaCalls, 1);
      expect(ctx.controller.currentRaster, isNotNull);

      ctx.controller.releaseBackgroundResources();
      expect(ctx.controller.currentRaster, isNull);

      ctx.controller.ensureForegroundResources();
      for (var i = 0; i < 40 && ctx.controller.currentRaster == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(ctx.controller.currentRaster, isNotNull);
    },
  );
}
