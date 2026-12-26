part of 'editor_controller.dart';

extension _EditorControllerPages on EditorController {
  int _scribbleEraseIntersectingStrokesImpl(
    List<ui.Offset> scribblePoints, {
    double extraRadius = 4.0,
  }) {
    if (scribblePoints.length < 2 || !_requireWritable()) return 0;
    final page = _page;
    if (page == null) return 0;
    final scribbleBounds = boundsOfPoints(scribblePoints).inflate(
      extraRadius + 16.0,
    );
    final toRemove = <String>{};
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) continue;
      for (final el in layer.elements) {
        if (el is! StrokeElement) continue;
        // Never break connector edges or Study Tape occlusion strips
        // by scribbling near cards or masked answers.
        if (el.fromElementId != null || el.toElementId != null) continue;
        if (!el.highlighter && el.brush == BrushKind.tape) continue;
        if (!el.visualBounds.overlaps(scribbleBounds)) continue;
        final hitRadius = extraRadius + el.width * 0.5;
        var hit = false;
        for (var i = 1; i < scribblePoints.length; i++) {
          if (strokeTouchesSegment(
            el,
            scribblePoints[i - 1],
            scribblePoints[i],
            hitRadius,
          )) {
            hit = true;
            break;
          }
        }
        if (hit) toRemove.add(el.id);
      }
    }
    if (toRemove.isEmpty) return 0;
    final nextLayers = [
      for (final layer in page.layers)
        if (!layer.visible || layer.locked)
          layer
        else
          layer.copyWith(
            elements: [
              for (final el in layer.elements)
                if (!toRemove.contains(el.id)) el,
            ],
          ),
    ];
    _selectedIds.removeAll(toRemove);
    _applyPageChange(
      page.copyWith(layers: nextLayers),
      label: 'scribble_erase',
    );
    return toRemove.length;
  }

  int _setSelectedCardTintImpl(CardTint tint) {
    if (!_requireWritable()) return 0;
    _commitLiveGestures();
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return 0;
    final replacements = <String, CanvasElement>{};
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) continue;
      for (final el in layer.elements) {
        if (_selectedIds.contains(el.id) &&
            el is TextElement &&
            el.cardTint != tint) {
          replacements[el.id] = el.copyWith(cardTint: tint);
        }
      }
    }
    if (replacements.isEmpty) return 0;
    _applyPageChange(
      _replaceElements(page, replacements),
      label: 'card_tint',
    );
    return replacements.length;
  }

  bool _tryToggleTapeAtImpl(ui.Offset pagePoint, {PageModel? targetPage}) {
    if (_disposed) return false;
    final page = targetPage ?? _page;
    if (page == null) return false;
    for (final layer in page.layers.reversed) {
      if (!layer.visible) continue;
      for (final el in layer.elements.reversed) {
        if (el is StrokeElement && !el.highlighter && el.brush == BrushKind.tape) {
          final radius = math.max(12.0, el.width * 1.45);
          if (strokeTouches(el, pagePoint, radius)) {
            if (!_revealedTapeIds.remove(el.id)) {
              _revealedTapeIds.add(el.id);
            }
            _notify();
            return true;
          }
        }
      }
    }
    return false;
  }

  void _pruneDeletedTapeIds(PageModel before, PageModel after) {
    if (_revealedTapeIds.isEmpty) return;
    final remaining = <String>{};
    for (final layer in after.layers) {
      for (final el in layer.elements) {
        if (el is StrokeElement && !el.highlighter && el.brush == BrushKind.tape) {
          remaining.add(el.id);
        }
      }
    }
    for (final layer in before.layers) {
      for (final el in layer.elements) {
        if (el is StrokeElement &&
            !el.highlighter &&
            el.brush == BrushKind.tape &&
            !remaining.contains(el.id)) {
          _revealedTapeIds.remove(el.id);
        }
      }
    }
  }

  void _toggleAllTapeVisibilityImpl() {
    if (_disposed) return;
    final page = _page;
    if (page == null) return;
    final ids = <String>[];
    for (final layer in page.layers) {
      if (!layer.visible) continue;
      for (final el in layer.elements) {
        if (el is StrokeElement && !el.highlighter && el.brush == BrushKind.tape) {
          ids.add(el.id);
        }
      }
    }
    if (ids.isEmpty) return;
    final allRevealed = ids.every(_revealedTapeIds.contains);
    if (allRevealed) {
      _revealedTapeIds.removeAll(ids);
    } else {
      _revealedTapeIds.addAll(ids);
    }
    _notify();
  }

  bool _beginInlineEditTextImpl(String id) {
    if (!_requireWritable()) return false;
    if (_inlineEditingElementId == id) return true;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    final owner = _layerContainingElement(page, id);
    if (owner == null) return false;
    if (!owner.visible) {
      _lastBlockedLayerId = owner.id;
      _notice('layer_hidden');
      return false;
    }
    if (owner.locked) {
      _lastBlockedLayerId = owner.id;
      _notice('layer_locked');
      return false;
    }
    final element = page.elementById(id);
    if (element is! TextElement) return false;
    _selectedIds
      ..clear()
      ..add(id);
    _inlineEditingElementId = id;
    _notify();
    return true;
  }

  void _discardEphemeralNewCard(String id) {
    final connectorId = _ephemeralNewConnectorId;
    _ephemeralNewCardId = null;
    _ephemeralNewConnectorId = null;
    final page = _page;
    if (page == null || readOnly) return;
    final current = page.elementById(id);
    if (current is! TextElement || current.markdown.trim().isNotEmpty) return;
    // If the top undo entry is our just-created card, unwind it cleanly so
    // cancelling leaves zero ghost card, zero dangling arrow, and clean Undo!
    if (_undoStack.isNotEmpty &&
        _undoStack.last.label == 'quick_canvas_card') {
      final entry = _undoStack.removeLast();
      _undoBytes = math.max(0, _undoBytes - entry.weight);
      entry.undo();
      _selectedIds.remove(id);
      if (connectorId != null) _selectedIds.remove(connectorId);
      _notify();
      return;
    }
    final removeIds = <String>{id, ?connectorId};
    final nextLayers = <PageLayer>[
      for (final layer in page.layers)
        layer.locked
            ? layer
            : layer.copyWith(
                elements: [
                  for (final el in layer.elements)
                    if (!removeIds.contains(el.id)) el,
                ],
              ),
    ];
    _selectedIds.removeAll(removeIds);
    _applyPageChange(
      page.copyWith(layers: nextLayers),
      label: 'discard_empty_card',
    );
  }

  void _commitInlineEditTextImpl(
    String id,
    String markdown, {
    double? x,
    double? y,
    double? width,
    double? height,
  }) {
    final wasEditing = _inlineEditingElementId == id;
    final wasEphemeral = _ephemeralNewCardId == id;
    if (wasEditing) {
      _inlineEditingElementId = null;
      _inlineCommitHook = null;
    }
    if (wasEphemeral) {
      if (markdown.trim().isEmpty) {
        _discardEphemeralNewCard(id);
        return;
      }
      _ephemeralNewCardId = null;
      _ephemeralNewConnectorId = null;
    }
    if (_disposed || readOnly) {
      if (wasEditing) _notify();
      return;
    }
    final page = _page;
    if (page == null) {
      if (wasEditing) _notify();
      return;
    }
    final owner = _layerContainingElement(page, id);
    if (owner == null || !owner.visible || owner.locked) {
      if (wasEditing) _notify();
      return;
    }
    final element = page.elementById(id);
    if (element is! TextElement) {
      if (wasEditing) _notify();
      return;
    }
    final nextX = (x != null && x.isFinite) ? x : element.x;
    final nextY = (y != null && y.isFinite) ? y : element.y;
    final nextW = (width != null && width.isFinite)
        ? width.clamp(140.0, _meta.isInfinite ? 1200.0 : page.width).toDouble()
        : element.w;
    final nextH = (height != null && height.isFinite && height > element.h)
        ? height
              .clamp(
                element.h,
                _meta.isInfinite
                    ? 4000.0
                    : math.max(element.h, page.height - nextY),
              )
              .toDouble()
        : element.h;
    if (element.markdown == markdown &&
        (nextX - element.x).abs() < 0.5 &&
        (nextY - element.y).abs() < 0.5 &&
        (nextW - element.w).abs() < 0.5 &&
        (nextH - element.h).abs() < 0.5) {
      if (wasEditing) _notify();
      return;
    }
    _applyPageChange(
      _replaceElements(page, {
        id: element.copyWith(
          markdown: markdown,
          x: nextX,
          y: nextY,
          w: nextW,
          h: nextH,
        ),
      }),
      label: 'text',
    );
  }

  void _updateTextContainerGeometryImpl(
    String id, {
    double? x,
    double? y,
    double? w,
    double? h,
  }) {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null) return;
    final owner = _layerContainingElement(page, id);
    if (owner == null || !owner.visible || owner.locked) return;
    final element = page.elementById(id);
    if (element is! TextElement) return;
    final nextX = (x != null && x.isFinite) ? x : element.x;
    final nextY = (y != null && y.isFinite) ? y : element.y;
    final nextW = (w != null && w.isFinite)
        ? w.clamp(140.0, _meta.isInfinite ? 1200.0 : page.width).toDouble()
        : element.w;
    final nextH = (h != null && h.isFinite)
        ? h.clamp(40.0, _meta.isInfinite ? 4000.0 : page.height).toDouble()
        : element.h;
    if ((nextX - element.x).abs() < 0.5 &&
        (nextY - element.y).abs() < 0.5 &&
        (nextW - element.w).abs() < 0.5 &&
        (nextH - element.h).abs() < 0.5) {
      return;
    }
    final after = _replaceElements(page, {
      id: element.copyWith(x: nextX, y: nextY, w: nextW, h: nextH),
    });
    if (id == _inlineEditingElementId) {
      _page = after;
      _cachePage(after);
      _notify();
      return;
    }
    _applyPageChange(after, label: 'move');
  }

  void _cancelInlineEditTextImpl() {
    final editingId = _inlineEditingElementId;
    if (editingId == null) return;
    _inlineEditingElementId = null;
    _inlineCommitHook = null;
    if (_ephemeralNewCardId == editingId) {
      _discardEphemeralNewCard(editingId);
      return;
    }
    _notify();
  }

  String? _customPageLabelForDocumentIndexImpl(int documentIndex) {
    if (_disposed || !_meta.isBook) return null;
    return _readerLabelIndex.customLabelForDocumentIndex(
      documentIndex,
      _pages,
    );
  }

  void _requestFocusWorldPointImpl(ui.Offset worldPoint, {double minZoom = 1.0}) {
    if (_disposed || !worldPoint.dx.isFinite || !worldPoint.dy.isFinite) return;
    _pendingCanvasFocusPoint = worldPoint;
    _pendingCanvasFocusMinZoom = minZoom.clamp(0.4, 4.0).toDouble();
    _canvasFocusGeneration++;
    _notify();
  }

  void _notify() {
    if (_disposed) return;
    if (toolNotifier.value != _tool) {
      toolNotifier.value = _tool;
    }
    chromeNotifier.value++;
    _notifyListeners();
  }

  /// Notifies canvas/surface listeners without bumping [chromeNotifier] so
  /// high-frequency 120Hz mid-gesture transforms and erases never rebuild
  /// top-level editor chrome, shortcuts, or docked panels.
  void _notifyCanvasOnly() {
    if (!_disposed) _notifyListeners();
  }

  /// Defers [notifyListeners] to the next event-loop turn so callers invoked
  /// during Flutter's build or `LayoutBuilder` layout phases never re-enter
  /// `markNeedsBuild()` (which corrupts `BuildOwner` in release mode and can
  /// freeze `EditorScreen`).
  void _scheduleDeferredNotify({bool canvasOnly = false}) {
    if (_disposed || _deferredNotifyTimer != null) return;
    _deferredNotifyTimer = Timer(Duration.zero, () {
      _deferredNotifyTimer = null;
      if (canvasOnly) {
        _notifyCanvasOnly();
      } else {
        _notify();
      }
    });
  }

  void _notice(String code) {
    if (_disposed) return;
    notice.value = null;
    notice.value = code;
  }

  void _onAssetCacheChanged() {
    _notify();
  }

  Future<void> _initializeImpl() async {
    if (_disposed) return;
    if (outlineController != null) {
      _loading = false;
      _loadError = null;
      return;
    }
    _loading = true;
    _loadError = null;
    _bookSearchGeneration++;
    _clearBookSearchFields();
    _clearTextSelectionState();
    _additiveSelection = false;
    if (_meta.isBook) {
      _readerMode = true;
      _tool = EditorTool.hand;
    }
    Map<String, String>? prefetchedSettings;
    if (repository.runtimeType == MeowoRepository) {
      try {
        prefetchedSettings = repository.listSettingsSync();
      } catch (_) {
        prefetchedSettings = null;
      }
    }
    _loadReaderLayoutFromStorage(prefetchedSettings);
    _loadReadingThemeFromStorage(prefetchedSettings);
    _loadPaperToneFromStorage(prefetchedSettings);
    _loadBookmarksFromStorage();
    _loadRecentColorsFromStorage(prefetchedSettings);
    _loadInkGesturePrefsFromStorage(prefetchedSettings);
    _loadCustomStampsFromStorage(prefetchedSettings);
    final startIndex = _meta.isBook ? _savedReadingStartIndex() : 0;
    try {
      var useAsyncPageLoad = false;
      try {
        useAsyncPageLoad = WidgetsBinding.instance is WidgetsFlutterBinding;
      } catch (_) {
        useAsyncPageLoad = false;
      }
      if (useAsyncPageLoad &&
          startIndex >= 0 &&
          startIndex < _pages.length) {
        final startSummary = _pages[startIndex];
        if (!_pageCache.containsKey(startSummary.id) &&
            !_pending.upsertPages.containsKey(startSummary.id)) {
          try {
            final loaded = await repository.getPageAsync(
              documentId,
              pageId: startSummary.id,
            );
            if (_disposed) return;
            if (!_pageCache.containsKey(startSummary.id) &&
                !_pending.upsertPages.containsKey(startSummary.id)) {
              _cachePage(_normalizedIndex(loaded, startSummary.index));
            }
          } catch (_) {
            // Fall back to synchronous _setPageModelFromSource below.
          }
        }
      }
      if (_disposed) return;
      _setPageModelFromSource(startIndex);
      _loading = false;
    } catch (error) {
      _loading = false;
      _loadError = error.toString();
    }
    _notify();
    if (_meta.isBook && !readOnly && !(_meta.book?.encrypted ?? false)) {
      unawaited(_runBackgroundBookIndexing());
    }
  }

  Future<void> _runBackgroundBookIndexing() async {
    if (_disposed || _bookIndexingStarted || readOnly) return;
    final book = _meta.book;
    if (!_meta.isBook || book == null || book.encrypted) return;
    _bookIndexingStarted = true;
    try {
      while (!_disposed) {
        final status = await repository.indexBookPagesStep(
          documentId,
          batchSize: 16,
        );
        if (_disposed || status.done) break;
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
    } catch (_) {
      // Best-effort background full-text indexing: never disrupt reading.
    }
  }

  PageModel _normalizedIndex(PageModel page, int index) =>
      page.index == index ? page : page.copyWith(index: index);

  PageModel _cachePage(PageModel page) {
    final previous = _pageCache[page.id];
    if (previous == null || !identical(previous, page)) {
      _pageModelRevisions[page.id] = ++_pageModelRevisionCounter;
    }
    _pageCache.remove(page.id);
    _pageCache[page.id] = page;
    while (_pageCache.length > EditorController._maxCachedPages) {
      String? victim;
      for (final key in _pageCache.keys) {
        if (key != _page?.id) {
          victim = key;
          break;
        }
      }
      if (victim == null) break;
      _pageCache.remove(victim);
    }
    return page;
  }

  PageModel _pageModelFor(PageSummary summary) {
    final cached = _pageCache[summary.id];
    if (cached != null) {
      final normalized = _normalizedIndex(cached, summary.index);
      _pageCache.remove(summary.id);
      _pageCache[summary.id] = normalized;
      return normalized;
    }
    final pendingPage = _pending.upsertPages[summary.id];
    if (pendingPage != null) {
      return _cachePage(_normalizedIndex(pendingPage, summary.index));
    }
    final loaded = repository.getPage(documentId, pageId: summary.id);
    return _cachePage(_normalizedIndex(loaded, summary.index));
  }

  void _setPageModelFromSource(int index) {
    final model = _pageModelFor(_pages[index]);
    _commitLiveGestures();
    _pageIndex = index;
    _page = model;
    if (_meta.isBook && _readerMode) {
      _readingPace.onPageVisible(index);
    }
    final previousActive = _activeLayerId;
    if (previousActive == null || model.layerById(previousActive) == null) {
      _activeLayerId = model.layers.isEmpty ? null : model.layers.first.id;
    }
    _selectedIds.clear();
    _ephemeralNewCardId = null;
    _ephemeralNewConnectorId = null;
    _clearTextSelectionState();
    _resetTransformState();
    _resetEraseState();
    _schedulePageResources(model);
    _scheduleReaderData();
  }

  void _schedulePageResources(PageModel page, {bool includeVector = true}) {
    if (_isScrollReaderActive) {
      // The continuous reader owns a multi-page resource window; keep its
      // retained assets/vectors instead of shrinking to the paged single page.
      _clampScrollWindowToPages();
      _applyReaderWindowAssets();
      if (includeVector) _scheduleScrollVectors();
      return;
    }
    final ids = _assetIdsFor(page);
    assetCache.retain(ids);
    unawaited(assetCache.loadMany(ids));
    if (includeVector) unawaited(_loadVectorFor(page));
  }

  void _commitLiveGestures() {
    if (_disposed) return;
    if (_inlineEditingElementId != null && !_committingInline) {
      _committingInline = true;
      try {
        final hook = _inlineCommitHook;
        _inlineCommitHook = null;
        if (hook != null) {
          hook();
        } else {
          _inlineEditingElementId = null;
        }
      } finally {
        _committingInline = false;
      }
    }
    if (_eraseBeforePage != null) {
      eraseEnd();
    }
    if (_transformBeforePage != null) {
      endSelectionTransform();
    }
  }

  Set<String> _assetIdsFor(PageModel page) {
    if (identical(_assetIdsPage, page)) return _assetIdsCache;
    final ids = <String>{};
    if (page.sourceAssetId != null) ids.add(page.sourceAssetId!);
    for (final layer in page.layers) {
      if (!layer.visible) continue;
      for (final element in layer.elements) {
        if (element is ImageElement && element.assetId.isNotEmpty) {
          ids.add(element.assetId);
        }
      }
    }
    _assetIdsPage = page;
    _assetIdsCache = Set.unmodifiable(ids);
    return _assetIdsCache;
  }

  double _baseRasterScaleFor(double width, double height) {
    final longest = math.max(1.0, math.max(width, height));
    // Target ~1800 px on the long edge (crisp Retina/tablet base image, <= ~12 MiB RGBA).
    return (1800.0 / longest).clamp(0.5, 2.5).toDouble();
  }

  void _retireZoomTile(BookRasterTile? tile) {
    if (tile == null || tile.isDisposed) return;
    if (_disposed) {
      tile.dispose();
      return;
    }
    late final ({BookRasterTile tile, Timer timer}) entry;
    final timer = Timer(const Duration(milliseconds: 260), () {
      _retiredZoomTiles.remove(entry);
      tile.dispose();
    });
    entry = (tile: tile, timer: timer);
    _retiredZoomTiles.add(entry);
  }

  void _clearZoomTile() {
    _zoomTileGeneration++;
    _zoomTileTimer?.cancel();
    _zoomTileTimer = null;
    _retireZoomTile(_zoomTile);
    _zoomTile = null;
  }

  void _clearScrollZoomTiles({bool notify = false}) {
    _scrollZoomTileGeneration++;
    _scrollZoomTileTimer?.cancel();
    _scrollZoomTileTimer = null;
    if (_scrollZoomTiles.isEmpty) return;
    for (final tile in _scrollZoomTiles.values) {
      _retireZoomTile(tile);
    }
    _scrollZoomTiles.clear();
    if (notify && !_disposed) _notifyCanvasOnly();
  }

  void _requestZoomTileImpl(
    PageModel page,
    ui.Rect visiblePageRect,
    double effectiveScale,
  ) {
    if (_disposed || !repository.supportsNativeRgbaRender) return;
    final book = _meta.book;
    final sourceIndex = page.sourceIndex;
    if (book == null ||
        book.encrypted ||
        page.isNotePage ||
        sourceIndex == null ||
        sourceIndex < 0 ||
        sourceIndex >= book.pageCount) {
      return;
    }
    final base = _rasters[page.id];
    final baseScale = base?.scale ?? _baseRasterScaleFor(page.width, page.height);
    if (effectiveScale <= baseScale * 1.15) {
      if (_zoomTile != null && _zoomTile!.pageId == page.id) {
        _clearZoomTile();
        _scheduleDeferredNotify(canvasOnly: true);
      }
      return;
    }
    final clampedRect = visiblePageRect.intersect(
      ui.Rect.fromLTWH(0, 0, page.width, page.height),
    );
    if (clampedRect.isEmpty) return;

    // Pad slightly around viewport so tiny pans stay inside the sharp tile,
    // then cap scale against the padded rect so the entire visible viewport
    // fits within 2048x2048 without clipping the bottom/right edge.
    final padX = clampedRect.width * 0.12;
    final padY = clampedRect.height * 0.12;
    final padded = ui.Rect.fromLTRB(
      (clampedRect.left - padX).clamp(0.0, page.width),
      (clampedRect.top - padY).clamp(0.0, page.height),
      (clampedRect.right + padX).clamp(0.0, page.width),
      (clampedRect.bottom + padY).clamp(0.0, page.height),
    );

    var targetScale = effectiveScale.clamp(baseScale, 8.0).toDouble();
    final maxDim = math.max(padded.width, padded.height);
    if (maxDim * targetScale > 2048.0) {
      targetScale = (2048.0 / maxDim).clamp(baseScale, 8.0).toDouble();
    }
    if (targetScale <= baseScale * 1.1) {
      if (_zoomTile != null && _zoomTile!.pageId == page.id) {
        _clearZoomTile();
        _scheduleDeferredNotify(canvasOnly: true);
      }
      return;
    }

    final existing = _zoomTile;
    if (existing != null &&
        !existing.isDisposed &&
        existing.pageId == page.id &&
        (existing.scale - targetScale).abs() < 0.12 &&
        existing.pageRect.contains(clampedRect.topLeft) &&
        existing.pageRect.contains(clampedRect.bottomRight)) {
      return;
    }

    // Match native fz_round_rect bounds so C++ never truncates out_w < clipW
    // and stretches the returned image into an oversized actualPageRect.
    final pagePxW = math.max(1, (page.width * targetScale).floor());
    final pagePxH = math.max(1, (page.height * targetScale).floor());
    final clipX = (padded.left * targetScale).floor().clamp(0, pagePxW - 1);
    final clipY = (padded.top * targetScale).floor().clamp(0, pagePxH - 1);
    final clipRight = (padded.right * targetScale).ceil().clamp(clipX + 1, pagePxW);
    final clipBottom = (padded.bottom * targetScale).ceil().clamp(clipY + 1, pagePxH);
    final clipW = (clipRight - clipX).clamp(1, 2048);
    final clipH = (clipBottom - clipY).clamp(1, 2048);
    final actualPageRect = ui.Rect.fromLTWH(
      clipX / targetScale,
      clipY / targetScale,
      clipW / targetScale,
      clipH / targetScale,
    );

    final generation = ++_zoomTileGeneration;
    _zoomTileTimer?.cancel();
    _zoomTileTimer = Timer(const Duration(milliseconds: 70), () {
      unawaited(
        _runZoomTileRender(
          pageId: page.id,
          sourceIndex: sourceIndex,
          scale: targetScale,
          clipX: clipX,
          clipY: clipY,
          clipW: clipW,
          clipH: clipH,
          pageRect: actualPageRect,
          generation: generation,
        ),
      );
    });
  }

  Future<void> _runZoomTileRender({
    required String pageId,
    required int sourceIndex,
    required double scale,
    required int clipX,
    required int clipY,
    required int clipW,
    required int clipH,
    required ui.Rect pageRect,
    required int generation,
  }) async {
    try {
      final rendered = await repository.renderBookPageRgba(
        documentId,
        sourceIndex,
        scale: scale,
        clipX: clipX,
        clipY: clipY,
        clipW: clipW,
        clipH: clipH,
      );
      if (_disposed || generation != _zoomTileGeneration || _page?.id != pageId) {
        return;
      }
      if (rendered == null) return;
      final image = await decodeRgbaImage(
        rendered.pixels,
        rendered.width,
        rendered.height,
      );
      if (_disposed || generation != _zoomTileGeneration || _page?.id != pageId) {
        image.dispose();
        return;
      }
      _retireZoomTile(_zoomTile);
      _zoomTile = BookRasterTile(
        pageId: pageId,
        image: image,
        pageRect: pageRect,
        scale: scale,
      );
      _notifyCanvasOnly();
    } catch (_) {
      // Base raster remains crisp and visible if tile render fails.
    }
  }

  Future<void> _loadVectorFor(PageModel page) async {
    final book = _meta.book;
    final sourceIndex = page.sourceIndex;
    final key = page.id;
    if (_zoomTile != null && _zoomTile!.pageId != key) {
      _clearZoomTile();
    }
    final canRgba =
        repository.supportsNativeRgbaRender &&
        book != null &&
        !book.encrypted &&
        !page.isNotePage &&
        sourceIndex != null &&
        sourceIndex >= 0 &&
        sourceIndex < book.pageCount;
    if (canRgba) {
      final generation = ++_vectorGeneration;
      _rasters.retain({key});
      if (_rasters[key] != null) {
        _notifyCanvasOnly();
        return;
      }
      final scale = _baseRasterScaleFor(page.width, page.height);
      final loaded = await _rasters.load(key, () async {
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
      });
      if (_disposed || generation != _vectorGeneration || _page?.id != key) return;
      if (loaded != null) {
        _notifyCanvasOnly();
      }
    } else {
      _vectorGeneration++;
      _rasters.retain(const {});
    }
  }
}
