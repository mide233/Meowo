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
import '../features/editor/book_mindmap_synthesizer.dart';
import '../features/editor/editor_controller.dart';
import '../features/memo/memo_controller.dart';
import '../features/todo/embedded_task_harvester.dart';
import '../features/todo/todo_controller.dart';

enum HomeSection { library, todo, memo }

enum LibraryFilter { all, favorites, trash }

enum LibrarySort { updated, opened, created, title }

enum ImportKind { pdf, epub, markdown, meowo }

class _SignalNotifier extends ChangeNotifier {
  void emit() => notifyListeners();
}

/// Application shell state: library view, open document tabs, preferences and
/// background import progress. Editor-specific state lives in EditorController.
/// Minimum logical viewport width where side-by-side split view renders.
const double kSplitScreenMinWidth = 680.0;

class WorkspaceController extends ChangeNotifier {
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
  final Map<String, int> _folderDocumentCounts = {};
  int _readingProgressGeneration = 0;
  int _catalogGeneration = 0;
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
      memoController.refresh();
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
    if ((clamped - splitRatio).abs() < 0.002) return;
    splitRatio = clamped;
    splitRatioNotifier.value = clamped;
    if (!_disposed) notifyListeners();
  }

  /// Commits a split-divider drag: if dragged past extreme edge (< 0.16 or > 0.84),
  /// cleanly closes the crushed pane just like iPadOS Split View.
  Future<void> finishSplitDrag() async {
    if (_disposed || !isSplitScreen) return;
    if (splitRatio < 0.16) {
      // Crushed left pane -> promote right pane (if occupied) to full screen.
      final keep = secondaryTab;
      if (keep != null) {
        await activeTab?.flush();
        activeTab = keep;
        secondaryTab = null;
        splitScreenOpen = false;
        splitFocusSecondary = false;
        splitRatio = 0.5;
        splitRatioNotifier.value = 0.5;
        keep.ensureForegroundResources();
        _notifyShell();
      } else {
        await closeSplitScreenAsync();
        splitRatio = 0.5;
        splitRatioNotifier.value = 0.5;
        _notifyShell();
      }
      return;
    }
    if (splitRatio > 0.84) {
      // Crushed right pane -> keep left pane full screen.
      await closeSplitScreenAsync();
      splitRatio = 0.5;
      splitRatioNotifier.value = 0.5;
      _notifyShell();
      return;
    }
    if (splitRatio < 0.25 || splitRatio > 0.75) {
      splitRatio = splitRatio.clamp(0.25, 0.75).toDouble();
      splitRatioNotifier.value = splitRatio;
      if (!_disposed) notifyListeners();
    }
  }

  void closeSplitScreen() {
    if (_disposed || (!splitScreenOpen && secondaryTab == null)) return;
    final closing = secondaryTab;
    if (closing != null && !closing.isDisposed && closing.hasUnsavedChanges) {
      closing.flushSync();
    }
    secondaryTab = null;
    splitScreenOpen = false;
    splitFocusSecondary = false;
    if (closing != null && !closing.isDisposed) {
      unawaited(closing.flush());
    }
    _notifyShell();
  }

  Future<void> closeSplitScreenAsync() async {
    if (_disposed || (!splitScreenOpen && secondaryTab == null)) return;
    final closing = secondaryTab;
    if (closing != null && !closing.isDisposed) {
      await closing.flush();
    }
    secondaryTab = null;
    splitScreenOpen = false;
    splitFocusSecondary = false;
    _notifyShell();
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
      await controller.initialize();
      if (_disposed) {
        controller.dispose();
        return;
      }
      _tabs.add(controller);
      splitScreenOpen = true;
      secondaryTab = controller;
      controller.ensureForegroundResources();
      splitFocusSecondary = true;
      _notifyShell();
    } finally {
      _openingDocumentIds.remove(documentId);
    }
  }

  /// Explicitly creates a new document requested by the user inside the empty
  /// split-screen picker pane and mounts it directly into [secondaryTab].
  Future<void> createDocumentInSecondaryPane({
    required String title,
    required DocumentKind kind,
    PageBackground background = PageBackground.blank,
  }) async {
    if (_disposed || readOnly || activeTab == null) return;
    final prevSecondary = secondaryTab;
    if (prevSecondary != null && !prevSecondary.isDisposed) {
      final saved = await prevSecondary.flush();
      if (!saved) {
        throw MeowoException('save_failed', 'Unable to save the secondary document.');
      }
    }
    final opened = repository.createDocument(
      title: title,
      kind: kind,
      background: background,
    );
    if (_disposed) return;
    final controller = _makeController(opened);
    await controller.initialize();
    if (_disposed) {
      controller.dispose();
      return;
    }
    _tabs.add(controller);
    splitScreenOpen = true;
    secondaryTab = controller;
    controller.ensureForegroundResources();
    splitFocusSecondary = true;
    _notifyShell();
    unawaited(refresh(reloadReadingProgress: false));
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
  Future<void> bootstrapAsync() async {
    if (_disposed) return;
    final catalogGeneration = ++_catalogGeneration;
    final readingGeneration = ++_readingProgressGeneration;
    final requestSort = switch (sort) {
      LibrarySort.updated => 'updated',
      LibrarySort.opened => 'opened',
      LibrarySort.created => 'created',
      LibrarySort.title => 'title',
    };
    try {
      final boot = await repository.workspaceBootstrapAsync(sort: requestSort);
      if (_disposed || catalogGeneration != _catalogGeneration) return;
      final rawInfo = boot['info'];
      if (rawInfo is Map) {
        info = WorkspaceInfo.fromJson(asMap(rawInfo));
      }
      final rawFolders = boot['folders'];
      final rawDocs = boot['documents'];
      if (rawFolders is! List || rawDocs is! List) {
        await refresh();
        return;
      }
      final parsedFolders = [
        for (final item in rawFolders) FolderInfo.fromJson(asMap(item)),
      ];
      final parsedDocs = _mergeOpenDocumentMeta([
        for (final item in rawDocs) DocumentSummary.fromJson(asMap(item)),
      ]);
      final rawSettings = boot['settings'];
      final settingsMap = <String, String>{};
      if (rawSettings is Map) {
        for (final entry in rawSettings.entries) {
          if (entry.key is String && entry.value is String) {
            settingsMap[entry.key as String] = entry.value as String;
          }
        }
      }
      final nextCovers = _decodeCoverSettings(settingsMap);
      final rawCovers = boot['covers'];
      if (rawCovers is Map) {
        for (final entry in rawCovers.entries) {
          if (entry.key is String &&
              entry.value is String &&
              (entry.value as String).trim().isNotEmpty &&
              !_purgedDocumentIds.contains(entry.key)) {
            nextCovers.putIfAbsent(
              entry.key as String,
              () => entry.value as String,
            );
          }
        }
      }
      _loadedFilter = filter;
      _loadedFolderId = selectedFolderId;
      _catalogInitialized = true;
      _documents
        ..clear()
        ..addAll(parsedDocs);
      _folders
        ..clear()
        ..addAll(parsedFolders);
      _catalogQuery = query.trim();
      if (boot.containsKey('trashCount')) {
        _trashDocumentCount = readInt(boot['trashCount']);
      }
      _updateCatalogCounts(
        isFullActiveQuery:
            filter == LibraryFilter.all &&
            selectedFolderId == null &&
            query.trim().isEmpty,
        isFullTrashQuery:
            filter == LibraryFilter.trash && query.trim().isEmpty,
        reloadSummary: true,
      );
      if (readingGeneration == _readingProgressGeneration) {
        _readingPositions
          ..clear()
          ..addAll(_decodeReadingPositions(settingsMap));
        _coverSettings
          ..clear()
          ..addAll(nextCovers);
      }
      error = null;
      errorObject = null;
      loading = false;
      _notifyAll();
    } catch (_) {
      if (_disposed || catalogGeneration != _catalogGeneration) return;
      await refresh();
    }
  }

  Future<void> initialize() async {
    prepareSync();
    await refresh();
  }

  void _loadPreferences() {
    final localeSetting = repository.getSetting('locale');
    locale = switch (localeSetting) {
      'zh' => const Locale('zh'),
      'en' => const Locale('en'),
      _ => null,
    };
    final themeSetting = repository.getSetting('theme');
    themeMode = switch (themeSetting) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    try {
      scribbleToErase = decodeBoolSetting(
        repository.getSetting(editorScribbleToEraseKey),
        fallback: true,
      );
      smartStraightHighlighter = decodeBoolSetting(
        repository.getSetting(editorSmartStraightHighlighterKey),
        fallback: true,
      );
      multiFingerGestures = decodeBoolSetting(
        repository.getSetting(editorMultiFingerGesturesKey),
        fallback: true,
      );
      quickShapeGesture = decodeBoolSetting(
        repository.getSetting(editorQuickShapeKey),
        fallback: true,
      );
    } catch (_) {}
  }

  bool get _shouldDeferCatalogNotify =>
      activeTab != null && !(splitScreenOpen && secondaryTab == null) && !importing;

  void _flushDeferredCatalogNotify() {
    if (_disposed || !_catalogDirtyWhileInEditor) return;
    _catalogDirtyWhileInEditor = false;
    _catalogNotifier.emit();
  }

  void _notifyShell() {
    if (_disposed) return;
    _shellNotifier.emit();
    notifyListeners();
  }

  void _notifyCatalog() {
    if (_disposed) return;
    if (_shouldDeferCatalogNotify) {
      _catalogDirtyWhileInEditor = true;
    } else {
      _catalogDirtyWhileInEditor = false;
      _catalogNotifier.emit();
    }
    notifyListeners();
  }

  void _notifyAll() {
    if (_disposed) return;
    _shellNotifier.emit();
    if (_shouldDeferCatalogNotify) {
      _catalogDirtyWhileInEditor = true;
    } else {
      _catalogDirtyWhileInEditor = false;
      _catalogNotifier.emit();
    }
    notifyListeners();
  }

  void _notify() => _notifyAll();

  Future<void> refresh({
    bool reloadFolders = true,
    bool reloadReadingProgress = true,
    bool awaitReadingProgress = true,
    bool silent = false,
    Iterable<String> syncReadingDocumentIds = const [],
  }) async {
    if (_disposed) return;
    final catalogGeneration = ++_catalogGeneration;
    final requestFilter = filter;
    final trash = requestFilter == LibraryFilter.trash;
    final favorites = requestFilter == LibraryFilter.favorites;
    final folderId = selectedFolderId;
    final requestQuery = query;
    final requestSort = switch (sort) {
      LibrarySort.updated => 'updated',
      LibrarySort.opened => 'opened',
      LibrarySort.created => 'created',
      LibrarySort.title => 'title',
    };
    final wasLoading = loading;
    final previousError = error;
    final quietRefresh = silent && _documents.isNotEmpty && previousError == null;
    if (!quietRefresh) {
      loading = true;
      error = null;
      errorObject = null;
      if (!wasLoading || previousError != null) _notifyCatalog();
    }

    // Fetch documents and folders in short-lived read-only worker isolates and
    // apply them together only if this is still the latest catalog request.
    // Previous results stay visible while loading to avoid empty flashes.
    List<DocumentSummary>? documents;
    final isFullActiveQuery =
        !trash &&
        !favorites &&
        folderId == null &&
        requestQuery.trim().isEmpty;
    List<FolderInfo>? folders;
    Object? failure;
    try {
      final results = await Future.wait<Object?>([
        repository.listDocumentsAsync(
          trash: trash,
          favorites: favorites,
          folderId: folderId,
          query: requestQuery,
          sort: requestSort,
        ),
        if (reloadFolders) repository.listFoldersAsync(),
      ]);
      documents = results[0] as List<DocumentSummary>;
      if (reloadFolders) folders = results[1] as List<FolderInfo>;
    } catch (caught) {
      failure = caught;
    }
    if (_disposed || catalogGeneration != _catalogGeneration) return;
    var catalogChanged = !quietRefresh;
    if (failure != null) {
      errorObject = failure;
      error = failure.toString();
      catalogChanged = true;
      // Keep previous documents/folders visible; the error banner reports the
      // failure and a later refresh can recover without clearing the view.
    } else {
      final merged = _mergeOpenDocumentMeta(documents!);
      final trimmedQuery = requestQuery.trim();
      final destChanged =
          !_catalogInitialized ||
          _loadedFilter != requestFilter ||
          _loadedFolderId != folderId;
      final docsChanged =
          !_sameDocuments(_documents, merged, checkLastOpened: sort == LibrarySort.opened);
      final foldersChanged = folders != null && !_sameFolders(_folders, folders);
      final queryChanged = _catalogQuery != trimmedQuery;
      if (destChanged || docsChanged || foldersChanged || queryChanged) {
        catalogChanged = true;
      }
      _loadedFilter = requestFilter;
      _loadedFolderId = folderId;
      _catalogInitialized = true;
      _documents
        ..clear()
        ..addAll(merged);
      _catalogQuery = trimmedQuery;
      if (folders != null) {
        _folders
          ..clear()
          ..addAll(folders);
      }
      _updateCatalogCounts(
        isFullActiveQuery: isFullActiveQuery,
        isFullTrashQuery: trash && requestQuery.trim().isEmpty,
        reloadSummary: reloadFolders,
      );
    }
    if (!reloadReadingProgress) {
      final wasBusy = loading;
      loading = false;
      if (catalogChanged || wasBusy) _notifyCatalog();
      return;
    }

    if (awaitReadingProgress) {
      // Load settings before the single completion notify so callers that
      // await refresh (startup, direct refresh) see a consistent snapshot.
      final generation = ++_readingProgressGeneration;
      Map<String, ReadingPosition>? decoded;
      Map<String, String>? decodedCovers;
      try {
        final raw = await repository.listSettings(prefix: readingKeyPrefix);
        if (!_disposed && generation == _readingProgressGeneration) {
          decoded = _decodeReadingPositions(raw);
          try {
            final rawCovers = await repository.listSettings(
              prefix: _coverKeyPrefix,
            );
            if (!_disposed && generation == _readingProgressGeneration) {
              decodedCovers = _decodeCoverSettings(rawCovers);
            }
          } catch (_) {
            // Keep existing cover cache on transient read failure.
          }
        }
      } catch (_) {
        if (!_disposed && generation == _readingProgressGeneration) {
          decoded = const <String, ReadingPosition>{};
        }
      }
      if (_disposed) return;
      var readingChanged = false;
      if (decoded != null && !_sameReadingPositions(_readingPositions, decoded)) {
        _readingPositions
          ..clear()
          ..addAll(decoded);
        readingChanged = true;
      }
      var coversChanged = false;
      if (decodedCovers != null && !mapEquals(_coverSettings, decodedCovers)) {
        _coverSettings
          ..clear()
          ..addAll(decodedCovers);
        coversChanged = true;
      }
      final wasBusy = loading;
      if (catalogGeneration == _catalogGeneration) {
        loading = false;
      }
      if (catalogChanged || readingChanged || coversChanged || wasBusy) {
        _notifyCatalog();
      }
      return;
    }

    // Immediate path: refresh known documents synchronously before the
    // transition notify so the first library frame cannot show stale
    // progress, then reconcile the rest from the worker without flicker.
    final readingSynced = _syncReadingPositions(syncReadingDocumentIds);
    final wasBusy = loading;
    loading = false;
    if (catalogChanged || readingSynced || wasBusy) {
      _notifyCatalog();
    }
    final generation = ++_readingProgressGeneration;
    try {
      final raw = await repository.listSettings(prefix: readingKeyPrefix);
      if (_disposed || generation != _readingProgressGeneration) return;
      final decoded = _decodeReadingPositions(raw);
      var changed = false;
      if (!_sameReadingPositions(_readingPositions, decoded)) {
        _readingPositions
          ..clear()
          ..addAll(decoded);
        changed = true;
      }
      try {
        final rawCovers = await repository.listSettings(prefix: _coverKeyPrefix);
        if (!_disposed && generation == _readingProgressGeneration) {
          final decodedCovers = _decodeCoverSettings(rawCovers);
          if (!mapEquals(_coverSettings, decodedCovers)) {
            _coverSettings
              ..clear()
              ..addAll(decodedCovers);
            changed = true;
          }
        }
      } catch (_) {
        // Keep existing cover cache on transient read failure.
      }
      if (changed) _notifyCatalog();
    } catch (_) {
      if (_disposed || generation != _readingProgressGeneration) return;
      if (_readingPositions.isNotEmpty) {
        _readingPositions.clear();
        _notifyCatalog();
      }
    }
  }

  bool _sameDocuments(
    List<DocumentSummary> a,
    List<DocumentSummary> b, {
    required bool checkLastOpened,
  }) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final x = a[i];
      final y = b[i];
      if (x.id != y.id ||
          x.title != y.title ||
          x.kind != y.kind ||
          x.updatedAt != y.updatedAt ||
          x.folderId != y.folderId ||
          x.favorite != y.favorite ||
          x.deletedAt != y.deletedAt ||
          x.pageCount != y.pageCount ||
          x.bookFormat != y.bookFormat ||
          x.author != y.author ||
          x.snippets.length != y.snippets.length ||
          (checkLastOpened && x.lastOpened != y.lastOpened)) {
        return false;
      }
    }
    return true;
  }

  bool _sameFolders(List<FolderInfo> a, List<FolderInfo> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].name != b[i].name ||
          a[i].parentId != b[i].parentId) {
        return false;
      }
    }
    return true;
  }

  void _recomputeActiveCountsFromCache() {
    _allDocumentCount = _knownActiveDocs.length;
    var favCount = 0;
    final counts = <String, int>{};
    for (final doc in _knownActiveDocs.values) {
      if (doc.favorite) favCount++;
      final fid = doc.folderId;
      if (fid != null && fid.isNotEmpty) {
        counts[fid] = (counts[fid] ?? 0) + 1;
      }
    }
    _favoriteDocumentCount = favCount;
    _folderDocumentCounts
      ..clear()
      ..addAll(counts);
  }

  void _updateCatalogCounts({
    required bool isFullActiveQuery,
    required bool isFullTrashQuery,
    required bool reloadSummary,
  }) {
    if (isFullActiveQuery) {
      _knownActiveDocs
        ..clear()
        ..addEntries(_documents.map((doc) => MapEntry(doc.id, doc)));
      _recomputeActiveCountsFromCache();
    } else if (!isFullTrashQuery && _knownActiveDocs.isNotEmpty) {
      for (final doc in _documents) {
        if (!doc.isDeleted) {
          _knownActiveDocs[doc.id] = doc;
        }
      }
      _recomputeActiveCountsFromCache();
    }
    if (isFullTrashQuery) {
      _trashDocumentCount = _documents.length;
      for (final doc in _documents) {
        _knownActiveDocs.remove(doc.id);
      }
      if (_knownActiveDocs.isNotEmpty) {
        _recomputeActiveCountsFromCache();
      }
    }
  }

  bool _syncReadingPositions(Iterable<String> ids) {
    var changed = false;
    for (final id in ids) {
      if (id.isEmpty || _purgedDocumentIds.contains(id)) continue;
      ReadingPosition? next;
      try {
        next = decodeReadingPosition(repository.getSetting(readingSettingKey(id)));
      } catch (_) {
        next = null;
      }
      final prev = _readingPositions[id];
      if (next == null) {
        if (_readingPositions.remove(id) != null) changed = true;
      } else if (prev == null ||
          prev.pageId != next.pageId ||
          prev.pageIndex != next.pageIndex) {
        _readingPositions[id] = next;
        changed = true;
      }
    }
    return changed;
  }

  bool _sameReadingPositions(
    Map<String, ReadingPosition> a,
    Map<String, ReadingPosition> b,
  ) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      final other = b[entry.key];
      if (other == null ||
          other.pageId != entry.value.pageId ||
          other.pageIndex != entry.value.pageIndex) {
        return false;
      }
    }
    return true;
  }

  /// Decodes `reading.*` workspace settings defensively. Malformed entries and
  /// permanently purged document IDs are skipped.
  Map<String, ReadingPosition> _decodeReadingPositions(Map<String, String> raw) {
    final decoded = <String, ReadingPosition>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      if (!key.startsWith(readingKeyPrefix)) continue;
      final documentId = key.substring(readingKeyPrefix.length);
      if (documentId.isEmpty || _purgedDocumentIds.contains(documentId)) continue;
      final position = decodeReadingPosition(entry.value);
      if (position == null) continue;
      decoded[documentId] = position;
    }
    return decoded;
  }

  /// Extracts `cover.<docId>` workspace settings into a map keyed by document ID.
  Map<String, String> _decodeCoverSettings(Map<String, String> raw) {
    final decoded = <String, String>{};
    for (final entry in raw.entries) {
      final key = entry.key;
      if (!key.startsWith(_coverKeyPrefix)) continue;
      final documentId = key.substring(_coverKeyPrefix.length);
      if (documentId.isEmpty || _purgedDocumentIds.contains(documentId)) continue;
      if (entry.value.trim().isEmpty) continue;
      decoded[documentId] = entry.value;
    }
    return decoded;
  }

  Future<void> setFilter(LibraryFilter value) async {
    if (filter == value &&
        selectedFolderId == null &&
        error == null &&
        _loadedFilter == value &&
        _loadedFolderId == null) {
      return;
    }
    filter = value;
    selectedFolderId = null;
    _notifyCatalog();
    await refresh(
      reloadFolders: false,
      reloadReadingProgress: false,
      silent: true,
    );
  }

  Future<void> setFolder(String? id) async {
    if (selectedFolderId == id &&
        (id == null || filter == LibraryFilter.all) &&
        error == null &&
        _loadedFolderId == id) {
      return;
    }
    selectedFolderId = id;
    if (id != null && filter != LibraryFilter.all) filter = LibraryFilter.all;
    _notifyCatalog();
    await refresh(
      reloadFolders: false,
      reloadReadingProgress: false,
      silent: true,
    );
  }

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

  Future<void> setLocale(String? code) async {
    locale = switch (code) {
      'zh' => const Locale('zh'),
      'en' => const Locale('en'),
      _ => null,
    };
    if (!readOnly) {
      try {
        repository.setSetting('locale', code);
      } catch (_) {
        // Keep the in-memory preference even if persisting failed.
      }
    }
    if (!_disposed) _themeLocaleNotifier.emit();
    _notify();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    themeMode = mode;
    if (!readOnly) {
      try {
        repository.setSetting(
          'theme',
          switch (mode) {
            ThemeMode.light => 'light',
            ThemeMode.dark => 'dark',
            ThemeMode.system => null,
          },
        );
      } catch (_) {
        // Keep the in-memory preference even if persisting failed.
      }
    }
    if (!_disposed) _themeLocaleNotifier.emit();
    _notify();
  }

  void setScribbleToErase(bool enabled) {
    if (_disposed) return;
    scribbleToErase = enabled;
    for (final tab in _tabs) {
      if (!tab.isDisposed) tab.brushState.setScribbleToErase(enabled);
    }
    if (!readOnly) {
      try {
        repository.setSetting(
          editorScribbleToEraseKey,
          encodeBoolSetting(enabled),
        );
      } catch (_) {}
    }
    _notify();
  }

  void setSmartStraightHighlighter(bool enabled) {
    if (_disposed) return;
    smartStraightHighlighter = enabled;
    for (final tab in _tabs) {
      if (!tab.isDisposed) tab.brushState.setSmartStraightHighlighter(enabled);
    }
    if (!readOnly) {
      try {
        repository.setSetting(
          editorSmartStraightHighlighterKey,
          encodeBoolSetting(enabled),
        );
      } catch (_) {}
    }
    _notify();
  }

  void setMultiFingerGestures(bool enabled) {
    if (_disposed) return;
    multiFingerGestures = enabled;
    for (final tab in _tabs) {
      if (!tab.isDisposed) tab.brushState.setMultiFingerGestures(enabled);
    }
    if (!readOnly) {
      try {
        repository.setSetting(
          editorMultiFingerGesturesKey,
          encodeBoolSetting(enabled),
        );
      } catch (_) {}
    }
    _notify();
  }

  void setQuickShapeGesture(bool enabled) {
    if (_disposed) return;
    quickShapeGesture = enabled;
    for (final tab in _tabs) {
      if (!tab.isDisposed) tab.brushState.setQuickShape(enabled);
    }
    if (!readOnly) {
      try {
        repository.setSetting(
          editorQuickShapeKey,
          encodeBoolSetting(enabled),
        );
      } catch (_) {}
    }
    _notify();
  }

  void syncGesturePrefsFromStorage({bool notify = true}) {
    if (_disposed) return;
    try {
      final scribble = decodeBoolSetting(
        repository.getSetting(editorScribbleToEraseKey),
        fallback: true,
      );
      final straight = decodeBoolSetting(
        repository.getSetting(editorSmartStraightHighlighterKey),
        fallback: true,
      );
      final multi = decodeBoolSetting(
        repository.getSetting(editorMultiFingerGesturesKey),
        fallback: true,
      );
      final quick = decodeBoolSetting(
        repository.getSetting(editorQuickShapeKey),
        fallback: true,
      );
      final changed = scribble != scribbleToErase ||
          straight != smartStraightHighlighter ||
          multi != multiFingerGestures ||
          quick != quickShapeGesture;
      scribbleToErase = scribble;
      smartStraightHighlighter = straight;
      multiFingerGestures = multi;
      quickShapeGesture = quick;
      if (changed && notify) _notify();
    } catch (_) {}
  }

  EditorController _makeController(DocumentOpenResult opened) {
    return EditorController(
      repository: repository,
      opened: opened,
      readOnly: readOnly,
      onDocumentChanged: _onDocumentMetaChanged,
    );
  }

  void _onDocumentMetaChanged(DocumentMeta meta) {
    var titleChanged = false;
    final index = _documents.indexWhere((doc) => doc.id == meta.id);
    if (index >= 0) {
      if (_documents[index].title != meta.title) titleChanged = true;
      _documents[index] = _summaryWithMeta(_documents[index], meta);
    }
    final known = _knownActiveDocs[meta.id];
    if (known != null) {
      if (known.title != meta.title) titleChanged = true;
      _knownActiveDocs[meta.id] = _summaryWithMeta(known, meta);
    }
    // Only notify shell/tab-bar when a document title changed; routine autosave
    // timestamp bumps never rebuild _MeowoShellState, _TabsBar, or offstage Library.
    if (titleChanged && !_disposed) {
      _shellNotifier.emit();
    }
    _notifyCatalog();
  }

  DocumentSummary _summaryWithMeta(DocumentSummary base, DocumentMeta meta) {
    return DocumentSummary(
      id: base.id,
      title: meta.title,
      kind: base.kind,
      createdAt: base.createdAt,
      updatedAt: meta.updatedAt,
      folderId: base.folderId,
      favorite: base.favorite,
      deletedAt: base.deletedAt,
      lastOpened: base.lastOpened,
      pageCount: base.pageCount,
      bookFormat: base.bookFormat,
      author: base.author,
      snippets: base.snippets,
    );
  }

  /// Keeps newer in-memory metadata from open editor tabs over a worker
  /// snapshot that may have been read before the latest save completed.
  List<DocumentSummary> _mergeOpenDocumentMeta(
    List<DocumentSummary> documents,
  ) {
    if (_tabs.isEmpty) return documents;
    final tabsById = <String, EditorController>{
      for (final tab in _tabs) tab.documentId: tab,
    };
    final merged = <DocumentSummary>[];
    for (final doc in documents) {
      final tab = tabsById[doc.id];
      merged.add(
        tab != null && tab.meta.updatedAt >= doc.updatedAt
            ? _summaryWithMeta(doc, tab.meta)
            : doc,
      );
    }
    return merged;
  }

  Future<void> _activateController(
    EditorController controller, {
    bool touchOpened = false,
  }) async {
    if (activeTab == controller && !touchOpened) return;
    final previous = activeTab;
    if (previous != null && previous != controller) {
      final saved = await previous.flush();
      if (!saved) throw MeowoException('save_failed', 'Unable to save the current document.');
    }
    if (touchOpened && !readOnly) {
      // Lightweight async bump of last_opened_at without scanning elements or
      // reloading page summaries on the UI thread.
      unawaited(
        repository.touchDocumentOpenedAsync(controller.documentId).catchError((_) {}),
      );
    }
    if (activeTab == controller) {
      if (identical(secondaryTab, controller)) {
        secondaryTab = null;
        splitScreenOpen = false;
        splitFocusSecondary = false;
      }
      controller.ensureForegroundResources();
      return;
    }
    if (identical(secondaryTab, controller)) {
      secondaryTab = null;
      splitScreenOpen = false;
      splitFocusSecondary = false;
    }
    activeTab = controller;
    controller.ensureForegroundResources();
    _notifyShell();
  }

  Future<void> createDocument({
    required String title,
    required DocumentKind kind,
    String paperPreset = 'A4',
    bool landscape = false,
    PageBackground background = PageBackground.blank,
    String? folderId,
  }) async {
    final previous = activeTab;
    if (previous != null) {
      final saved = await previous.flush();
      if (!saved) throw MeowoException('save_failed', 'Unable to save the current document.');
    }
    final opened = repository.createDocument(
      title: title,
      kind: kind,
      paperPreset: paperPreset,
      landscape: landscape,
      background: background,
      folderId: folderId,
    );
    if (_disposed) return;
    final controller = _makeController(opened);
    await controller.initialize();
    if (_disposed) {
      controller.dispose();
      return;
    }
    _tabs.add(controller);
    activeTab = controller;
    _notifyShell();
    await refresh(reloadReadingProgress: false);
  }

  Future<void> openDocument(String id) async {
    final existing = _tabs.where((tab) => tab.documentId == id).firstOrNull;
    if (existing != null) {
      await _activateController(existing, touchOpened: true);
      return;
    }
    if (!_openingDocumentIds.add(id)) return;
    try {
      final previous = activeTab;
      if (previous != null) {
        final saved = await previous.flush();
        if (!saved) {
          throw MeowoException('save_failed', 'Unable to save the current document.');
        }
      }
      if (_disposed) return;
      final existingAfterFlush =
          _tabs.where((tab) => tab.documentId == id).firstOrNull;
      if (existingAfterFlush != null) {
        await _activateController(existingAfterFlush, touchOpened: true);
        return;
      }
      final opened = repository.openDocument(id);
      final controller = _makeController(opened);
      await controller.initialize();
      if (_disposed) {
        controller.dispose();
        return;
      }
      _tabs.add(controller);
      activeTab = controller;
      _notifyShell();
    } finally {
      _openingDocumentIds.remove(id);
    }
  }

  /// Opens [id] and jumps immediately to [pageIndex] when valid (used by
  /// cross-feature Reader ↔ Memo ↔ Todo deep-link chips), optionally pulsing a
  /// focus halo over [focusNormalizedRegion].
  Future<void> openDocumentAtPage(
    String id, {
    int? pageIndex,
    Rect? focusNormalizedRegion,
  }) async {
    await openDocument(id);
    final tab = activeTab;
    if (_disposed || tab == null || tab.isDisposed || tab.documentId != id) {
      return;
    }
    if (pageIndex != null &&
        pageIndex >= 0 &&
        pageIndex < tab.pages.length &&
        pageIndex != tab.pageIndex) {
      await tab.goToPage(pageIndex);
    }
    if (!_disposed &&
        !tab.isDisposed &&
        focusNormalizedRegion != null &&
        focusNormalizedRegion.isFinite) {
      tab.pulseRegionFocus(tab.pageIndex, focusNormalizedRegion);
    }
  }

  /// Opens [id] in the split-screen companion pane alongside the active tab
  /// (falling back to normal open when no other primary tab is active or when
  /// [id] is already the primary tab), flushes any replaced companion tab,
  /// restores foreground resources, and navigates to [pageIndex] BEFORE
  /// mounting the pane so there is never a wrong-page flash.
  Future<void> openDocumentInSplitAtPage(
    String id, {
    int? pageIndex,
    Rect? focusNormalizedRegion,
  }) async {
    if (_disposed) return;
    final primary = activeTab;
    if (primary == null || primary.documentId == id) {
      await openDocumentAtPage(
        id,
        pageIndex: pageIndex,
        focusNormalizedRegion: focusNormalizedRegion,
      );
      return;
    }
    final prevSecondary = secondaryTab;
    if (prevSecondary != null &&
        !prevSecondary.isDisposed &&
        prevSecondary.documentId != id) {
      final saved = await prevSecondary.flush();
      if (!saved) {
        throw MeowoException(
          'save_failed',
          'Unable to save the split document before switching.',
        );
      }
    }
    if (_disposed) return;
    EditorController? target =
        _tabs.where((t) => t.documentId == id && !t.isDisposed).firstOrNull;
    if (target == null) {
      if (!_openingDocumentIds.add(id)) return;
      try {
        final opened = repository.openDocument(id);
        final controller = _makeController(opened);
        await controller.initialize();
        if (_disposed) {
          controller.dispose();
          return;
        }
        _tabs.add(controller);
        target = controller;
      } finally {
        _openingDocumentIds.remove(id);
      }
    }
    if (_disposed || target.isDisposed) return;
    target.ensureForegroundResources();
    if (pageIndex != null &&
        pageIndex >= 0 &&
        pageIndex < target.pages.length &&
        pageIndex != target.pageIndex) {
      final moved = await target.goToPage(pageIndex);
      if (!moved && target.saveStatus == SaveStatus.failed) {
        throw MeowoException(
          'save_failed',
          'Unable to save pending edits before navigating to page.',
        );
      }
    }
    if (_disposed || target.isDisposed) return;
    if (activeTab == null || activeTab!.isDisposed) {
      activeTab = target;
      secondaryTab = null;
    } else if (!identical(activeTab, target)) {
      secondaryTab = target;
    }
    _notifyShell();
    if (focusNormalizedRegion != null && focusNormalizedRegion.isFinite) {
      target.pulseRegionFocus(target.pageIndex, focusNormalizedRegion);
    }
  }

  bool _pinningExcerpt = false;

  Future<({EditorController board, String baseTitle})?>
  _resolveOrCreateStudyBoard({
    required String sourceDocId,
    required String sourceTitle,
    required double viewportWidth,
    required String boardSuffix,
    bool requireInfinite = false,
  }) async {
    final splitVisible = viewportWidth >= kSplitScreenMinWidth;
    EditorController? board;
    final sourceTab = _tabs
        .where((t) => t.documentId == sourceDocId && !t.isDisposed)
        .firstOrNull;
    final companion = (splitVisible && sourceTab != null)
        ? companionTabFor(sourceTab)
        : null;
    if (companion != null &&
        !companion.isDisposed &&
        !companion.readOnly &&
        !companion.meta.isBook &&
        (!requireInfinite || companion.meta.isInfinite) &&
        companion.documentId != sourceDocId) {
      board = companion;
    }

    final baseTitle = sourceTitle.trim().isEmpty ? 'Notes' : sourceTitle.trim();
    final suffixPart = ' — $boardSuffix';
    final suffixBytes = utf8.encode(suffixPart).length;
    final baseBudget = (500 - suffixBytes).clamp(32, 460);
    final fittedBase = truncateUtf8Bytes(baseTitle, baseBudget, suffix: '');
    final boardTitle = '$fittedBase$suffixPart';
    final boardTitleLower = boardTitle.toLowerCase();

    if (board == null) {
      bool matchesKind(DocumentKind kind) =>
          requireInfinite ? kind == DocumentKind.infinite : kind != DocumentKind.book;
      DocumentSummary? existingDoc;
      for (final d in allActiveDocuments) {
        if (!d.isDeleted &&
            d.id != sourceDocId &&
            matchesKind(d.kind) &&
            d.title.trim().toLowerCase() == boardTitleLower) {
          existingDoc = d;
          break;
        }
      }
      if (existingDoc == null) {
        try {
          for (final d in repository.listDocuments(trash: false)) {
            if (!d.isDeleted &&
                d.id != sourceDocId &&
                matchesKind(d.kind) &&
                d.title.trim().toLowerCase() == boardTitleLower) {
              existingDoc = d;
              break;
            }
          }
        } catch (_) {}
      }
      if (existingDoc != null) {
        final existingId = existingDoc.id;
        final openExisting = _tabs
            .where((t) => t.documentId == existingId && !t.isDisposed)
            .firstOrNull;
        if (openExisting != null) {
          board = openExisting;
        } else {
          if (!_openingDocumentIds.add(existingId)) return null;
          try {
            final opened = repository.openDocument(existingId);
            final ctrl = _makeController(opened);
            await ctrl.initialize();
            if (_disposed) {
              ctrl.dispose();
              return null;
            }
            _tabs.add(ctrl);
            board = ctrl;
          } finally {
            _openingDocumentIds.remove(existingId);
          }
        }
      } else {
        final opened = repository.createDocument(
          title: boardTitle,
          kind: DocumentKind.infinite,
          background: PageBackground.dotted,
        );
        if (_disposed) return null;
        final newId = opened.document.id;
        _openingDocumentIds.add(newId);
        try {
          final ctrl = _makeController(opened);
          await ctrl.initialize();
          if (_disposed) {
            ctrl.dispose();
            return null;
          }
          _tabs.add(ctrl);
          board = ctrl;
        } finally {
          _openingDocumentIds.remove(newId);
        }
      }
    }
    if (_disposed || board.isDisposed) return null;
    return (board: board, baseTitle: baseTitle);
  }

  Future<bool> _presentStudyBoardAfterPin(
    EditorController board,
    double viewportWidth,
  ) async {
    final splitVisible = viewportWidth >= kSplitScreenMinWidth;
    var openedInSplit =
        splitVisible &&
        isSplitScreen &&
        (identical(activeTab, board) || identical(secondaryTab, board));
    if (splitVisible && activeTab != null && !identical(activeTab, board)) {
      final prevSecondary = secondaryTab;
      if (prevSecondary != null &&
          !prevSecondary.isDisposed &&
          !identical(prevSecondary, board)) {
        final prevSaved = await prevSecondary.flush();
        if (!prevSaved) {
          throw MeowoException(
            'save_failed',
            'Unable to save the split document before switching.',
          );
        }
      }
      if (!_disposed &&
          !board.isDisposed &&
          activeTab != null &&
          !identical(activeTab, board)) {
        board.ensureForegroundResources();
        secondaryTab = board;
        openedInSplit = true;
      }
    } else if (!openedInSplit) {
      releaseBackgroundTabResources();
    }
    _notifyShell();
    unawaited(refresh(reloadReadingProgress: false));
    return openedInSplit;
  }

  /// Synthesizes a structured Book-to-Mindmap DAG (root + chapters + highlighted
  /// excerpts + live auto-routing Bézier connectors) onto the companion dot-grid
  /// Infinite Study Board with non-destructive incremental deduplication.
  ///
  /// On wide viewports (`>= kSplitScreenMinWidth`), reveals the Study Board side
  /// by side in Split View; on phones, switches directly to the Study Board so
  /// the user can immediately explore and interact with the mindmap.
  Future<
    ({
      EditorController board,
      bool openedInSplit,
      int cardsAdded,
      int chaptersAdded,
      int excerptsAdded,
      int skippedDuplicates,
    })?
  >
  synthesizeBookMindmap({
    required EditorController bookController,
    required List<MindmapExcerptInput> excerpts,
    bool populatedChaptersOnly = true,
    required double viewportWidth,
    String boardSuffix = 'Study Board',
    String untitledFallback = 'Untitled',
    String Function(int startPage, int endPage)? pageGroupLabel,
  }) async {
    if (_disposed || readOnly || _pinningExcerpt || bookController.isDisposed) {
      return null;
    }
    _pinningExcerpt = true;
    try {
      await bookController.loadReaderInfo();
      if (_disposed || bookController.isDisposed) return null;
      final outline = bookController.readerInfo?.outline ?? const [];
      final hasNonEmptyExcerpts = excerpts.any((e) => e.text.trim().isNotEmpty);
      if (!hasNonEmptyExcerpts && countMindmapOutlineNodes(outline) == 0) {
        return null;
      }
      final resolved = await _resolveOrCreateStudyBoard(
        sourceDocId: bookController.documentId,
        sourceTitle: bookController.meta.title,
        viewportWidth: viewportWidth,
        boardSuffix: boardSuffix,
        requireInfinite: true,
      );
      if (resolved == null) return null;
      final board = resolved.board;
      final boardPage = board.page;
      if (boardPage == null || !board.hasEditableLayer) {
        throw MeowoException(
          'layer_locked',
          'Unable to synthesize mindmap onto the Study Board.',
        );
      }

      final sourceToDoc = <int, int>{};
      for (var i = 0; i < bookController.pages.length; i++) {
        final s = bookController.pages[i];
        if (!s.isNotePage && s.sourceIndex != null) {
          sourceToDoc[s.sourceIndex!] = i;
        }
      }
      final plan = synthesizeBookMindmapPlan(
        boardPage: boardPage,
        bookTitle: resolved.baseTitle,
        bookAuthor: bookController.meta.book?.author,
        outline: outline,
        sourceToDocIndex: sourceToDoc,
        excerpts: excerpts,
        populatedChaptersOnly: populatedChaptersOnly,
        darkPaper: board.paperTone.isDark,
        untitledFallback: untitledFallback,
        pageGroupLabel: pageGroupLabel,
      );

      if (!plan.isEmpty) {
        board.applySynthesizedMindmap(
          newCards: plan.newCards,
          newConnectors: plan.newConnectors,
        );
        final saved = await board.flush();
        if (!saved) {
          throw MeowoException(
            'save_failed',
            'Unable to save the synthesized Mindmap.',
          );
        }
      }
      if (_disposed || board.isDisposed) return null;

      final splitVisible = viewportWidth >= kSplitScreenMinWidth;
      final bool openedInSplit;
      if (splitVisible) {
        openedInSplit = await _presentStudyBoardAfterPin(board, viewportWidth);
      } else {
        await _activateController(board);
        openedInSplit = false;
      }
      return (
        board: board,
        openedInSplit: openedInSplit,
        cardsAdded: plan.cardsAdded,
        chaptersAdded: plan.chaptersAdded,
        excerptsAdded: plan.excerptsAdded,
        skippedDuplicates: plan.skippedDuplicates,
      );
    } finally {
      _pinningExcerpt = false;
    }
  }

  /// Appends a user-authored Markdown excerpt card directly onto an explicit
  /// target Note or Infinite Canvas without auto-creating unsolicited boards or
  /// hijacking split screen.
  Future<({String documentId, String title, bool visibleInSplit})?>
  sendExcerptToDocument({
    required String targetDocId,
    required String markdown,
  }) async {
    if (_disposed || readOnly || _pinningExcerpt) return null;
    final trimmed = markdown.trim();
    if (trimmed.isEmpty || targetDocId.isEmpty) return null;

    _pinningExcerpt = true;
    EditorController? tempController;
    try {
      EditorController? existing;
      for (final tab in _tabs) {
        if (!tab.isDisposed && tab.documentId == targetDocId) {
          existing = tab;
          break;
        }
      }
      final EditorController target;
      if (existing != null) {
        target = existing;
      } else {
        final opened = repository.openDocument(targetDocId);
        if (_disposed) return null;
        tempController = _makeController(opened);
        await tempController.initialize();
        if (_disposed) return null;
        target = tempController;
      }
      final added = target.addCustomMarkdownCard(markdown: trimmed);
      if (added == null) {
        throw MeowoException(
          'layer_locked',
          'Unable to add card onto the target document.',
        );
      }
      final saved = await target.flush();
      if (!saved) {
        throw MeowoException(
          'save_failed',
          'Unable to save card to target document.',
        );
      }
      if (_disposed) return null;
      final title = target.meta.title;
      final visibleInSplit = isSplitScreen &&
          (activeTab?.documentId == targetDocId ||
              secondaryTab?.documentId == targetDocId);
      return (
        documentId: targetDocId,
        title: title,
        visibleInSplit: visibleInSplit,
      );
    } finally {
      tempController?.dispose();
      _pinningExcerpt = false;
    }
  }

  /// Creates a new Note or Infinite Canvas on explicit user request and
  /// appends [markdown] onto its first page without leaving the current reader.
  Future<({String documentId, String title, bool visibleInSplit})?>
  createDocumentWithExcerpt({
    required String title,
    required DocumentKind kind,
    required String markdown,
  }) async {
    if (_disposed || readOnly || _pinningExcerpt) return null;
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) return null;
    final background = kind == DocumentKind.infinite
        ? PageBackground.dotted
        : PageBackground.blank;
    final opened = repository.createDocument(
      title: cleanTitle,
      kind: kind,
      background: background,
    );
    if (!_disposed) {
      unawaited(refresh(reloadFolders: false, reloadReadingProgress: false));
    }
    return sendExcerptToDocument(
      targetDocId: opened.document.id,
      markdown: markdown,
    );
  }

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
  }) async {
    if (_disposed ||
        !pageWidth.isFinite ||
        !pageHeight.isFinite ||
        pageWidth <= 0 ||
        pageHeight <= 0 ||
        bookSourceIndex < 0 ||
        !normalizedCrop.isFinite) {
      return null;
    }
    final l = normalizedCrop.left.clamp(0.0, 0.96);
    final t = normalizedCrop.top.clamp(0.0, 0.96);
    final r = normalizedCrop.right.clamp(l + 0.04, 1.0);
    final b = normalizedCrop.bottom.clamp(t + 0.04, 1.0);

    final cropPtsW = math.max(8.0, (r - l) * pageWidth);
    final cropPtsH = math.max(8.0, (b - t) * pageHeight);
    const maxPixels = 2200.0 * 2200.0;
    const desiredScale = 2.5;
    final areaScale = math.sqrt(maxPixels / (cropPtsW * cropPtsH));
    final axisScale = 3800.0 / math.max(cropPtsW, cropPtsH);
    final scale = math
        .min(desiredScale, math.min(areaScale, axisScale))
        .clamp(0.1, 3.0)
        .toDouble();

    final maxW = math.max(16, (pageWidth * scale).round());
    final maxH = math.max(16, (pageHeight * scale).round());
    final clipX = (l * pageWidth * scale).floor().clamp(0, maxW - 1).toInt();
    final clipY = (t * pageHeight * scale).floor().clamp(0, maxH - 1).toInt();
    final clipW =
        (cropPtsW * scale).ceil().clamp(16, math.max(16, maxW - clipX)).toInt();
    final clipH =
        (cropPtsH * scale).ceil().clamp(16, math.max(16, maxH - clipY)).toInt();

    final rendered = await repository.renderBookPageRgba(
      sourceDocId,
      bookSourceIndex,
      scale: scale,
      clipX: clipX,
      clipY: clipY,
      clipW: clipW,
      clipH: clipH,
    );
    if (rendered == null || rendered.width <= 0 || rendered.height <= 0) {
      throw MeowoException(
        'render_failed',
        'Unable to render the selected book region.',
      );
    }
    final pngBytes = await rgbaPixelsToPngBytes(
      rendered.pixels,
      rendered.width,
      rendered.height,
    );
    if (pngBytes == null || pngBytes.isEmpty) {
      throw MeowoException(
        'render_failed',
        'Unable to encode the cropped region as PNG.',
      );
    }
    return pngBytes;
  }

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
  }) async {
    if (_disposed || readOnly || _pinningExcerpt) return null;
    if (!pageWidth.isFinite ||
        !pageHeight.isFinite ||
        pageWidth <= 0 ||
        pageHeight <= 0 ||
        bookSourceIndex < 0 ||
        !normalizedCrop.isFinite) {
      return null;
    }
    final l = normalizedCrop.left.clamp(0.0, 0.96);
    final t = normalizedCrop.top.clamp(0.0, 0.96);
    final r = normalizedCrop.right.clamp(l + 0.04, 1.0);
    final b = normalizedCrop.bottom.clamp(t + 0.04, 1.0);

    _pinningExcerpt = true;
    File? tempFile;
    try {
      // Bound BOTH pixel area (<= 2200*2200) AND single-axis dimension (<= 3800
      // safely below native kMaxTileDimension = 4096) for A0/poster PDFs.
      final cropPtsW = math.max(8.0, (r - l) * pageWidth);
      final cropPtsH = math.max(8.0, (b - t) * pageHeight);
      const maxPixels = 2200.0 * 2200.0;
      const desiredScale = 2.5;
      final areaScale = math.sqrt(maxPixels / (cropPtsW * cropPtsH));
      final axisScale = 3800.0 / math.max(cropPtsW, cropPtsH);
      final scale = math
          .min(desiredScale, math.min(areaScale, axisScale))
          .clamp(0.1, 3.0)
          .toDouble();

      final maxW = math.max(16, (pageWidth * scale).round());
      final maxH = math.max(16, (pageHeight * scale).round());
      final clipX = (l * pageWidth * scale).floor().clamp(0, maxW - 1).toInt();
      final clipY = (t * pageHeight * scale).floor().clamp(0, maxH - 1).toInt();
      final clipW =
          (cropPtsW * scale).ceil().clamp(16, math.max(16, maxW - clipX)).toInt();
      final clipH =
          (cropPtsH * scale).ceil().clamp(16, math.max(16, maxH - clipY)).toInt();

      final rendered = await repository.renderBookPageRgba(
        sourceDocId,
        bookSourceIndex,
        scale: scale,
        clipX: clipX,
        clipY: clipY,
        clipW: clipW,
        clipH: clipH,
      );
      if (rendered == null || rendered.width <= 0 || rendered.height <= 0) {
        throw MeowoException(
          'render_failed',
          'Unable to render the selected book region.',
        );
      }
      final pngBytes = await rgbaPixelsToPngBytes(
        rendered.pixels,
        rendered.width,
        rendered.height,
      );
      if (pngBytes == null || pngBytes.isEmpty) {
        throw MeowoException(
          'render_failed',
          'Unable to encode the cropped region as PNG.',
        );
      }

      final resolved = await _resolveOrCreateStudyBoard(
        sourceDocId: sourceDocId,
        sourceTitle: sourceTitle,
        viewportWidth: viewportWidth,
        boardSuffix: boardSuffix,
      );
      if (resolved == null) return null;
      final board = resolved.board;
      if (!board.hasEditableLayer) {
        throw MeowoException(
          'layer_locked',
          'Unable to pin visual snapshot onto the Study Board.',
        );
      }

      tempFile = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}meowo-clip-${IdGenerator.next()}.png',
      );
      await tempFile.writeAsBytes(pngBytes, flush: true);

      final asset = await repository.addAssetFromFile(
        board.documentId,
        tempFile.path,
        name: 'clip-p${sourceDocumentPageIndex + 1}.png',
        mime: 'image/png',
        kind: 'image',
      );
      if (_disposed || board.isDisposed) {
        // Best-effort orphan cleanup because no ImageElement was added yet.
        try {
          repository.deleteAsset(board.documentId, asset.id);
        } catch (_) {}
        return null;
      }

      final added = board.addVisualExcerptCard(
        assetId: asset.id,
        aspectRatio: rendered.width / rendered.height,
        sourceTitle: resolved.baseTitle,
        sourcePageIndex: sourceDocumentPageIndex,
        normalizedRegion: Rect.fromLTRB(l, t, r, b),
      );
      if (added == null) {
        try {
          repository.deleteAsset(board.documentId, asset.id);
        } catch (_) {}
        throw MeowoException(
          'layer_locked',
          'Unable to pin visual snapshot onto the Study Board.',
        );
      }
      final saved = await board.flush();
      if (!saved) {
        throw MeowoException(
          'save_failed',
          'Unable to save pinned visual snapshot to Study Board.',
        );
      }
      if (_disposed || board.isDisposed) return null;
      final openedInSplit = await _presentStudyBoardAfterPin(
        board,
        viewportWidth,
      );
      return (board: board, openedInSplit: openedInSplit);
    } finally {
      if (tempFile != null) {
        try {
          if (await tempFile.exists()) await tempFile.delete();
        } catch (_) {}
      }
      _pinningExcerpt = false;
    }
  }

  /// Navigates to any cross-feature [SourceRef]: opens the linked document at
  /// its exact page, or switches to the Memos section when referencing a memo.
  Future<bool> openSourceRef(SourceRef ref) async {
    if (_disposed) return false;
    if (ref.hasDocument) {
      try {
        // Do not silently revive or open soft-deleted (trashed) documents.
        final trashed = repository.listDocuments(trash: true);
        if (trashed.any((d) => d.id == ref.documentId)) {
          return false;
        }
        await openDocumentAtPage(ref.documentId!, pageIndex: ref.pageIndex);
        return true;
      } catch (error) {
        if (error is MeowoException && error.code == 'save_failed') {
          rethrow;
        }
        // Fall through to memo if document was deleted/purged.
      }
    }
    if (ref.hasMemo) {
      try {
        repository.getMemo(ref.memoId!);
      } catch (_) {
        return false;
      }
      if (activeTab != null) {
        try {
          await showLibrary();
        } catch (_) {
          return false;
        }
        if (activeTab != null) return false;
      }
      memoController.focusMemo(ref.memoId!);
      setHomeSection(HomeSection.memo);
      return true;
    }
    return false;
  }

  Future<void> activateTab(EditorController tab) async {
    if (!_tabs.contains(tab)) return;
    if (isSplitScreen) {
      if (identical(tab, activeTab)) {
        setSplitFocusSecondary(false);
        return;
      }
      if (identical(tab, secondaryTab)) {
        setSplitFocusSecondary(true);
        return;
      }
      if (splitFocusSecondary) {
        final prev = secondaryTab;
        if (prev != null && !prev.isDisposed) {
          final saved = await prev.flush();
          if (!saved) {
            throw MeowoException('save_failed', 'Unable to save the secondary document.');
          }
        }
        secondaryTab = tab;
        tab.ensureForegroundResources();
        _notifyShell();
        return;
      }
    }
    await _activateController(tab, touchOpened: true);
  }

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
    var allSaved = true;
    for (final hook in List<VoidCallback>.of(_backgroundFlushHooks)) {
      try {
        hook();
      } catch (_) {
        allSaved = false;
      }
    }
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
    var allSaved = true;
    for (final hook in List<VoidCallback>.of(_backgroundFlushHooks)) {
      try {
        hook();
      } catch (_) {
        allSaved = false;
      }
    }
    final snapshot = List<EditorController>.of(_tabs);
    for (final tab in snapshot) {
      if (tab.isDisposed) continue;
      final saved = await tab.flush();
      if (!saved) allSaved = false;
    }
    return allSaved;
  }

  Future<void> showLibrary() async {
    final current = activeTab;
    final companion = secondaryTab;
    if (current == null && companion == null) return;
    if (current != null) {
      final saved = await current.flush();
      if (!saved) throw MeowoException('save_failed', 'Unable to save the current document.');
    }
    if (companion != null && !identical(companion, current)) {
      final saved = await companion.flush();
      if (!saved) throw MeowoException('save_failed', 'Unable to save the split document.');
    }
    if (_disposed) return;
    // Another tab may have been activated while flushing; do not discard it.
    if (!identical(activeTab, current) || !identical(secondaryTab, companion)) {
      return;
    }
    final syncIds = <String>{
      for (final tab in _tabs) tab.documentId,
      if (current != null) current.documentId,
      if (companion != null) companion.documentId,
    };
    activeTab = null;
    secondaryTab = null;
    splitScreenOpen = false;
    splitFocusSecondary = false;
    _syncReadingPositions(syncIds);
    _notifyShell();
    _flushDeferredCatalogNotify();
    await refresh(
      awaitReadingProgress: false,
      syncReadingDocumentIds: syncIds,
      silent: true,
    );
  }

  Future<void> closeTab(EditorController tab) async {
    if (!_tabs.contains(tab)) {
      _notifyShell();
      return;
    }
    if (!tab.isDisposed) {
      final saved = await tab.flush();
      if (!saved) {
        throw MeowoException(
          'save_failed',
          'Unable to save the current document.',
        );
      }
    }
    if (_disposed) return;
    final index = _tabs.indexOf(tab);
    if (index < 0) {
      _notifyShell();
      return;
    }
    final syncIds = <String>{for (final other in _tabs) other.documentId, tab.documentId};
    _tabs.removeAt(index);
    if (identical(secondaryTab, tab)) {
      secondaryTab = null;
      splitScreenOpen = false;
      splitFocusSecondary = false;
    }
    if (activeTab == tab) {
      if (secondaryTab != null && _tabs.contains(secondaryTab)) {
        activeTab = secondaryTab;
        secondaryTab = null;
        splitScreenOpen = false;
        splitFocusSecondary = false;
      } else {
        activeTab = _tabs.isEmpty
            ? null
            : _tabs[(index - 1).clamp(0, _tabs.length - 1).toInt()];
        if (activeTab == null) {
          splitScreenOpen = false;
          splitFocusSecondary = false;
        }
      }
    }
    if (!tab.isDisposed) {
      tab.dispose();
    }
    _syncReadingPositions(syncIds);
    _notifyShell();
    if (activeTab == null) {
      _flushDeferredCatalogNotify();
    }
    await refresh(reloadReadingProgress: false);
  }

  /// Atomically restores the entire local workspace from a verified
  /// `.meowo-vault` backup file. Verifies every open tab flushes cleanly first
  /// (aborting without destroying unsaved edits if any flush fails), closes all
  /// open tabs & background render workers, preserves the previous workspace in
  /// `archive/pre-restore-*`, and reloads library, folders, preferences,
  /// reading progress, todos, and memos.
  Future<WorkspaceBackupRestoreResult> restoreFromBackup(
    String sourcePath,
  ) async {
    if (readOnly) {
      throw MeowoException(
        'workspace_read_only',
        'The library is open read-only in another instance',
      );
    }
    // 1. Flush background hooks (e.g. MemoDetailScreen debounced edits) and
    //    ALL open tabs before disposing any of them or touching disk.
    for (final hook in List<VoidCallback>.of(_backgroundFlushHooks)) {
      try {
        hook();
      } catch (_) {}
    }
    final tabsSnapshot = List<EditorController>.of(_tabs);
    for (final tab in tabsSnapshot) {
      final saved = await tab.flush();
      if (!saved) {
        throw MeowoException(
          'save_failed',
          'Unable to save open documents before restoring backup.',
        );
      }
      if (_disposed) {
        throw MeowoException('invalid_handle', 'Workspace has been disposed.');
      }
    }

    // 2. Dispose and clear open tabs + stale session caches FIRST so no live
    //    tab callback/timer can lazily respawn worker isolates while shutting
    //    down pre-restore handles.
    for (final tab in List<EditorController>.of(_tabs)) {
      tab.dispose();
    }
    _tabs.clear();
    activeTab = null;
    secondaryTab = null;
    splitScreenOpen = false;
    splitFocusSecondary = false;
    _readingPositions.clear();
    _coverSettings.clear();
    _purgedDocumentIds.clear();
    _knownActiveDocs.clear();
    embeddedTaskCache.clear();
    _readingProgressGeneration++;

    // 3. Shut down persistent worker isolates and await clean native handle
    //    closure before swapping workspace.sqlite + blobs/.
    await repository.resetRenderWorker();
    if (_disposed) {
      throw MeowoException('invalid_handle', 'Workspace has been disposed.');
    }

    final result = repository.restoreWorkspaceBackup(sourcePath);
    if (_disposed) return result;

    _workspaceEpoch++;
    info = repository.workspaceInfo();
    _loadPreferences();
    _themeLocaleNotifier.emit();

    await refresh(reloadFolders: true, reloadReadingProgress: true);
    if (selectedFolderId != null &&
        !folders.any((f) => f.id == selectedFolderId)) {
      selectedFolderId = null;
      await refresh(reloadFolders: false, reloadReadingProgress: false);
    }
    if (_todoController != null) {
      _todoController!.refresh();
    }
    if (_memoController != null) {
      _memoController!.refresh();
    }
    _notify();
    return result;
  }

  Future<void> _flushTabs(Iterable<String> ids) async {
    final idSet = ids.toSet();
    final matching = _tabs.where((tab) => idSet.contains(tab.documentId)).toList();
    for (final tab in matching) {
      final saved = await tab.flush();
      if (!saved) {
        throw MeowoException('save_failed', 'Unable to save the document before removing it.');
      }
    }
  }

  void _dropTabs(Iterable<String> ids) {
    final idSet = ids.toSet();
    final matching = _tabs.where((tab) => idSet.contains(tab.documentId)).toList();
    if (matching.isEmpty) return;
    for (final tab in matching) {
      _tabs.remove(tab);
      if (!tab.isDisposed) {
        tab.dispose();
      }
    }
    if (secondaryTab != null && !_tabs.contains(secondaryTab)) {
      secondaryTab = null;
      splitScreenOpen = false;
      splitFocusSecondary = false;
    }
    if (activeTab != null && !_tabs.contains(activeTab)) {
      activeTab = secondaryTab ?? (_tabs.isEmpty ? null : _tabs.last);
      if (identical(activeTab, secondaryTab)) {
        secondaryTab = null;
        splitScreenOpen = false;
        splitFocusSecondary = false;
      }
      if (activeTab == null) {
        splitScreenOpen = false;
        splitFocusSecondary = false;
      }
    }
    _notifyShell();
    if (activeTab == null) {
      _flushDeferredCatalogNotify();
    }
  }

  Future<void> renameDocument(String id, String title) async {
    // Flush ALL open tabs with pending edits or active inline editing before
    // native [[Wiki-Link]] refactoring mutates disk, aborting on save failure
    // so local edits can never race or be clobbered.
    for (final openTab in List<EditorController>.of(_tabs)) {
      if (!openTab.isDisposed &&
          (openTab.hasUnsavedChanges || openTab.isInlineEditing)) {
        final saved = await openTab.flush();
        if (!saved) {
          throw MeowoException(
            'save_failed',
            'Unable to save pending edits before renaming.',
          );
        }
      }
    }
    if (_disposed) return;
    final result = repository.renameDocument(id, title);
    final tab = _tabs.where((t) => t.documentId == id).firstOrNull;
    tab?.applyExternalMeta(title: result.title, updatedAt: result.updatedAt);
    final cached = _knownActiveDocs[id];
    if (cached != null) {
      _knownActiveDocs[id] = DocumentSummary(
        id: cached.id,
        title: result.title,
        kind: cached.kind,
        folderId: cached.folderId,
        favorite: cached.favorite,
        pageCount: cached.pageCount,
        author: cached.author,
        bookFormat: cached.bookFormat,
        createdAt: cached.createdAt,
        updatedAt: result.updatedAt,
        lastOpened: cached.lastOpened,
        deletedAt: cached.deletedAt,
      );
    }
    final modifiedDocIds = result.updatedDocumentIds.toSet();
    if (modifiedDocIds.isNotEmpty) {
      for (final openTab in _tabs) {
        if (!openTab.isDisposed && modifiedDocIds.contains(openTab.documentId)) {
          openTab.reloadCurrentPageFromDisk();
        }
      }
    }
    if (_memoController != null) _memoController!.refresh();
    if (_todoController != null) _todoController!.refresh();
    await refresh(reloadReadingProgress: false);
  }

  Future<void> toggleFavorite(String id) async {
    repository.toggleFavorite(id);
    final cached = _knownActiveDocs[id];
    if (cached != null) {
      _knownActiveDocs[id] = DocumentSummary(
        id: cached.id,
        title: cached.title,
        kind: cached.kind,
        folderId: cached.folderId,
        favorite: !cached.favorite,
        createdAt: cached.createdAt,
        updatedAt: cached.updatedAt,
        lastOpened: cached.lastOpened,
        deletedAt: cached.deletedAt,
        pageCount: cached.pageCount,
        bookFormat: cached.bookFormat,
        author: cached.author,
        snippets: cached.snippets,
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
  }

  Future<void> purgeDocument(String id) async {
    await _flushTabs([id]);
    repository.purgeDocument(id);
    _cleanupPurgedDocumentSettings([id]);
    _dropTabs([id]);
    if (_trashDocumentCount > 0) _trashDocumentCount--;
    await refresh(reloadReadingProgress: false);
  }

  /// Deletes reading/bookmark settings for permanently removed documents.
  /// [repository.setSetting] with a null value deletes the setting row in the
  /// native core; failures are ignored so a completed purge never turns into
  /// an error. Trash/restore flows intentionally never call this.
  void _cleanupPurgedDocumentSettings(Iterable<String> ids) {
    final targets = ids.where((id) => id.isNotEmpty).toList();
    if (targets.isEmpty) return;
    // Invalidate any in-flight settings load started before the purge so a
    // stale snapshot cannot resurrect removed progress/bookmarks.
    _readingProgressGeneration++;
    var removedProgress = false;
    for (final id in targets) {
      _purgedDocumentIds.add(id);
      for (final key in [
        readingSettingKey(id),
        bookmarksSettingKey(id),
        'cover.$id',
        audioNotesSettingKey(id),
      ]) {
        try {
          repository.setSetting(key, null);
        } catch (_) {
          // Best-effort cleanup must not turn a successful purge into an error.
        }
      }
      if (_readingPositions.remove(id) != null) removedProgress = true;
      if (_coverSettings.remove(id) != null) removedProgress = true;
    }
    if (removedProgress) _notifyCatalog();
  }

  Future<void> createFolder(String name, {String? parentId}) async {
    repository.createFolder(name, parentId: parentId);
    await refresh(reloadReadingProgress: false);
  }

  Future<void> renameFolder(String id, String name) async {
    repository.renameFolder(id, name);
    await refresh(reloadReadingProgress: false);
  }

  Future<void> deleteFolder(String id) async {
    repository.deleteFolder(id);
    if (selectedFolderId == id) selectedFolderId = null;
    if (_loadedFolderId == id) _loadedFolderId = null;
    var updatedKnown = false;
    for (final entry in _knownActiveDocs.entries.toList()) {
      final doc = entry.value;
      if (doc.folderId == id) {
        _knownActiveDocs[entry.key] = DocumentSummary(
          id: doc.id,
          title: doc.title,
          kind: doc.kind,
          folderId: null,
          favorite: doc.favorite,
          createdAt: doc.createdAt,
          updatedAt: doc.updatedAt,
          lastOpened: doc.lastOpened,
          deletedAt: doc.deletedAt,
          pageCount: doc.pageCount,
          bookFormat: doc.bookFormat,
          author: doc.author,
          snippets: doc.snippets,
        );
        updatedKnown = true;
      }
    }
    if (updatedKnown) _recomputeActiveCountsFromCache();
    await refresh(reloadReadingProgress: false);
  }

  Future<void> moveDocument(String id, String? folderId) async {
    repository.moveDocument(id, folderId);
    final cached = _knownActiveDocs[id];
    if (cached != null) {
      _knownActiveDocs[id] = DocumentSummary(
        id: cached.id,
        title: cached.title,
        kind: cached.kind,
        folderId: folderId,
        favorite: cached.favorite,
        createdAt: cached.createdAt,
        updatedAt: cached.updatedAt,
        lastOpened: cached.lastOpened,
        deletedAt: cached.deletedAt,
        pageCount: cached.pageCount,
        bookFormat: cached.bookFormat,
        author: cached.author,
        snippets: cached.snippets,
      );
      _recomputeActiveCountsFromCache();
    }
    await refresh(reloadReadingProgress: false);
  }

  Future<void> bulkFavorite(Iterable<String> ids, bool favorite) async {
    final list = ids.toList();
    repository.bulkDocumentAction(list, favorite ? 'favorite' : 'unfavorite');
    var updated = false;
    for (final id in list) {
      final cached = _knownActiveDocs[id];
      if (cached != null && cached.favorite != favorite) {
        _knownActiveDocs[id] = DocumentSummary(
          id: cached.id,
          title: cached.title,
          kind: cached.kind,
          folderId: cached.folderId,
          favorite: favorite,
          createdAt: cached.createdAt,
          updatedAt: cached.updatedAt,
          lastOpened: cached.lastOpened,
          deletedAt: cached.deletedAt,
          pageCount: cached.pageCount,
          bookFormat: cached.bookFormat,
          author: cached.author,
          snippets: cached.snippets,
        );
        updated = true;
      }
    }
    if (updated) _recomputeActiveCountsFromCache();
    await refresh(reloadReadingProgress: false);
  }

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
  }

  Future<void> bulkMove(Iterable<String> ids, String? folderId) async {
    final list = ids.toList();
    repository.bulkDocumentAction(list, 'move', folderId: folderId ?? '');
    final normalizedFolder =
        (folderId != null && folderId.isNotEmpty) ? folderId : null;
    var updated = false;
    for (final id in list) {
      final cached = _knownActiveDocs[id];
      if (cached != null && cached.folderId != normalizedFolder) {
        _knownActiveDocs[id] = DocumentSummary(
          id: cached.id,
          title: cached.title,
          kind: cached.kind,
          folderId: normalizedFolder,
          favorite: cached.favorite,
          createdAt: cached.createdAt,
          updatedAt: cached.updatedAt,
          lastOpened: cached.lastOpened,
          deletedAt: cached.deletedAt,
          pageCount: cached.pageCount,
          bookFormat: cached.bookFormat,
          author: cached.author,
          snippets: cached.snippets,
        );
        updated = true;
      }
    }
    if (updated) _recomputeActiveCountsFromCache();
    await refresh(reloadReadingProgress: false);
  }

  Future<void> bulkPurge(Iterable<String> ids) async {
    final list = ids.toList();
    await _flushTabs(list);
    final purged = repository.bulkPurgeDocuments(list);
    _cleanupPurgedDocumentSettings(purged);
    _dropTabs(purged);
    var removedKnown = 0;
    for (final id in purged) {
      if (_knownActiveDocs.remove(id) != null) removedKnown++;
    }
    final purgedFromTrash = purged.length - removedKnown;
    if (purgedFromTrash > 0) {
      _trashDocumentCount = math.max(0, _trashDocumentCount - purgedFromTrash);
    }
    if (removedKnown > 0) _recomputeActiveCountsFromCache();
    await refresh(reloadReadingProgress: false);
  }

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
  }) async {
    if (readOnly) {
      throw MeowoException('workspace_read_only', 'The library is open read-only.');
    }
    if (importing && !_importBatch) {
      throw MeowoException('import_in_progress', 'Another import is already running.');
    }
    importing = true;
    importKind = kind;
    importPhase = 'reading';
    importProgress = null;
    importCompleted = 0;
    importTotal = 0;
    error = null;
    final generation = ++_importGeneration;
    _notify();

    final progressDir = Directory('$libraryRoot${Platform.pathSeparator}.import');
    final progressPath =
        '${progressDir.path}${Platform.pathSeparator}progress-${DateTime.now().microsecondsSinceEpoch}.json';
    try {
      await progressDir.create(recursive: true);
    } catch (_) {
      // The core also tries to create the directory; progress is best effort.
    }
    _importPollTimer?.cancel();
    var polling = false;
    _importPollTimer = Timer.periodic(const Duration(milliseconds: 180), (_) async {
      if (polling || _disposed || generation != _importGeneration) return;
      polling = true;
      try {
        final file = File(progressPath);
        if (!await file.exists()) return;
        if (_disposed || generation != _importGeneration) return;
        final text = await file.readAsString();
        if (text.isEmpty || _disposed || generation != _importGeneration) return;
        final data = jsonDecode(text);
        if (data is! Map) return;
        if (_disposed || generation != _importGeneration) return;
        final total = (data['total'] as num?)?.toInt() ?? 0;
        final completed = (data['completed'] as num?)?.toInt() ?? 0;
        importTotal = total;
        importCompleted = completed;
        importPhase = data['phase'] as String? ?? 'rendering';
        importProgress = total > 0 ? (completed / total).clamp(0.0, 1.0) : null;
        _notify();
      } catch (_) {
        // Writers replace the progress file atomically; ignore partial reads.
      } finally {
        polling = false;
      }
    });
    try {
      final ImportResult result;
      if (kind == ImportKind.markdown) {
        result = await repository.importMarkdown(path, progressPath: progressPath);
      } else if (kind == ImportKind.meowo) {
        result = await repository.importDocument(
          path,
          folderId: selectedFolderId,
        );
      } else {
        result = await repository.importBook(
          path,
          password: password,
          progressPath: progressPath,
        );
      }
      if (_disposed) return result;
      await refresh(reloadReadingProgress: false);
      if (_disposed) return result;
      if (openAfterImport) {
        await openDocument(result.id);
      }
      return result;
    } finally {
      _importGeneration++;
      _importPollTimer?.cancel();
      _importPollTimer = null;
      try {
        await File(progressPath).delete();
      } catch (_) {}
      if (!_importBatch) {
        importing = false;
        importKind = null;
      }
      importPhase = 'reading';
      importProgress = null;
      importCompleted = 0;
      importTotal = 0;
      _notify();
    }
  }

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
