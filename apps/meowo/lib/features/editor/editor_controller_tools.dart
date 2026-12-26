part of 'editor_controller.dart';

extension _EditorControllerTools on EditorController {
  bool _requireWritable() {
    if (_disposed) return false;
    if (readOnly) {
      _notice('workspace_read_only');
      return false;
    }
    return true;
  }

  void _scheduleSave() {
    if (_disposed || readOnly || _pending.isEmpty) return;
    _saveGeneration++;
    final generation = _saveGeneration;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 650), () {
      if (generation == _saveGeneration) _saveNow();
    });
    _maxSaveTimer ??= Timer(const Duration(seconds: 3), () {
      _maxSaveTimer = null;
      _saveNow();
    });
    if (_saveStatus != SaveStatus.saving) {
      _setSaveStatus(SaveStatus.saving);
    }
  }

  bool _saveNow() {
    if (_disposed) return false;
    _saveTimer?.cancel();
    _saveTimer = null;
    if (_pending.isEmpty) {
      _maxSaveTimer?.cancel();
      _maxSaveTimer = null;
      if (_saveStatus != SaveStatus.saved) {
        _setSaveStatus(SaveStatus.saved);
      }
      return true;
    }
    final snapshot = _pending;
    // Replace the accumulator before calling into the repository so the
    // snapshot is not mutated by edits arriving while/after saving.
    _pending = SaveBatch();
    final wasFailed = _saveStatus == SaveStatus.failed;
    _setSaveStatus(SaveStatus.saving);
    _saveError = null;
    if (wasFailed) _notify();
    try {
      final updatedAt = repository.saveDocument(documentId, snapshot);
      _meta = _meta.copyWith(updatedAt: updatedAt);
      _setSaveStatus(SaveStatus.saved);
      _maxSaveTimer?.cancel();
      _maxSaveTimer = null;
      onDocumentChanged?.call(_meta);
      if (wasFailed) _notify();
      return true;
    } catch (error) {
      // Preserve chronological merge order: any edits added while saving
      // apply on top of the failed snapshot rather than being overwritten.
      snapshot.absorb(_pending);
      _pending = snapshot;
      _setSaveStatus(SaveStatus.failed);
      _saveError = error.toString();
      _maxSaveTimer?.cancel();
      _maxSaveTimer = null;
      _notify();
      _notice('save_failed');
      return false;
    }
  }

  bool _flushSyncImpl() {
    if (_disposed) return false;
    final outline = outlineController;
    if (outline != null) return outline.flushSync();
    _commitLiveGestures();
    _saveTimer?.cancel();
    _saveTimer = null;
    return _saveNow();
  }

  Future<bool> _flushImpl() async {
    if (_disposed) return false;
    final outline = outlineController;
    if (outline != null) return outline.flush();
    await _commitPendingScrollAnchorCandidate(loadMissing: true);
    if (_disposed) return false;
    _commitLiveGestures();
    _saveTimer?.cancel();
    _saveTimer = null;
    return _saveNow();
  }

  Future<void> _commitPendingScrollAnchorCandidate({
    required bool loadMissing,
  }) async {
    if (!_isScrollReaderActive) return;
    if (_saveStatus == SaveStatus.failed) return;
    final pageId = _readerScrollAnchorCandidatePageId;
    if (pageId == null) return;
    var index = _pages.indexWhere((page) => page.id == pageId);
    if (index < 0) return;
    var model = peekReaderPage(index);
    if (model == null) {
      if (!loadMissing) return;
      model = await loadReaderPageModel(
        index,
        shouldLoad: () =>
            _isScrollReaderActive &&
            _saveStatus != SaveStatus.failed &&
            _readerScrollAnchorCandidatePageId == pageId,
      );
      if (_disposed ||
          model == null ||
          model.id != pageId ||
          !_isScrollReaderActive ||
          _saveStatus == SaveStatus.failed) {
        return;
      }
      index = _pages.indexWhere((page) => page.id == pageId);
      if (index < 0) return;
    }
    if (_pageIndex == index && _page?.id == pageId) return;
    _readerAnchorGeneration++;
    _applyReaderScrollAnchor(index, model, _readerAnchorGeneration, notify: false);
  }

  void _pushHistory(_HistoryEntry entry) {
    _undoStack.add(entry);
    _undoBytes += entry.weight;
    _redoStack.clear();
    while (_undoStack.length > EditorController._maxHistoryEntries ||
        (_undoBytes > EditorController._maxHistoryBytes &&
            _undoStack.length > 1)) {
      final removed = _undoStack.removeAt(0);
      _undoBytes -= removed.weight;
    }
  }

  void _undoImpl() {
    if (_disposed) return;
    _commitLiveGestures();
    if (_undoStack.isEmpty) return;
    final entry = _undoStack.removeLast();
    _undoBytes -= entry.weight;
    entry.undo();
    _redoStack.add(entry);
    _notify();
  }

  void _redoImpl() {
    if (_disposed) return;
    _commitLiveGestures();
    if (_redoStack.isEmpty) return;
    final entry = _redoStack.removeLast();
    entry.redo();
    _undoStack.add(entry);
    _undoBytes += entry.weight;
    _notify();
  }

  void _resetTransformState() {
    _transformBeforePage = null;
    _transformOriginals = {};
    _transformStartBounds = null;
    _transformPivot = null;
  }

  void _resetEraseState() {
    _eraseBeforePage = null;
    _eraseChanged = false;
    _eraseNotified = false;
  }

  void _pruneSelection() {
    if (_selectedIds.isEmpty) return;
    final page = _page;
    if (page == null) {
      _selectedIds.clear();
      return;
    }
    final visibleIds = <String>{};
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) continue;
      for (final element in layer.elements) {
        visibleIds.add(element.id);
      }
    }
    _selectedIds.removeWhere((id) => !visibleIds.contains(id));
  }

  int? _summaryAnnotationCountForPage(String pageId) {
    for (final summary in _pages) {
      if (summary.id == pageId) return summary.annotationCount;
    }
    return null;
  }

  void _updateSummaryForPage(PageModel page, {int? annotationCount}) {
    final index = _pages.indexWhere((summary) => summary.id == page.id);
    if (index < 0) return;
    final old = _pages[index];
    _pages[index] = old.copyWith(
      background: page.background,
      annotationCount: annotationCount ?? page.annotationCount,
      margins: page.margins,
      title: page.title,
    );
  }

  void _syncSummaryAnnotationCount(PageModel page) {
    final index = _pages.indexWhere((summary) => summary.id == page.id);
    if (index < 0) return;
    final actual = page.annotationCount;
    if (_pages[index].annotationCount == actual) return;
    _updateSummaryForPage(page, annotationCount: actual);
  }

  void _applyPageChange(PageModel after, {required String label}) {
    if (_disposed) return;
    _commitLiveGestures();
    final current = _page;
    if (current == null || current.id != after.id) return;
    final before = _normalizedIndex(current, _pageIndex);
    final normalizedAfter = _normalizedIndex(after, _pageIndex);
    if (!identical(before, _page)) {
      _page = before;
      _cachePage(before);
    }
    final batch = diffPage(before, normalizedAfter);
    if (batch.isEmpty) return;
    final weight = estimateDiffWeight(before, normalizedAfter);
    _pushHistory(
      _HistoryEntry(
        label: label,
        weight: weight,
        undo: () => _restorePageModel(before, normalizedAfter),
        redo: () => _restorePageModel(normalizedAfter, before),
      ),
    );
    _cachePage(normalizedAfter);
    _page = normalizedAfter;
    _pruneDeletedTapeIds(before, normalizedAfter);
    _updateSummaryForPage(normalizedAfter);
    _pruneSelection();
    _pending.absorb(batch);
    _thumbnails.invalidatePage(normalizedAfter.id);
    final beforeAssets = _assetIdsFor(before);
    final afterAssets = _assetIdsFor(normalizedAfter);
    if (!setEquals(beforeAssets, afterAssets)) {
      _schedulePageResources(normalizedAfter, includeVector: false);
    }
    _scheduleSave();
    _notify();
  }

  void _finishLivePageChange(PageModel before, {required String label}) {
    if (_disposed) return;
    final afterRaw = _page;
    if (afterRaw == null || before.id != afterRaw.id) return;
    final beforePage = _normalizedIndex(before, _pageIndex);
    final after = _normalizedIndex(afterRaw, _pageIndex);
    final batch = diffPage(beforePage, after);
    if (batch.isEmpty) return;
    final weight = estimateDiffWeight(beforePage, after);
    _pushHistory(
      _HistoryEntry(
        label: label,
        weight: weight,
        undo: () => _restorePageModel(beforePage, after),
        redo: () => _restorePageModel(after, beforePage),
      ),
    );
    _pending.absorb(batch);
    _pruneDeletedTapeIds(beforePage, after);
    _updateSummaryForPage(
      after,
      annotationCount: _summaryAnnotationCountForPage(after.id),
    );
    _pruneSelection();
    _thumbnails.invalidatePage(after.id);
    _scheduleSave();
    _notify();
  }

  /// Applies a history restore without pushing another history entry.
  void _restorePageModel(PageModel target, PageModel other) {
    if (_disposed) return;
    _cachePage(target);
    _updateSummaryForPage(target);
    _pending.absorb(diffPage(other, target));
    if (_page?.id == target.id) {
      _page = target;
      _pruneSelection();
      _resetTransformState();
      _schedulePageResources(target);
    }
    _thumbnails.invalidatePage(target.id);
    _scheduleSave();
  }

  void _setToolImpl(EditorTool tool, {ui.PointerDeviceKind? inputKind}) {
    if (_disposed) return;
    if (_meta.isBook && _readerMode && _readerLayout == ReaderLayout.scroll) {
      if (tool != EditorTool.hand &&
          tool != EditorTool.textSelect &&
          tool != EditorTool.pen &&
          tool != EditorTool.highlighter &&
          tool != EditorTool.eraser) {
        return;
      }
    }
    if (readOnly && EditorController._isMutatingTool(tool)) {
      _notice('workspace_read_only');
      return;
    }
    var slotChanged = false;
    if (!_readerMode) {
      if (inputKind == ui.PointerDeviceKind.touch) {
        slotChanged = _fingerTool != tool;
        _fingerTool = tool;
      } else if (inputKind == ui.PointerDeviceKind.stylus ||
          inputKind == ui.PointerDeviceKind.invertedStylus) {
        slotChanged = _stylusTool != tool;
        _stylusTool = tool;
      } else if (inputKind != null) {
        slotChanged = _tool != tool;
      } else {
        slotChanged = _fingerTool != tool || _stylusTool != tool;
        _fingerTool = tool;
        _stylusTool = tool;
      }
    }
    if (_tool == tool && !slotChanged) return;
    _commitLiveGestures();
    _tool = tool;
    if (tool != EditorTool.select) {
      _selectedIds.clear();
      _additiveSelection = false;
    }
    if (tool != EditorTool.textSelect) _clearTextSelectionState();
    if (tool == EditorTool.textSelect) {
      unawaited(loadCurrentPageReaderData());
    }
    _resetTransformState();
    _notify();
  }

  void _restoreAnnotateToolImpl() {
    if (_disposed) return;
    final target = readOnly ? EditorTool.hand : _stylusTool;
    _commitLiveGestures();
    _tool = target;
    if (target != EditorTool.select) {
      _selectedIds.clear();
      _additiveSelection = false;
    }
    if (target != EditorTool.textSelect) _clearTextSelectionState();
    _resetTransformState();
    _notify();
  }

  void _loadRecentColorsFromStorage([Map<String, String>? prefetched]) {
    _recentColors.clear();
    try {
      final raw = _readSetting(editorRecentColorsKey, prefetched);
      _recentColors.addAll(decodeRecentColors(raw));
    } catch (_) {
      _recentColors.clear();
    }
  }

  EditorTool _effectiveToolForPointerImpl(ui.PointerDeviceKind kind) {
    if (_readerMode) {
      return _tool;
    }
    final assigned = switch (kind) {
      ui.PointerDeviceKind.touch => _fingerTool,
      ui.PointerDeviceKind.stylus ||
      ui.PointerDeviceKind.invertedStylus => _stylusTool,
      _ => _tool,
    };
    if (readOnly && EditorController._isMutatingTool(assigned)) {
      return EditorTool.hand;
    }
    return assigned;
  }

  void _loadInkGesturePrefsFromStorage([Map<String, String>? prefetched]) {
    var scribble = true;
    var straightHl = true;
    var multiFinger = true;
    var quickShape = true;
    try {
      scribble = decodeBoolSetting(
        _readSetting(editorScribbleToEraseKey, prefetched),
        fallback: true,
      );
      straightHl = decodeBoolSetting(
        _readSetting(editorSmartStraightHighlighterKey, prefetched),
        fallback: true,
      );
      multiFinger = decodeBoolSetting(
        _readSetting(editorMultiFingerGesturesKey, prefetched),
        fallback: true,
      );
      quickShape = decodeBoolSetting(
        _readSetting(editorQuickShapeKey, prefetched),
        fallback: true,
      );
    } catch (_) {}
    brushState.hydrateInkGesturePrefs(
      scribbleToErase: scribble,
      smartStraightHighlighter: straightHl,
      multiFingerGestures: multiFinger,
      quickShape: quickShape,
    );
  }

  void _setScribbleToEraseImpl(bool enabled) {
    if (_disposed) return;
    brushState.setScribbleToErase(enabled);
    if (readOnly) return;
    try {
      repository.setSetting(editorScribbleToEraseKey, encodeBoolSetting(enabled));
    } catch (_) {}
  }

  void _setSmartStraightHighlighterImpl(bool enabled) {
    if (_disposed) return;
    brushState.setSmartStraightHighlighter(enabled);
    if (readOnly) return;
    try {
      repository.setSetting(
        editorSmartStraightHighlighterKey,
        encodeBoolSetting(enabled),
      );
    } catch (_) {}
  }

  void _setMultiFingerGesturesImpl(bool enabled) {
    if (_disposed) return;
    brushState.setMultiFingerGestures(enabled);
    if (readOnly) return;
    try {
      repository.setSetting(
        editorMultiFingerGesturesKey,
        encodeBoolSetting(enabled),
      );
    } catch (_) {}
  }

  void _setQuickShapeImpl(bool enabled) {
    if (_disposed) return;
    brushState.setQuickShape(enabled);
    if (readOnly) return;
    try {
      repository.setSetting(
        editorQuickShapeKey,
        encodeBoolSetting(enabled),
      );
    } catch (_) {}
  }

  void _loadCustomStampsFromStorage([Map<String, String>? prefetched]) {
    _customStamps.clear();
    try {
      final raw = _readSetting(customStampsSettingKey, prefetched);
      _customStamps.addAll(decodeCustomStamps(raw));
    } catch (_) {
      _customStamps.clear();
    }
  }

  void _saveCustomStampsToStorage() {
    if (readOnly) return;
    try {
      repository.setSetting(
        customStampsSettingKey,
        encodeCustomStamps(_customStamps),
      );
    } catch (_) {}
  }

  bool _insertStampImpl(
    VectorStamp stamp, {
    ui.Offset? center,
    double size = 92.0,
  }) {
    if (!_requireWritable()) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    final layer = _editableLayer();
    if (layer == null) return false;
    final targetCenter =
        center ?? ui.Offset(page.width * 0.5, page.height * 0.42);
    final elements = materializeStampStrokes(
      stamp,
      center: targetCenter,
      size: size,
      defaultColor: penColor,
      defaultWidth: penWidth.clamp(1.6, 5.0),
      nextId: IdGenerator.next,
    );
    if (elements.isEmpty) return false;
    final newLayer = layer.copyWith(elements: [...layer.elements, ...elements]);
    _applyPageChange(
      page.copyWith(
        layers: [for (final l in page.layers) l.id == layer.id ? newLayer : l],
      ),
      label: 'stamp',
    );
    _fingerTool = EditorTool.select;
    _stylusTool = EditorTool.select;
    _tool = EditorTool.select;
    _selectedIds
      ..clear()
      ..addAll(elements.map((e) => e.id));
    _notify();
    return true;
  }

  bool _saveSelectionAsStampImpl(String name) {
    if (!_requireWritable()) return false;
    if (_customStamps.length >= maxCustomStamps) return false;
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return false;
    final strokes = <StrokeElement>[];
    for (final id in _selectedIds) {
      final el = page.elementById(id);
      if (el is StrokeElement) strokes.add(el);
    }
    if (strokes.isEmpty) return false;
    final stamp = stampFromSelectedStrokes(
      id: IdGenerator.next(),
      name: name,
      strokes: strokes,
    );
    if (stamp == null) return false;
    _customStamps.insert(0, stamp);
    _saveCustomStampsToStorage();
    _notify();
    return true;
  }

  bool _deleteCustomStampImpl(String stampId) {
    if (!_requireWritable()) return false;
    final before = _customStamps.length;
    _customStamps.removeWhere((s) => s.id == stampId);
    if (_customStamps.length == before) return false;
    _saveCustomStampsToStorage();
    _notify();
    return true;
  }

  void _recordRecentColor(ui.Color color) {
    final argb = color.toARGB32();
    if (((argb >> 24) & 0xff) != 0xff) return;
    if (_recentColors.isNotEmpty &&
        _recentColors.first.toARGB32() == argb) {
      return;
    }
    _recentColors.removeWhere((existing) => existing.toARGB32() == argb);
    _recentColors.insert(0, color);
    if (_recentColors.length > maxRecentColors) {
      _recentColors.removeRange(maxRecentColors, _recentColors.length);
    }
    if (readOnly) return;
    try {
      final encoded = encodeRecentColors(_recentColors);
      if (encoded != null) {
        repository.setSetting(editorRecentColorsKey, encoded);
      }
    } catch (_) {
      // Recent color persistence is best effort and never affects editing.
    }
  }

  void _setActiveColorImpl(ui.Color color) {
    if (_disposed) return;
    if (_tool == EditorTool.highlighter) {
      _highlighterColor = color;
    } else {
      _penColor = color;
    }
    _recordRecentColor(color);
    _notify();
  }

  void _applyBrushPresetImpl(BrushPreset preset) {
    if (_disposed) return;
    final color = preset.color;
    final width = preset.width;
    if (_tool == EditorTool.highlighter) {
      _highlighterColor = color;
      _highlighterWidth = width;
    } else {
      _penColor = color;
      _penWidth = width;
    }
    _notify();
  }

  void _setActiveWidthImpl(double width) {
    if (_disposed) return;
    final clamped = width.clamp(0.5, 64.0).toDouble();
    if (_tool == EditorTool.highlighter) {
      _highlighterWidth = clamped;
    } else {
      _penWidth = clamped;
    }
    _notify();
  }

  PageLayer? _editableLayer({bool notify = true}) {
    final page = _page;
    if (page == null) return null;
    final layer = activeLayer;
    if (layer == null) return null;
    if (!layer.visible) {
      if (notify) {
        _lastBlockedLayerId = layer.id;
        _notice('layer_hidden');
      }
      return null;
    }
    if (layer.locked) {
      if (notify) {
        _lastBlockedLayerId = layer.id;
        _notice('layer_locked');
      }
      return null;
    }
    return layer;
  }

  bool _ensureScrollEditPage(int pageIndex) {
    if (_disposed || !_requireWritable()) return false;
    if (pageIndex < 0 || pageIndex >= _pages.length) return false;
    final summary = _pages[pageIndex];
    if (_page != null && _page!.id == summary.id && _pageIndex == pageIndex) {
      return true;
    }
    final model = peekReaderPage(pageIndex);
    if (model == null) return false;
    _commitLiveGestures();
    _pageIndex = pageIndex;
    _page = _normalizedIndex(model, pageIndex);
    _activeLayerId = _page!.layers.isEmpty ? null : _page!.layers.first.id;
    _selectedIds.clear();
    _readerScrollAnchorCandidatePageId = summary.id;
    return true;
  }

  bool _addScrollStrokeImpl(
    int pageIndex,
    List<ui.Offset> points,
    List<double> pressures,
    bool highlighter, {
    BrushKind? brush,
  }) {
    if (!_ensureScrollEditPage(pageIndex)) return false;
    addStroke(points, pressures, highlighter, brush: brush);
    return true;
  }

  int _scribbleEraseScrollStrokesImpl(
    int pageIndex,
    List<ui.Offset> scribblePoints, {
    double extraRadius = 4.0,
  }) {
    if (!_ensureScrollEditPage(pageIndex)) return 0;
    return scribbleEraseIntersectingStrokes(
      scribblePoints,
      extraRadius: extraRadius,
    );
  }

  void _addStrokeImpl(
    List<ui.Offset> points,
    List<double> pressures,
    bool highlighter, {
    BrushKind? brush,
  }) {
    if (!_requireWritable()) return;
    final layer = _editableLayer();
    final page = _page;
    if (layer == null || page == null || points.isEmpty) return;
    final effectiveBrush = highlighter
        ? BrushKind.ballpoint
        : (brush ?? brushState.penBrush);
    final element = StrokeElement(
      id: IdGenerator.next(),
      color: highlighter ? _highlighterColor : _penColor,
      width: highlighter ? _highlighterWidth : _penWidth,
      opacity: 1,
      highlighter: highlighter,
      brush: effectiveBrush,
      points: [
        for (var i = 0; i < points.length; i++)
          StrokePoint(points[i], i < pressures.length ? pressures[i] : 1),
      ],
    );
    final newLayer = layer.copyWith(elements: [...layer.elements, element]);
    _applyPageChange(
      page.copyWith(
        layers: [for (final l in page.layers) l.id == layer.id ? newLayer : l],
      ),
      label: 'stroke',
    );
    onElementCommitted?.call(_pageIndex, element.id);
  }

  bool _addShapeImpl({
    required ShapeKind kind,
    required ui.Offset start,
    required ui.Offset end,
    double minimumExtent = 2.0,
    bool constrain = false,
  }) {
    if (!_requireWritable()) return false;
    final polyline = shapePolyline(
      kind,
      start,
      end,
      minimumExtent: minimumExtent,
      constrain: constrain,
    );
    if (polyline == null) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    final layer = _editableLayer();
    if (layer == null) return false;
    final element = StrokeElement(
      id: IdGenerator.next(),
      color: penColor,
      width: penWidth,
      opacity: 1,
      highlighter: false,
      brush: brushState.penBrush == BrushKind.dashed
          ? BrushKind.dashed
          : BrushKind.ballpoint,
      points: [for (final point in polyline) StrokePoint(point, 1.0)],
    );
    final newLayer = layer.copyWith(elements: [...layer.elements, element]);
    _applyPageChange(
      page.copyWith(
        layers: [for (final l in page.layers) l.id == layer.id ? newLayer : l],
      ),
      label: 'shape',
    );
    onElementCommitted?.call(_pageIndex, element.id);
    return true;
  }

  void _eraseBeginImpl() {
    if (_disposed || readOnly) return;
    if (_eraseBeforePage != null) eraseEnd();
    final page = _page;
    _eraseBeforePage = page;
    _eraseChanged = false;
    _eraseNotified = false;
    if (page != null) _syncSummaryAnnotationCount(page);
  }

  void _eraseSegmentImpl(ui.Offset from, ui.Offset to) {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null) return;
    if (_eraseBeforePage == null) {
      _eraseBeforePage = page;
      _eraseChanged = false;
      _syncSummaryAnnotationCount(page);
    }
    final baseCount = _summaryAnnotationCountForPage(page.id) ?? page.annotationCount;
    final active = activeLayer;
    final candidates = _eraseAllLayers
        ? page.layers.where((layer) => layer.visible && !layer.locked).toList()
        : [
            if (active != null && active.visible && !active.locked) active,
          ];
    if (candidates.isEmpty) {
      if (!_eraseNotified) {
        _eraseNotified = true;
        _lastBlockedLayerId = active?.id;
        _notice(active == null || !active.visible ? 'layer_hidden' : 'layer_locked');
      }
      return;
    }
    var changed = false;
    var totalDelta = 0;
    final newLayers = <PageLayer>[];
    final singlePoint = (to - from).distanceSquared <= 1e-6;
    for (final layer in page.layers) {
      if (!candidates.any((candidate) => candidate.id == layer.id)) {
        newLayers.add(layer);
        continue;
      }
      final oldLength = layer.elements.length;
      final elements = List<CanvasElement>.from(layer.elements);
      for (var i = elements.length - 1; i >= 0; i--) {
        final element = elements[i];
        if (element is! StrokeElement) continue;
        if (_eraserHighlighterOnly && !element.highlighter) continue;
        final radius = element.width * 0.5 + _eraserRadius;
        final hits = singlePoint
            ? strokeTouches(element, to, radius)
            : strokeTouchesSegment(element, from, to, radius);
        if (!hits) continue;
        changed = true;
        if (_eraserMode == EraserMode.stroke) {
          elements.removeAt(i);
        } else {
          final parts = singlePoint
              ? splitStroke(element, to, radius)
              : splitStrokeBySegment(element, from, to, radius);
          elements.removeAt(i);
          elements.insertAll(i, parts);
        }
      }
      totalDelta += elements.length - oldLength;
      newLayers.add(layer.copyWith(elements: elements));
    }
    if (!changed) {
      if (!_eraseNotified && _eraseAllLayers) {
        for (final layer in page.layers.reversed) {
          if (!layer.visible || !layer.locked) continue;
          for (final element in layer.elements) {
            if (element is! StrokeElement) continue;
            if (_eraserHighlighterOnly && !element.highlighter) continue;
            final radius = element.width * 0.5 + _eraserRadius;
            final hits = singlePoint
                ? strokeTouches(element, to, radius)
                : strokeTouchesSegment(element, from, to, radius);
            if (hits) {
              _eraseNotified = true;
              _lastBlockedLayerId = layer.id;
              _notice('layer_locked');
              return;
            }
          }
        }
      }
      return;
    }
    _eraseChanged = true;
    _page = page.copyWith(layers: newLayers);
    _cachePage(_page!);
    _updateSummaryForPage(
      _page!,
      annotationCount: math.max(0, baseCount + totalDelta),
    );
    final hadSelection = _selectedIds.isNotEmpty;
    _pruneSelection();
    if (hadSelection != _selectedIds.isNotEmpty) {
      _notify();
    } else {
      _notifyCanvasOnly();
    }
  }

  void _eraseEndImpl() {
    if (_disposed) {
      _eraseBeforePage = null;
      _eraseChanged = false;
      _eraseNotified = false;
      return;
    }
    final before = _eraseBeforePage;
    _eraseBeforePage = null;
    if (before != null && _eraseChanged) {
      _finishLivePageChange(before, label: 'erase');
    }
    _eraseChanged = false;
    _eraseNotified = false;
  }
}
