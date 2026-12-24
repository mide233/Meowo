part of 'editor_controller.dart';

extension _EditorControllerScroll on EditorController {
  String? _readSetting(String key, Map<String, String>? prefetched) =>
      prefetched != null ? prefetched[key] : repository.getSetting(key);

  void _loadPaperToneFromStorage([Map<String, String>? prefetched]) {
    try {
      _paperTone = decodePaperTone(
        _readSetting(paperToneSettingKey, prefetched),
      );
    } catch (_) {
      _paperTone = PaperTone.paper;
    }
  }

  void _setPaperToneImpl(PaperTone next) {
    if (_disposed || _paperTone == next) return;
    _paperTone = next;
    if (!readOnly) {
      try {
        repository.setSetting(paperToneSettingKey, encodePaperTone(next));
      } catch (_) {}
    }
    _notify();
  }

  bool _tryToggleTaskCheckboxAtImpl(ui.Offset pagePoint) {
    if (_disposed || readOnly) return false;
    final page = _page;
    if (page == null) return false;
    final hiddenIds = hiddenMindmapElementIds;
    for (var li = page.layers.length - 1; li >= 0; li--) {
      final layer = page.layers[li];
      if (!layer.visible || layer.locked) continue;
      for (var ei = layer.elements.length - 1; ei >= 0; ei--) {
        final el = layer.elements[ei];
        if (hiddenIds.contains(el.id)) continue;
        if (el is! TextElement) continue;
        final hit = _textHitGeometry(el, pagePoint);
        final hitIdx = hitTestMarkdownTaskCheckbox(
          rect: hit.rect,
          markdown: el.markdown,
          fontSize: el.fontSize,
          lineHeight: el.lineHeight,
          align: el.align,
          point: hit.point,
        );
        if (hitIdx != null) {
          final nextMd = toggleMarkdownTaskAt(el.markdown, hitIdx);
          if (nextMd == el.markdown) return false;
          final nextEl = el.copyWith(markdown: nextMd);
          final nextLayer = layer.copyWith(
            elements: [
              for (var k = 0; k < layer.elements.length; k++)
                k == ei ? nextEl : layer.elements[k],
            ],
          );
          final after = page.copyWith(
            layers: [
              for (var k = 0; k < page.layers.length; k++)
                k == li ? nextLayer : page.layers[k],
            ],
          );
          _applyPageChange(after, label: 'toggle_task');
          return true;
        }
      }
    }
    final body = _meta.isInfinite ? null : page.body;
    if (body != null && body.markdown.isNotEmpty) {
      final rect = ui.Rect.fromLTWH(body.x, body.y, body.w, body.h);
      final hitIdx = hitTestMarkdownTaskCheckbox(
        rect: rect,
        markdown: body.markdown,
        fontSize: body.fontSize,
        lineHeight: body.lineHeight,
        align: body.align,
        point: pagePoint,
      );
      if (hitIdx != null) {
        final nextMd = toggleMarkdownTaskAt(body.markdown, hitIdx);
        if (nextMd == body.markdown) return false;
        final after = page.copyWith(body: body.copyWith(markdown: nextMd));
        _applyPageChange(after, label: 'toggle_task');
        return true;
      }
    }
    return false;
  }

  bool _toggleEmbeddedTaskAtImpl({
    required String pageId,
    String? elementId,
    required int taskIndex,
    bool? expectedCompleted,
    String? expectedText,
  }) {
    if (_disposed || readOnly || taskIndex < 0) return false;
    final page = _page;
    if (page == null || page.id != pageId) return false;

    String? verifiedToggle(String markdown) {
      if (expectedCompleted != null || expectedText != null) {
        final lines = markdown.split('\n');
        final regex = RegExp(
          r'^(\s*(?:>\s*)*(?:[-*+]|\d+[.)])\s+\[)([ xX])(\](?=[ \t]))(.*)$',
        );
        var seen = 0;
        String? fence;
        for (final line in lines) {
          final trimmed = line.trimLeft();
          if (fence == null) {
            if (trimmed.startsWith('```')) {
              fence = '```';
              continue;
            }
            if (trimmed.startsWith('~~~')) {
              fence = '~~~';
              continue;
            }
          } else {
            if (trimmed.startsWith(fence)) fence = null;
            continue;
          }
          final m = regex.firstMatch(line);
          if (m == null) continue;
          if (seen == taskIndex) {
            final actualDone = m.group(2)!.toLowerCase() == 'x';
            final actualText = (m.group(4) ?? '').trim();
            if (expectedCompleted != null && actualDone != expectedCompleted) {
              return null;
            }
            if (expectedText != null && actualText != expectedText.trim()) {
              return null;
            }
            break;
          }
          seen++;
        }
      }
      final nextMd = toggleMarkdownTaskAt(markdown, taskIndex);
      return nextMd == markdown ? null : nextMd;
    }

    if (elementId == null) {
      final body = page.body;
      if (body == null) return false;
      final nextMd = verifiedToggle(body.markdown);
      if (nextMd == null) return false;
      _applyPageChange(
        page.copyWith(body: body.copyWith(markdown: nextMd)),
        label: 'toggle_task',
      );
      return true;
    }
    for (var li = 0; li < page.layers.length; li++) {
      final layer = page.layers[li];
      if (!layer.visible || layer.locked) continue;
      for (var ei = 0; ei < layer.elements.length; ei++) {
        final el = layer.elements[ei];
        if (el.id == elementId && el is TextElement) {
          final nextMd = verifiedToggle(el.markdown);
          if (nextMd == null) return false;
          final nextEl = el.copyWith(markdown: nextMd);
          final nextLayer = layer.copyWith(
            elements: [
              for (var k = 0; k < layer.elements.length; k++)
                k == ei ? nextEl : layer.elements[k],
            ],
          );
          final after = page.copyWith(
            layers: [
              for (var k = 0; k < page.layers.length; k++)
                k == li ? nextLayer : page.layers[k],
            ],
          );
          _applyPageChange(after, label: 'toggle_task');
          return true;
        }
      }
    }
    return false;
  }

  void _syncExternalPageImpl(PageModel updated) {
    if (_disposed) return;
    if (_pageCache.containsKey(updated.id) || _page?.id == updated.id) {
      _cachePage(updated);
    }
    if (_page?.id == updated.id) {
      _page = updated;
    }
    _thumbnails.invalidatePage(updated.id);
    _notify();
  }

  String? _hitTestWikiLinkAtImpl(ui.Offset pagePoint, {PageModel? targetPage}) {
    if (_disposed) return null;
    final page = targetPage ?? _page;
    if (page == null) return null;
    final hiddenIds = hiddenMindmapElementIds;
    for (var li = page.layers.length - 1; li >= 0; li--) {
      final layer = page.layers[li];
      if (!layer.visible || layer.opacity <= 0.01) continue;
      for (var ei = layer.elements.length - 1; ei >= 0; ei--) {
        final el = layer.elements[ei];
        if (hiddenIds.contains(el.id)) continue;
        if (el is! TextElement ||
            el.opacity <= 0.01 ||
            !el.markdown.contains('[[')) {
          continue;
        }
        final hit = _textHitGeometry(el, pagePoint);
        final target = hitTestMarkdownWikiLink(
          rect: hit.rect,
          markdown: el.markdown,
          fontSize: el.fontSize,
          lineHeight: el.lineHeight,
          align: el.align,
          point: hit.point,
        );
        if (target != null) return target;
      }
    }
    final body = _meta.isInfinite ? null : page.body;
    if (body != null && body.markdown.contains('[[')) {
      final rect = ui.Rect.fromLTWH(body.x, body.y, body.w, body.h);
      final target = hitTestMarkdownWikiLink(
        rect: rect,
        markdown: body.markdown,
        fontSize: body.fontSize,
        lineHeight: body.lineHeight,
        align: body.align,
        point: pagePoint,
      );
      if (target != null) return target;
    }
    return null;
  }

  Future<int> _bulkDuplicatePagesImpl(Set<String> pageIds) async {
    if (_disposed || readOnly || pageIds.isEmpty) return 0;
    final targets = [
      for (final p in _pages)
        if (pageIds.contains(p.id) && (!_meta.isBook || p.isNotePage)) p.id,
    ];
    var count = 0;
    for (final id in targets) {
      if (_disposed) break;
      final idx = _pages.indexWhere((p) => p.id == id);
      if (idx < 0) continue;
      if (!await goToPage(idx)) break;
      if (!duplicateCurrentPage()) break;
      count++;
    }
    return count;
  }

  Future<int> _bulkDeletePagesImpl(Set<String> pageIds) async {
    if (_disposed || readOnly || pageIds.isEmpty) return 0;
    final removable = [
      for (final p in _pages)
        if (pageIds.contains(p.id) && (!_meta.isBook || p.isNotePage)) p.id,
    ];
    final maxAllowed = _pages.length - 1;
    if (maxAllowed <= 0 || removable.isEmpty) return 0;
    final toDelete = removable.length > maxAllowed
        ? removable.sublist(0, maxAllowed)
        : removable;
    var count = 0;
    for (final id in toDelete.reversed) {
      if (_disposed || _pages.length <= 1) break;
      final idx = _pages.indexWhere((p) => p.id == id);
      if (idx < 0) continue;
      if (!await goToPage(idx)) break;
      if (!deleteCurrentPage()) break;
      count++;
    }
    return count;
  }

  void _loadReadingThemeFromStorage([Map<String, String>? prefetched]) {
    if (!_meta.isBook) {
      _readingTheme = ReadingTheme.paper;
      return;
    }
    try {
      _readingTheme = decodeReadingTheme(
        _readSetting(readerThemeSettingKey, prefetched),
      );
    } catch (_) {
      _readingTheme = ReadingTheme.paper;
    }
  }

  void _setReadingThemeImpl(ReadingTheme next) {
    if (_disposed || !_meta.isBook || _readingTheme == next) return;
    _readingTheme = next;
    if (!readOnly) {
      try {
        repository.setSetting(
          readerThemeSettingKey,
          encodeReadingTheme(next),
        );
      } catch (_) {
        // Keep in-memory theme choice even if workspace setting write fails.
      }
    }
    _notify();
  }

  void _loadReaderLayoutFromStorage([Map<String, String>? prefetched]) {
    if (!_meta.isBook) {
      _readerLayout = ReaderLayout.paged;
      return;
    }
    try {
      _readerLayout = decodeReaderLayout(
        _readSetting(readerLayoutSettingKey, prefetched),
      );
    } catch (_) {
      _readerLayout = ReaderLayout.paged;
    }
  }

  void _setReaderLayoutImpl(ReaderLayout layout) {
    if (_disposed || !_meta.isBook) return;
    if (_readerLayout == layout) return;
    // Commit any active live gesture before validating pending edits so an
    // uncommitted drag/erase cannot be silently dropped when entering scroll.
    _commitLiveGestures();
    // Entering continuous scroll requires a clean flush: callers must flush
    // pending edits first (the screen does this before switching).
    if (layout == ReaderLayout.scroll &&
        (_saveStatus == SaveStatus.failed || _pending.isNotEmpty)) {
      return;
    }
    _readerLayout = layout;
    _debugReaderLayoutSwitches++;
    if (!readOnly) {
      try {
        repository.setSetting(
          readerLayoutSettingKey,
          encodeReaderLayout(layout),
        );
      } catch (_) {
        // Layout persistence is best effort and must never break reading.
      }
    }
    if (layout == ReaderLayout.scroll) {
      _selectedIds.clear();
      _additiveSelection = false;
      _tool = EditorTool.hand;
      _clearTextSelectionState();
      _resetTransformState();
      _resetEraseState();
      _vectorGeneration++;
      _scrollVectorGeneration++;
      _readerWindowGeneration++;
      _scrollAnchorIndex = _pageIndex;
      _readerAnchorGeneration++;
      _scrollWindow.clear();
      _scrollRasters.clear();
      _rasters.clear();
      _clearZoomTile();
      _clearScrollZoomTiles();
      _readerScrollAnchorCandidatePageId = null;
      _scheduleReaderData();
    } else {
      _scrollVectorGeneration++;
      _readerWindowGeneration++;
      _readerAnchorGeneration++;
      _scrollWindow.clear();
      _scrollRasters.clear();
      _clearScrollZoomTiles();
      _readerScrollAnchorCandidatePageId = null;
      _clearTextSelectionState();
      final page = _page;
      if (page != null) {
        _schedulePageResources(page);
      }
      _scheduleReaderData();
    }
    _notify();
  }

  PageModel? _peekReaderPageImpl(int index) {
    if (_disposed || index < 0 || index >= _pages.length) return null;
    final summary = _pages[index];
    final current = _page;
    if (current != null && current.id == summary.id) {
      return _normalizedIndex(current, index);
    }
    final cached = _pageCache[summary.id];
    if (cached != null) return _normalizedIndex(cached, index);
    final pending = _pending.upsertPages[summary.id];
    if (pending != null) return _normalizedIndex(pending, index);
    return null;
  }

  Future<PageModel?> _loadReaderPageModelImpl(
    int index, {
    bool Function()? shouldLoad,
  }) {
    if (_disposed || index < 0 || index >= _pages.length) {
      return Future.value(null);
    }
    final cached = peekReaderPage(index);
    if (cached != null) {
      if (_isScrollReaderActive) _applyReaderWindowAssets(extraIndex: index);
      return Future.value(cached);
    }
    final summary = _pages[index];
    final pageId = summary.id;
    final existing = _readerPageLoadsInFlight[pageId];
    if (existing != null) {
      existing.waiters.add(shouldLoad);
      return existing.future;
    }
    final task = _ReaderPageLoadTask();
    task.waiters.add(shouldLoad);
    _readerPageLoadsInFlight[pageId] = task;
    unawaited(_driveReaderPageLoad(task, index, pageId));
    return task.future;
  }

  void _finishReaderPageLoad(
    _ReaderPageLoadTask task,
    String pageId,
    PageModel? value,
  ) {
    if (identical(_readerPageLoadsInFlight[pageId], task)) {
      _readerPageLoadsInFlight.remove(pageId);
    }
    task.complete(_disposed ? null : value);
  }

  Future<void> _driveReaderPageLoad(
    _ReaderPageLoadTask task,
    int index,
    String pageId,
  ) async {
    // Yield once so callers (including widget initState/build scheduling)
    // never run synchronous repository I/O inside a build phase.
    await Future<void>.value();
    if (_disposed) {
      _finishReaderPageLoad(task, pageId, null);
      return;
    }
    if (!task.hasActiveWaiter) {
      _debugReaderCancelledLoads++;
      _finishReaderPageLoad(task, pageId, null);
      return;
    }
    final cached = peekReaderPage(index);
    if (cached != null && cached.id == pageId) {
      if (_isScrollReaderActive) _applyReaderWindowAssets(extraIndex: index);
      _finishReaderPageLoad(task, pageId, cached);
      return;
    }
    var targetIndex = index;
    if (targetIndex < 0 ||
        targetIndex >= _pages.length ||
        _pages[targetIndex].id != pageId) {
      targetIndex = _pages.indexWhere((page) => page.id == pageId);
      if (targetIndex < 0) {
        _finishReaderPageLoad(task, pageId, null);
        return;
      }
    }
    _debugReaderPageLoads++;
    PageModel? result;
    try {
      final loaded = await repository.getPageAsync(documentId, pageId: pageId);
      if (_disposed) {
        _finishReaderPageLoad(task, pageId, null);
        return;
      }
      if (targetIndex >= _pages.length || _pages[targetIndex].id != pageId) {
        targetIndex = _pages.indexWhere((page) => page.id == pageId);
        if (targetIndex < 0) {
          _finishReaderPageLoad(task, pageId, null);
          return;
        }
      }
      final normalized = _normalizedIndex(loaded, targetIndex);
      _cachePage(normalized);
      result = normalized;
    } catch (_) {
      result = null;
    }
    if (result != null && _isScrollReaderActive) {
      _applyReaderWindowAssets(extraIndex: targetIndex);
    }
    _finishReaderPageLoad(task, pageId, result);
  }

  void _noteReaderScrollAnchorImpl(int index) {
    if (!_isScrollReaderActive) return;
    if (index < 0 || index >= _pages.length) return;
    _readerScrollAnchorCandidatePageId = _pages[index].id;
  }

  bool _syncReaderScrollPageImpl(int index, {bool notify = true}) {
    if (!_isScrollReaderActive) return false;
    if (index < 0 || index >= _pages.length) return false;
    if (_saveStatus == SaveStatus.failed) return false;
    _readerAnchorGeneration++;
    final token = _readerAnchorGeneration;
    final model = peekReaderPage(index);
    if (model == null) {
      final pageId = _pages[index].id;
      unawaited(_loadReaderScrollAnchorModel(index, pageId, token));
      return false;
    }
    return _applyReaderScrollAnchor(index, model, token, notify: notify);
  }

  Future<void> _loadReaderScrollAnchorModel(
    int index,
    String pageId,
    int token,
  ) async {
    final model = await loadReaderPageModel(
      index,
      shouldLoad: () =>
          _isScrollReaderActive &&
          token == _readerAnchorGeneration &&
          _saveStatus != SaveStatus.failed,
    );
    if (model == null || _disposed) return;
    if (token != _readerAnchorGeneration) return;
    if (_saveStatus == SaveStatus.failed) return;
    if (!_isScrollReaderActive) return;
    if (index < 0 ||
        index >= _pages.length ||
        _pages[index].id != pageId ||
        model.id != pageId) {
      return;
    }
    _applyReaderScrollAnchor(index, model, token, notify: true);
  }

  bool _applyReaderScrollAnchor(
    int index,
    PageModel model,
    int token, {
    bool notify = true,
  }) {
    if (_disposed || token != _readerAnchorGeneration) return false;
    if (_saveStatus == SaveStatus.failed) return false;
    if (!_isScrollReaderActive) return false;
    if (index < 0 || index >= _pages.length) return false;
    if (_pages[index].id != model.id) return false;
    final normalized = _normalizedIndex(model, index);
    _readerScrollAnchorCandidatePageId = _pages[index].id;
    final alreadyCurrent =
        _pageIndex == index &&
        _page?.id == normalized.id &&
        identical(_page, normalized);
    if (alreadyCurrent) {
      var changed = false;
      if (_selectedIds.isNotEmpty) {
        _selectedIds.clear();
        changed = true;
      }
      if (_additiveSelection) {
        _additiveSelection = false;
        changed = true;
      }
      if (_hasTextSelectionState()) {
        _clearTextSelectionState();
        changed = true;
      }
      _resetTransformState();
      _resetEraseState();
      if (changed && notify) _notify();
      return true;
    }
    _page = normalized;
    _pageIndex = index;
    _cachePage(normalized);
    final previousActive = _activeLayerId;
    if (previousActive == null || normalized.layerById(previousActive) == null) {
      _activeLayerId =
          normalized.layers.isEmpty ? null : normalized.layers.first.id;
    }
    _selectedIds.clear();
    _additiveSelection = false;
    _clearTextSelectionState();
    _resetTransformState();
    _resetEraseState();
    if (notify) _scheduleReaderData();
    _persistReadingPositionBestEffort();
    if (notify) {
      _lastPageChangeWasScrollAnchor = true;
      try {
        _notify();
      } finally {
        _lastPageChangeWasScrollAnchor = false;
      }
    }
    return true;
  }

  void _updateReaderWindowImpl(
    Iterable<int> pageIndexes, {
    required int anchorIndex,
  }) {
    if (!_isScrollReaderActive || _pages.isEmpty) return;
    final sanitized = <int>{};
    for (final index in pageIndexes) {
      if (index >= 0 && index < _pages.length) sanitized.add(index);
    }
    if (sanitized.isEmpty) {
      final fallback = anchorIndex.clamp(0, _pages.length - 1).toInt();
      sanitized.add(fallback);
    }
    final ordered = sanitized.toList()..sort();
    final safeAnchor = anchorIndex.clamp(0, _pages.length - 1).toInt();
    if (listEquals(ordered, _scrollWindow) &&
        safeAnchor == _scrollAnchorIndex) {
      return;
    }
    _scrollWindow
      ..clear()
      ..addAll(ordered);
    _scrollAnchorIndex = safeAnchor;
    _debugReaderWindowUpdates++;
    final generation = ++_readerWindowGeneration;
    for (final index in ordered) {
      if (peekReaderPage(index) != null) continue;
      unawaited(_loadReaderWindowPageModel(index, generation));
    }
    _applyReaderWindowAssets();
    _scheduleScrollVectors();
  }

  Future<void> _loadReaderWindowPageModel(
    int index,
    int windowGeneration,
  ) async {
    if (_disposed || index < 0 || index >= _pages.length) return;
    final pageId = _pages[index].id;
    final model = await loadReaderPageModel(
      index,
      shouldLoad: () =>
          _isScrollReaderActive &&
          windowGeneration == _readerWindowGeneration &&
          index >= 0 &&
          index < _pages.length &&
          _pages[index].id == pageId &&
          _scrollWindow.contains(index),
    );
    if (model == null || _disposed) return;
    if (windowGeneration != _readerWindowGeneration) return;
    if (!_isScrollReaderActive) return;
    if (!_scrollWindow.contains(index)) return;
    if (index >= _pages.length || _pages[index].id != pageId) return;
    _applyReaderWindowAssets();
  }

  void _clampScrollWindowToPages() {
    if (_pages.isEmpty) {
      _scrollWindow.clear();
      _scrollAnchorIndex = 0;
      return;
    }
    _scrollWindow.removeWhere((index) => index >= _pages.length);
    _scrollAnchorIndex = _scrollAnchorIndex.clamp(0, _pages.length - 1).toInt();
  }

  void _applyReaderWindowAssets({int? extraIndex}) {
    if (!_isScrollReaderActive) return;
    final indices = <int>{..._scrollWindow};
    if (extraIndex != null) indices.add(extraIndex);
    indices.add(_scrollAnchorIndex);
    if (_page != null) indices.add(_pageIndex);
    final ids = <String>{};
    for (final index in indices) {
      if (index < 0 || index >= _pages.length) continue;
      final model = peekReaderPage(index);
      if (model == null) continue;
      ids.addAll(_assetIdsFor(model));
    }
    assetCache.retain(ids);
    if (ids.isNotEmpty) unawaited(assetCache.loadMany(ids));
  }

  void _scheduleScrollVectors() {
    if (!_isScrollReaderActive) return;
    if (!repository.supportsNativeRgbaRender) {
      _scrollRasters.retain(const {});
      return;
    }
    final desired = _desiredScrollVectorPages();
    final desiredIds = {for (final entry in desired) entry.pageId};
    _scrollRasters.retain(desiredIds);
    if (_scrollWindow.isEmpty || _scrollVectorInFlight) return;
    final missing = <({String pageId, int sourceIndex})>[];
    final seenSource = <int>{};
    for (final entry in desired) {
      if (_scrollRasters[entry.pageId] != null) continue;
      if (_scrollRasters.isUnavailable(entry.pageId)) continue;
      if (_scrollRasters.isPending(entry.pageId)) continue;
      if (!seenSource.add(entry.sourceIndex)) continue;
      missing.add(entry);
      if (missing.length >= EditorController.maxVectorBatchPages) break;
    }
    if (missing.isEmpty) return;
    final generation = _scrollVectorGeneration;
    final requestId = ++_scrollVectorRequestId;
    _scrollVectorInFlight = true;
    _debugReaderVectorBatchRequests++;
    unawaited(_runScrollRasterBatch(missing, generation, requestId));
  }

  void _retainSpreadPagesImpl(List<PageModel> visiblePages) {
    if (_disposed || visiblePages.isEmpty) return;
    final visibleIds = <String>{for (final p in visiblePages) p.id};
    final assetIds = <String>{};
    for (final p in visiblePages) {
      assetIds.addAll(_assetIdsFor(p));
    }
    if (assetIds.isNotEmpty) {
      assetCache.retain(assetIds);
      unawaited(assetCache.loadMany(assetIds));
    }
    if (!_meta.isBook) return;
    _scrollRasters.retain(visibleIds);
    final book = _meta.book;
    final canNativeRgba =
        repository.supportsNativeRgbaRender && !(book?.encrypted ?? false);
    if (!canNativeRgba) return;
    for (final page in visiblePages) {
      if (page.isNotePage) continue;
      final sourceIndex = page.sourceIndex;
      if (sourceIndex == null) continue;
      if (_scrollRasters[page.id] != null || _rasters[page.id] != null) {
        continue;
      }
      final scale = _baseRasterScaleFor(page.width, page.height);
      unawaited(
        _scrollRasters
            .load(page.id, () async {
              final rendered = await repository.renderBookPageRgba(
                documentId,
                sourceIndex,
                scale: scale,
              );
              if (rendered == null) return null;
              final image = await decodeRgbaImage(
                rendered.pixels,
                rendered.width,
                rendered.height,
              );
              return BookRasterCache.wrap(
                image,
                ui.Size(page.width, page.height),
                scale,
              );
            })
            .then((loaded) {
              if (!_disposed && loaded != null) _notify();
            })
            .catchError((_) {}),
      );
    }
  }

  List<BookLink> _readerLinksForDocumentPageImpl(int index) {
    if (_disposed || index < 0 || index >= _pages.length) return const [];
    final summary = _pages[index];
    if (summary.isNotePage) return const [];
    final sourceIndex = summary.sourceIndex;
    if (sourceIndex == null) return const [];
    return _readerPageCache[sourceIndex]?.links ?? const [];
  }

  List<PageTextLine> _readerTextLinesForDocumentPageImpl(int documentIndex) {
    if (_disposed || !_meta.isBook) return const [];
    if (documentIndex < 0 || documentIndex >= _pages.length) return const [];
    final summary = _pages[documentIndex];
    if (summary.isNotePage) return const [];
    final sourceIndex = summary.sourceIndex;
    if (sourceIndex == null || sourceIndex < 0) return const [];
    final book = _meta.book;
    if (book != null && sourceIndex >= book.pageCount) return const [];
    return _cachedReaderPage(sourceIndex)?.lines ?? const [];
  }

  Future<List<PageTextLine>> _ensureReaderTextLinesForPageIndexImpl(
    int documentIndex,
  ) {
    if (_disposed || !_meta.isBook) return Future.value(const []);
    if (documentIndex < 0 || documentIndex >= _pages.length) {
      return Future.value(const []);
    }
    final summary = _pages[documentIndex];
    if (summary.isNotePage) return Future.value(const []);
    final sourceIndex = summary.sourceIndex;
    if (sourceIndex == null || sourceIndex < 0) return Future.value(const []);
    final book = _meta.book;
    if (book != null && sourceIndex >= book.pageCount) {
      return Future.value(const []);
    }
    final cached = _cachedReaderPage(sourceIndex);
    if (cached != null) return Future.value(cached.lines);
    if (_readerDataUnavailable ||
        _readerDataFailedIndexes.contains(sourceIndex)) {
      return Future.value(const []);
    }
    final generation = _readerDataGeneration;
    // Reuse an in-flight current-page batch when it already includes this
    // source page instead of issuing a duplicate reader-data request.
    final pendingCurrent = _readerDataCurrentFuture;
    if (pendingCurrent != null &&
        _readerDataPendingIndexes.contains(sourceIndex)) {
      final pageId = summary.id;
      return pendingCurrent.then<List<PageTextLine>>((_) {
        if (_disposed ||
            generation != _readerDataGeneration ||
            !_meta.isBook ||
            documentIndex < 0 ||
            documentIndex >= _pages.length ||
            _pages[documentIndex].id != pageId) {
          return const [];
        }
        return _cachedReaderPage(sourceIndex)?.lines ?? const [];
      }).catchError((_) => const <PageTextLine>[]);
    }
    final existing = _readerTextLoadsInFlight[sourceIndex];
    if (existing != null && existing.generation == generation) {
      return existing.future;
    }
    late final _ReaderTextLoadEntry entry;
    final future = _fetchReaderTextLines(
      sourceIndex,
      generation,
    ).whenComplete(() {
      if (identical(_readerTextLoadsInFlight[sourceIndex], entry)) {
        _readerTextLoadsInFlight.remove(sourceIndex);
      }
    });
    entry = _ReaderTextLoadEntry(generation: generation, future: future);
    _readerTextLoadsInFlight[sourceIndex] = entry;
    return future;
  }

  Future<List<PageTextLine>> _fetchReaderTextLines(
    int sourceIndex,
    int generation,
  ) async {
    try {
      final batch = await repository.getBookPageReaderData(
        documentId,
        [sourceIndex],
      );
      if (_disposed || generation != _readerDataGeneration) return const [];
      final pageData = batch.pageAt(sourceIndex);
      if (pageData != null) {
        _readerDataFailedIndexes.remove(sourceIndex);
        _readerPageErrors.remove(sourceIndex);
        _cacheReaderPage(pageData);
        return pageData.lines;
      }
      final failure = batch.failureFor(sourceIndex);
      final code = failure == null || failure.error.isEmpty
          ? 'page_reader_failed'
          : failure.error;
      _readerDataFailedIndexes.add(sourceIndex);
      _readerPageErrors[sourceIndex] = code;
      _readerPageCache.remove(sourceIndex);
      return const [];
    } catch (error) {
      if (_disposed || generation != _readerDataGeneration) return const [];
      if (error is MeowoException && error.code == 'vector_unavailable') {
        _markReaderDataUnavailable();
        return const [];
      }
      _readerDataFailedIndexes.add(sourceIndex);
      _readerPageErrors[sourceIndex] = _errorCode(error);
      _readerPageCache.remove(sourceIndex);
      return const [];
    }
  }

  void _markReaderDataUnavailable() {
    _readerDataUnavailable = true;
    _readerDataGeneration++;
    _readerDataCurrentPageId = _page?.id;
    _readerDataCurrentFuture = null;
    _readerDataPendingIndexes = {};
    _readerPageCache.clear();
    _readerDataFailedIndexes.clear();
    _readerPageErrors.clear();
    _textLayerLoading = false;
    _clearTextSelectionState();
    _notify();
  }

  Future<bool> _navigateToPageIndex(int index) async {
    if (_disposed || index < 0 || index >= _pages.length) return false;
    if (index == _pageIndex) return _page != null;
    final navGen = ++_navigationGeneration;
    _commitLiveGestures();
    final saved = await flush();
    if (!saved || _disposed || navGen != _navigationGeneration) return false;
    if (index < 0 || index >= _pages.length) return false;
    try {
      _setPageModelFromSource(index);
    } catch (error) {
      _notice('page_load_failed');
      return false;
    }
    _persistReadingPositionBestEffort();
    _notify();
    return true;
  }

  void _recordJumpOriginImpl(int fromIndex) {
    if (_disposed || fromIndex < 0 || fromIndex >= _pages.length) return;
    if (_jumpBackStack.isNotEmpty && _jumpBackStack.last == fromIndex) return;
    _jumpBackStack.add(fromIndex);
    while (_jumpBackStack.length > EditorController._maxJumpBackEntries) {
      _jumpBackStack.removeAt(0);
    }
    _notify();
  }

  Future<bool> _jumpToPageImpl(int index) async {
    if (_disposed || index < 0 || index >= _pages.length) return false;
    final origin = _pageIndex;
    if (index == origin) return _page != null;
    final ok = await _navigateToPageIndex(index);
    if (ok && !_disposed && origin != _pageIndex) {
      recordJumpOrigin(origin);
    }
    return ok;
  }

  Future<bool> _jumpBackImpl() async {
    if (_disposed || _jumpBackStack.isEmpty) return false;
    final target = _jumpBackStack.removeLast();
    if (target < 0 || target >= _pages.length) {
      _notify();
      return false;
    }
    if (target == _pageIndex) {
      _notify();
      return true;
    }
    final ok = await _navigateToPageIndex(target);
    if (!ok && !_disposed) {
      _jumpBackStack.add(target);
      _notify();
      return false;
    }
    _notify();
    return ok;
  }

  void _pruneJumpBackStack() {
    _jumpBackStack.removeWhere((i) => i < 0 || i >= _pages.length);
  }
}
