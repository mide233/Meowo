part of 'workspace_controller.dart';

extension _WorkspaceControllerCatalog on WorkspaceController {
  Future<void> _bootstrapAsyncImpl() async {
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
      // Silently pre-warm Memos off the UI thread after cold-start Library
      // hydration completes so switching to Memos is instant (0ms SQLite wait).
      if (!_disposed &&
          WidgetsBinding.instance is WidgetsFlutterBinding &&
          !memoController.initialized) {
        unawaited(
          Future<void>.delayed(const Duration(milliseconds: 220), () {
            if (!_disposed && !memoController.initialized) {
              return memoController.ensureInitializedAsync();
            }
          }),
        );
      }
    } catch (_) {
      if (_disposed || catalogGeneration != _catalogGeneration) return;
      await refresh();
    }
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

  void _flushDeferredCatalogNotify() {
    if (_disposed || !_catalogDirtyWhileInEditor) return;
    _catalogDirtyWhileInEditor = false;
    _catalogNotifier.emit();
  }

  void _notifyShell() {
    if (_disposed) return;
    _shellNotifier.emit();
    _notifyListeners();
  }

  void _notifyCatalog() {
    if (_disposed) return;
    if (_shouldDeferCatalogNotify) {
      _catalogDirtyWhileInEditor = true;
    } else {
      _catalogDirtyWhileInEditor = false;
      _catalogNotifier.emit();
    }
    _notifyListeners();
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
    _notifyListeners();
  }

  void _notify() => _notifyAll();

  Future<void> _refreshImpl({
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
    final uncategorized = requestFilter == LibraryFilter.uncategorized;
    final folderId = uncategorized ? null : selectedFolderId;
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
        !uncategorized &&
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
      final fetched = results[0] as List<DocumentSummary>;
      documents = uncategorized
          ? fetched
              .where((d) => d.folderId == null || d.folderId!.isEmpty)
              .toList(growable: false)
          : fetched;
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
              prefix: WorkspaceController._coverKeyPrefix,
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
        final rawCovers = await repository.listSettings(
          prefix: WorkspaceController._coverKeyPrefix,
        );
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

  Future<void> _refreshCatalogSummaryCounts() async {
    if (_disposed) return;
    final generation = _catalogGeneration;
    try {
      final results = await Future.wait<List<DocumentSummary>>([
        repository.listDocumentsAsync(),
        repository.listDocumentsAsync(trash: true),
      ]);
      if (_disposed || generation != _catalogGeneration) return;
      _knownActiveDocs
        ..clear()
        ..addEntries(results[0].map((doc) => MapEntry(doc.id, doc)));
      _trashDocumentCount = results[1].length;
      _recomputeActiveCountsFromCache();
      _notifyCatalog();
    } catch (_) {
      // Preserve existing counts when a summary refresh cannot complete.
    }
  }

  void _recomputeActiveCountsFromCache() {
    _allDocumentCount = _knownActiveDocs.length;
    var favCount = 0;
    var uncategorizedCount = 0;
    final counts = <String, int>{};
    for (final doc in _knownActiveDocs.values) {
      if (doc.favorite) favCount++;
      final fid = doc.folderId;
      if (fid != null && fid.isNotEmpty) {
        counts[fid] = (counts[fid] ?? 0) + 1;
      } else {
        uncategorizedCount++;
      }
    }
    _favoriteDocumentCount = favCount;
    _uncategorizedDocumentCount = uncategorizedCount;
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
      if (!key.startsWith(WorkspaceController._coverKeyPrefix)) continue;
      final documentId = key.substring(WorkspaceController._coverKeyPrefix.length);
      if (documentId.isEmpty || _purgedDocumentIds.contains(documentId)) continue;
      if (entry.value.trim().isEmpty) continue;
      decoded[documentId] = entry.value;
    }
    return decoded;
  }

  Future<void> _setFilterImpl(LibraryFilter value) async {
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

  Future<void> _setFolderImpl(String? id) async {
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

  Future<void> _setLocaleImpl(String? code) async {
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

  Future<void> _setThemeModeImpl(ThemeMode mode) async {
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

  void _setScribbleToEraseImpl(bool enabled) {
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

  void _setSmartStraightHighlighterImpl(bool enabled) {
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

  void _setMultiFingerGesturesImpl(bool enabled) {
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

  void _setQuickShapeGestureImpl(bool enabled) {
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

  void _syncGesturePrefsFromStorageImpl({bool notify = true}) {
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
    final token = ++_activationGeneration;
    final previous = activeTab;
    if (previous != null && previous != controller) {
      final saved = await previous.flush();
      if (_disposed ||
          token != _activationGeneration ||
          !identical(activeTab, previous) ||
          controller.isDisposed ||
          !_tabs.contains(controller)) {
        return;
      }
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
}
