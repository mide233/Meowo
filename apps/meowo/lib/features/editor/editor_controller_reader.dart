part of 'editor_controller.dart';

extension _EditorControllerReader on EditorController {
  String _errorCode(Object error) =>
      error is MeowoException ? error.code : error.toString();

  int? _sourceToDocumentIndex(int? sourceIndex) {
    if (sourceIndex == null) return null;
    for (var i = 0; i < _pages.length; i++) {
      final page = _pages[i];
      if (!page.isNotePage && page.sourceIndex == sourceIndex) return i;
    }
    return null;
  }

  Future<bool> _goToBookLinkImpl(BookLink link) async {
    if (_disposed || !_meta.isBook || link.external) return false;
    final sourceIndex = link.pageIndex;
    if (sourceIndex == null || sourceIndex < 0) return false;
    final targetIndex = _sourceToDocumentIndex(sourceIndex);
    if (targetIndex == null) return false;
    return jumpToPage(targetIndex);
  }

  BookPageReaderData? _cachedReaderPage(int index) {
    final data = _readerPageCache.remove(index);
    if (data == null) return null;
    _readerPageCache[index] = data;
    return data;
  }

  void _cacheReaderPage(BookPageReaderData data) {
    _readerPageCache.remove(data.index);
    _readerPageCache[data.index] = data;
    final protected = currentSourceIndex;
    while (_readerPageCache.length > EditorController._maxCachedReaderPages) {
      int? victim;
      for (final key in _readerPageCache.keys) {
        if (key != protected) {
          victim = key;
          break;
        }
      }
      if (victim == null) break;
      _readerPageCache.remove(victim);
    }
  }

  void _invalidateReaderData() {
    _readerDataGeneration++;
    _readerDataCurrentPageId = _page?.id;
    _readerDataCurrentFuture = null;
    _readerDataPendingIndexes = {};
    _textLayerLoading = false;
  }

  Future<void> _loadCurrentPageReaderDataImpl() {
    if (_disposed) return Future.value();
    final sourceIndex = currentSourceIndex;
    if (sourceIndex == null || _readerDataUnavailable) return Future.value();
    if (_readerPageCache.containsKey(sourceIndex) ||
        _readerDataFailedIndexes.contains(sourceIndex)) {
      return Future.value();
    }
    final pageId = _page?.id;
    if (_readerDataCurrentPageId == pageId &&
        _readerDataCurrentFuture != null &&
        _readerDataPendingIndexes.contains(sourceIndex)) {
      return _readerDataCurrentFuture!;
    }
    final wasLoading = _textLayerLoading;
    final future = _scheduleReaderData();
    if (_textLayerLoading != wasLoading) _notify();
    return future;
  }

  Future<void> _scheduleReaderData() {
    if (_disposed) return Future.value();
    final page = _page;
    final sourceIndex = currentSourceIndex;
    final book = _meta.book;
    if (page == null ||
        !_meta.isBook ||
        book == null ||
        !book.supportsVector ||
        sourceIndex == null) {
      _invalidateReaderData();
      return Future.value();
    }
    if (_readerInfo != null && !_readerInfo!.available) {
      _readerDataUnavailable = true;
    }
    if (_readerDataUnavailable) {
      _invalidateReaderData();
      return Future.value();
    }
    final currentCached = _readerPageCache.containsKey(sourceIndex);
    if (currentCached) {
      // Keep the current source page at the most-recent LRU position so a
      // neighbor prefetch cannot evict it.
      _cachedReaderPage(sourceIndex);
    }
    if (_readerDataCurrentPageId == page.id &&
        _readerDataCurrentFuture != null) {
      final pendingCurrent = _readerDataPendingIndexes.contains(sourceIndex);
      final failedCurrent = _readerDataFailedIndexes.contains(sourceIndex);
      if (currentCached || pendingCurrent || failedCurrent) {
        return _readerDataCurrentFuture!;
      }
    }
    final generation = ++_readerDataGeneration;
    _readerDataCurrentPageId = page.id;
    final requested = <int>[];
    final pageCount = book.pageCount;
    for (var i = sourceIndex - 1; i <= sourceIndex + 1; i++) {
      if (i < 0 || i >= pageCount) continue;
      if (_readerPageCache.containsKey(i) ||
          _readerDataFailedIndexes.contains(i)) {
        continue;
      }
      requested.add(i);
    }
    requested.sort();
    if (requested.isEmpty) {
      _textLayerLoading = false;
      _readerDataPendingIndexes = {};
      final done = Future<void>.value();
      _readerDataCurrentFuture = done;
      return done;
    }
    final requestSet = requested.toSet();
    _readerDataPendingIndexes = Set<int>.of(requestSet);
    _textLayerLoading =
        !_readerPageCache.containsKey(sourceIndex) &&
        requestSet.contains(sourceIndex);
    late final Future<void> future;
    future = _loadReaderDataBatch(
      generation,
      requested,
      requestSet,
    ).whenComplete(() {
      if (_disposed || generation != _readerDataGeneration) return;
      if (identical(_readerDataCurrentFuture, future)) {
        _readerDataPendingIndexes = {};
        final wasLoading = _textLayerLoading;
        _textLayerLoading = false;
        if (wasLoading) _notify();
      }
    });
    _readerDataCurrentFuture = future;
    return future;
  }

  Future<void> _loadReaderDataBatch(
    int generation,
    List<int> requested,
    Set<int> requestSet,
  ) async {
    try {
      final batch = await repository.getBookPageReaderData(documentId, requested);
      if (_disposed || generation != _readerDataGeneration) return;
      final received = <int>{};
      for (final pageData in batch.pages) {
        if (!requestSet.contains(pageData.index)) continue;
        _readerDataFailedIndexes.remove(pageData.index);
        _readerPageErrors.remove(pageData.index);
        _cacheReaderPage(pageData);
        received.add(pageData.index);
      }
      for (final failure in batch.failures) {
        if (!requestSet.contains(failure.index)) continue;
        _readerDataFailedIndexes.add(failure.index);
        _readerPageErrors[failure.index] = failure.error.isEmpty
            ? 'page_reader_failed'
            : failure.error;
        _readerPageCache.remove(failure.index);
        received.remove(failure.index);
      }
      for (final index in requested) {
        if (received.contains(index) || batch.failureFor(index) != null) continue;
        _readerDataFailedIndexes.add(index);
        _readerPageErrors[index] = 'page_reader_failed';
      }
    } catch (error) {
      if (_disposed || generation != _readerDataGeneration) return;
      if (error is MeowoException && error.code == 'vector_unavailable') {
        _markReaderDataUnavailable();
      } else {
        final code = _errorCode(error);
        for (final index in requested) {
          _readerDataFailedIndexes.add(index);
          _readerPageErrors[index] = code;
        }
      }
    }
  }

  Future<BookReaderInfo?> _loadReaderInfoImpl({bool refresh = false}) {
    if (_disposed) return Future.value(null);
    if (!_meta.isBook) return Future.value(_readerInfo);
    if (!refresh) {
      if (_readerInfo != null) return Future.value(_readerInfo);
      final inFlight = _readerInfoInFlight;
      if (inFlight != null) return inFlight;
    }
    final generation = ++_readerInfoGeneration;
    _readerLabelIndex = ReaderPageLabelIndex.empty;
    _readerInfoLoading = true;
    _readerInfoError = null;
    late final Future<BookReaderInfo?> future;
    future = _fetchReaderInfo(generation)
        .then((_) {
          if (_disposed || generation != _readerInfoGeneration) return null;
          return _readerInfo;
        })
        .whenComplete(() {
          if (_disposed || generation != _readerInfoGeneration) return;
          _readerInfoLoading = false;
          if (identical(_readerInfoInFlight, future)) {
            _readerInfoInFlight = null;
          }
          _notify();
        });
    _readerInfoInFlight = future;
    _notify();
    return future;
  }

  Future<void> _fetchReaderInfo(int generation) async {
    try {
      final info = await repository.getBookReaderInfo(documentId);
      if (_disposed || generation != _readerInfoGeneration) return;
      final wasUnavailable = _readerDataUnavailable;
      _readerInfo = info;
      _readerLabelIndex = info.available
          ? ReaderPageLabelIndex.fromInfo(info)
          : ReaderPageLabelIndex.empty;
      _readerInfoError = null;
      _readerDataUnavailable = !info.available;
      if (!info.available) {
        _readerDataGeneration++;
        _readerDataCurrentPageId = _page?.id;
        _readerDataCurrentFuture = null;
        _readerDataPendingIndexes = {};
        _readerPageCache.clear();
        _readerDataFailedIndexes.clear();
        _readerPageErrors.clear();
        _textLayerLoading = false;
        _clearTextSelectionState();
      } else if (wasUnavailable) {
        _readerDataGeneration++;
        _readerDataCurrentPageId = null;
        _readerDataCurrentFuture = null;
        _readerDataPendingIndexes = {};
        _readerPageCache.clear();
        _readerDataFailedIndexes.clear();
        _readerPageErrors.clear();
        _textLayerLoading = false;
        unawaited(_scheduleReaderData());
      }
    } catch (error) {
      if (_disposed || generation != _readerInfoGeneration) return;
      _readerInfoError = _errorCode(error);
      _readerLabelIndex = ReaderPageLabelIndex.empty;
    }
  }

  void _clearBookSearchFields() {
    _bookSearchQuery = '';
    _bookSearchStatus = BookSearchStatus.idle;
    _bookSearchResult = null;
    _bookSearchError = null;
    _activeSearchMatchIndex = -1;
  }

  Future<void> _searchInBookImpl(String query) async {
    if (_disposed) return;
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      _bookSearchGeneration++;
      final hadState =
          _bookSearchStatus != BookSearchStatus.idle ||
          _bookSearchQuery.isNotEmpty ||
          _bookSearchResult != null ||
          _bookSearchError != null ||
          _activeSearchMatchIndex != -1;
      _clearBookSearchFields();
      if (hadState) _notify();
      return;
    }
    if (!_meta.isBook) {
      _bookSearchGeneration++;
      _bookSearchQuery = trimmed;
      _bookSearchStatus = BookSearchStatus.error;
      _bookSearchResult = null;
      _bookSearchError = 'not_a_book';
      _activeSearchMatchIndex = -1;
      _notify();
      return;
    }
    final generation = ++_bookSearchGeneration;
    _bookSearchQuery = trimmed;
    _bookSearchStatus = BookSearchStatus.loading;
    _bookSearchResult = null;
    _bookSearchError = null;
    _activeSearchMatchIndex = -1;
    _notify();
    try {
      final result = await repository.searchBookText(documentId, trimmed);
      if (_disposed || generation != _bookSearchGeneration) return;
      _bookSearchResult = result;
      _bookSearchStatus = BookSearchStatus.ready;
      _bookSearchError = null;
      _activeSearchMatchIndex = -1;
      _notify();
    } catch (error) {
      if (_disposed || generation != _bookSearchGeneration) return;
      _bookSearchResult = null;
      _bookSearchStatus = BookSearchStatus.error;
      _bookSearchError = _errorCode(error);
      _activeSearchMatchIndex = -1;
      _notify();
    }
  }

  void _clearBookSearchImpl() {
    if (_disposed) return;
    _bookSearchGeneration++;
    final hadState =
        _bookSearchStatus != BookSearchStatus.idle ||
        _bookSearchQuery.isNotEmpty ||
        _bookSearchResult != null ||
        _bookSearchError != null ||
        _activeSearchMatchIndex != -1;
    _clearBookSearchFields();
    if (hadState) _notify();
  }

  Future<bool> _goToSearchMatchImpl(int index) async {
    if (_disposed) return false;
    final result = _bookSearchResult;
    if (result == null || index < 0 || index >= result.matches.length) {
      return false;
    }
    if (!_meta.isBook) return false;
    final searchGen = _bookSearchGeneration;
    final match = result.matches[index];
    final documentIndex = _sourceToDocumentIndex(match.pageIndex);
    if (documentIndex == null) return false;
    final origin = _pageIndex;
    final navigated = await _navigateToPageIndex(documentIndex);
    if (!navigated ||
        _disposed ||
        searchGen != _bookSearchGeneration ||
        !identical(_bookSearchResult, result)) {
      return false;
    }
    if (origin != documentIndex) {
      recordJumpOrigin(origin);
    }
    _searchNavigationGeneration++;
    _activeSearchMatchIndex = index;
    _notify();
    return true;
  }

  Future<bool> _nextSearchMatchImpl({bool forward = true}) async {
    if (_disposed) return false;
    final result = _bookSearchResult;
    if (result == null ||
        result.matches.isEmpty ||
        _bookSearchStatus != BookSearchStatus.ready) {
      return false;
    }
    final count = result.matches.length;
    final current = _activeSearchMatchIndex;
    final int next;
    if (current < 0 || current >= count) {
      next = forward ? 0 : count - 1;
    } else {
      next = (current + (forward ? 1 : -1) + count) % count;
    }
    return goToSearchMatch(next);
  }

  List<ReaderTextGlyph> _flatCharsForCurrentLines() {
    final lines = currentTextLines;
    if (identical(_flatTextLines, lines)) return _flatTextChars;
    final flat = flattenReaderTextLines(lines);
    _flatTextLines = lines;
    _flatTextChars = flat;
    return flat;
  }

  int? _hitTestTextIndex(ui.Offset pagePoint) =>
      hitTestReaderTextGlyphs(_flatCharsForCurrentLines(), pagePoint);

  bool _hasTextSelectionState() =>
      _textAnchorIndex != null && _textFocusIndex != null;

  void _clearTextSelectionState() {
    _textAnchorIndex = null;
    _textFocusIndex = null;
    _textHandleFixedIndex = null;
    _textAnchorPoint = null;
    _textFocusPoint = null;
  }

  bool _beginTextSelectionImpl(ui.Offset pagePoint) {
    if (_disposed) return false;
    final index = _hitTestTextIndex(pagePoint);
    if (index == null) {
      final hadSelection = _hasTextSelectionState();
      _clearTextSelectionState();
      if (hadSelection) _notify();
      return false;
    }
    _textAnchorIndex = index;
    _textFocusIndex = index;
    _textAnchorPoint = pagePoint;
    _textFocusPoint = pagePoint;
    _notify();
    return true;
  }

  bool _extendTextSelectionImpl(ui.Offset pagePoint) {
    if (_disposed) return false;
    if (!_hasTextSelectionState()) return beginTextSelection(pagePoint);
    final flat = _flatCharsForCurrentLines();
    final exactIndex = hitTestReaderTextGlyphs(flat, pagePoint);
    final index = exactIndex ?? nearestReaderTextGlyph(flat, pagePoint);
    if (index == null) return false;
    final nextPoint = exactIndex != null ? pagePoint : flat[index].char.quad.lr;
    final changed = index != _textFocusIndex || nextPoint != _textFocusPoint;
    _textFocusIndex = index;
    _textFocusPoint = nextPoint;
    if (changed) _notifyCanvasOnly();
    return true;
  }

  bool _selectWordAtImpl(ui.Offset pagePoint) {
    if (_disposed) return false;
    final flat = _flatCharsForCurrentLines();
    final index = _hitTestTextIndex(pagePoint);
    if (index == null) {
      final hadSelection = _hasTextSelectionState();
      _clearTextSelectionState();
      if (hadSelection) _notify();
      return false;
    }
    final hit = flat[index];
    if (hit.char.c.trim().isEmpty) {
      _textAnchorIndex = index;
      _textFocusIndex = index;
      _textAnchorPoint = hit.char.quad.ll;
      _textFocusPoint = hit.char.quad.lr;
    } else {
      var start = index;
      var end = index;
      while (start > 0 &&
          flat[start - 1].lineIndex == hit.lineIndex &&
          flat[start - 1].char.c.trim().isNotEmpty) {
        start--;
      }
      while (end + 1 < flat.length &&
          flat[end + 1].lineIndex == hit.lineIndex &&
          flat[end + 1].char.c.trim().isNotEmpty) {
        end++;
      }
      _textAnchorIndex = start;
      _textFocusIndex = end;
      _textAnchorPoint = flat[start].char.quad.ll;
      _textFocusPoint = flat[end].char.quad.lr;
    }
    _notify();
    return true;
  }

  void _beginSelectionHandleDragImpl({required bool isStart}) {
    if (_disposed || !_hasTextSelectionState()) return;
    final oldStartIndex = math.min(_textAnchorIndex!, _textFocusIndex!);
    final oldEndIndex = math.max(_textAnchorIndex!, _textFocusIndex!);
    final oldStartPoint = selectionStart!;
    final oldEndPoint = selectionEnd!;
    _textHandleFixedIndex = isStart ? oldEndIndex : oldStartIndex;
    _textAnchorIndex = _textHandleFixedIndex;
    _textAnchorPoint = isStart ? oldEndPoint : oldStartPoint;
    _textFocusIndex = isStart ? oldStartIndex : oldEndIndex;
    _textFocusPoint = isStart ? oldStartPoint : oldEndPoint;
  }

  bool _updateSelectionHandleDragImpl(ui.Offset pagePoint) {
    if (_disposed || !_hasTextSelectionState()) return false;
    final flat = _flatCharsForCurrentLines();
    if (flat.isEmpty) return false;
    final fixed = _textHandleFixedIndex;
    if (fixed == null) return false;
    final exactIndex = hitTestReaderTextGlyphs(flat, pagePoint);
    final index =
        exactIndex ?? nearestReaderTextGlyph(flat, pagePoint, maxDistance: 240.0);
    if (index == null) return false;
    final clampedFixed = fixed.clamp(0, flat.length - 1);
    final nextPoint = exactIndex != null
        ? pagePoint
        : (index < clampedFixed
            ? flat[index].char.quad.ll
            : flat[index].char.quad.lr);
    final changed =
        _textAnchorIndex != clampedFixed ||
        _textFocusIndex != index ||
        _textFocusPoint != nextPoint;
    _textAnchorIndex = clampedFixed;
    _textFocusIndex = index;
    _textFocusPoint = nextPoint;
    if (changed) _notify();
    return true;
  }

  void _endSelectionHandleDragImpl() {
    _textHandleFixedIndex = null;
  }

  bool _setSelectionHandleImpl({required bool start, required ui.Offset pagePoint}) {
    if (_disposed || !_hasTextSelectionState()) return false;
    if (_textHandleFixedIndex != null) {
      return _updateSelectionHandleDragImpl(pagePoint);
    }
    final flat = _flatCharsForCurrentLines();
    final exactIndex = hitTestReaderTextGlyphs(flat, pagePoint);
    final index = exactIndex ?? nearestReaderTextGlyph(flat, pagePoint);
    if (index == null) return false;
    final oldStartIndex = math.min(_textAnchorIndex!, _textFocusIndex!);
    final oldEndIndex = math.max(_textAnchorIndex!, _textFocusIndex!);
    final oldStartPoint = selectionStart!;
    final oldEndPoint = selectionEnd!;
    if (start) {
      _textAnchorIndex = index;
      _textFocusIndex = oldEndIndex;
      _textAnchorPoint =
          exactIndex != null ? pagePoint : flat[index].char.quad.ll;
      _textFocusPoint = oldEndPoint;
    } else {
      _textAnchorIndex = oldStartIndex;
      _textFocusIndex = index;
      _textAnchorPoint = oldStartPoint;
      _textFocusPoint =
          exactIndex != null ? pagePoint : flat[index].char.quad.lr;
    }
    _notify();
    return true;
  }

  bool _highlightSelectedTextImpl({ui.Color? color, bool clearSelection = false}) {
    if (!_requireWritable()) return false;
    if (!hasTextSelection) return false;
    final page = _page;
    final layer = _editableLayer();
    if (page == null || layer == null) return false;
    final flat = _flatCharsForCurrentLines();
    if (flat.isEmpty) return false;
    var start = _textAnchorIndex!;
    var end = _textFocusIndex!;
    if (start > end) {
      final tmp = start;
      start = end;
      end = tmp;
    }
    // Group selected glyphs by lineIndex to emit one clean highlighter band per line.
    final byLine = <int, List<TextQuad>>{};
    for (var i = start; i <= end; i++) {
      final glyph = flat[i];
      if (glyph.char.c.trim().isEmpty && i != start && i != end) {
        // Still include interior spaces so the highlight band stays continuous.
      }
      byLine.putIfAbsent(glyph.lineIndex, () => <TextQuad>[]).add(glyph.char.quad);
    }
    final strokes = <StrokeElement>[];
    final strokeColor = color ?? _highlighterColor;
    final lineIndexes = byLine.keys.toList()..sort();
    for (final lineIndex in lineIndexes) {
      final quads = byLine[lineIndex]!;
      if (quads.isEmpty) continue;
      var minX = double.infinity;
      var maxX = -double.infinity;
      var minY = double.infinity;
      var maxY = -double.infinity;
      for (final q in quads) {
        final b = q.bounds;
        if (!b.left.isFinite || !b.top.isFinite || !b.right.isFinite || !b.bottom.isFinite) {
          continue;
        }
        if (b.left < minX) minX = b.left;
        if (b.right > maxX) maxX = b.right;
        if (b.top < minY) minY = b.top;
        if (b.bottom > maxY) maxY = b.bottom;
      }
      if (!minX.isFinite || !maxX.isFinite || !minY.isFinite || !maxY.isFinite) {
        continue;
      }
      final midY = (minY + maxY) * 0.5;
      final height = (maxY - minY).clamp(8.0, 48.0).toDouble();
      final x0 = minX;
      final x1 = maxX > minX + 1.0 ? maxX : minX + 1.0;
      strokes.add(
        StrokeElement(
          id: IdGenerator.next(),
          color: strokeColor,
          width: height,
          opacity: 1,
          highlighter: true,
          points: [
            StrokePoint(ui.Offset(x0, midY), 1.0),
            StrokePoint(ui.Offset(x1, midY), 1.0),
          ],
        ),
      );
    }
    if (strokes.isEmpty) return false;
    final newLayer = layer.copyWith(elements: [...layer.elements, ...strokes]);
    if (clearSelection) {
      _clearTextSelectionState();
    }
    _applyPageChange(
      page.copyWith(
        layers: [for (final l in page.layers) l.id == layer.id ? newLayer : l],
      ),
      label: 'highlight',
    );
    return true;
  }

  List<ui.Rect> _selectedTextQuadBounds() {
    final quads = selectedTextQuads;
    if (quads.isEmpty) return const [];
    final rects = <ui.Rect>[];
    for (final q in quads) {
      final b = q.bounds;
      if (!b.isEmpty && b.left.isFinite && b.top.isFinite && b.right.isFinite && b.bottom.isFinite) {
        rects.add(b);
      }
    }
    return rects;
  }

  bool _strokeOverlapsRects(StrokeElement s, List<ui.Rect> rects) {
    if (!s.highlighter || s.brush == BrushKind.tape || s.points.isEmpty) {
      return false;
    }
    // Fast coarse reject using padded bounds.
    final sb = s.bounds;
    if (sb.isEmpty) return false;
    var coarseHit = false;
    for (final r in rects) {
      if (sb.overlaps(r)) {
        coarseHit = true;
        break;
      }
    }
    if (!coarseHit) return false;

    // Exact unpadded geometry test for 2-point horizontal text highlights so
    // adjacent words or tight adjacent lines never trigger false positives.
    final halfW = math.max(1.0, s.width * 0.5);
    if (s.points.length == 2) {
      final p0 = s.points[0].offset;
      final p1 = s.points[1].offset;
      if ((p0.dy - p1.dy).abs() <= 2.0) {
        final y = (p0.dy + p1.dy) * 0.5;
        final sx0 = math.min(p0.dx, p1.dx);
        final sx1 = math.max(p0.dx, p1.dx);
        for (final r in rects) {
          if (r.bottom < y - halfW + 1.5 || r.top > y + halfW - 1.5) continue;
          final ovL = math.max(sx0, r.left);
          final ovR = math.min(sx1, r.right);
          if (ovR - ovL > 1.5) return true;
        }
        return false;
      }
    }

    // Exact segment/point overlap using half stroke width for freehand strokes.
    final shrinkPad = halfW * 0.75;
    for (var i = 0; i < s.points.length; i++) {
      final p = s.points[i].offset;
      final q = i + 1 < s.points.length ? s.points[i + 1].offset : p;
      final segRect = ui.Rect.fromLTRB(
        math.min(p.dx, q.dx) - shrinkPad,
        math.min(p.dy, q.dy) - shrinkPad,
        math.max(p.dx, q.dx) + shrinkPad,
        math.max(p.dy, q.dy) + shrinkPad,
      );
      for (final r in rects) {
        final inter = segRect.intersect(r);
        if (inter.width > 1.5 && inter.height > 1.5) return true;
      }
    }
    return false;
  }

  bool _selectedTextHasHighlightImpl() {
    if (!hasTextSelection) return false;
    final page = _page;
    if (page == null) return false;
    final rects = _selectedTextQuadBounds();
    if (rects.isEmpty) return false;
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) continue;
      for (final el in layer.elements) {
        if (el is StrokeElement && _strokeOverlapsRects(el, rects)) {
          return true;
        }
      }
    }
    return false;
  }

  /// Splits or removes a 2-point horizontal text highlight stroke against the
  /// selected quad rects on its line. Multi-point freehand highlights overlapping
  /// the selection are removed outright.
  List<CanvasElement> _subtractRectsFromHighlight(
    StrokeElement s,
    List<ui.Rect> rects,
  ) {
    if (s.points.length != 2) return const [];
    final p0 = s.points[0].offset;
    final p1 = s.points[1].offset;
    if ((p0.dy - p1.dy).abs() > 2.0) return const [];
    final y = (p0.dy + p1.dy) * 0.5;
    final halfH = s.width * 0.5;
    final sx0 = math.min(p0.dx, p1.dx);
    final sx1 = math.max(p0.dx, p1.dx);
    var cutMin = double.infinity;
    var cutMax = -double.infinity;
    for (final r in rects) {
      if (r.bottom < y - halfH + 1.5 || r.top > y + halfH - 1.5) continue;
      final ovL = math.max(sx0, r.left);
      final ovR = math.min(sx1, r.right);
      if (ovR - ovL > 1.5) {
        if (ovL < cutMin) cutMin = ovL;
        if (ovR > cutMax) cutMax = ovR;
      }
    }
    if (!cutMin.isFinite || !cutMax.isFinite) return [s];
    const minKeep = 4.0;
    final pieces = <CanvasElement>[];
    if (cutMin - sx0 >= minKeep) {
      pieces.add(
        StrokeElement(
          id: IdGenerator.next(),
          color: s.color,
          width: s.width,
          opacity: s.opacity,
          highlighter: true,
          brush: s.brush,
          points: [
            StrokePoint(ui.Offset(sx0, y), s.points[0].pressure),
            StrokePoint(ui.Offset(cutMin, y), s.points[1].pressure),
          ],
        ),
      );
    }
    if (sx1 - cutMax >= minKeep) {
      pieces.add(
        StrokeElement(
          id: IdGenerator.next(),
          color: s.color,
          width: s.width,
          opacity: s.opacity,
          highlighter: true,
          brush: s.brush,
          points: [
            StrokePoint(ui.Offset(cutMax, y), s.points[0].pressure),
            StrokePoint(ui.Offset(sx1, y), s.points[1].pressure),
          ],
        ),
      );
    }
    return pieces;
  }

  bool _removeSelectedTextHighlightsImpl({bool clearSelection = false}) {
    if (!_requireWritable()) return false;
    if (!hasTextSelection) return false;
    final page = _page;
    if (page == null) return false;
    final rects = _selectedTextQuadBounds();
    if (rects.isEmpty) return false;
    var changed = false;
    final nextLayers = [
      for (final layer in page.layers)
        if (!layer.visible || layer.locked)
          layer
        else
          () {
            var layerChanged = false;
            final nextElements = <CanvasElement>[];
            for (final el in layer.elements) {
              if (el is StrokeElement && _strokeOverlapsRects(el, rects)) {
                final pieces = _subtractRectsFromHighlight(el, rects);
                if (pieces.length != 1 || !identical(pieces.first, el)) {
                  layerChanged = true;
                  changed = true;
                }
                nextElements.addAll(pieces);
              } else {
                nextElements.add(el);
              }
            }
            return layerChanged ? layer.copyWith(elements: nextElements) : layer;
          }(),
    ];
    if (!changed) return false;
    if (clearSelection) {
      _clearTextSelectionState();
    }
    _applyPageChange(
      page.copyWith(layers: nextLayers),
      label: 'remove_highlight',
    );
    return true;
  }

  bool _appendQuotedTextImpl(String rawText, {String? sourceLabel}) {
    if (!_requireWritable()) return false;
    final page = _page;
    final layer = _editableLayer();
    if (page == null || layer == null) return false;
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return false;
    final quotedBody = trimmed
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .map((line) => '> $line')
        .join('\n');
    if (quotedBody.isEmpty) return false;
    final markdown = sourceLabel != null && sourceLabel.trim().isNotEmpty
        ? '$quotedBody\n\n— *${sourceLabel.trim()}*'
        : quotedBody;
    final pageW = page.width.isFinite && page.width > 0 ? page.width : 595.0;
    final pageH = page.height.isFinite && page.height > 0 ? page.height : 842.0;
    final left = page.background == PageBackground.cornell
        ? math.min(180.0, pageW * 0.28) + 18.0
        : 32.0;
    final boxW = math.max(180.0, pageW - left - 28.0);
    var top = page.background == PageBackground.cornell ? 86.0 : 36.0;
    for (final el in layer.elements) {
      if (el is TextElement) {
        final bottom = el.y + el.h + 14.0;
        if (bottom > top) top = bottom;
      }
    }
    final measured = measureMarkdownText(
      markdown: markdown,
      maxWidth: boxW,
      fontSize: 14,
      lineHeight: 1.45,
      color: _penColor,
      align: TextAlignment.left,
      opacity: 1,
    );
    final boxH = math.max(44.0, measured.height + 14.0);
    if (top + boxH > pageH - 20) {
      top = math.max(24.0, pageH - boxH - 20.0);
    }
    final element = TextElement(
      id: IdGenerator.next(),
      x: left,
      y: top,
      w: boxW,
      h: boxH,
      markdown: markdown,
      fontSize: 14,
      lineHeight: 1.45,
      color: _penColor,
      align: TextAlignment.left,
      opacity: 1,
    );
    final newLayer = layer.copyWith(elements: [...layer.elements, element]);
    _applyPageChange(
      page.copyWith(
        layers: [for (final l in page.layers) l.id == layer.id ? newLayer : l],
      ),
      label: 'quote',
    );
    return true;
  }

  bool _quoteSelectedTextToNoteImpl() {
    if (!_requireWritable()) return false;
    if (!hasTextSelection) return false;
    final page = _page;
    final layer = _editableLayer();
    if (page == null || layer == null) return false;
    final raw = selectedText.trim();
    if (raw.isEmpty) return false;
    final quoteLines = raw
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .map((line) => '> $line')
        .join('\n');
    if (quoteLines.isEmpty) return false;
    final quads = selectedTextQuads;
    ui.Rect? union;
    for (final q in quads) {
      final b = q.bounds;
      if (!b.left.isFinite || !b.top.isFinite || !b.right.isFinite || !b.bottom.isFinite) {
        continue;
      }
      union = union == null ? b : union.expandToInclude(b);
    }
    final pageW = page.width.isFinite && page.width > 0 ? page.width : 600.0;
    final pageH = page.height.isFinite && page.height > 0 ? page.height : 800.0;
    const margin = 16.0;
    final boxW = (pageW * 0.52).clamp(160.0, math.max(160.0, pageW - margin * 2)).toDouble();
    final measured = measureMarkdownText(
      markdown: quoteLines,
      maxWidth: boxW,
      fontSize: 14,
      lineHeight: 1.45,
      color: _penColor,
      align: TextAlignment.left,
      opacity: 1,
    );
    final boxH = (measured.height + 16)
        .clamp(48.0, math.max(48.0, pageH - margin * 2))
        .toDouble();
    final anchorLeft = union?.left ?? margin;
    final anchorBottom = (union?.bottom ?? margin) + 12.0;
    final x = anchorLeft.clamp(margin, math.max(margin, pageW - margin - boxW)).toDouble();
    var y = anchorBottom;
    if (y + boxH > pageH - margin && union != null && union.top - 12.0 - boxH >= margin) {
      y = union.top - 12.0 - boxH;
    }
    y = y.clamp(margin, math.max(margin, pageH - margin - boxH)).toDouble();
    final element = TextElement(
      id: IdGenerator.next(),
      x: x,
      y: y,
      w: boxW,
      h: boxH,
      markdown: quoteLines,
      fontSize: 14,
      lineHeight: 1.45,
      color: _penColor,
    );
    _clearTextSelectionState();
    // In reading mode, avoid leaving an uneditable orange selection box over
    // the reading surface; in editing mode, select the new quote for easy move.
    _addElement(layer, element, label: 'quote', selectAfterAdd: !_readerMode);
    return true;
  }

  void _setReaderModeImpl(bool enabled) {
    if (_disposed) return;
    if (_readerMode == enabled) return;
    _commitLiveGestures();
    final wasScroll = _meta.isBook && _readerLayout == ReaderLayout.scroll;
    _readerMode = enabled;
    if (!enabled) {
      _readingPace.pause();
      _clearTextSelectionState();
      if (wasScroll) {
        _scrollVectorGeneration++;
        _scrollVectorInFlight = false;
        _scrollVectorRequestId++;
        _readerWindowGeneration++;
        _readerAnchorGeneration++;
        _scrollWindow.clear();
        _scrollRasters.retain(const {});
        _clearScrollZoomTiles();
        _readerScrollAnchorCandidatePageId = null;
        final page = _page;
        if (page != null) {
          // Returning to the regular paged editor owns its own single-page
          // assets and paged vector cache; schedule them immediately.
          _schedulePageResources(page);
        }
      }
    }
    _notify();
  }

  int _savedReadingStartIndex() {
    ReadingPosition? saved;
    try {
      saved = decodeReadingPosition(
        repository.getSetting(readingSettingKey(documentId)),
      );
    } catch (_) {
      saved = null;
    }
    final position = saved;
    if (position == null) return 0;
    final byId = _pages.indexWhere((page) => page.id == position.pageId);
    if (byId >= 0) return byId;
    if (position.pageIndex >= 0 && position.pageIndex < _pages.length) {
      return position.pageIndex;
    }
    return 0;
  }

  void _persistReadingPositionBestEffort() {
    if (_disposed || readOnly || !_meta.isBook) return;
    final page = _page;
    if (page == null) return;
    final encoded = encodeReadingPosition(
      ReadingPosition(pageId: page.id, pageIndex: _pageIndex),
    );
    if (encoded == null) return;
    try {
      repository.setSetting(readingSettingKey(documentId), encoded);
    } catch (_) {
      // Reading position persistence is best effort and never affects saving.
    }
  }

  void _replaceBookmarksFromDecoded(List<BookmarkEntry> decoded) {
    final validPageIds = {for (final page in _pages) page.id};
    final seen = <String>{};
    _bookmarks.clear();
    for (final entry in decoded) {
      if (!validPageIds.contains(entry.pageId)) continue;
      if (!seen.add(entry.pageId)) continue;
      _bookmarks.add(entry);
    }
  }

  void _loadBookmarksFromStorage() {
    try {
      final raw = repository.getSetting(bookmarksSettingKey(documentId));
      _replaceBookmarksFromDecoded(decodeBookmarks(raw));
    } catch (_) {
      _bookmarks.clear();
    }
  }

  Future<void> _reloadBookmarksImpl() async {
    if (_disposed) return;
    final String? raw;
    try {
      raw = repository.getSetting(bookmarksSettingKey(documentId));
    } catch (_) {
      return;
    }
    if (_disposed) return;
    _replaceBookmarksFromDecoded(decodeBookmarks(raw));
    _notify();
  }

  String _bookmarkStorageError(Object error) {
    if (error is MeowoException) {
      if (error.code == 'workspace_read_only' ||
          error.code == 'workspace_unavailable') {
        return error.code;
      }
    }
    return 'storage_failed';
  }

  String? _persistBookmarksCandidate(List<BookmarkEntry> next) {
    if (_disposed) return 'storage_failed';
    if (readOnly) return 'workspace_read_only';
    final encoded = encodeBookmarks(next);
    if (encoded == null) return 'bookmark_limit_reached';
    try {
      repository.setSetting(bookmarksSettingKey(documentId), encoded);
    } catch (error) {
      return _bookmarkStorageError(error);
    }
    _bookmarks
      ..clear()
      ..addAll(next);
    _notify();
    return null;
  }

  String? _toggleBookmarkImpl(String pageId) {
    if (_disposed) return 'storage_failed';
    if (readOnly) return 'workspace_read_only';
    if (!_pages.any((page) => page.id == pageId)) return 'page_not_found';
    final existingIndex = _bookmarks.indexWhere(
      (entry) => entry.pageId == pageId,
    );
    final next = List<BookmarkEntry>.from(_bookmarks);
    if (existingIndex >= 0) {
      next.removeAt(existingIndex);
    } else {
      if (next.length >= maxBookmarkCount) return 'bookmark_limit_reached';
      next.add(BookmarkEntry(pageId: pageId, label: ''));
    }
    return _persistBookmarksCandidate(next);
  }

  String? _setBookmarkLabelImpl(String pageId, String label) {
    if (_disposed) return 'storage_failed';
    if (readOnly) return 'workspace_read_only';
    final index = _bookmarks.indexWhere((entry) => entry.pageId == pageId);
    if (index < 0) return 'bookmark_not_found';
    final normalized = normalizeBookmarkLabel(label);
    if (normalized == null) return 'invalid_bookmark_label';
    if (_bookmarks[index].label == normalized) return null;
    final next = List<BookmarkEntry>.from(_bookmarks);
    next[index] = _bookmarks[index].copyWith(label: normalized);
    return _persistBookmarksCandidate(next);
  }

  String? _removeBookmarkImpl(String pageId) {
    if (_disposed) return 'storage_failed';
    if (readOnly) return 'workspace_read_only';
    final index = _bookmarks.indexWhere((entry) => entry.pageId == pageId);
    if (index < 0) return null;
    final next = List<BookmarkEntry>.from(_bookmarks)..removeAt(index);
    return _persistBookmarksCandidate(next);
  }

  void _releaseBackgroundResourcesImpl() {
    if (_disposed) return;
    _readingPace.pause();
    _vectorGeneration++;
    _scrollVectorGeneration++;
    _scrollVectorInFlight = false;
    _scrollVectorRequestId++;
    _rasters.clear();
    _scrollRasters.clear();
    _thumbnails.clear();
    assetCache.retain(const {});
    _clearZoomTile();
    _clearScrollZoomTiles();
  }

  void _ensureForegroundResourcesImpl() {
    if (_disposed) return;
    if (_isScrollReaderActive) {
      _applyReaderWindowAssets();
      _scheduleScrollVectors();
      return;
    }
    final page = _page;
    if (page == null) return;
    _schedulePageResources(page, includeVector: _rasters[page.id] == null);
  }

  Future<Uint8List?> _thumbnailForImpl(PageSummary summary) {
    return _thumbnails.load(summary.id, () async {
      final model = _pageModelFor(summary);
      final lease = await assetCache.loadManyLease(_assetIdsFor(model));
      BookRasterPage? thumbRaster;
      var ownsThumbRaster = false;
      try {
        if (_disposed) return null;
        if (_meta.isInfinite) {
          final region = infiniteContentBounds(model, padding: 32);
          final longest = math.max(region.width, region.height);
          final ratio =
              (220 / (longest <= 0 ? 1 : longest)).clamp(0.02, 0.6).toDouble();
          return await renderInfiniteRegionPng(
            document: _meta,
            page: model,
            images: lease.images,
            region: region,
            pixelRatio: ratio,
            maxDimension: 320,
            maxPixels: 200000,
          );
        }
        final longest = model.width > model.height ? model.width : model.height;
        final ratio = (220 / (longest <= 0 ? 1 : longest)).clamp(0.02, 0.6).toDouble();
        if (repository.supportsNativeRgbaRender &&
            _meta.isBook &&
            !model.isNotePage &&
            model.sourceIndex != null &&
            !(_meta.book?.encrypted ?? true)) {
          final cachedRaster = _rasters[model.id] ?? _scrollRasters[model.id];
          if (cachedRaster != null && !cachedRaster.isDisposed) {
            thumbRaster = cachedRaster;
            ownsThumbRaster = false;
          } else {
            try {
              final rendered = await NativeRenderWorker.runWithLowPriority(
                () => repository.renderBookPageRgba(
                  documentId,
                  model.sourceIndex!,
                  scale: math.max(0.15, ratio),
                ),
              );
              if (rendered != null && !_disposed) {
                final img = await decodeRgbaImage(
                  rendered.pixels,
                  rendered.width,
                  rendered.height,
                );
                thumbRaster = BookRasterCache.wrap(
                  img,
                  ui.Size(model.width, model.height),
                  math.max(0.15, ratio),
                );
                ownsThumbRaster = true;
              }
            } catch (_) {
              // Fall back to stored PNG if available.
            }
          }
        }
        if (_disposed) return null;
        final effectiveRaster =
            (thumbRaster != null && !thumbRaster.isDisposed) ? thumbRaster : null;
        return await renderPagedPagePng(
          document: _meta,
          page: model,
          images: lease.images,
          raster: effectiveRaster,
          pixelRatio: ratio,
          maxDimension: 320,
          maxPixels: 200000,
        );
      } finally {
        if (ownsThumbRaster) thumbRaster?.dispose();
        lease.release();
      }
    });
  }
}
