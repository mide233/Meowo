part of 'editor_controller.dart';

extension _EditorControllerContent on EditorController {
  void _addTextBoxImpl(String markdown, {required ui.Offset center, required bool infinite}) {
    if (!_requireWritable()) return;
    final page = _page;
    final layer = _editableLayer();
    if (page == null || layer == null || markdown.trim().isEmpty) return;
    final width = infinite ? 320.0 : (page.width * 0.55).clamp(180.0, 360.0).toDouble();
    const height = 160.0;
    final x = infinite ? center.dx - width / 2 : 64.0;
    final y = infinite ? center.dy - height / 2 : 90.0;
    final element = TextElement(
      id: IdGenerator.next(),
      x: x,
      y: y,
      w: width,
      h: height,
      markdown: markdown,
      fontSize: 16,
      lineHeight: 1.5,
      color: _penColor,
    );
    _addElement(layer, element, label: 'text');
    onElementCommitted?.call(_pageIndex, element.id);
  }

  PageLayer? _layerContainingElement(PageModel page, String id) {
    for (final layer in page.layers) {
      if (layer.elements.any((e) => e.id == id)) return layer;
    }
    return null;
  }

  void _editTextElementImpl(String id, String markdown) {
    if (!_requireWritable()) return;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return;
    final owner = _layerContainingElement(page, id);
    if (owner == null) return;
    if (!owner.visible) {
      _notice('layer_hidden');
      return;
    }
    if (owner.locked) {
      _notice('layer_locked');
      return;
    }
    final element = page.elementById(id);
    if (element is! TextElement) return;
    final newLayer = page.layers
        .map(
          (layer) => layer.elements.any((e) => e.id == id)
              ? layer.copyWith(
                  elements: [
                    for (final e in layer.elements)
                      if (e.id == id && e is TextElement)
                        e.copyWith(markdown: markdown)
                      else
                        e,
                  ],
                )
              : layer,
        )
        .toList();
    _applyPageChange(page.copyWith(layers: newLayer), label: 'text');
  }

  double? _finiteClamped(double? value, double min, double max) {
    if (value == null || !value.isFinite) return null;
    return value.clamp(min, max).toDouble();
  }

  T? _visibleUnlockedElement<T extends CanvasElement>(
    PageModel page,
    String id,
  ) {
    for (final layer in page.layers) {
      for (final element in layer.elements) {
        if (element.id != id) continue;
        if (element is! T) return null;
        if (!layer.visible) {
          _notice('layer_hidden');
          return null;
        }
        if (layer.locked) {
          _notice('layer_locked');
          return null;
        }
        return element;
      }
    }
    return null;
  }

  bool _updateTextElementStyleImpl(
    String id, {
    double? fontSize,
    double? lineHeight,
    ui.Color? color,
    TextAlignment? align,
    double? opacity,
  }) {
    if (!_requireWritable()) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    final element = _visibleUnlockedElement<TextElement>(page, id);
    if (element == null) return false;
    final nextFontSize =
        _finiteClamped(fontSize, 4.0, 200.0) ?? element.fontSize;
    final nextLineHeight =
        _finiteClamped(lineHeight, 1.0, 3.0) ?? element.lineHeight;
    final nextOpacity = _finiteClamped(opacity, 0.0, 1.0) ?? element.opacity;
    final nextColor = color ?? element.color;
    final nextAlign = align ?? element.align;
    final geometry = _repairedTextGeometry(element, page);
    final updated = element.copyWith(
      fontSize: nextFontSize,
      lineHeight: nextLineHeight,
      color: nextColor,
      align: nextAlign,
      opacity: nextOpacity,
      x: geometry.x,
      y: geometry.y,
      w: geometry.w,
      h: geometry.h,
    );
    final unchanged = updated.fontSize == element.fontSize &&
        updated.lineHeight == element.lineHeight &&
        updated.color == element.color &&
        updated.align == element.align &&
        updated.opacity == element.opacity &&
        updated.x == element.x &&
        updated.y == element.y &&
        updated.w == element.w &&
        updated.h == element.h &&
        updated.markdown == element.markdown;
    if (unchanged) return false;
    _applyPageChange(_replaceElements(page, {id: updated}), label: 'text');
    return true;
  }

  bool _fitTextElementToContentImpl(String id) {
    if (!_requireWritable()) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    final element = _visibleUnlockedElement<TextElement>(page, id);
    if (element == null) return false;
    final base = _repairedTextGeometry(element, page);
    if (!base.w.isFinite || base.w <= 0) return false;
    final contentRect = cardTextContentRect(
      ui.Rect.fromLTWH(base.x, base.y, base.w, math.max(base.h, 40.0)),
      element.cardTint,
    );
    final padY = (math.max(base.h, 40.0) - contentRect.height).clamp(0.0, 24.0);
    final metrics = measureMarkdownText(
      markdown: element.markdown,
      maxWidth: math.max(24.0, contentRect.width),
      fontSize: element.fontSize,
      lineHeight: element.lineHeight,
      color: element.color,
      align: element.align,
      opacity: element.opacity,
    );
    if (!metrics.height.isFinite) return false;
    const minHeight = 24.0;
    var targetHeight = math.max(
      minHeight,
      (metrics.height + padY).ceilToDouble(),
    );
    final double minY;
    final double maxY;
    if (_meta.isInfinite) {
      minY = kInfiniteCanvasBounds.top;
      maxY = kInfiniteCanvasBounds.bottom;
    } else {
      minY = 0;
      maxY = page.height.isFinite && page.height > 0 ? page.height : 800.0;
    }
    if (base.y >= minY && base.y <= maxY) {
      final available = maxY - base.y;
      if (available >= minHeight) {
        targetHeight = targetHeight.clamp(minHeight, available).toDouble();
      }
    }
    if (!targetHeight.isFinite) return false;
    final geometry = _repairedTextGeometry(
      element.copyWith(
        x: base.x,
        y: base.y,
        w: base.w,
        h: targetHeight,
      ),
      page,
    );
    final updated = element.copyWith(
      x: geometry.x,
      y: geometry.y,
      w: geometry.w,
      h: geometry.h,
    );
    final unchanged = updated.x == element.x &&
        updated.y == element.y &&
        updated.w == element.w &&
        updated.h == element.h;
    if (unchanged) return false;
    _applyPageChange(_replaceElements(page, {id: updated}), label: 'text');
    return true;
  }

  void _addBodyTextImpl(String markdown) {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null) return;
    if (_meta.isInfinite || isBookSourcePage) {
      _notice('body_no_book_source');
      return;
    }
    final trimmed = markdown;
    if (trimmed.isEmpty && page.body == null) return;
    final body = BodyText(
      markdown: trimmed,
      x: 48,
      y: 48,
      w: (page.width - 96).clamp(40.0, double.infinity).toDouble(),
      h: (page.height - 96).clamp(40.0, double.infinity).toDouble(),
      fontSize: page.body?.fontSize ?? 16,
      lineHeight: page.body?.lineHeight ?? 1.5,
      color: page.body?.color ?? const ui.Color(0xFF2B2A27),
      align: page.body?.align ?? TextAlignment.left,
      opacity: page.body?.opacity ?? 1,
    );
    _applyPageChange(
      page.copyWith(body: trimmed.isEmpty ? null : body),
      label: 'body',
    );
  }

  bool _updateBodyStyleImpl({
    double? fontSize,
    double? lineHeight,
    ui.Color? color,
    TextAlignment? align,
    double? opacity,
  }) {
    if (!_requireWritable()) return false;
    final initial = _page;
    if (initial == null) return false;
    if (_meta.isInfinite || (_meta.isBook && !initial.isNotePage)) {
      _notice('body_no_book_source');
      return false;
    }
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    if (_meta.isInfinite || isBookSourcePage) {
      _notice('body_no_book_source');
      return false;
    }
    final body = page.body;
    if (body == null) return false;
    final nextFontSize = _finiteClamped(fontSize, 4.0, 200.0) ?? body.fontSize;
    final nextLineHeight =
        _finiteClamped(lineHeight, 1.0, 3.0) ?? body.lineHeight;
    final nextOpacity = _finiteClamped(opacity, 0.0, 1.0) ?? body.opacity;
    final nextColor = color ?? body.color;
    final nextAlign = align ?? body.align;
    final updated = body.copyWith(
      fontSize: nextFontSize,
      lineHeight: nextLineHeight,
      color: nextColor,
      align: nextAlign,
      opacity: nextOpacity,
    );
    final unchanged = updated.fontSize == body.fontSize &&
        updated.lineHeight == body.lineHeight &&
        updated.color == body.color &&
        updated.align == body.align &&
        updated.opacity == body.opacity &&
        updated.markdown == body.markdown &&
        updated.x == body.x &&
        updated.y == body.y &&
        updated.w == body.w &&
        updated.h == body.h;
    if (unchanged) return false;
    _applyPageChange(page.copyWith(body: updated), label: 'body');
    return true;
  }

  void _addImageElementImpl({
    required String assetId,
    required double aspectRatio,
    required ui.Offset center,
    required bool infinite,
  }) {
    if (!_requireWritable()) return;
    final page = _page;
    final layer = _editableLayer();
    if (page == null || layer == null) return;
    final safeAspect = aspectRatio > 0 ? aspectRatio : 1.0;
    final width = infinite ? 320.0 : (page.width * 0.55).clamp(140.0, 380.0).toDouble();
    final height = width / safeAspect;
    final x = infinite ? center.dx - width / 2 : (page.width - width) / 2;
    final y = infinite ? center.dy - height / 2 : 80.0;
    final element = ImageElement(
      id: IdGenerator.next(),
      x: x,
      y: y,
      w: width,
      h: height,
      assetId: assetId,
    );
    _addElement(layer, element, label: 'image');
  }

  void _updateImageElementImpl(
    String id, {
    double? cropLeft,
    double? cropTop,
    double? cropRight,
    double? cropBottom,
    num? rotation,
    bool? flipH,
    bool? flipV,
  }) {
    if (!_requireWritable()) return;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return;
    final owner = _layerContainingElement(page, id);
    if (owner == null) return;
    if (!owner.visible) {
      _notice('layer_hidden');
      return;
    }
    if (owner.locked) {
      _notice('layer_locked');
      return;
    }
    final existing = page.elementById(id);
    if (existing is! ImageElement) return;
    final updated = existing.copyWith(
      cropLeft: cropLeft,
      cropTop: cropTop,
      cropRight: cropRight,
      cropBottom: cropBottom,
      rotation: rotation?.toDouble(),
      flipH: flipH,
      flipV: flipV,
    );
    _applyPageChange(_replaceElements(page, {id: updated}), label: 'image');
  }

  void _addAttachmentElementImpl({
    required AssetInfo asset,
    required ui.Offset center,
    required bool infinite,
  }) {
    if (!_requireWritable()) return;
    final page = _page;
    final layer = _editableLayer();
    if (page == null || layer == null) return;
    const width = 260.0;
    const height = 54.0;
    final x = infinite ? center.dx - width / 2 : 64.0;
    final y = infinite ? center.dy - height / 2 : 120.0;
    final element = AttachmentElement(
      id: IdGenerator.next(),
      x: x,
      y: y,
      w: width,
      h: height,
      assetId: asset.id,
      name: asset.name,
      mime: asset.mime,
      size: asset.size,
    );
    _addElement(layer, element, label: 'attachment');
  }

  void _addElement(
    PageLayer layer,
    CanvasElement element, {
    required String label,
    bool selectAfterAdd = true,
  }) {
    final page = _page;
    if (page == null) return;
    final newLayer = layer.copyWith(elements: [...layer.elements, element]);
    final after = page.copyWith(
      layers: [for (final l in page.layers) l.id == layer.id ? newLayer : l],
    );
    _selectedIds.clear();
    if (selectAfterAdd) _selectedIds.add(element.id);
    _applyPageChange(after, label: label);
  }

  Future<AssetInfo?> _addAssetFromFileImpl(
    String sourcePath, {
    String kind = 'attachment',
    String? name,
    String? mime,
  }) async {
    if (!_requireWritable()) return null;
    final asset = await repository.addAssetFromFile(
      documentId,
      sourcePath,
      kind: kind,
      name: name,
      mime: mime,
    );
    if (_disposed) {
      try {
        repository.deleteAsset(documentId, asset.id);
      } catch (_) {
        // Best effort cleanup; the document may already be gone.
      }
      return null;
    }
    return asset;
  }

  Future<void> _openAssetImpl(String assetId, String name, {String mime = 'application/octet-stream'}) async {
    if (_disposed) return;
    final fileName = openTempFileName(name);
    final baseDir = await ensureOpenTempDocumentDirectory(documentId);
    if (_disposed) return;
    final dir = await createOpenTempLeaf(baseDir);
    if (_disposed) return;
    final path = '${dir.path}${Platform.pathSeparator}$fileName';
    final extracted = await repository.extractAssetAsync(documentId, assetId, path);
    if (_disposed) return;
    await openFileWithSystem(
      path: extracted.path.isNotEmpty ? extracted.path : path,
      mime: mime,
    );
  }

  void _addLayerImpl() {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null) return;
    if (page.layers.length >= 5) {
      _notice('layer_limit');
      return;
    }
    final layer = PageLayer(
      id: IdGenerator.next(),
      index: page.layers.length,
      name: '',
      visible: true,
      locked: false,
      opacity: 1,
      elements: const [],
    );
    _activeLayerId = layer.id;
    _applyPageChange(
      page.copyWith(layers: [...page.layers, layer]),
      label: 'layer',
    );
  }

  void _deleteLayerImpl(String id) {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null) return;
    if (page.layers.length <= 1) {
      _notice('layer_minimum');
      return;
    }
    final removedLayer = page.layerById(id);
    if (removedLayer == null) return;
    final removedIds = {for (final el in removedLayer.elements) el.id};
    final remaining = [
      for (final layer in page.layers)
        if (layer.id != id)
          layer.locked
              ? layer
              : layer.copyWith(
                  elements: [
                    for (final el in layer.elements)
                      if (!(el is StrokeElement &&
                          el.isConnector &&
                          (removedIds.contains(el.fromElementId) ||
                              removedIds.contains(el.toElementId))))
                        el,
                  ],
                ),
    ];
    final reindexed = [
      for (var i = 0; i < remaining.length; i++) remaining[i].copyWith(index: i),
    ];
    if (_activeLayerId == id) {
      final oldIndex = page.layers.indexWhere((layer) => layer.id == id);
      final nextIndex = oldIndex.clamp(0, reindexed.length - 1).toInt();
      _activeLayerId = reindexed[nextIndex].id;
    }
    _applyPageChange(page.copyWith(layers: reindexed), label: 'layer');
  }

  void _renameLayerImpl(String id, String name) {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null) return;
    if (page.layerById(id) == null) return;
    final trimmed = name.trim();
    final layers = [
      for (final layer in page.layers)
        if (layer.id == id) layer.copyWith(name: trimmed) else layer,
    ];
    _applyPageChange(page.copyWith(layers: layers), label: 'layer');
  }

  void _moveLayerImpl(String id, int delta) {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null) return;
    final index = page.layers.indexWhere((layer) => layer.id == id);
    final target = index + delta;
    if (index < 0 || target < 0 || target >= page.layers.length) return;
    final layers = List<PageLayer>.from(page.layers);
    final layer = layers.removeAt(index);
    layers.insert(target, layer);
    final reindexed = [
      for (var i = 0; i < layers.length; i++) layers[i].copyWith(index: i),
    ];
    _applyPageChange(page.copyWith(layers: reindexed), label: 'layer');
  }

  void _updateLayer(String id, PageLayer Function(PageLayer) update) {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null || page.layerById(id) == null) return;
    final layers = [
      for (final layer in page.layers) layer.id == id ? update(layer) : layer,
    ];
    _applyPageChange(page.copyWith(layers: layers), label: 'layer');
  }

  Future<void> _renameImpl(String title) async {
    if (!_requireWritable()) return;
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    final result = repository.renameDocument(documentId, trimmed);
    if (_disposed) return;
    _meta = _meta.copyWith(title: result.title, updatedAt: result.updatedAt);
    onDocumentChanged?.call(_meta);
    _notify();
  }

  Future<void> _setPressureCurveImpl(bool highlighter, List<ui.Offset> curve) async {
    if (!_requireWritable()) return;
    final normalized = normalizePressureCurve(curve);
    final brushes = highlighter
        ? _meta.brushes.copyWith(highlighterCurve: normalized)
        : _meta.brushes.copyWith(penCurve: normalized);
    _meta = _meta.copyWith(brushes: brushes);
    _pending.brushes = brushes;
    _scheduleSave();
    onDocumentChanged?.call(_meta);
    _notify();
  }

  void _reloadCurrentPageFromDiskImpl() {
    if (_disposed || _pending.isNotEmpty || _page == null) return;
    try {
      final fresh = repository.getPage(documentId, pageIndex: _pageIndex);
      _pageCache.clear();
      _pageCache[fresh.id] = fresh;
      _page = fresh;
      _updateSummaryForPage(fresh);
      _assetIdsPage = null;
      _inlineEditingElementId = null;
      _selectedIds.clear();
      _thumbnails.clear();
      _undoStack.clear();
      _redoStack.clear();
      _undoBytes = 0;
      _notify();
    } catch (_) {
      // Best-effort refresh; keep existing page if disk reload fails.
    }
  }

  void _applyStructure({
    required List<PageSummary> beforePages,
    required List<PageSummary> afterPages,
    required int beforeIndex,
    required int afterIndex,
    required PageModel beforePage,
    required PageModel afterPage,
    required String? beforeActiveLayer,
    required String? afterActiveLayer,
    required SaveBatch forwardBatch,
    required SaveBatch backwardBatch,
    required String label,
    required int weight,
  }) {
    if (_disposed) return;
    _commitLiveGestures();
    final beforeIds = {for (final page in beforePages) page.id};
    final afterIds = {for (final page in afterPages) page.id};
    final affectedThumbnailIds = <String>{
      ...beforeIds.difference(afterIds),
      ...afterIds.difference(beforeIds),
    };
    _pages
      ..clear()
      ..addAll(afterPages);
    final normalizedAfterPage = _normalizedIndex(afterPage, afterIndex);
    _cachePage(normalizedAfterPage);
    _page = normalizedAfterPage;
    _pageIndex = afterIndex;
    _activeLayerId = afterActiveLayer;
    _selectedIds.clear();
    _foldedMindmapRoots.clear();
    _invalidateMindmapFoldCache();
    _ephemeralNewCardId = null;
    _ephemeralNewConnectorId = null;
    _clearTextSelectionState();
    _resetTransformState();
    _resetEraseState();
    _pending.absorb(forwardBatch);
    _pruneJumpBackStack();
    var removedByForward = _pruneOrphanBookmarksBestEffort();
    _thumbnails.invalidateKeys(affectedThumbnailIds);
    _schedulePageResources(afterPage);
    _scheduleReaderData();
    _persistReadingPositionBestEffort();
    _scheduleSave();
    List<({int index, BookmarkEntry entry})> removedByUndo = const [];
    _pushHistory(
      _HistoryEntry(
        label: label,
        weight: weight,
        undo: () {
          if (_disposed) return;
          _pages
            ..clear()
            ..addAll(beforePages);
          _pending.absorb(backwardBatch);
          _restorePrunedBookmarks(removedByForward);
          removedByUndo = _pruneOrphanBookmarksBestEffort();
          if (_page?.id == afterPage.id ||
              _page == null ||
              !_pages.any((p) => p.id == _page!.id)) {
            final normalized = _normalizedIndex(beforePage, beforeIndex);
            _cachePage(normalized);
            _page = normalized;
            _pageIndex = beforeIndex;
            _activeLayerId = beforeActiveLayer;
            _selectedIds.clear();
            _clearTextSelectionState();
            _resetTransformState();
            _schedulePageResources(beforePage);
            _scheduleReaderData();
          } else {
            final id = _page!.id;
            final idx = _pages.indexWhere((p) => p.id == id);
            if (idx >= 0) _pageIndex = idx;
          }
          _persistReadingPositionBestEffort();
          _thumbnails.invalidateKeys(affectedThumbnailIds);
          _scheduleSave();
        },
        redo: () {
          if (_disposed) return;
          _pages
            ..clear()
            ..addAll(afterPages);
          _pending.absorb(forwardBatch);
          _restorePrunedBookmarks(removedByUndo);
          removedByForward = _pruneOrphanBookmarksBestEffort();
          if (_page?.id == beforePage.id ||
              _page == null ||
              !_pages.any((p) => p.id == _page!.id)) {
            final normalized = _normalizedIndex(afterPage, afterIndex);
            _cachePage(normalized);
            _page = normalized;
            _pageIndex = afterIndex;
            _activeLayerId = afterActiveLayer;
            _selectedIds.clear();
            _clearTextSelectionState();
            _resetTransformState();
            _schedulePageResources(afterPage);
            _scheduleReaderData();
          } else {
            final id = _page!.id;
            final idx = _pages.indexWhere((p) => p.id == id);
            if (idx >= 0) _pageIndex = idx;
          }
          _persistReadingPositionBestEffort();
          _thumbnails.invalidateKeys(affectedThumbnailIds);
          _scheduleSave();
        },
      ),
    );
    _notify();
  }

  bool _sameBookSourceOrder(List<PageSummary> a, List<PageSummary> b) {
    final before = [for (final page in a) if (!page.isNotePage) page.id];
    final after = [for (final page in b) if (!page.isNotePage) page.id];
    if (before.length != after.length) return false;
    for (var i = 0; i < before.length; i++) {
      if (before[i] != after[i]) return false;
    }
    return true;
  }

  void _applyPagesAfterReorder() {
    final current = _page;
    if (current == null) return;
    final index = _pages.indexWhere((page) => page.id == current.id);
    if (index < 0) return;
    final normalized = _normalizedIndex(current, index);
    _cachePage(normalized);
    _page = normalized;
    _pageIndex = index;
    _clearTextSelectionState();
    final active = _activeLayerId;
    if (active == null || normalized.layerById(active) == null) {
      _activeLayerId = normalized.layers.isEmpty ? null : normalized.layers.first.id;
    }
  }

  void _restoreReorder(List<PageSummary> pages, SaveBatch batch) {
    if (_disposed) return;
    _pages
      ..clear()
      ..addAll(pages);
    _pending.absorb(batch);
    _applyPagesAfterReorder();
    _pruneSelection();
    _persistReadingPositionBestEffort();
    _scheduleSave();
  }

  bool _reorderPageImpl(int from, int to) {
    if (!_requireWritable()) return false;
    if (_pages.length < 2) return false;
    if (from < 0 ||
        from >= _pages.length ||
        to < 0 ||
        to >= _pages.length ||
        from == to) {
      return false;
    }
    if (_meta.isBook && !_pages[from].isNotePage) return false;
    _commitLiveGestures();
    final beforePages = List<PageSummary>.from(_pages);
    final moving = beforePages[from];
    final rearranged = List<PageSummary>.from(beforePages);
    rearranged.removeAt(from);
    rearranged.insert(to, moving);
    final afterPages = EditorController._reindex(rearranged);
    if (_meta.isBook && !_sameBookSourceOrder(beforePages, afterPages)) {
      return false;
    }
    final forward = SaveBatch()
      ..setPageOrder([for (final page in afterPages) page.id]);
    final backward = SaveBatch()
      ..setPageOrder([for (final page in beforePages) page.id]);
    _pages
      ..clear()
      ..addAll(afterPages);
    _applyPagesAfterReorder();
    _pending.absorb(forward);
    _pushHistory(
      _HistoryEntry(
        label: 'page_reorder',
        weight: 512 + _pages.length * 16,
        undo: () => _restoreReorder(beforePages, backward),
        redo: () => _restoreReorder(afterPages, forward),
      ),
    );
    _persistReadingPositionBestEffort();
    _scheduleSave();
    _notify();
    return true;
  }

  bool _setPageMarginsImpl(PageMargins margins) {
    if (!_requireWritable()) return false;
    if (_meta.isInfinite) return false;
    final initial = _page;
    if (initial == null) return false;
    if (initial.margins == margins) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    if (page.margins == margins) return false;
    _applyPageChange(
      page.copyWith(margins: margins),
      label: 'page_margins',
    );
    return true;
  }

  bool _setPageBackgroundImpl(PageBackground background) {
    if (!_requireWritable()) return false;
    final initial = _page;
    if (initial == null) return false;
    if (_meta.isBook && !initial.isNotePage) {
      _notice('book_source_immutable');
      return false;
    }
    if (initial.background == background) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    if (_meta.isBook && !page.isNotePage) {
      _notice('book_source_immutable');
      return false;
    }
    if (page.background == background) return false;
    _applyPageChange(
      page.copyWith(background: background),
      label: 'page_background',
    );
    return true;
  }

  bool _renamePageImpl(int index, String rawTitle) {
    if (_disposed || !_requireWritable()) return false;
    if (index < 0 || index >= _pages.length) return false;
    final summary = _pages[index];
    if (_meta.isBook && !summary.isNotePage) {
      _notice('book_source_immutable');
      return false;
    }
    final cleaned = EditorController.cleanPageTitle(rawTitle);
    if (summary.title == cleaned) return false;
    if (index == _pageIndex && _page != null) {
      final current = _page!;
      if (current.title == cleaned) return false;
      _applyPageChange(current.copyWith(title: cleaned), label: 'page_rename');
      return true;
    }
    _commitLiveGestures();
    final PageModel before;
    try {
      before = _normalizedIndex(_pageModelFor(summary), index);
    } catch (_) {
      _notice('page_load_failed');
      return false;
    }
    final after = before.copyWith(title: cleaned);
    final batch = diffPage(before, after);
    if (batch.isEmpty) return false;
    final weight = estimateDiffWeight(before, after);
    void applyTitleSnapshot(PageModel target, PageModel other) {
      if (_disposed) return;
      final idx = _pages.indexWhere((s) => s.id == target.id);
      final normalizedTarget = idx >= 0 ? _normalizedIndex(target, idx) : target;
      final normalizedOther = idx >= 0 ? _normalizedIndex(other, idx) : other;
      _cachePage(normalizedTarget);
      if (_page?.id == normalizedTarget.id) _page = normalizedTarget;
      _updateSummaryForPage(normalizedTarget);
      _pending.absorb(diffPage(normalizedOther, normalizedTarget));
      _scheduleSave();
      _notify();
    }
    _pushHistory(
      _HistoryEntry(
        label: 'page_rename',
        weight: weight,
        undo: () => applyTitleSnapshot(before, after),
        redo: () => applyTitleSnapshot(after, before),
      ),
    );
    _cachePage(after);
    if (_page?.id == after.id) _page = after;
    _updateSummaryForPage(after);
    _pending.absorb(batch);
    _scheduleSave();
    _notify();
    return true;
  }

  void _applyPageInsertion({
    required List<PageSummary> beforePages,
    required int beforeIndex,
    required PageModel beforePage,
    required String? beforeActive,
    required PageModel newPage,
    required String? afterActive,
    required int weight,
  }) {
    final insertIndex = beforeIndex + 1;
    final afterList = List<PageSummary>.from(_pages)
      ..insert(insertIndex, newPage.summary);
    final afterPages = EditorController._reindex(afterList);
    final forward = pageStructureBatch(
      order: afterPages,
      upsertPages: [newPage],
    );
    final backward = pageStructureBatch(
      order: beforePages,
      deletePages: [newPage.id],
      deletePageLayers: {
        newPage.id: [for (final layer in newPage.layers) layer.id],
      },
    );
    _applyStructure(
      beforePages: beforePages,
      afterPages: afterPages,
      beforeIndex: beforeIndex,
      afterIndex: insertIndex,
      beforePage: beforePage,
      afterPage: newPage,
      beforeActiveLayer: beforeActive,
      afterActiveLayer: afterActive,
      forwardBatch: forward,
      backwardBatch: backward,
      label: 'page',
      weight: weight,
    );
  }

  bool _addPageAfterCurrentImpl({PageBackground? background}) {
    if (!_requireWritable()) return false;
    if (_page == null) return false;
    if (!_meta.isBook && _pages.length >= 500) {
      _notice('page_limit');
      return false;
    }
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    final beforePages = List<PageSummary>.from(_pages);
    final beforeIndex = _pageIndex;
    final beforePage = page;
    final beforeActive = _activeLayerId;
    final insertIndex = _pageIndex + 1;
    final layerId = IdGenerator.next();
    final pageBackground =
        background ?? (_meta.isBook ? PageBackground.blank : _meta.paper.background);
    final newPage = PageModel(
      id: IdGenerator.next(),
      index: insertIndex,
      width: page.width,
      height: page.height,
      background: pageBackground,
      isNotePage: _meta.isBook,
      sourceIndex: null,
      sourceAssetId: null,
      body: null,
      layers: [
        PageLayer(
          id: layerId,
          index: 0,
          name: '',
          visible: true,
          locked: false,
          opacity: 1,
          elements: const [],
        ),
      ],
    );
    _applyPageInsertion(
      beforePages: beforePages,
      beforeIndex: beforeIndex,
      beforePage: beforePage,
      beforeActive: beforeActive,
      newPage: newPage,
      afterActive: layerId,
      weight: 4096,
    );
    return true;
  }

  bool _duplicateCurrentPageImpl() {
    if (!_requireWritable()) return false;
    final current = _page;
    if (current == null) return false;
    if (_meta.isBook && !current.isNotePage) {
      _notice('book_source_immutable');
      return false;
    }
    if (!_meta.isBook && _pages.length >= 500) {
      _notice('page_limit');
      return false;
    }
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    final beforePages = List<PageSummary>.from(_pages);
    final beforeIndex = _pageIndex;
    final beforePage = page;
    final beforeActive = _activeLayerId;
    final insertIndex = _pageIndex + 1;
    final newPage = PageModel(
      id: IdGenerator.next(),
      index: insertIndex,
      width: page.width,
      height: page.height,
      background: page.background,
      isNotePage: page.isNotePage,
      sourceIndex: null,
      sourceAssetId: null,
      body: page.body,
      textContent: page.textContent,
      margins: page.margins,
      title: page.title,
      layers: [
        for (final layer in page.layers)
          PageLayer(
            id: IdGenerator.next(),
            index: layer.index,
            name: layer.name,
            visible: layer.visible,
            locked: layer.locked,
            opacity: layer.opacity,
            elements: [for (final element in layer.elements) _cloneWithNewId(element)],
          ),
      ],
    );
    _applyPageInsertion(
      beforePages: beforePages,
      beforeIndex: beforeIndex,
      beforePage: beforePage,
      beforeActive: beforeActive,
      newPage: newPage,
      afterActive: newPage.layers.isEmpty ? null : newPage.layers.first.id,
      weight: estimateDiffWeight(
        PageModel(
          id: page.id,
          index: page.index,
          width: page.width,
          height: page.height,
          background: page.background,
          isNotePage: page.isNotePage,
          sourceIndex: page.sourceIndex,
          sourceAssetId: page.sourceAssetId,
          body: null,
          layers: const [],
        ),
        newPage,
      ),
    );
    return true;
  }

  bool _deleteCurrentPageImpl() {
    if (!_requireWritable()) return false;
    final current = _page;
    if (current == null) return false;
    if (_pages.length <= 1) {
      _notice('page_minimum');
      return false;
    }
    if (_meta.isBook && !current.isNotePage) {
      _notice('book_source_immutable');
      return false;
    }
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    final beforePages = List<PageSummary>.from(_pages);
    final beforeIndex = _pageIndex;
    final beforeActive = _activeLayerId;
    final remaining = List<PageSummary>.from(_pages)..removeAt(_pageIndex);
    final afterPages = EditorController._reindex(remaining);
    final neighborIndex = _pageIndex.clamp(0, afterPages.length - 1).toInt();
    final PageModel neighborModel;
    try {
      neighborModel = _pageModelFor(afterPages[neighborIndex]);
    } catch (_) {
      _notice('page_load_failed');
      return false;
    }
    final neighborActive = neighborModel.layers.isEmpty ? null : neighborModel.layers.first.id;
    final forward = pageStructureBatch(
      order: afterPages,
      deletePages: [page.id],
      deletePageLayers: {
        page.id: [for (final layer in page.layers) layer.id],
      },
    );
    final backward = pageStructureBatch(order: beforePages, upsertPages: [page]);
    _applyStructure(
      beforePages: beforePages,
      afterPages: afterPages,
      beforeIndex: beforeIndex,
      afterIndex: neighborIndex,
      beforePage: page,
      afterPage: neighborModel,
      beforeActiveLayer: beforeActive,
      afterActiveLayer: neighborActive,
      forwardBatch: forward,
      backwardBatch: backward,
      label: 'page',
      weight: 4096 + estimateDiffWeight(
        PageModel(
          id: page.id,
          index: page.index,
          width: page.width,
          height: page.height,
          background: page.background,
          isNotePage: page.isNotePage,
          sourceIndex: page.sourceIndex,
          sourceAssetId: page.sourceAssetId,
          body: null,
          layers: const [],
        ),
        page,
      ),
    );
    return true;
  }
}
