import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/errors.dart';
import '../core/ids.dart';
import '../core/models.dart';
import '../data/repository.dart';
import '../features/editor/audio_notes.dart';
import '../features/editor/book_region_snapshot.dart';
import '../features/editor/canvas_view.dart';
import '../features/editor/editor_controller.dart';
import '../features/memo/memo_controller.dart';
import '../features/todo/embedded_task_harvester.dart';
import '../features/todo/todo_controller.dart';

part 'workspace_controller_catalog.dart';
part 'workspace_controller_study.dart';
part 'workspace_controller_io.dart';

enum HomeSection { library, todo, memo }

enum LibraryFilter { all, favorites, trash, uncategorized }

enum LibrarySort { updated, opened, created, title }

enum ImportKind { pdf, epub, markdown, meowo }

const Object _keepFolderId = Object();

class _SignalNotifier extends ChangeNotifier {
  void emit() => notifyListeners();
}

/// Application shell state: library view, open document tabs, preferences and
/// background import progress. Editor-specific state lives in EditorController.
/// Minimum logical viewport width where side-by-side split view renders.
const double kSplitScreenMinWidth = 680.0;

class WorkspaceController extends ChangeNotifier {
  void _notifyListeners() => notifyListeners();

  WorkspaceController({required this.repository});

  final MeowoRepository repository;

  late WorkspaceInfo info;
  final List<DocumentSummary> _documents = [];
  final List<FolderInfo> _folders = [];
  final List<EditorController> _tabs = [];
  final Set<VoidCallback> _backgroundFlushHooks = <VoidCallback>{};
  final Map<String, ReadingPosition> _readingPositions = {};
  final Map<String, String> _coverSettings = {};
  final Set<String> _purgedDocumentIds = {};
  final Map<String, DocumentSummary> _knownActiveDocs = {};
  int _workspaceEpoch = 0;

  static const String _coverKeyPrefix = 'cover.';

  /// Incremented whenever the underlying workspace database is swapped (e.g.
  /// after an atomic backup restore) so UI caches invalidate cleanly.
  int get workspaceEpoch => _workspaceEpoch;

  /// Unfiltered list of all non-trashed documents (Books & Notes) for global
  /// `[[Wiki-Link]]` autocomplete, unaffected by active Library filters.
  List<DocumentSummary> get allActiveDocuments {
    if (_knownActiveDocs.isEmpty && !_disposed) {
      try {
        for (final doc in repository.listDocuments(trash: false)) {
          if (!doc.isDeleted) _knownActiveDocs[doc.id] = doc;
        }
      } catch (_) {
        // Best-effort fallback to currently loaded documents.
      }
    }
    if (_knownActiveDocs.isNotEmpty) {
      return List<DocumentSummary>.unmodifiable(_knownActiveDocs.values);
    }
    return _documents.where((d) => !d.isDeleted).toList(growable: false);
  }
  int _allDocumentCount = 0;
  int _favoriteDocumentCount = 0;
  int _trashDocumentCount = 0;
  int _uncategorizedDocumentCount = 0;
  final Map<String, int> _folderDocumentCounts = {};
  int _readingProgressGeneration = 0;
  int _catalogGeneration = 0;
  int _activationGeneration = 0;
  String? _catalogQuery;

  List<DocumentSummary> get documents => UnmodifiableListView(_documents);
  List<FolderInfo> get folders => UnmodifiableListView(_folders);
  List<EditorController> get tabs => UnmodifiableListView(_tabs);
  Map<String, ReadingPosition> get readingPositions =>
      UnmodifiableMapView(_readingPositions);
  Map<String, String> get coverSettings => UnmodifiableMapView(_coverSettings);
  String? coverSettingFor(String documentId) => _coverSettings[documentId];

  void setCoverSetting(String documentId, String? encoded) {
    if (_disposed || readOnly || documentId.isEmpty) return;
    final normalized = encoded != null && encoded.trim().isNotEmpty
        ? encoded
        : null;
    repository.setSetting('$_coverKeyPrefix$documentId', normalized);
    final changed = normalized == null
        ? _coverSettings.remove(documentId) != null
        : _coverSettings[documentId] != normalized;
    if (normalized != null) {
      _coverSettings[documentId] = normalized;
    }
    if (changed) _notifyCatalog();
  }
  int get allDocumentCount => _allDocumentCount;
  int get favoriteDocumentCount => _favoriteDocumentCount;
  int get trashDocumentCount => _trashDocumentCount;
  int get uncategorizedDocumentCount => _uncategorizedDocumentCount;
  int folderDocumentCount(String folderId) =>
      _folderDocumentCounts[folderId] ?? 0;

  FolderInfo? folderById(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final folder in _folders) {
      if (folder.id == id) return folder;
    }
    return null;
  }

  /// Returns the folder path from root ancestor down to [folderId] (inclusive).
  List<FolderInfo> folderAncestors(String? folderId) {
    final chain = <FolderInfo>[];
    final visited = <String>{};
    var current = folderById(folderId);
    while (current != null && visited.add(current.id)) {
      chain.add(current);
      current = folderById(current.parentId);
    }
    return chain.reversed.toList();
  }

  HomeSection homeSection = HomeSection.library;
  TodoController? _todoController;
  MemoController? _memoController;
  final EmbeddedTaskHarvestCache embeddedTaskCache = EmbeddedTaskHarvestCache();

  TodoController get todoController {
    final existing = _todoController;
    if (existing != null) return existing;
    final created = TodoController(repository: repository, readOnly: readOnly);
    _todoController = created;
    return created;
  }

  MemoController get memoController {
    final existing = _memoController;
    if (existing != null) return existing;
    final created = MemoController(repository: repository, readOnly: readOnly);
    _memoController = created;
    return created;
  }

  void setHomeSection(HomeSection next) {
    if (homeSection == next) return;
    homeSection = next;
    if (next == HomeSection.todo && !todoController.initialized) {
      todoController.refresh();
    } else if (next == HomeSection.memo && !memoController.initialized) {
      unawaited(memoController.ensureInitializedAsync());
    }
    _notifyShell();
    if (next == HomeSection.library) {
      _flushDeferredCatalogNotify();
    }
  }

  LibraryFilter filter = LibraryFilter.all;
  String? selectedFolderId;
  LibraryFilter _loadedFilter = LibraryFilter.all;
  String? _loadedFolderId;
  bool _catalogInitialized = false;
  String query = '';
  LibrarySort sort = LibrarySort.updated;
  bool loading = false;
  String? error;
  Object? errorObject;

  /// Filter & folder matching the currently loaded [documents] snapshot.
  /// Updated atomically with [documents] so destination transitions never
  /// flash stale cards from the previous destination.
  LibraryFilter get loadedFilter => _loadedFilter;
  String? get loadedFolderId => _loadedFolderId;
  bool get catalogInitialized => _catalogInitialized;

  /// Narrow listenable for MaterialApp locale/theme rebuilds so autosave,
  /// search keystrokes, and import polls do not rebuild MaterialApp.
  final _SignalNotifier _themeLocaleNotifier = _SignalNotifier();
  Listenable get themeLocaleListenable => _themeLocaleNotifier;

  /// Granular listenable for shell/tab/split/section state so catalog updates
  /// and split-divider drags do not rebuild the whole shell unnecessarily.
  final _SignalNotifier _shellNotifier = _SignalNotifier();
  Listenable get shellListenable => _shellNotifier;

  /// Granular listenable for Library catalog (documents, folders, filters,
  /// reading progress, covers). Deferred while an editor tab is active so
  /// autosaves do not rebuild offstage Library grids.
  final _SignalNotifier _catalogNotifier = _SignalNotifier();
  Listenable get catalogListenable => _catalogNotifier;
  bool _catalogDirtyWhileInEditor = false;

  /// Dedicated listenable for live split-screen divider dragging so dragging
  /// never rebuilds `_MeowoShellState`, `_TabsBar`, or offstage `LibraryScreen`.
  final ValueNotifier<double> splitRatioNotifier = ValueNotifier<double>(0.5);
  final Set<String> _openingDocumentIds = {};

  /// Trimmed query of the last successfully applied catalog result. Failed
  /// or stale requests never update it.
  String? get catalogQuery => _catalogQuery;

  /// Whether the visible documents were loaded for the current non-empty
  /// search query. Stale, loading-for-another-query or failed refreshes never
  /// activate snippets.
  bool get snippetsActive =>
      error == null &&
      query.trim().isNotEmpty &&
      query.trim() == _catalogQuery;

  EditorController? activeTab;
  EditorController? secondaryTab;
  bool splitScreenOpen = false;
  double splitRatio = 0.5;
  Locale? locale;
  ThemeMode themeMode = ThemeMode.system;
  bool scribbleToErase = true;
  bool smartStraightHighlighter = true;
  bool multiFingerGestures = true;
  bool quickShapeGesture = true;

  bool get isSplitScreen =>
      activeTab != null &&
      (splitScreenOpen ||
          (secondaryTab != null && !identical(activeTab, secondaryTab)));

  EditorController? companionTabFor(EditorController tab) {
    if (activeTab == null || secondaryTab == null) return null;
    if (identical(activeTab, secondaryTab)) return null;
    if (identical(tab, activeTab)) return secondaryTab;
    if (identical(tab, secondaryTab)) return activeTab;
    return null;
  }

  bool splitFocusSecondary = false;

  void setSplitFocusSecondary(bool value) {
    if (_disposed || !isSplitScreen || splitFocusSecondary == value) return;
    splitFocusSecondary = value;
    _notifyShell();
  }

  void setSplitRatio(double next, {bool allowEdgeZone = false}) {
    if (_disposed) return;
    final clamped = allowEdgeZone
        ? next.clamp(0.10, 0.90).toDouble()
        : next.clamp(0.25, 0.75).toDouble();
    if ((clamped - splitRatio).abs() < 0.002 && clamped != 0.5) return;
    splitRatio = clamped;
    splitRatioNotifier.value = clamped;
    if (!_disposed) notifyListeners();
  }

  /// Commits a split-divider drag: if dragged past extreme edge (< 0.16 or > 0.84),
  /// cleanly closes the crushed pane just like iPadOS Split View.
  void _restoreUsableSplitRatio() {
    if (_disposed) return;
    final restored = splitRatio.clamp(0.25, 0.75).toDouble();
    if ((restored - splitRatio).abs() < 0.002) return;
    splitRatio = restored;
    splitRatioNotifier.value = restored;
    notifyListeners();
  }

  Future<void> finishSplitDrag() async {
    if (_disposed || !isSplitScreen) return;
    if (splitRatio < 0.16) {
      // Crushed left pane -> promote right pane (if occupied) to full screen.
      final keep = secondaryTab;
      if (keep != null) {
        final saved = await activeTab?.flush() ?? true;
        if (_disposed) return;
        if (!saved) {
          _restoreUsableSplitRatio();
          throw MeowoException(
            'save_failed',
            'Unable to save the active pane before leaving split view.',
          );
        }
        if (keep.isDisposed || !identical(secondaryTab, keep)) {
          _restoreUsableSplitRatio();
          return;
        }
        activeTab = keep;
        secondaryTab = null;
        splitScreenOpen = false;
        splitFocusSecondary = false;
        splitRatio = 0.5;
        splitRatioNotifier.value = 0.5;
        keep.ensureForegroundResources();
        _notifyShell();
      } else {
        try {
          if (!await _closeSplitScreenChecked()) return;
        } catch (_) {
          _restoreUsableSplitRatio();
          rethrow;
        }
        splitRatio = 0.5;
        splitRatioNotifier.value = 0.5;
        _notifyShell();
      }
      return;
    }
    if (splitRatio > 0.84) {
      // Crushed right pane -> keep left pane full screen.
      try {
        if (!await _closeSplitScreenChecked()) return;
      } catch (_) {
        _restoreUsableSplitRatio();
        rethrow;
      }
      splitRatio = 0.5;
      splitRatioNotifier.value = 0.5;
      _notifyShell();
      return;
    }
    _restoreUsableSplitRatio();
  }

  void closeSplitScreen() {
    if (_disposed || (!splitScreenOpen && secondaryTab == null)) return;
    final closing = secondaryTab;
    if (closing != null && !closing.isDisposed) {
      if (!closing.flushSync()) return;
    }
    secondaryTab = null;
    splitScreenOpen = false;
    splitFocusSecondary = false;
    if (closing != null && !closing.isDisposed) {
      unawaited(closing.flush());
    }
    _notifyShell();
  }

  Future<bool> _closeSplitScreenChecked() async {
    if (_disposed || (!splitScreenOpen && secondaryTab == null)) return true;
    final closing = secondaryTab;
    if (closing != null && !closing.isDisposed) {
      final saved = await closing.flush();
      if (_disposed) return false;
      if (!saved) {
        throw MeowoException(
          'save_failed',
          'Unable to save the secondary pane before closing split view.',
        );
      }
      if (!identical(secondaryTab, closing)) return false;
    }
    secondaryTab = null;
    splitScreenOpen = false;
    splitFocusSecondary = false;
    _notifyShell();
    return true;
  }

  Future<void> closeSplitScreenAsync() async {
    await _closeSplitScreenChecked();
  }

  void swapSplitPanes() {
    if (_disposed || activeTab == null || secondaryTab == null) return;
    final tmp = activeTab;
    activeTab = secondaryTab;
    secondaryTab = tmp;
    splitFocusSecondary = !splitFocusSecondary;
    _notifyShell();
  }

  void openInSplitScreen(EditorController tab) {
    if (_disposed || !_tabs.contains(tab)) return;
    if (activeTab == null) {
      activeTab = tab;
      secondaryTab = null;
      splitScreenOpen = false;
      splitFocusSecondary = false;
    } else if (identical(tab, activeTab)) {
      return;
    } else {
      splitScreenOpen = true;
      secondaryTab = tab;
      tab.ensureForegroundResources();
    }
    _notifyShell();
  }

  Future<bool> _initializeSecondaryController(
    EditorController controller,
  ) async {
    await controller.initialize();
    if (_disposed) {
      controller.dispose();
      return false;
    }
    _tabs.add(controller);
    splitScreenOpen = true;
    secondaryTab = controller;
    controller.ensureForegroundResources();
    splitFocusSecondary = true;
    _notifyShell();
    return true;
  }

  Future<void> _flushSecondaryBeforeReplace() async {
    final prevSecondary = secondaryTab;
    if (prevSecondary != null && !prevSecondary.isDisposed) {
      final saved = await prevSecondary.flush();
      if (!saved) {
        throw MeowoException(
          'save_failed',
          'Unable to save the secondary document.',
        );
      }
    }
  }

  /// Opens (or focuses an already-open tab for) [documentId] directly into the
  /// secondary (right) split pane without disrupting the primary (left) pane.
  Future<void> openDocumentInSecondaryPane(String documentId) async {
    if (_disposed || activeTab == null) return;
    if (activeTab!.documentId == documentId) return;
    if (secondaryTab?.documentId == documentId) {
      splitScreenOpen = true;
      splitFocusSecondary = true;
      _notifyShell();
      return;
    }
    if (!_openingDocumentIds.add(documentId)) return;
    try {
      await _flushSecondaryBeforeReplace();
      if (_disposed || activeTab == null) return;
      final existing = _tabs
          .where((t) => !t.isDisposed && t.documentId == documentId)
          .firstOrNull;
      if (existing != null) {
        splitScreenOpen = true;
        secondaryTab = existing;
        existing.ensureForegroundResources();
        splitFocusSecondary = true;
        _notifyShell();
        return;
      }
      final opened = repository.openDocument(documentId);
      if (_disposed) return;
      final controller = _makeController(opened);
      if (!await _initializeSecondaryController(controller)) return;
    } finally {
      _openingDocumentIds.remove(documentId);
    }
  }

  bool _creatingSecondary = false;

  /// Explicitly creates a new document requested by the user inside the empty
  /// split-screen picker pane and mounts it directly into [secondaryTab].
  Future<void> createDocumentInSecondaryPane({
    required String title,
    required DocumentKind kind,
    PageBackground background = PageBackground.blank,
  }) async {
    if (_disposed || readOnly || activeTab == null || _creatingSecondary) return;
    _creatingSecondary = true;
    try {
      await _flushSecondaryBeforeReplace();
      if (_disposed || activeTab == null) return;
      final opened = repository.createDocument(
        title: title,
        kind: kind,
        background: background,
      );
      if (_disposed) return;
      final controller = _makeController(opened);
      if (!await _initializeSecondaryController(controller)) return;
      unawaited(refresh(reloadReadingProgress: false));
    } finally {
      _creatingSecondary = false;
    }
  }

  Future<void> toggleSplitScreen({String notesSuffix = 'Notes'}) async {
    if (_disposed) return;
    if (isSplitScreen) {
      await closeSplitScreenAsync();
      return;
    }
    final primary = activeTab;
    if (primary == null) return;
    splitScreenOpen = true;
    final other = _tabs.where((t) => !identical(t, primary)).firstOrNull;
    if (other != null) {
      secondaryTab = other;
      other.ensureForegroundResources();
    } else {
      // Do NOT auto-create a note behind the user's back: leave secondaryTab
      // null so the right split pane displays the Library picker!
      secondaryTab = null;
      splitFocusSecondary = true;
    }
    _notifyShell();
    if (secondaryTab == null) {
      _flushDeferredCatalogNotify();
    }
  }

  /// Releases heavy GPU raster/vector/thumbnail caches on tabs that are not
  /// currently displayed onscreen (used on tab switches and OS memory pressure).
  void releaseBackgroundTabResources({bool includeAll = false}) {
    if (includeAll) {
      CanvasView.clearPersistedStaticBackings();
    }
    for (final hook in List<VoidCallback>.of(_backgroundFlushHooks)) {
      try {
        hook();
      } catch (_) {}
    }
    for (final tab in _tabs) {
      if (tab.isDisposed) continue;
      if (!includeAll &&
          (identical(tab, activeTab) || identical(tab, secondaryTab))) {
        continue;
      }
      tab.releaseBackgroundResources();
    }
  }

  bool importing = false;
  ImportKind? importKind;
  double? importProgress;
  int importCompleted = 0;
  int importTotal = 0;
  String importPhase = 'reading';
  Timer? _importPollTimer;
  int _importGeneration = 0;

  bool _disposed = false;

  String get libraryRoot => repository.libraryRoot;
  bool get readOnly => info.readOnly;
  String? get legacyBackupPath => info.legacyBackup;
  ReadingPosition? readingPositionFor(String documentId) =>
      _readingPositions[documentId];

  /// Fast synchronous pre-Frame-1 setup: loads workspace metadata & theme/locale
  /// preferences so Frame 1 renders immediately without blocking on multi-step
  /// catalog/settings isolate queries. Pair with [bootstrapAsync].
  void prepareSync() {
    info = repository.workspaceInfo();
    _loadPreferences();
    if (!_catalogInitialized) {
      loading = true;
    }
  }

  /// Hydrates folders, documents, reading positions, and `cover.*` settings in
  /// a single batched background worker call (`workspace_bootstrap`), falling
  /// back to [refresh] if unavailable.
  Future<void> bootstrapAsync() => _bootstrapAsyncImpl();

  Future<void> initialize() async {
    prepareSync();
    await refresh();
  }

  bool get _shouldDeferCatalogNotify =>
      activeTab != null && !(splitScreenOpen && secondaryTab == null) && !importing;

  Future<void> refresh({
    bool reloadFolders = true,
    bool reloadReadingProgress = true,
    bool awaitReadingProgress = true,
    bool silent = false,
    Iterable<String> syncReadingDocumentIds = const [],
  }) => _refreshImpl(reloadFolders: reloadFolders, reloadReadingProgress: reloadReadingProgress, awaitReadingProgress: awaitReadingProgress, silent: silent, syncReadingDocumentIds: syncReadingDocumentIds);

  Future<void> setFilter(LibraryFilter value) => _setFilterImpl(value);

  Future<void> setFolder(String? id) => _setFolderImpl(id);

  Future<void> setQuery(String value) async {
    if (query == value) return;
    query = value;
    await refresh(reloadFolders: false, reloadReadingProgress: false);
  }

  Future<void> setSort(LibrarySort value) async {
    if (sort == value) return;
    sort = value;
    await refresh(reloadFolders: false, reloadReadingProgress: false);
  }

  Future<void> setLocale(String? code) => _setLocaleImpl(code);

  Future<void> setThemeMode(ThemeMode mode) => _setThemeModeImpl(mode);

  void setScribbleToErase(bool enabled) => _setScribbleToEraseImpl(enabled);

  void setSmartStraightHighlighter(bool enabled) => _setSmartStraightHighlighterImpl(enabled);

  void setMultiFingerGestures(bool enabled) => _setMultiFingerGesturesImpl(enabled);

  void setQuickShapeGesture(bool enabled) => _setQuickShapeGestureImpl(enabled);

  void syncGesturePrefsFromStorage({bool notify = true}) => _syncGesturePrefsFromStorageImpl(notify: notify);

  Future<void> createDocument({
    required String title,
    required DocumentKind kind,
    String paperPreset = 'A4',
    bool landscape = false,
    PageBackground background = PageBackground.blank,
    String? folderId,
  }) => _createDocumentImpl(title: title, kind: kind, paperPreset: paperPreset, landscape: landscape, background: background, folderId: folderId);

  Future<void> openDocument(String id) => _openDocumentImpl(id);

  /// Opens an Outline notebook document [documentId] and selects [outlinePageId].
  Future<void> openOutlinePage(String documentId, String outlinePageId) =>
      _openOutlinePageImpl(documentId, outlinePageId);

  /// Opens [id] and jumps immediately to [pageIndex] when valid (used by
  /// cross-feature Reader ↔ Memo ↔ Todo deep-link chips), optionally pulsing a
  /// focus halo over [focusNormalizedRegion].
  Future<void> openDocumentAtPage(
    String id, {
    int? pageIndex,
    Rect? focusNormalizedRegion,
  }) => _openDocumentAtPageImpl(id, pageIndex: pageIndex, focusNormalizedRegion: focusNormalizedRegion);

  /// Opens [id] in the split-screen companion pane alongside the active tab
  /// (falling back to normal open when no other primary tab is active or when
  /// [id] is already the primary tab), flushes any replaced companion tab,
  /// restores foreground resources, and navigates to [pageIndex] BEFORE
  /// mounting the pane so there is never a wrong-page flash.
  Future<void> openDocumentInSplitAtPage(
    String id, {
    int? pageIndex,
    Rect? focusNormalizedRegion,
  }) => _openDocumentInSplitAtPageImpl(id, pageIndex: pageIndex, focusNormalizedRegion: focusNormalizedRegion);

  bool _pinningExcerpt = false;

  /// Appends a user-authored Markdown excerpt card directly onto an explicit
  /// target Note or Infinite Canvas without auto-creating unsolicited boards or
  /// hijacking split screen.
  Future<({String documentId, String title, bool visibleInSplit})?>
  sendExcerptToDocument({
    required String targetDocId,
    required String markdown,
  }) => _sendExcerptToDocumentImpl(targetDocId: targetDocId, markdown: markdown);

  /// Creates a new Note or Infinite Canvas on explicit user request and
  /// appends [markdown] onto its first page without leaving the current reader.
  Future<({String documentId, String title, bool visibleInSplit})?>
  createDocumentWithExcerpt({
    required String title,
    required DocumentKind kind,
    required String markdown,
  }) => _createDocumentWithExcerptImpl(title: title, kind: kind, markdown: markdown);

  /// Pins a book/note excerpt card onto the companion Study Board (reusing an
  /// active non-book split pane, an existing `<Title> — <boardSuffix>` board,
  /// or creating a new dot-grid Infinite Canvas Study Board).
  ///
  /// On wide viewports (`>= kSplitScreenMinWidth`), automatically reveals the
  /// Study Board in Split View next to the reader; on narrow viewports it saves
  /// quietly so the reader stays uninterrupted.
  Future<({EditorController board, bool openedInSplit})?> pinExcerptToStudyBoard({
    required String sourceDocId,
    required String sourceTitle,
    required int sourcePageIndex,
    required String excerpt,
    required double viewportWidth,
    bool isInfiniteSource = false,
    String boardSuffix = 'Study Board',
  }) async {
    if (_disposed || readOnly || _pinningExcerpt) return null;
    final cleanExcerpt = excerpt.trim();
    if (cleanExcerpt.isEmpty) return null;

    _pinningExcerpt = true;
    try {
      final resolved = await _resolveOrCreateStudyBoard(
        sourceDocId: sourceDocId,
        sourceTitle: sourceTitle,
        viewportWidth: viewportWidth,
        boardSuffix: boardSuffix,
      );
      if (resolved == null) return null;
      final board = resolved.board;
      final added = board.addExcerptCard(
        sourceTitle: resolved.baseTitle,
        sourcePageIndex: sourcePageIndex,
        excerpt: cleanExcerpt,
        isInfiniteSource: isInfiniteSource,
      );
      if (added == null) {
        throw MeowoException(
          'layer_locked',
          'Unable to pin excerpt onto the Study Board.',
        );
      }
      final saved = await board.flush();
      if (!saved) {
        throw MeowoException(
          'save_failed',
          'Unable to save pinned excerpt to Study Board.',
        );
      }
      if (_disposed || board.isDisposed) return null;
      final openedInSplit = await _presentStudyBoardAfterPin(
        board,
        viewportWidth,
      );
      return (board: board, openedInSplit: openedInSplit);
    } finally {
      _pinningExcerpt = false;
    }
  }

  /// Renders a high-DPI clipped region from a PDF/EPUB page via native MuPDF
  /// and encodes it as PNG bytes (for clipboard copy or visual cards).
  Future<Uint8List?> renderBookRegionPng({
    required String sourceDocId,
    required int bookSourceIndex,
    required Rect normalizedCrop,
    required double pageWidth,
    required double pageHeight,
  }) => _renderBookRegionPngImpl(sourceDocId: sourceDocId, bookSourceIndex: bookSourceIndex, normalizedCrop: normalizedCrop, pageWidth: pageWidth, pageHeight: pageHeight);

  /// Renders a high-DPI clipped region from a PDF/EPUB page via native MuPDF,
  /// streams the PNG into the companion Infinite Study Board using 1 MiB blob
  /// I/O, and pins a framed visual excerpt card with a `[[Book#pN]]` link.
  Future<({EditorController board, bool openedInSplit})?>
  pinBookRegionToStudyBoard({
    required String sourceDocId,
    required String sourceTitle,
    required int sourceDocumentPageIndex,
    required int bookSourceIndex,
    required Rect normalizedCrop,
    required double pageWidth,
    required double pageHeight,
    required double viewportWidth,
    String boardSuffix = 'Study Board',
  }) => _pinBookRegionToStudyBoardImpl(sourceDocId: sourceDocId, sourceTitle: sourceTitle, sourceDocumentPageIndex: sourceDocumentPageIndex, bookSourceIndex: bookSourceIndex, normalizedCrop: normalizedCrop, pageWidth: pageWidth, pageHeight: pageHeight, viewportWidth: viewportWidth, boardSuffix: boardSuffix);

  /// Navigates to any cross-feature [SourceRef]: opens the linked document at
  /// its exact page, or switches to the Memos section when referencing a memo.
  Future<bool> openSourceRef(SourceRef ref) => _openSourceRefImpl(ref);

  Future<void> activateTab(EditorController tab) => _activateTabImpl(tab);

  /// Registers a synchronous flush callback invoked when the app transitions
  /// to background (`paused`/`hidden`), exits, or disposes (e.g. pending
  /// debounced edits in `MemoDetailScreen`).
  void registerBackgroundFlushHook(VoidCallback hook) {
    if (_disposed) return;
    _backgroundFlushHooks.add(hook);
  }

  /// Unregisters a previously registered background flush callback.
  void unregisterBackgroundFlushHook(VoidCallback hook) {
    _backgroundFlushHooks.remove(hook);
  }

  /// Synchronously flushes every registered background hook and every open tab.
  /// Used on `AppLifecycleState.paused` / `hidden` so abrupt process suspension
  /// cannot drop pending debounced edits.
  bool flushAllTabsSync() {
    if (_disposed) return true;
    var allSaved = _flushBackgroundHooks();
    final snapshot = List<EditorController>.of(_tabs);
    for (final tab in snapshot) {
      if (tab.isDisposed) continue;
      if (!tab.flushSync()) allSaved = false;
    }
    return allSaved;
  }

  /// Flushes every open tab (used before app exit). Always attempts to flush
  /// every tab even if an earlier tab fails so unrelated edits are never lost.
  Future<bool> flushAllTabs() async {
    if (_disposed) return true;
    var allSaved = _flushBackgroundHooks();
    final snapshot = List<EditorController>.of(_tabs);
    for (final tab in snapshot) {
      if (tab.isDisposed) continue;
      final saved = await tab.flush();
      if (!saved) allSaved = false;
    }
    return allSaved;
  }

  Future<void> showLibrary() => _showLibraryImpl();

  Future<void> closeTab(EditorController tab) => _closeTabImpl(tab);

  /// Atomically restores the entire local workspace from a verified
  /// `.meowo-vault` backup file. Verifies every open tab flushes cleanly first
  /// (aborting without destroying unsaved edits if any flush fails), closes all
  /// open tabs & background render workers, preserves the previous workspace in
  /// `archive/pre-restore-*`, and reloads library, folders, preferences,
  /// reading progress, todos, and memos.
  Future<WorkspaceBackupRestoreResult> restoreFromBackup(
    String sourcePath,
  ) => _restoreFromBackupImpl(sourcePath);

  Future<void> renameDocument(String id, String title) => _renameDocumentImpl(id, title);

  Future<void> toggleFavorite(String id) async {
    repository.toggleFavorite(id);
    final cached = _knownActiveDocs[id];
    if (cached != null) {
      _knownActiveDocs[id] = _copyKnownDoc(
        cached,
        favorite: !cached.favorite,
      );
      _recomputeActiveCountsFromCache();
    }
    await refresh(reloadReadingProgress: false);
  }

  Future<void> deleteDocument(String id) async {
    await _flushTabs([id]);
    repository.deleteDocument(id);
    _dropTabs([id]);
    if (_knownActiveDocs.remove(id) != null) {
      _trashDocumentCount++;
      _recomputeActiveCountsFromCache();
    }
    await refresh(reloadReadingProgress: false);
  }

  Future<void> restoreDocument(String id) async {
    repository.restoreDocument(id);
    if (_trashDocumentCount > 0) _trashDocumentCount--;
    await refresh(reloadReadingProgress: false);
    if (filter != LibraryFilter.all || selectedFolderId != null) {
      await _refreshCatalogSummaryCounts();
    }
  }

  Future<void> purgeDocument(String id) async {
    await _flushTabs([id]);
    repository.purgeDocument(id);
    _cleanupPurgedDocumentSettings([id]);
    _dropTabs([id]);
    if (_trashDocumentCount > 0) _trashDocumentCount--;
    await refresh(reloadReadingProgress: false);
  }

  Future<void> createFolder(String name, {String? parentId}) async {
    repository.createFolder(name, parentId: parentId);
    await refresh(reloadReadingProgress: false);
  }

  Future<void> renameFolder(String id, String name) async {
    repository.renameFolder(id, name);
    await refresh(reloadReadingProgress: false);
  }

  Future<void> deleteFolder(String id) => _deleteFolderImpl(id);

  Future<void> moveDocument(String id, String? folderId) async {
    repository.moveDocument(id, folderId);
    final cached = _knownActiveDocs[id];
    if (cached != null) {
      _knownActiveDocs[id] = _copyKnownDoc(cached, folderId: folderId);
      _recomputeActiveCountsFromCache();
    }
    await refresh(reloadReadingProgress: false);
  }

  Future<void> bulkFavorite(Iterable<String> ids, bool favorite) => _bulkFavoriteImpl(ids, favorite);

  Future<void> bulkTrash(Iterable<String> ids) async {
    final list = ids.toList();
    await _flushTabs(list);
    final updatedCount = repository.bulkDocumentAction(list, 'trash');
    _dropTabs(list);
    var removedKnown = 0;
    for (final id in list) {
      if (_knownActiveDocs.remove(id) != null) removedKnown++;
    }
    _trashDocumentCount += updatedCount > 0 ? updatedCount : removedKnown;
    if (removedKnown > 0) _recomputeActiveCountsFromCache();
    await refresh(reloadReadingProgress: false);
  }

  Future<void> bulkRestore(Iterable<String> ids) async {
    final list = ids.toList();
    final updatedCount = repository.bulkDocumentAction(list, 'restore');
    if (updatedCount > 0) {
      _trashDocumentCount = math.max(0, _trashDocumentCount - updatedCount);
    }
    await refresh(reloadReadingProgress: false);
    if (filter != LibraryFilter.all || selectedFolderId != null) {
      await _refreshCatalogSummaryCounts();
    }
  }

  Future<void> bulkMove(Iterable<String> ids, String? folderId) => _bulkMoveImpl(ids, folderId);

  Future<void> bulkPurge(Iterable<String> ids) => _bulkPurgeImpl(ids);

  Future<void> emptyTrash() async {
    final ids = repository.emptyTrash();
    _cleanupPurgedDocumentSettings(ids);
    _dropTabs(ids);
    _trashDocumentCount = 0;
    await refresh(reloadReadingProgress: false);
  }

  Future<ExportDocumentResult> exportDocument(
    String id,
    String targetPath, {
    bool overwrite = false,
  }) {
    return repository.exportDocument(id, targetPath, overwrite: overwrite);
  }

  Future<ExportDocumentResult> exportMarkdown(
    String documentId,
    String targetPath, {
    bool overwrite = false,
  }) {
    return repository.exportMarkdown(documentId, targetPath, overwrite: overwrite);
  }

  Future<ProbeInfo> probeBook(String path, {String password = ''}) =>
      repository.probeBook(path, password: password);

  /// Imports a book or Markdown file in a worker isolate while polling the
  /// progress file written by the native core.
  Future<ImportResult> importFile({
    required ImportKind kind,
    required String path,
    String password = '',
    bool openAfterImport = true,
  }) => _importFileImpl(kind: kind, path: path, password: password, openAfterImport: openAfterImport);

  bool _importBatch = false;

  /// Keeps the import overlay up for the whole batch so the library does not
  /// flicker between interactive and blocked states between files.
  void beginImportBatch(ImportKind kind) {
    if (_disposed || importing) return;
    _importBatch = true;
    importing = true;
    importKind = kind;
    importPhase = 'reading';
    importProgress = null;
    _notify();
  }

  void endImportBatch() {
    if (!_importBatch) return;
    _importBatch = false;
    importing = false;
    importKind = null;
    importPhase = 'reading';
    importProgress = null;
    importCompleted = 0;
    importTotal = 0;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    CanvasView.clearPersistedStaticBackings();
    _readingProgressGeneration++;
    _catalogGeneration++;
    _importGeneration++;
    _importPollTimer?.cancel();
    for (final hook in List<VoidCallback>.of(_backgroundFlushHooks)) {
      try {
        hook();
      } catch (_) {}
    }
    _backgroundFlushHooks.clear();
    for (final tab in _tabs) {
      // Flush pending debounced edits synchronously before disposing so
      // EditorController.flush()'s async suspension cannot race with dispose().
      tab.flushSync();
      tab.dispose();
    }
    _tabs.clear();
    _todoController?.dispose();
    _todoController = null;
    _memoController?.dispose();
    _memoController = null;
    repository.dispose();
    _themeLocaleNotifier.dispose();
    _shellNotifier.dispose();
    _catalogNotifier.dispose();
    splitRatioNotifier.dispose();
    super.dispose();
  }
}
