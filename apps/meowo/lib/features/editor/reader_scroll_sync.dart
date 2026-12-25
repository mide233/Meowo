part of 'reader_scroll_view.dart';

extension _ReaderScrollSync on ReaderScrollViewState {
  List<String> _signatureFor(List<PageSummary> pages) =>
      [for (final page in pages) page.id];

  int _clampedIndex(int index) {
    final pages = controller.pages;
    if (pages.isEmpty) return 0;
    return index.clamp(0, pages.length - 1).toInt();
  }

  String? _pageIdAt(int index) {
    final pages = controller.pages;
    if (index < 0 || index >= pages.length) return null;
    return pages[index].id;
  }

  void _requestKeyboardFocus() {
    widget.keyboardFocusNode?.requestFocus();
  }

  void _onTileMounted(Object token, int index) {
    _mountedTiles[token] = index;
  }

  void _onTileIndexChanged(Object token, int index) {
    if (_mountedTiles.containsKey(token)) _mountedTiles[token] = index;
  }

  void _onTileDisposed(Object token) {
    _mountedTiles.remove(token);
  }

  void _onStaticPictureRecorded() {
    _staticPictureRecordCount++;
  }

  int _currentAnchorIndexFor([ReaderScrollMetrics? metrics]) {
    final activeMetrics = metrics ?? _metrics;
    if (activeMetrics == null || activeMetrics.pageCount == 0) {
      return _clampedIndex(controller.pageIndex);
    }
    final pinned = _pinnedAnchorIndex;
    if (pinned != null) {
      return pinned.clamp(0, activeMetrics.pageCount - 1).toInt();
    }
    return activeMetrics
        .anchorPageForScrollOffset(debugScrollOffset)
        .clamp(0, activeMetrics.pageCount - 1)
        .toInt();
  }

  void _clearPendingSearchTarget() {
    _pendingSearchTargetIndex = null;
    _pendingSearchTargetPagePoint = null;
  }

  int? _documentIndexForSourceIndex(int sourceIndex) {
    final pages = controller.pages;
    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      if (!page.isNotePage && page.sourceIndex == sourceIndex) return i;
    }
    return null;
  }

  void _resetTextSelectionGesture() {
    _textSelectPointer = null;
    _textSelectPointerScale = 1.0;
    _textSelectStartPoint = null;
    _textSelectLastPoint = null;
    _textSelectOutside = false;
    _textSelectMoved = false;
    _textSelectHandleIndex = -1;
    _textSelecting = false;
    _textSelectCreatedSelection = false;
    _textSelectPending = false;
    _textSelectReleased = false;
    _textPrepGeneration++;
    if (!controller.isDisposed) controller.endSelectionHandleDrag();
  }

  void _clearTextSelectionForNavigation() {
    _resetTextSelectionGesture();
    if (!controller.isDisposed) controller.clearTextSelection();
  }

  void _pinCurrentPageForTextSelection(int index, String pageId) {
    _anchorTimer?.cancel();
    _anchorTimer = null;
    _pinnedAnchorIndex = index;
    _anchorIndex = index;
    _lastAnchorPageId = pageId;
    _lastSyncedAnchorIndex = index;
    controller.noteReaderScrollAnchor(index);
  }

  void _resumeAnchorSyncIfPending() {
    if (_disposed || controller.isDisposed) return;
    if (!controller.meta.isBook ||
        !controller.readerMode ||
        controller.readerLayout != ReaderLayout.scroll) {
      return;
    }
    final target = _clampedIndex(_anchorIndex);
    if (controller.pageIndex == target &&
        target == _lastSyncedAnchorIndex) {
      return;
    }
    _scheduleAnchorSync();
  }

  void _abortTextSelectionAttempt(EditorController activeController) {
    _resetTextSelectionGesture();
    if (!activeController.isDisposed) {
      activeController.clearTextSelection();
    }
    _resumeAnchorSyncIfPending();
  }

  void _cancelActiveTextGesture() {
    final created = _textSelecting && _textSelectCreatedSelection;
    final activeController = controller;
    _resetTextSelectionGesture();
    if (created && !activeController.isDisposed) {
      activeController.clearTextSelection();
    }
    _resumeAnchorSyncIfPending();
  }

  void _cancelTextSelectionForResize() {
    final activeController = controller;
    _resetTextSelectionGesture();
    if (_clearTextSelectionScheduled) return;
    _clearTextSelectionScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _clearTextSelectionScheduled = false;
      if (!mounted || _disposed) return;
      if (!activeController.isDisposed) activeController.clearTextSelection();
    });
  }

  int _hitTextSelectionHandle(Offset pagePoint, double scale) {
    final activeController = controller;
    if (!activeController.hasTextSelection) return -1;
    final start = activeController.selectionStart;
    final end = activeController.selectionEnd;
    if (start == null || end == null) return -1;
    final quads = activeController.selectedTextQuads;
    final startAnchor = quads.isNotEmpty ? quads.first.ll : start;
    final endAnchor = quads.isNotEmpty ? quads.last.lr : end;
    final safeScale = math.max(scale, 0.01);
    final centers = readerSelectionHandleCenters(
      startAnchor: startAnchor,
      endAnchor: endAnchor,
      scale: safeScale,
    );
    final distStart = math.min(
      (pagePoint - centers.startCenter).distance,
      (pagePoint - start).distance,
    );
    final distEnd = math.min(
      (pagePoint - centers.endCenter).distance,
      (pagePoint - end).distance,
    );
    final threshold = 34 / safeScale;
    if (distStart > threshold && distEnd > threshold) return -1;
    return distStart <= distEnd ? 0 : 1;
  }

  void _onTextSelectPointerDown(
    int index,
    String pageId,
    int pointer,
    Offset pagePoint,
    double scale,
    PointerDeviceKind kind,
    int buttons,
  ) {
    if (!_isScrollTextSelectionActive) return;
    if (kind == PointerDeviceKind.mouse && (buttons & kPrimaryButton) == 0) {
      return;
    }
    if (!pagePoint.dx.isFinite ||
        !pagePoint.dy.isFinite ||
        !scale.isFinite ||
        scale <= 0) {
      return;
    }
    final activePointer = _textSelectPointer;
    if (activePointer != null) {
      if (activePointer == pointer) {
        // A second click with the same mouse pointer may arrive while the
        // previous async preflight is still waiting for released state.
        if (!_textSelectReleased) return;
        _resetTextSelectionGesture();
      } else if (_textSelectReleased) {
        _resetTextSelectionGesture();
      } else {
        // Another contact while the active gesture is down: keep the first
        // pointer (and ignore palm touches alongside a stylus/mouse).
        return;
      }
    }
    _anchorTimer?.cancel();
    _anchorTimer = null;
    _requestKeyboardFocus();
    final activeController = controller;
    final isCurrentSelectionPage =
        index == activeController.pageIndex &&
        index >= 0 &&
        index < activeController.pages.length &&
        activeController.pages[index].id == pageId &&
        activeController.page?.id == pageId;
    if (isCurrentSelectionPage && activeController.hasTextSelection) {
      final handle = _hitTextSelectionHandle(pagePoint, scale);
      if (handle >= 0) {
        _textSelectPointer = pointer;
        _textSelectPointerScale = scale;
        _textSelectHandleIndex = handle;
        _textSelectStartPoint = pagePoint;
        _textSelectLastPoint = pagePoint;
        _textSelectOutside = false;
        _textSelectMoved = false;
        _textSelecting = true;
        _textSelectCreatedSelection = false;
        _textSelectPending = false;
        _textSelectReleased = false;
        _textPrepGeneration++;
        _pinCurrentPageForTextSelection(index, pageId);
        activeController.beginSelectionHandleDrag(isStart: handle == 0);
        return;
      }
    }
    _textSelectPointer = pointer;
    _textSelectPointerScale = scale;
    _textSelectHandleIndex = -1;
    _textSelectStartPoint = pagePoint;
    _textSelectLastPoint = pagePoint;
    _textSelectOutside = false;
    _textSelectMoved = false;
    _textSelecting = false;
    _textSelectCreatedSelection = false;
    _textSelectPending = true;
    _textSelectReleased = false;
    final generation = ++_textPrepGeneration;
    final lines = activeController.readerTextLinesForDocumentPage(index);
    if (isCurrentSelectionPage && lines.isNotEmpty) {
      _textSelectPending = false;
      final began = activeController.beginTextSelection(pagePoint);
      _textSelecting = began;
      _textSelectCreatedSelection = began;
      if (began) {
        // Keep the selected page as the anchor without scrolling or syncing:
        // a debounced scroll-anchor commit must not move the selection away.
        _pinCurrentPageForTextSelection(index, pageId);
      } else {
        _resetTextSelectionGesture();
        _resumeAnchorSyncIfPending();
      }
      return;
    }
    unawaited(
      _prepareTextSelection(
        generation: generation,
        pointer: pointer,
        index: index,
        pageId: pageId,
        downPoint: pagePoint,
      ),
    );
  }

  void _onTextSelectPointerMove(
    int pointer,
    Offset pagePoint,
    bool outside,
  ) {
    if (pointer != _textSelectPointer || _disposed) return;
    if (!_isScrollTextSelectionActive) {
      _resetTextSelectionGesture();
      return;
    }
    _textSelectLastPoint = pagePoint;
    _textSelectOutside = outside;
    final scale = _textSelectPointerScale;
    final start = _textSelectStartPoint;
    if (start != null &&
        scale.isFinite &&
        scale > 0 &&
        (pagePoint - start).distance > 2 / scale) {
      _textSelectMoved = true;
    }
    if (_textSelectPending || !_textSelecting) return;
    if (_textSelectHandleIndex == 0 || _textSelectHandleIndex == 1) {
      if (!outside) {
        controller.updateSelectionHandleDrag(pagePoint);
      }
      return;
    }
    if (!_textSelectMoved || outside) return;
    controller.extendTextSelection(pagePoint);
  }

  void _onTextSelectPointerUp(int pointer, Offset pagePoint, bool outside) {
    if (pointer != _textSelectPointer || _disposed) return;
    if (!_isScrollTextSelectionActive) {
      _resetTextSelectionGesture();
      return;
    }
    _textSelectLastPoint = pagePoint;
    _textSelectOutside = outside;
    final scale = _textSelectPointerScale;
    final start = _textSelectStartPoint;
    if (start != null &&
        scale.isFinite &&
        scale > 0 &&
        (pagePoint - start).distance > 2 / scale) {
      _textSelectMoved = true;
    }
    if (_textSelectPending) {
      _textSelectReleased = true;
      return;
    }
    if (!_textSelecting) {
      _resetTextSelectionGesture();
      return;
    }
    if (_textSelectHandleIndex == 0 || _textSelectHandleIndex == 1) {
      if (!outside) {
        controller.updateSelectionHandleDrag(pagePoint);
      }
    } else if (!_textSelectMoved) {
      controller.selectWordAt(outside ? (start ?? pagePoint) : pagePoint);
    } else if (!outside) {
      controller.extendTextSelection(pagePoint);
    }
    _resetTextSelectionGesture();
  }

  void _onTextSelectPointerCancel(int pointer) {
    if (pointer != _textSelectPointer || _disposed) return;
    _cancelActiveTextGesture();
  }

  Future<void> _prepareTextSelection({
    required int generation,
    required int pointer,
    required int index,
    required String pageId,
    required Offset downPoint,
  }) async {
    final activeController = controller;
    bool stillValid() =>
        mounted &&
        !_disposed &&
        generation == _textPrepGeneration &&
        _textSelectPointer == pointer &&
        identical(controller, activeController) &&
        !activeController.isDisposed &&
        _isScrollTextSelectionActive &&
        index >= 0 &&
        index < activeController.pages.length &&
        activeController.pages[index].id == pageId;
    if (!stillValid()) return;
    final lines = await activeController.ensureReaderTextLinesForPageIndex(index);
    if (!stillValid()) return;
    if (hitTestReaderTextLines(lines, downPoint) == null) {
      _abortTextSelectionAttempt(activeController);
      return;
    }
    if (index != activeController.pageIndex ||
        activeController.page?.id != pageId) {
      PageModel? model = activeController.peekReaderPage(index);
      if (model == null || model.id != pageId) {
        model = await activeController.loadReaderPageModel(
          index,
          shouldLoad: stillValid,
        );
        if (!stillValid()) return;
      }
      if (model == null || model.id != pageId) {
        _abortTextSelectionAttempt(activeController);
        return;
      }
      final pinned = _pinAnchorForTextSelection(index, pageId);
      if (!pinned) {
        _abortTextSelectionAttempt(activeController);
        return;
      }
      if (!stillValid()) return;
      if (activeController.pageIndex != index ||
          activeController.page?.id != pageId) {
        _abortTextSelectionAttempt(activeController);
        return;
      }
    }
    final began = activeController.beginTextSelection(downPoint);
    if (!began) {
      _abortTextSelectionAttempt(activeController);
      return;
    }
    if (generation != _textPrepGeneration || _textSelectPointer != pointer) {
      if (_isScrollTextSelectionActive) {
        activeController.clearTextSelection();
      }
      return;
    }
    _textSelectPending = false;
    _textSelecting = true;
    _textSelectCreatedSelection = true;
    final start = _textSelectStartPoint ?? downPoint;
    final last = _textSelectLastPoint ?? downPoint;
    final outside = _textSelectOutside;
    if (_textSelectReleased) {
      final moved = _textSelectMoved;
      _resetTextSelectionGesture();
      if (moved) {
        if (!outside) activeController.extendTextSelection(last);
      } else {
        activeController.selectWordAt(outside ? start : last);
      }
      return;
    }
    if (_textSelectMoved && !outside) {
      activeController.extendTextSelection(last);
    }
  }

  bool _pinAnchorForTextSelection(int index, String pageId) {
    final activeController = controller;
    if (activeController.isDisposed ||
        index < 0 ||
        index >= activeController.pages.length ||
        activeController.pages[index].id != pageId) {
      return false;
    }
    final previousPinned = _pinnedAnchorIndex;
    final previousAnchor = _anchorIndex;
    final previousAnchorId = _lastAnchorPageId;
    final previousSynced = _lastSyncedAnchorIndex;
    _anchorTimer?.cancel();
    _anchorTimer = null;
    _pinnedAnchorIndex = index;
    _anchorIndex = index;
    _lastAnchorPageId = pageId;
    activeController.noteReaderScrollAnchor(index);
    _syncingFromScroll = true;
    final ok = activeController.syncReaderScrollPage(index);
    _observedControllerPageIndex = _clampedIndex(activeController.pageIndex);
    _syncingFromScroll = false;
    if (!ok ||
        activeController.isDisposed ||
        activeController.pageIndex != index ||
        activeController.pages.length <= index ||
        activeController.pages[index].id != pageId ||
        activeController.page?.id != pageId) {
      _pinnedAnchorIndex = previousPinned;
      _anchorIndex = previousAnchor;
      _lastAnchorPageId = previousAnchorId;
      _lastSyncedAnchorIndex = previousSynced;
      if (!activeController.isDisposed) {
        activeController.noteReaderScrollAnchor(previousAnchor);
      }
      _resumeAnchorSyncIfPending();
      return false;
    }
    _lastSyncedAnchorIndex = index;
    _lastAnchorPageId = pageId;
    _scheduleWindowUpdate(force: true);
    return true;
  }

  void _onControllerChanged() {
    if (!mounted || _disposed || controller.isDisposed) return;
    _scheduleReaderInfoLoad();
    final activeScroll = controller.meta.isBook &&
        controller.readerMode &&
        controller.readerLayout == ReaderLayout.scroll;
    if (!activeScroll) {
      if (_textSelectPointer != null || _textSelectPending) {
        _resetTextSelectionGesture();
      }
      _clearPendingSearchTarget();
    } else if (controller.tool != EditorTool.textSelect) {
      if (_textSelectPointer != null || _textSelectPending) {
        _resetTextSelectionGesture();
        _resumeAnchorSyncIfPending();
      }
    }
    if (_textSelecting &&
        _textSelectPointer != null &&
        !_textSelectPending &&
        !controller.hasTextSelection) {
      _resetTextSelectionGesture();
    }
    if (_textHandleDragging && !controller.hasTextSelection) {
      _setState(() => _textHandleDragging = false);
    }
    final pages = controller.pages;
    final nextSignature = _signatureFor(pages);
    final pagesChanged = !listEquals(nextSignature, _pagesSignature);
    final controllerIndex = _clampedIndex(controller.pageIndex);
    final pageChanged = controllerIndex != _observedControllerPageIndex;
    final currentAnchor = _currentAnchorIndexFor();
    final previousAnchorId = pagesChanged
        ? (_lastAnchorPageId ?? _pageIdAt(currentAnchor))
        : (_pageIdAt(currentAnchor) ?? _lastAnchorPageId);
    if (pagesChanged) {
      _pagesSignature = nextSignature;
      _clearPendingSearchTarget();
      if (_textSelectPointer != null || _textSelectPending) {
        _resetTextSelectionGesture();
      }
      if (!pageChanged) {
        _pendingRestoreAnchorId = previousAnchorId;
        _pendingResizeAnchorIndex = null;
      }
    }
    if (pageChanged) {
      _observedControllerPageIndex = controllerIndex;
      if (_syncingFromScroll || controller.lastPageChangeWasScrollAnchor) {
        _lastSyncedAnchorIndex = controllerIndex;
        if (controllerIndex == currentAnchor) {
          _lastAnchorPageId = _pageIdAt(controllerIndex);
        } else {
          // A delayed async scroll-anchor load finished after the user already
          // moved/zoomed; never jump back to the stale page.
          _scheduleAnchorSync();
        }
      } else if (controllerIndex == currentAnchor) {
        // Completion of an asynchronous scroll anchor commit.
        _lastSyncedAnchorIndex = controllerIndex;
        _lastAnchorPageId = _pageIdAt(controllerIndex);
      } else if (controller.readerLayout == ReaderLayout.scroll) {
        _pendingControllerJumpIndex = controllerIndex;
        _pendingRestoreAnchorId = null;
        _pendingResizeAnchorIndex = null;
        _schedulePendingAction();
      }
      if (!_syncingFromScroll &&
          (_textSelectPointer != null || _textSelectPending)) {
        _resetTextSelectionGesture();
      }
    } else if (pagesChanged) {
      _schedulePendingAction();
    }
    final searchResult = controller.bookSearchResult;
    final activeMatch = controller.activeSearchMatchIndex;
    final searchNavigationGeneration = controller.searchNavigationGeneration;
    final searchChanged =
        !identical(searchResult, _observedSearchResult) ||
        activeMatch != _observedActiveSearchMatchIndex ||
        searchNavigationGeneration != _observedSearchNavigationGeneration;
    _observedSearchResult = searchResult;
    _observedActiveSearchMatchIndex = activeMatch;
    _observedSearchNavigationGeneration = searchNavigationGeneration;
    if (activeScroll && searchChanged) {
      if (searchResult == null ||
          activeMatch < 0 ||
          activeMatch >= searchResult.matches.length) {
        _clearPendingSearchTarget();
      } else {
        final match = searchResult.matches[activeMatch];
        final documentIndex = _documentIndexForSourceIndex(match.pageIndex);
        if (documentIndex == null) {
          _clearPendingSearchTarget();
        } else {
          _pendingSearchTargetIndex = documentIndex;
          _pendingSearchTargetPagePoint = readerSearchMatchPagePoint(match);
          _pendingControllerJumpIndex = null;
          _pendingJumpPageIndex = null;
          _pendingRestoreAnchorId = null;
          _pendingRestoreOffset = null;
          _pendingResizeAnchorIndex = null;
          _schedulePendingAction();
        }
      }
    }
  }

  void _schedulePendingAction() {
    if (_pendingActionScheduled) return;
    _pendingActionScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingActionScheduled = false;
      if (!mounted || _disposed) return;
      _applyPendingNavigation();
    });
  }

  void _applyPendingNavigation() {
    final metrics = _metrics;
    final scrollController = _scrollController;
    if (metrics == null ||
        scrollController == null ||
        !scrollController.hasClients ||
        controller.pages.isEmpty) {
      return;
    }
    var targetIndex = _pendingControllerJumpIndex;
    Offset? targetPagePoint;
    var isSearchTarget = false;
    var scheduleSync = false;
    var scheduleWindow = false;
    var pinTarget = false;
    if (_pendingSearchTargetIndex != null) {
      targetIndex = _pendingSearchTargetIndex;
      targetPagePoint = _pendingSearchTargetPagePoint;
      _pendingSearchTargetIndex = null;
      _pendingSearchTargetPagePoint = null;
      _pendingControllerJumpIndex = null;
      _pendingJumpPageIndex = null;
      _pendingRestoreAnchorId = null;
      _pendingRestoreOffset = null;
      _pendingResizeAnchorIndex = null;
      scheduleSync = true;
      scheduleWindow = true;
      pinTarget = true;
      isSearchTarget = true;
    } else if (targetIndex != null) {
      _pendingControllerJumpIndex = null;
      _pendingRestoreAnchorId = null;
      _pendingRestoreOffset = null;
      _pendingResizeAnchorIndex = null;
      pinTarget = true;
    } else if (_pendingRestoreAnchorId != null) {
      final id = _pendingRestoreAnchorId!;
      _pendingRestoreAnchorId = null;
      final found = controller.pages.indexWhere((page) => page.id == id);
      if (found >= 0) {
        targetIndex = found;
        scheduleSync = true;
        scheduleWindow = true;
        pinTarget = true;
      }
    } else if (_pendingJumpPageIndex != null) {
      targetIndex = _pendingJumpPageIndex;
      _pendingJumpPageIndex = null;
      scheduleSync = true;
      scheduleWindow = true;
      pinTarget = true;
    } else if (_pendingRestoreOffset != null) {
      final offset = _pendingRestoreOffset!;
      _pendingRestoreOffset = null;
      final resizeAnchor = _pendingResizeAnchorIndex;
      _pendingResizeAnchorIndex = null;
      _clearTextSelectionForNavigation();
      final clamped = offset.clamp(0.0, metrics.maxScrollExtent).toDouble();
      _programmaticScroll = true;
      try {
        scrollController.jumpTo(clamped);
      } finally {
        _programmaticScroll = false;
      }
      if (resizeAnchor != null) {
        final clampedAnchor = _clampedIndex(resizeAnchor);
        _pinnedAnchorIndex = clampedAnchor;
        _anchorIndex = clampedAnchor;
        if (controller.pageIndex != clampedAnchor &&
            controller.peekReaderPage(clampedAnchor) != null) {
          scheduleSync = true;
        }
      } else {
        _anchorIndex = _currentAnchorIndexFor(metrics);
      }
      _lastAnchorPageId = _pageIdAt(_anchorIndex);
      controller.noteReaderScrollAnchor(_anchorIndex);
      scheduleWindow = true;
    }
    if (targetIndex != null) {
      _clearTextSelectionForNavigation();
      final clampedIndex = _clampedIndex(targetIndex);
      final double offset;
      if (isSearchTarget && targetPagePoint != null) {
        offset = metrics.offsetForPagePointAtReadingLine(
          clampedIndex,
          targetPagePoint,
        );
      } else {
        offset = metrics
            .offsetForPage(clampedIndex)
            .clamp(0.0, metrics.maxScrollExtent)
            .toDouble();
      }
      _programmaticScroll = true;
      try {
        scrollController.jumpTo(offset);
      } finally {
        _programmaticScroll = false;
      }
      if (pinTarget) _pinnedAnchorIndex = clampedIndex;
      _anchorIndex = clampedIndex;
      _lastAnchorPageId = _pageIdAt(clampedIndex);
      controller.noteReaderScrollAnchor(clampedIndex);
      scheduleWindow = true;
      if (scheduleSync) {
        _scheduleAnchorSync();
        _lastSyncedAnchorIndex = controller.pageIndex == clampedIndex
            ? clampedIndex
            : _lastSyncedAnchorIndex;
      } else {
        _anchorTimer?.cancel();
        _anchorTimer = null;
        _lastSyncedAnchorIndex = controller.pageIndex == clampedIndex
            ? clampedIndex
            : _lastSyncedAnchorIndex;
      }
    }
    if (scheduleSync && targetIndex == null) {
      _scheduleAnchorSync();
    }
    if (scheduleWindow) {
      _scheduleWindowUpdate(force: true);
    }
  }

  void _onScrollChanged() {
    if (!mounted || _disposed) return;
    final metrics = _metrics;
    final scrollController = _scrollController;
    if (metrics == null ||
        scrollController == null ||
        !scrollController.hasClients) {
      return;
    }
    if (controller.isDisposed ||
        !controller.readerMode ||
        controller.readerLayout != ReaderLayout.scroll) {
      return;
    }
    if (_programmaticScroll ||
        _scrollPinching ||
        _pinchLockActive ||
        _textHandleDragging ||
        _zoomSyncScheduled) {
      return;
    }
    _pendingSearchTargetIndex = null;
    _pendingSearchTargetPagePoint = null;
    _resetTextSelectionGesture();
    if (!controller.isDisposed) controller.clearTextSelection();
    _pinnedAnchorIndex = null;
    final offset = scrollController.position.pixels;
    if (offset > _lastScrollOffset + 0.5) {
      _scrollDirection = 1;
    } else if (offset < _lastScrollOffset - 0.5) {
      _scrollDirection = -1;
    }
    _lastScrollOffset = offset;
    final anchor = _clampedIndex(
      metrics.anchorPageForScrollOffset(offset),
    );
    _anchorIndex = anchor;
    _lastAnchorPageId = _pageIdAt(anchor);
    controller.noteReaderScrollAnchor(anchor);
    _scheduleWindowUpdate();
    _scheduleAnchorSync();
    _scheduleScrollZoomTiles();
  }

  void _scheduleAnchorSync() {
    _anchorTimer?.cancel();
    _anchorTimer = Timer(const Duration(milliseconds: 120), () {
      _anchorTimer = null;
      if (!mounted || _disposed) return;
      _commitAnchorFromScroll();
    });
  }

  void _commitAnchorFromScroll() {
    if (controller.isDisposed) return;
    if (!controller.readerMode ||
        controller.readerLayout != ReaderLayout.scroll) {
      return;
    }
    final target = _clampedIndex(_anchorIndex);
    if (target == _lastSyncedAnchorIndex &&
        controller.pageIndex == target) {
      return;
    }
    _syncingFromScroll = true;
    final ok = controller.syncReaderScrollPage(target);
    _observedControllerPageIndex = _clampedIndex(controller.pageIndex);
    _syncingFromScroll = false;
    if (ok) {
      _lastSyncedAnchorIndex = target;
    }
  }

  List<int> _desiredWindowFor(ReaderScrollMetrics metrics, double offset) {
    final count = metrics.pageCount;
    if (count == 0) return const [];
    final range = metrics.visibleRange(offset);
    int first;
    int last;
    if (range.first < 0) {
      first = last = metrics
          .anchorPageForScrollOffset(offset)
          .clamp(0, count - 1)
          .toInt();
    } else {
      first = range.first;
      last = range.last;
    }
    if (_scrollDirection >= 0) {
      first = math.max(0, first - 1);
      last = math.min(count - 1, last + 2);
    } else {
      first = math.max(0, first - 2);
      last = math.min(count - 1, last + 1);
    }
    return [for (var i = first; i <= last; i++) i];
  }

  void _scheduleWindowUpdate({bool force = false}) {
    if (controller.isDisposed ||
        !controller.readerMode ||
        controller.readerLayout != ReaderLayout.scroll) {
      return;
    }
    final now = DateTime.now();
    final last = _lastWindowReportAt;
    if (force ||
        last == null ||
        now.difference(last) >= const Duration(milliseconds: 40)) {
      _windowTimer?.cancel();
      _windowTimer = null;
      _lastWindowReportAt = now;
      _reportWindow();
      return;
    }
    if (_windowTimer != null) return;
    _windowTimer = Timer(const Duration(milliseconds: 40), () {
      _windowTimer = null;
      if (mounted && !_disposed) {
        _lastWindowReportAt = DateTime.now();
        _reportWindow();
      }
    });
  }

  void _reportWindow() {
    final metrics = _metrics;
    if (metrics == null || metrics.pageCount == 0) return;
    if (controller.isDisposed ||
        !controller.readerMode ||
        controller.readerLayout != ReaderLayout.scroll) {
      return;
    }
    final offset = debugScrollOffset;
    final window = _desiredWindowFor(metrics, offset);
    final anchor = _clampedIndex(
      _pinnedAnchorIndex ?? metrics.anchorPageForScrollOffset(offset),
    );
    if (!window.contains(anchor)) {
      final withAnchor = [...window, anchor]..sort();
      if (listEquals(withAnchor, _lastReportedWindow) &&
          anchor == _lastReportedAnchor) {
        return;
      }
      _lastReportedWindow = withAnchor;
      _lastReportedAnchor = anchor;
      controller.updateReaderWindow(withAnchor, anchorIndex: anchor);
      return;
    }
    if (listEquals(window, _lastReportedWindow) &&
        anchor == _lastReportedAnchor) {
      return;
    }
    _lastReportedWindow = window;
    _lastReportedAnchor = anchor;
    controller.updateReaderWindow(window, anchorIndex: anchor);
  }

  void _handleResizeCapture(
    ReaderScrollMetrics oldMetrics,
    double oldOffset,
    int oldAnchor,
  ) {
    if (oldMetrics.pageCount == 0) return;
    final pageTop = oldMetrics.offsetForPage(oldAnchor);
    final pageHeight = oldMetrics.extentFor(oldAnchor);
    if (pageHeight <= 0) return;
    final line =
        oldOffset + oldMetrics.viewport.height * kReaderScrollReadingLineFraction;
    final fraction = ((line - pageTop) / pageHeight).clamp(0.0, 1.0).toDouble();
    _pendingRestoreOffset = null;
    _resizeRestoreAnchor = oldAnchor;
    _resizeRestoreFraction = fraction;
  }
}
