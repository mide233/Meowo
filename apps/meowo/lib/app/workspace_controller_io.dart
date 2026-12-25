part of 'workspace_controller.dart';

extension _WorkspaceControllerIo on WorkspaceController {
  Future<WorkspaceBackupRestoreResult> _restoreFromBackupImpl(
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
    if (!_flushBackgroundHooks()) {
      throw MeowoException(
        'save_failed',
        'Unable to save pending changes before restoring backup.',
      );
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

    final WorkspaceBackupRestoreResult result;
    try {
      result = repository.restoreWorkspaceBackup(sourcePath);
    } catch (_) {
      if (!_disposed) {
        _notifyShell();
        unawaited(refresh(reloadFolders: true, reloadReadingProgress: true));
      }
      rethrow;
    }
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
    await _refreshCatalogSummaryCounts();
    if (_disposed) return result;
    if (_todoController != null) {
      _todoController!.refresh();
    }
    if (_memoController != null) {
      _memoController!.resetVisualCaches();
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

  Future<void> _renameDocumentImpl(String id, String title) async {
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
    if (tab != null) {
      _shellNotifier.emit();
    }
    final cached = _knownActiveDocs[id];
    if (cached != null) {
      _knownActiveDocs[id] = _copyKnownDoc(
        cached,
        title: result.title,
        updatedAt: result.updatedAt,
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

  DocumentSummary _copyKnownDoc(
    DocumentSummary doc, {
    String? title,
    int? updatedAt,
    bool? favorite,
    Object? folderId = _keepFolderId,
  }) {
    return DocumentSummary(
      id: doc.id,
      title: title ?? doc.title,
      kind: doc.kind,
      folderId: identical(folderId, _keepFolderId)
          ? doc.folderId
          : folderId as String?,
      favorite: favorite ?? doc.favorite,
      createdAt: doc.createdAt,
      updatedAt: updatedAt ?? doc.updatedAt,
      lastOpened: doc.lastOpened,
      deletedAt: doc.deletedAt,
      pageCount: doc.pageCount,
      bookFormat: doc.bookFormat,
      author: doc.author,
      snippets: doc.snippets,
    );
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

  Future<void> _deleteFolderImpl(String id) async {
    repository.deleteFolder(id);
    if (selectedFolderId == id) selectedFolderId = null;
    if (_loadedFolderId == id) _loadedFolderId = null;
    var updatedKnown = false;
    for (final entry in _knownActiveDocs.entries.toList()) {
      final doc = entry.value;
      if (doc.folderId == id) {
        _knownActiveDocs[entry.key] = _copyKnownDoc(doc, folderId: null);
        updatedKnown = true;
      }
    }
    if (updatedKnown) _recomputeActiveCountsFromCache();
    await refresh(reloadReadingProgress: false);
  }

  Future<void> _bulkFavoriteImpl(Iterable<String> ids, bool favorite) async {
    final list = ids.toList();
    repository.bulkDocumentAction(list, favorite ? 'favorite' : 'unfavorite');
    var updated = false;
    for (final id in list) {
      final cached = _knownActiveDocs[id];
      if (cached != null && cached.favorite != favorite) {
        _knownActiveDocs[id] = _copyKnownDoc(cached, favorite: favorite);
        updated = true;
      }
    }
    if (updated) _recomputeActiveCountsFromCache();
    await refresh(reloadReadingProgress: false);
  }

  Future<void> _bulkMoveImpl(Iterable<String> ids, String? folderId) async {
    final list = ids.toList();
    repository.bulkDocumentAction(list, 'move', folderId: folderId ?? '');
    final normalizedFolder =
        (folderId != null && folderId.isNotEmpty) ? folderId : null;
    var updated = false;
    for (final id in list) {
      final cached = _knownActiveDocs[id];
      if (cached != null && cached.folderId != normalizedFolder) {
        _knownActiveDocs[id] = _copyKnownDoc(
          cached,
          folderId: normalizedFolder,
        );
        updated = true;
      }
    }
    if (updated) _recomputeActiveCountsFromCache();
    await refresh(reloadReadingProgress: false);
  }

  Future<void> _bulkPurgeImpl(Iterable<String> ids) async {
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

  Future<ImportResult> _importFileImpl({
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
      if (filter != LibraryFilter.all ||
          selectedFolderId != null ||
          query.trim().isNotEmpty) {
        unawaited(_refreshCatalogSummaryCounts());
      }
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
}
