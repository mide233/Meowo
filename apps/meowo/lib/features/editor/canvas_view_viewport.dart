part of 'canvas_view.dart';

extension _CanvasViewViewport on CanvasViewState {
  void _syncCachedPageMetrics(PageModel page) {
    if (identical(_cachedMetaPage, page)) return;
    final prevPage = _cachedMetaPage;
    if (prevPage != null &&
        prevPage.id == page.id &&
        prevPage.layers.length == page.layers.length) {
      int? changedLayer;
      var incremental = true;
      for (var i = 0; i < prevPage.layers.length; i++) {
        final a = prevPage.layers[i];
        final b = page.layers[i];
        if (identical(a, b)) continue;
        if (changedLayer != null ||
            a.id != b.id ||
            a.visible != b.visible ||
            !b.visible ||
            b.elements.length <= a.elements.length ||
            b.elements.length - a.elements.length > 64) {
          incremental = false;
          break;
        }
        changedLayer = i;
      }
      if (incremental && changedLayer != null) {
        final oldElems = prevPage.layers[changedLayer].elements;
        final newElems = page.layers[changedLayer].elements;
        for (var i = 0; i < oldElems.length; i++) {
          if (!identical(oldElems[i], newElems[i])) {
            incremental = false;
            break;
          }
        }
        if (incremental) {
          _cachedMetaPage = page;
          _cachedElementCount += newElems.length - oldElems.length;
          if (_isInfinite) {
            var minX = _cachedEffectiveInfiniteBounds.left;
            var minY = _cachedEffectiveInfiniteBounds.top;
            var changed = false;
            for (var i = oldElems.length; i < newElems.length; i++) {
              final b = visualElementBounds(newElems[i]);
              if (b.left.isFinite && b.left < -48.0) {
                final cand = math.max(-100000.0, b.left - 48.0);
                if (cand < minX) {
                  minX = cand;
                  changed = true;
                }
              }
              if (b.top.isFinite && b.top < -48.0) {
                final cand = math.max(-100000.0, b.top - 48.0);
                if (cand < minY) {
                  minY = cand;
                  changed = true;
                }
              }
            }
            if (changed) {
              _cachedEffectiveInfiniteBounds = Rect.fromLTRB(
                minX,
                minY,
                kInfiniteCanvasBounds.right,
                kInfiniteCanvasBounds.bottom,
              );
            }
          }
          return;
        }
      }
    }
    _cachedMetaPage = page;
    var count = 0;
    var minX = 0.0;
    var minY = 0.0;
    for (final layer in page.layers) {
      if (!layer.visible) continue;
      count += layer.elements.length;
      if (_isInfinite) {
        for (final el in layer.elements) {
          final b = visualElementBounds(el);
          if (b.left.isFinite && b.left < minX) minX = b.left;
          if (b.top.isFinite && b.top < minY) minY = b.top;
        }
      }
    }
    _cachedElementCount = count;
    // Default OneNote 4th quadrant [0, 100000] x [0, 100000], smoothly
    // expanding negatively only when genuine legacy centered-board elements
    // sit well into negative coordinates (never due to stroke-width padding or
    // slight touches near the (0, 0) top-left paper corner).
    _cachedEffectiveInfiniteBounds = Rect.fromLTRB(
      minX < -48.0 ? math.max(-100000.0, minX - 48.0) : 0.0,
      minY < -48.0 ? math.max(-100000.0, minY - 48.0) : 0.0,
      kInfiniteCanvasBounds.right,
      kInfiniteCanvasBounds.bottom,
    );
  }

  Offset _toPage(Offset local) => (local - _offset) / _lastScale;

  void _stopZoomAnimation() {
    if (_zoomAnimController.isAnimating) {
      _zoomAnimController.stop();
    }
  }

  void _onZoomAnimTick() {
    if (!mounted || _viewportSize.isEmpty) return;
    final t = MeowoMotion.standard.transform(_zoomAnimController.value);
    final nextZoom = ui.lerpDouble(_animStartZoom, _animEndZoom, t) ?? _animEndZoom;
    final nextScale = _fitScale * nextZoom;
    final rawOffset = Offset.lerp(_animStartOffset, _animEndOffset, t) ?? _animEndOffset;
    final clamped = _isInfinite
        ? _clampInfiniteOffset(rawOffset, nextScale)
        : _pagedClampedOffset(rawOffset, nextZoom);
    _setState(() {
      _zoom = nextZoom;
      _lastScale = nextScale;
      _offset = clamped;
      _needsFit = false;
    });
    _scheduleZoomPublish();
  }

  void _animateZoomAt(Offset focus, double factor) {
    if (MeowoMotion.reduce(context)) {
      _zoomAt(focus, factor);
      return;
    }
    final oldScale = _lastScale;
    if (oldScale <= 0 || _viewportSize.isEmpty) return;
    final pagePoint = (focus - _offset) / oldScale;
    final newZoom = _isInfinite
        ? (_zoom * factor).clamp(kInfiniteMinZoom, kInfiniteMaxZoom).toDouble()
        : (_zoom * factor).clamp(kPagedMinZoom, kPagedMaxZoom).toDouble();
    final nextScale = _fitScale * newZoom;
    var nextOffset = focus - pagePoint * nextScale;
    if (!_isInfinite) {
      nextOffset = _pagedClampedOffset(nextOffset, newZoom);
    } else {
      nextOffset = _clampInfiniteOffset(nextOffset, nextScale);
    }
    _animStartZoom = _zoom;
    _animEndZoom = newZoom;
    _animStartOffset = _offset;
    _animEndOffset = nextOffset;
    _zoomAnimController.forward(from: 0);
  }

  void _onBrushStateChanged() {
    if (!mounted) return;
    _notifyLiveInk();
  }

  void _showFeedbackBadge(String message) {
    if (!mounted) return;
    _feedbackTimer?.cancel();
    _feedbackBadge.value = message;
    _feedbackTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted) _feedbackBadge.value = null;
    });
  }

  void _clearPendingSearchReveal() {
    _pendingSearchRevealController = null;
    _pendingSearchRevealPageId = null;
    _pendingSearchRevealGeneration = null;
    _pendingSearchRevealActiveIndex = null;
  }

  void _scheduleRegionFocusIfNeeded() {
    if (!mounted) return;
    final halo = controller.regionFocusHalo;
    if (halo == null ||
        halo.generation == _observedRegionFocusGeneration ||
        halo.pageIndex != controller.pageIndex) {
      return;
    }
    _observedRegionFocusGeneration = halo.generation;
    final expectedGen = halo.generation;
    final expectedController = controller;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !identical(controller, expectedController) ||
          controller.isDisposed) {
        return;
      }
      final current = controller.regionFocusHalo;
      final page = controller.page;
      if (current == null ||
          current.generation != expectedGen ||
          page == null ||
          current.pageIndex != controller.pageIndex) {
        return;
      }
      final nr = current.normalizedRect;
      final center = Offset(
        nr.center.dx * page.width,
        nr.center.dy * page.height,
      );
      revealPagePoint(center, minZoom: 1.8);
    });
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final currentPage = controller.page;
    if (currentPage != null &&
        _fittedPageId != null &&
        _fittedPageId != currentPage.id) {
      _resetViewForNewPage(keepZoom: controller.readerMode);
    }
    if ((_tintPickerExpanded || _strokeStylePickerExpanded) &&
        !controller.hasSelection) {
      _tintPickerExpanded = false;
      _strokeStylePickerExpanded = false;
    }
    _scheduleRegionFocusIfNeeded();
    final expectedController = controller;
    final fitGen = controller.viewportFitGeneration;
    if (fitGen != _observedViewportFitGeneration) {
      _observedViewportFitGeneration = fitGen;
      if (_isInfinite) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              !identical(controller, expectedController) ||
              controller.isDisposed ||
              !_isInfinite) {
            return;
          }
          final page = controller.page;
          if (page == null || _viewportSize.isEmpty) return;
          _setState(() {
            if (hasInfiniteContent(page)) {
              _fitInfiniteContent(_viewportSize, page);
            } else {
              _zoom = 1.0;
              _lastScale = 1.0;
              _offset = _clampInfiniteOffset(kInfiniteOriginScreen, 1);
            }
            _needsFit = false;
            _fittedPageId = page.id;
          });
          _scheduleZoomPublish();
        });
      }
    }
    final focusGen = controller.canvasFocusGeneration;
    if (focusGen != _observedCanvasFocusGeneration) {
      _observedCanvasFocusGeneration = focusGen;
      final pt = controller.pendingCanvasFocusPoint;
      final minZoom = controller.pendingCanvasFocusMinZoom;
      if (pt != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              !identical(controller, expectedController) ||
              controller.isDisposed) {
            return;
          }
          centerOnWorldPoint(pt, minZoom: minZoom);
        });
      }
    }
    final generation = controller.searchNavigationGeneration;
    if (generation == _observedSearchNavigationGeneration) return;
    _observedSearchNavigationGeneration = generation;
    _pendingSearchRevealController = controller;
    _pendingSearchRevealPageId = controller.page?.id;
    _pendingSearchRevealGeneration = generation;
    _pendingSearchRevealActiveIndex = controller.activeSearchMatchIndex;
    if (_searchRevealScheduled) return;
    _searchRevealScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _searchRevealScheduled = false;
      if (!mounted) return;
      _runPendingSearchReveal();
    });
  }

  void _runPendingSearchReveal() {
    final expectedController = _pendingSearchRevealController;
    final expectedPageId = _pendingSearchRevealPageId;
    final expectedGeneration = _pendingSearchRevealGeneration;
    final expectedActiveIndex = _pendingSearchRevealActiveIndex;
    _clearPendingSearchReveal();
    if (!mounted || expectedController == null) return;
    final active = controller;
    if (!identical(active, expectedController) || active.isDisposed) return;
    if (active.page?.id != expectedPageId) return;
    if (active.searchNavigationGeneration != expectedGeneration) return;
    if (active.activeSearchMatchIndex != expectedActiveIndex) return;
    if (!active.meta.isBook || !active.readerMode) return;
    if (active.readerLayout != ReaderLayout.paged) return;
    final result = active.bookSearchResult;
    final activeIndex = active.activeSearchMatchIndex;
    if (result == null ||
        activeIndex < 0 ||
        activeIndex >= result.matches.length) {
      return;
    }
    final match = result.matches[activeIndex];
    final page = active.page;
    if (page == null || page.isNotePage || page.sourceIndex == null) return;
    if (match.pageIndex != page.sourceIndex) return;
    final point = readerSearchMatchPagePoint(match);
    if (point == null) return;
    revealPagePoint(point);
  }

  void _resetViewForNewPage({bool keepZoom = false}) {
    if (!keepZoom) {
      _zoom = 1.0;
      _offset = Offset.zero;
    }
    _needsFit = true;
    _fittedPageId = null;
    _tintPickerExpanded = false;
    _strokeStylePickerExpanded = false;
    _cachedInfiniteCullWorld = null;
    _cachedPagedCullWorld = null;
    _cachedPagedCullPageId = null;
    _panning = false;
    _middlePan = false;
    _viewGesture = false;
    _touches.clear();
    _swipePending = false;
    _swiping = false;
    _swipeDx = 0;
    _swipePointer = -1;
    _swipeSamples.clear();
    _drawing = false;
    _drawingNotifier.value = false;
    _erasing = false;
    _invertedEraser = false;
    _eraserCursor = null;
    _cancelQuickShapeTimer();
    _snappedShapePoints = null;
    _quickShapeMatch = null;
    _quickShapeLastLocal = null;
    _clearLaserTrail();
    _touchStrokeStartTime = null;
    _selecting = false;
    _selectAdditive = false;
    _toolPointer = null;
    _toolKind = null;
    _points.clear();
    _pressures.clear();
    _liveRawTip = null;
    _lasso.clear();
    _clearShapeGesture();
    _resetTextSelectionGesture();
    _resetHandGesture();
    _wheelPageAccumulator = 0;
    _trackpadScale = 1.0;
    _retireStaticPicture(_staticPicture);
    _staticPicture = null;
    _staticKey = null;
    _staticLatestKey = null;
    _staticDeltaStrokes = const [];
    _staticDeltaOpacity = 1.0;
    _cachedMetaPage = null;
    _clearStaticBacking();
    _clearDetailBacking();
  }

  void _retireStaticPicture(ui.Picture? picture, {bool immediate = false}) {
    if (picture == null) return;
    if (immediate) {
      picture.dispose();
      return;
    }
    _retiredStaticPictures.add(picture);
    if (!_backingDisposeScheduled) {
      _backingDisposeScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _backingDisposeScheduled = false;
        _flushRetiredBackingImages();
      });
    }
  }

  void _retireStaticBackingImage(ui.Image? image, {bool immediate = false}) {
    if (image == null) return;
    if (immediate) {
      image.dispose();
      return;
    }
    _retiredBackingImages.add(image);
    if (!_backingDisposeScheduled) {
      _backingDisposeScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _backingDisposeScheduled = false;
        _flushRetiredBackingImages();
      });
    }
  }

  void _flushRetiredBackingImages() {
    for (final img in _retiredBackingImages) {
      img.dispose();
    }
    _retiredBackingImages.clear();
    for (final pic in _retiredStaticPictures) {
      pic.dispose();
    }
    _retiredStaticPictures.clear();
  }

  void _clearStaticBacking({bool immediate = false}) {
    _staticBakeGeneration++;
    _staticBakePending = false;
    _staticBakeTimer?.cancel();
    _staticBakeTimer = null;
    final old = _staticBackingImage;
    _staticBackingImage = null;
    _staticBackingImageKey = null;
    _staticPendingBakeKey = null;
    _staticBackingScale = 0;
    _retireStaticBackingImage(old, immediate: immediate);
  }

  void _clearDetailBacking({bool immediate = false}) {
    _detailBakeGeneration++;
    _detailBakePending = false;
    _detailBakeTimer?.cancel();
    _detailBakeTimer = null;
    final old = _detailBackingImage;
    _detailBackingImage = null;
    _detailBackingImageKey = null;
    _detailPendingBakeKey = null;
    _detailPendingBakeWorld = null;
    _detailBackingWorldRect = null;
    _detailBackingScale = 0;
    _retireStaticBackingImage(old, immediate: immediate);
  }

  bool _sameSceneIgnoringCull(
    _StaticSceneKey? a,
    _StaticSceneKey? b, {
    bool ignorePagedCull = false,
    bool ignoreInfiniteCull = false,
    bool ignoreRasterTile = false,
  }) {
    if (a == null || b == null) return false;
    if (identical(a, b)) return true;
    return a.kind == b.kind &&
        a.readingTheme == b.readingTheme &&
        a.paperTone == b.paperTone &&
        a.hiddenElementId == b.hiddenElementId &&
        a.hiddenElementsVersion == b.hiddenElementsVersion &&
        a.revealedTapeVersion == b.revealedTapeVersion &&
        a.audioDimmedVersion == b.audioDimmedVersion &&
        a.infiniteHeaderTitle == b.infiniteHeaderTitle &&
        (ignoreInfiniteCull || a.infiniteCullRect == b.infiniteCullRect) &&
        (ignorePagedCull || a.pagedCullRect == b.pagedCullRect) &&
        identical(a.paper, b.paper) &&
        identical(a.brushes, b.brushes) &&
        identical(a.page, b.page) &&
        identical(a.raster, b.raster) &&
        (ignoreRasterTile || identical(a.rasterTile, b.rasterTile)) &&
        listEquals(a.imageTokens, b.imageTokens);
  }

  void _maybeBakeStaticBacking(
    ui.Picture picture,
    _StaticSceneKey key,
    PageModel page,
    double screenScale,
    double dpr,
  ) {
    if (_isInfinite ||
        key.pagedCullRect != null ||
        !mounted ||
        screenScale <= 0 ||
        !screenScale.isFinite) {
      return;
    }
    // Skip async raster-thread texture baking under headless widget tests so
    // FakeAsync pumpAndSettle stays deterministic and never leaks pending tasks.
    if (WidgetsBinding.instance is! WidgetsFlutterBinding) return;
    final margins = page.margins;
    final totalW = page.width + margins.left + margins.right;
    final totalH = page.height + margins.top + margins.bottom;
    if (totalW <= 0 || totalH <= 0) return;

    var bakeScale = screenScale * dpr;
    final maxDim = math.max(totalW, totalH);
    if (maxDim * bakeScale > 2048.0) {
      bakeScale = 2048.0 / maxDim;
    }
    if (!bakeScale.isFinite || bakeScale <= 0) return;

    if (_sameSceneIgnoringCull(
          _staticBackingImageKey,
          key,
          ignorePagedCull: true,
        ) &&
        _staticBackingImage != null &&
        (_staticBackingScale - bakeScale).abs() <= bakeScale * 0.15) {
      return;
    }
    if (_staticBakePending && _staticPendingBakeKey == key) return;

    final pixelW = (totalW * bakeScale).round().clamp(1, 2048);
    final pixelH = (totalH * bakeScale).round().clamp(1, 2048);
    final generation = ++_staticBakeGeneration;
    _staticBakePending = true;
    _staticPendingBakeKey = key;
    _staticBakeTimer?.cancel();
    // Defer GPU texture baking slightly so entry transitions and rapid
    // consecutive strokes never contend with picture.toImage().
    final delayMs = _staticBackingImage == null ? 140 : 250;
    _staticBakeTimer = Timer(Duration(milliseconds: delayMs), () {
      _staticBakeTimer = null;
      if (!mounted ||
          generation != _staticBakeGeneration ||
          (_staticLatestKey ?? _staticKey) != key ||
          _staticPicture == null) {
        if (generation == _staticBakeGeneration) {
          _staticBakePending = false;
          _staticPendingBakeKey = null;
        }
        return;
      }
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final prevImage = _staticBackingImage;
      final prevKey = _staticBackingImageKey;
      final appended = _appendedTopStrokes(
        prevKey: prevKey,
        nextKey: key,
        prevScale: _staticBackingScale,
        nextScale: bakeScale,
        ignorePagedCull: true,
      );
      if (prevImage != null &&
          appended != null &&
          appended.strokes.isNotEmpty) {
        // O(k) incremental ink backing update: blit previous backing texture
        // and paint only the newly committed delta strokes on top (including
        // semi-transparent layers!).
        final isBookSource = controller.meta.isBook && !page.isNotePage;
        final isDarkSurface = isBookSource
            ? controller.readingTheme.isDark
            : controller.paperTone.isDark;
        final revealedTapeIds = controller.revealedTapeIds;
        canvas.drawImage(prevImage, Offset.zero, Paint());
        canvas.save();
        canvas.translate(margins.left * bakeScale, margins.top * bakeScale);
        canvas.scale(bakeScale, bakeScale);
        for (final stroke in appended.strokes) {
          paintStroke(
            canvas,
            stroke,
            appended.layerOpacity,
            controller.meta.brushes,
            darkSurface: isDarkSurface,
            tapeRevealed:
                stroke.brush == BrushKind.tape &&
                revealedTapeIds.contains(stroke.id),
          );
        }
        canvas.restore();
      } else {
        canvas.translate(margins.left * bakeScale, margins.top * bakeScale);
        canvas.scale(bakeScale, bakeScale);
        canvas.drawPicture(_staticPicture!);
        if (_staticDeltaStrokes.isNotEmpty) {
          final isBookSource = controller.meta.isBook && !page.isNotePage;
          final isDarkSurface = isBookSource
              ? controller.readingTheme.isDark
              : controller.paperTone.isDark;
          final revealedTapeIds = controller.revealedTapeIds;
          for (final stroke in _staticDeltaStrokes) {
            paintStroke(
              canvas,
              stroke,
              _staticDeltaOpacity,
              controller.meta.brushes,
              darkSurface: isDarkSurface,
              tapeRevealed:
                  stroke.brush == BrushKind.tape &&
                  revealedTapeIds.contains(stroke.id),
            );
          }
        }
      }
      final scaledPicture = recorder.endRecording();

      unawaited(() async {
        ui.Image? baked;
        try {
          baked = await scaledPicture.toImage(pixelW, pixelH);
        } catch (_) {
          baked = null;
        } finally {
          scaledPicture.dispose();
        }
        if (!mounted ||
            generation != _staticBakeGeneration ||
            (_staticLatestKey ?? _staticKey) != key) {
          baked?.dispose();
          return;
        }
        _staticBakePending = false;
        _staticPendingBakeKey = null;
        if (baked == null) return;
        final previous = _staticBackingImage;
        _staticBackingImage = baked;
        _staticBackingImageKey = key;
        _staticBackingScale = bakeScale;
        _retireStaticBackingImage(previous);
        _setState(() {});
      }());
    });
  }

  /// Bakes a razor-sharp native-DPI viewport-overscan GPU backing texture for:
  /// 1. Zoomed Paged/Book pages (`_zoom > 1.35`, e.g. `152%`..`800%`), AND
  /// 2. Dense Infinite Canvas boards (`_cachedElementCount >= 12`).
  ///
  /// Eliminates per-frame vector path replay, `BlendMode.multiply` FBO passes,
  /// and multi-layer overdraw during panning, zooming, and live drawing at any
  /// magnification.
  void _maybeBakeDetailBacking(
    _StaticSceneKey key,
    PageModel page,
    double screenScale,
    double dpr,
  ) {
    if (!mounted ||
        screenScale <= 0 ||
        !screenScale.isFinite ||
        _viewportSize.isEmpty) {
      return;
    }
    if (WidgetsBinding.instance is! WidgetsFlutterBinding) return;

    final liveWorld = Rect.fromLTWH(
      -_offset.dx / screenScale,
      -_offset.dy / screenScale,
      _viewportSize.width / screenScale,
      _viewportSize.height / screenScale,
    );
    final visibleRequired = _isInfinite
        ? liveWorld
        : liveWorld.intersect(page.expandedRect);
    if (visibleRequired.isEmpty ||
        visibleRequired.width < 1.0 ||
        visibleRequired.height < 1.0) {
      return;
    }

    final margin = math.max(liveWorld.width, liveWorld.height) * 0.35;
    var backingWorld = liveWorld.inflate(margin);
    if (!_isInfinite) {
      backingWorld = backingWorld.intersect(page.expandedRect);
    }
    // Never extend past the active culled picture rect so baked edges stay
    // 100% populated.
    final cullBounds = _isInfinite ? key.infiniteCullRect : key.pagedCullRect;
    if (cullBounds != null) {
      backingWorld = backingWorld.intersect(cullBounds);
    }
    if (backingWorld.isEmpty ||
        backingWorld.width < 1.0 ||
        backingWorld.height < 1.0) {
      return;
    }

    var bakeScale = screenScale * dpr;
    final maxDim = math.max(backingWorld.width, backingWorld.height);
    if (maxDim * bakeScale > 2048.0) {
      bakeScale = 2048.0 / maxDim;
    }
    if (!bakeScale.isFinite || bakeScale <= 0) return;

    final existingRect = _detailBackingWorldRect;
    final existingCovers =
        existingRect != null &&
        existingRect.left <= visibleRequired.left + 0.5 &&
        existingRect.top <= visibleRequired.top + 0.5 &&
        existingRect.right >= visibleRequired.right - 0.5 &&
        existingRect.bottom >= visibleRequired.bottom - 0.5;
    if (_detailBackingImage != null &&
        _sameSceneIgnoringCull(
          _detailBackingImageKey,
          key,
          ignorePagedCull: !_isInfinite,
          ignoreInfiniteCull: _isInfinite,
        ) &&
        existingCovers &&
        (_detailBackingScale - bakeScale).abs() <= bakeScale * 0.15) {
      return;
    }
    final pendingRect = _detailPendingBakeWorld;
    final pendingCovers =
        pendingRect != null &&
        pendingRect.left <= visibleRequired.left + 0.5 &&
        pendingRect.top <= visibleRequired.top + 0.5 &&
        pendingRect.right >= visibleRequired.right - 0.5 &&
        pendingRect.bottom >= visibleRequired.bottom - 0.5;
    if (_detailBakePending &&
        _detailPendingBakeKey == key &&
        pendingCovers) {
      return;
    }

    final prevImage = _detailBackingImage;
    final prevKey = _detailBackingImageKey;
    final prevWorld = _detailBackingWorldRect;
    final prevScale = _detailBackingScale;
    final canIncrementBlit =
        prevImage != null &&
        prevWorld != null &&
        existingCovers &&
        (prevScale - bakeScale).abs() <= bakeScale * 0.15 &&
        _appendedTopStrokes(
              prevKey: prevKey,
              nextKey: key,
              prevScale: prevScale,
              nextScale: prevScale,
              ignorePagedCull: !_isInfinite,
              ignoreInfiniteCull: _isInfinite,
            ) !=
            null;
    final targetWorld = canIncrementBlit ? prevWorld : backingWorld;
    final targetScale = canIncrementBlit ? prevScale : bakeScale;
    final pixelW = (targetWorld.width * targetScale).round().clamp(1, 2048);
    final pixelH = (targetWorld.height * targetScale).round().clamp(1, 2048);
    final generation = ++_detailBakeGeneration;
    _detailBakePending = true;
    _detailPendingBakeKey = key;
    _detailPendingBakeWorld = targetWorld;
    _detailBakeTimer?.cancel();
    final delayMs = canIncrementBlit ? 220 : 120;
    _detailBakeTimer = Timer(Duration(milliseconds: delayMs), () {
      _detailBakeTimer = null;
      if (!mounted ||
          generation != _detailBakeGeneration ||
          (_staticLatestKey ?? _staticKey) != key ||
          _staticPicture == null) {
        if (generation == _detailBakeGeneration) {
          _detailBakePending = false;
          _detailPendingBakeKey = null;
          _detailPendingBakeWorld = null;
        }
        return;
      }
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final curPrevImg = _detailBackingImage;
      final curPrevKey = _detailBackingImageKey;
      final curPrevWorld = _detailBackingWorldRect;
      final curPrevScale = _detailBackingScale;
      final appended =
          (curPrevImg != null &&
                  curPrevWorld == targetWorld &&
                  (curPrevScale - targetScale).abs() <= 1e-4)
              ? _appendedTopStrokes(
                  prevKey: curPrevKey,
                  nextKey: key,
                  prevScale: curPrevScale,
                  nextScale: targetScale,
                  ignorePagedCull: !_isInfinite,
                  ignoreInfiniteCull: _isInfinite,
                )
              : null;
      final isBookSource = controller.meta.isBook && !page.isNotePage;
      final isDarkSurface = isBookSource
          ? controller.readingTheme.isDark
          : controller.paperTone.isDark;
      final revealedTapeIds = controller.revealedTapeIds;
      if (curPrevImg != null &&
          appended != null &&
          appended.strokes.isNotEmpty) {
        canvas.drawImage(curPrevImg, Offset.zero, Paint());
        canvas.save();
        canvas.scale(targetScale, targetScale);
        canvas.translate(-targetWorld.left, -targetWorld.top);
        for (final stroke in appended.strokes) {
          paintStroke(
            canvas,
            stroke,
            appended.layerOpacity,
            controller.meta.brushes,
            darkSurface: isDarkSurface,
            tapeRevealed:
                stroke.brush == BrushKind.tape &&
                revealedTapeIds.contains(stroke.id),
          );
        }
        canvas.restore();
      } else {
        canvas.scale(targetScale, targetScale);
        canvas.translate(-targetWorld.left, -targetWorld.top);
        canvas.drawPicture(_staticPicture!);
        if (_staticDeltaStrokes.isNotEmpty) {
          for (final stroke in _staticDeltaStrokes) {
            paintStroke(
              canvas,
              stroke,
              _staticDeltaOpacity,
              controller.meta.brushes,
              darkSurface: isDarkSurface,
              tapeRevealed:
                  stroke.brush == BrushKind.tape &&
                  revealedTapeIds.contains(stroke.id),
            );
          }
        }
      }
      final scaledPicture = recorder.endRecording();
      unawaited(() async {
        ui.Image? baked;
        try {
          baked = await scaledPicture.toImage(pixelW, pixelH);
        } catch (_) {
          baked = null;
        } finally {
          scaledPicture.dispose();
        }
        if (!mounted ||
            generation != _detailBakeGeneration ||
            (_staticLatestKey ?? _staticKey) != key) {
          baked?.dispose();
          return;
        }
        _detailBakePending = false;
        _detailPendingBakeKey = null;
        _detailPendingBakeWorld = null;
        if (baked == null) return;
        final previous = _detailBackingImage;
        _detailBackingImage = baked;
        _detailBackingImageKey = key;
        _detailBackingWorldRect = targetWorld;
        _detailBackingScale = targetScale;
        _retireStaticBackingImage(previous);
        _setState(() {});
      }());
    });
  }

  /// Detects the continuous handwriting hot path: [nextKey] differs from
  /// [prevKey] ONLY by `1..64` newly appended [StrokeElement]s on the topmost
  /// visible layer (at ANY non-zero layer opacity, including semi-transparent
  /// layers!), enabling O(k) incremental overlay & GPU backing blits without
  /// ever disposing backing textures while writing continuously.
  ({List<StrokeElement> strokes, double layerOpacity})? _appendedTopStrokes({
    required _StaticSceneKey? prevKey,
    required _StaticSceneKey nextKey,
    required double prevScale,
    required double nextScale,
    bool ignorePagedCull = false,
    bool ignoreInfiniteCull = false,
    bool ignoreRasterTile = false,
  }) {
    if (prevKey == null) return null;
    if ((prevScale - nextScale).abs() > 1e-4) return null;
    if (prevKey.kind != nextKey.kind ||
        prevKey.readingTheme != nextKey.readingTheme ||
        prevKey.paperTone != nextKey.paperTone ||
        prevKey.hiddenElementId != nextKey.hiddenElementId ||
        prevKey.hiddenElementsVersion != nextKey.hiddenElementsVersion ||
        prevKey.revealedTapeVersion != nextKey.revealedTapeVersion ||
        prevKey.audioDimmedVersion != nextKey.audioDimmedVersion ||
        prevKey.infiniteHeaderTitle != nextKey.infiniteHeaderTitle ||
        (!ignoreInfiniteCull &&
            prevKey.infiniteCullRect != nextKey.infiniteCullRect) ||
        (!ignorePagedCull && prevKey.pagedCullRect != nextKey.pagedCullRect) ||
        !identical(prevKey.paper, nextKey.paper) ||
        !identical(prevKey.brushes, nextKey.brushes) ||
        !identical(prevKey.raster, nextKey.raster) ||
        (!ignoreRasterTile &&
            !identical(prevKey.rasterTile, nextKey.rasterTile)) ||
        !listEquals(prevKey.imageTokens, nextKey.imageTokens)) {
      return null;
    }
    final oldPage = prevKey.page;
    final newPage = nextKey.page;
    if (oldPage.id != newPage.id ||
        oldPage.width != newPage.width ||
        oldPage.height != newPage.height ||
        oldPage.margins != newPage.margins ||
        oldPage.background != newPage.background ||
        oldPage.layers.length != newPage.layers.length) {
      return null;
    }
    int? changedLayer;
    for (var i = 0; i < oldPage.layers.length; i++) {
      final a = oldPage.layers[i];
      final b = newPage.layers[i];
      if (identical(a, b)) continue;
      if (changedLayer != null) return null;
      if (a.id != b.id ||
          a.visible != b.visible ||
          !b.visible ||
          (a.opacity - b.opacity).abs() > 1e-4 ||
          b.opacity <= 0.01) {
        return null;
      }
      changedLayer = i;
    }
    if (changedLayer == null) return null;
    for (var i = changedLayer + 1; i < newPage.layers.length; i++) {
      final above = newPage.layers[i];
      if (above.visible && above.elements.isNotEmpty) return null;
    }
    final oldElems = oldPage.layers[changedLayer].elements;
    final newElems = newPage.layers[changedLayer].elements;
    final deltaCount = newElems.length - oldElems.length;
    if (deltaCount < 1 || deltaCount > 64) return null;
    for (var i = 0; i < oldElems.length; i++) {
      if (!identical(oldElems[i], newElems[i])) return null;
    }
    final added = <StrokeElement>[];
    for (var i = oldElems.length; i < newElems.length; i++) {
      final el = newElems[i];
      if (el is! StrokeElement) return null;
      added.add(el);
    }
    return (
      strokes: added,
      layerOpacity: newPage.layers[changedLayer].opacity,
    );
  }

  void _resetWheelState() {
    _wheelPageAccumulator = 0;
    _lastWheelTurn = null;
    _trackpadScale = 1.0;
  }

  void _resetHandGesture() {
    _cancelHandLongPress();
    _handLongPressTriggered = false;
    _handPointer = -1;
    _handDownLocal = null;
    _handMovedEnough = false;
    _panLast = null;
  }

  void _cancelQuickShapeTimer() {
    _quickShapeTimer?.cancel();
    _quickShapeTimer = null;
  }

  void _cancelHandLongPress() {
    _handLongPressTimer?.cancel();
    _handLongPressTimer = null;
  }

  void _scheduleQuickShapeTimer() {
    _cancelQuickShapeTimer();
    if (!controller.brushState.quickShape) return;
    if (_rulerStrokeEdgeSign != 0) return;
    _quickShapeTimer = Timer(const Duration(milliseconds: 420), _trySnapQuickShape);
  }

  void _trySnapQuickShape() {
    _quickShapeTimer = null;
    if (!mounted || !_drawing || _rulerStrokeEdgeSign != 0 || _points.length < 4) {
      return;
    }
    final match = recognizeQuickShapeMatch(
      _points,
      lineOnly: _drawingHighlighter,
    );
    if (match == null || match.points.length < 2) return;
    _quickShapeMatch = match;
    _snappedShapePoints = match.points;
    _notifyLiveInk();
    unawaited(HapticFeedback.selectionClick());
    _showFeedbackBadge(context.l10n.quickShapeSnapped);
  }

  void _onHandLongPress(Offset localPosition) {
    _handLongPressTimer = null;
    if (!mounted || controller.isDisposed) return;
    if (controller.tool != EditorTool.hand ||
        !controller.readerMode ||
        !controller.meta.isBook ||
        _handMovedEnough ||
        _viewGesture ||
        _swiping) {
      return;
    }
    _handLongPressTriggered = true;
    _swipePending = false;
    if (_panning) _setState(() => _panning = false);
    final pagePoint = _toPage(localPosition);
    if (controller.currentTextLines.isNotEmpty) {
      if (controller.selectWordAt(pagePoint)) {
        unawaited(HapticFeedback.selectionClick());
        _promoteHandPointerToSelectionDrag(pagePoint);
      }
      return;
    }
    unawaited(_loadAndSelectWordAt(pagePoint));
  }

  void _promoteHandPointerToSelectionDrag(Offset pagePoint) {
    final pointer = _handPointer;
    if (pointer == -1) return;
    _swipePending = false;
    _swiping = false;
    _handLongPressTriggered = false;
    _handPointer = -1;
    if (_panning) _setState(() => _panning = false);
    _toolPointer = pointer;
    _toolKind = PointerDeviceKind.touch;
    _activePointerTool = EditorTool.textSelect;
    _textSelecting = true;
    _textHandleIndex = 1;
    _textSelectCreatedSelection = false;
    _textSelectStart = pagePoint;
    _textSelectMoved = true;
    _textHandleGrabOffset = Offset.zero;
    controller.beginSelectionHandleDrag(isStart: false);
  }

  Future<void> _loadAndSelectWordAt(Offset pagePoint) async {
    final expectedController = controller;
    final expectedPageId = expectedController.page?.id;
    final expectedPointer = _handPointer;
    await expectedController.loadCurrentPageReaderData();
    if (!mounted ||
        !identical(controller, expectedController) ||
        expectedController.isDisposed ||
        expectedController.page?.id != expectedPageId ||
        _handPointer != expectedPointer) {
      return;
    }
    if (expectedController.tool != EditorTool.hand ||
        !expectedController.readerMode) {
      return;
    }
    if (expectedController.selectWordAt(pagePoint)) {
      unawaited(HapticFeedback.selectionClick());
      _promoteHandPointerToSelectionDrag(pagePoint);
    }
  }

  void _clearShapeGesture() {
    _shaping = false;
    _shapeStart = null;
    _shapeKind = null;
    _shapePreview = const [];
    _shapePage = null;
    _shapeMinimumExtent = 2.0;
  }

  double _shapeMinExtentForScale(double scale) =>
      math.max(2.0, 4.0 / math.max(scale, 0.001));

  bool _isAdditiveSelectionPressed() {
    final keyboard = HardwareKeyboard.instance;
    return controller.additiveSelection ||
        keyboard.isShiftPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed;
  }

  void _fitInfiniteContent(Size viewport, PageModel page) {
    final content = infiniteContentBounds(
      page,
      padding: 48,
    );
    final availableWidth = math.max(1.0, viewport.width - 96);
    final availableHeight = math.max(1.0, viewport.height - 96);
    final fitted = math
        .min(
          availableWidth / math.max(1.0, content.width),
          availableHeight / math.max(1.0, content.height),
        )
        .clamp(kInfiniteMinZoom, kInfiniteMaxZoom)
        .toDouble();
    _zoom = fitted;
    _lastScale = fitted;
    _offset = viewport.center(Offset.zero) - content.center * fitted;
    _offset = _clampInfiniteOffset(_offset, fitted);
  }

  Offset _clampInfiniteOffset(Offset candidate, double scale) {
    if (!_isInfinite || scale <= 0 || _viewportSize.isEmpty) return candidate;
    final page = controller.page;
    if (page != null) _syncCachedPageMetrics(page);
    final bounds = _cachedEffectiveInfiniteBounds;
    final viewWidth = _viewportSize.width / scale;
    final viewHeight = _viewportSize.height / scale;
    // Keep a gentle 32px top-left workbench breathing margin so the OneNote
    // sheet origin corner (0, 0) stays clearly visible without drifting into
    // unbounded negative void.
    final marginWorld = kInfiniteOriginScreen.dx / scale;
    final minLeft = bounds.left - marginWorld;
    final minTop = bounds.top - marginWorld;
    final left = _clampInfiniteAxis(
      -candidate.dx / scale,
      minLeft,
      bounds.right,
      viewWidth,
    );
    final top = _clampInfiniteAxis(
      -candidate.dy / scale,
      minTop,
      bounds.bottom,
      viewHeight,
    );
    return Offset(-left * scale, -top * scale);
  }

  double _clampInfiniteAxis(double worldStart, double min, double max, double viewSize) {
    if (viewSize >= max - min) return (min + max - viewSize) / 2;
    return worldStart.clamp(min, max - viewSize).toDouble();
  }

  Offset _centeredPageOrigin(Size viewport, Size expandedSize, double scale) {
    final topLeft = pagedCenteredOffset(viewport, expandedSize, scale);
    return Offset(
      topLeft.dx + _pageMargins.left * scale,
      topLeft.dy + _pageMargins.top * scale,
    );
  }

  Offset _clampPagedOffset(Offset offset, Size viewport, Size pageSize, double scale) {
    final pageWidth = pageSize.width * scale;
    final pageHeight = pageSize.height * scale;
    final viewCenter = viewport.center(Offset.zero);
    final leftShift = _pageMargins.left * scale;
    final topShift = _pageMargins.top * scale;
    double dx;
    double dy;
    final overflowX = pageWidth - viewport.width;
    if (overflowX <= 0) {
      dx = (viewport.width - pageWidth) / 2 + leftShift;
    } else {
      // Ramp overscroll slack smoothly from 0 at pageWidth == viewport.width
      // up to viewCenter.dx so crossing viewport width during mid-zoom never
      // jumps horizontally, while zoomed views still allow centering edge hits.
      final slackX = math.min(viewCenter.dx, overflowX);
      dx = offset.dx
          .clamp(
            viewport.width - pageWidth - slackX + leftShift,
            slackX + leftShift,
          )
          .toDouble();
    }
    final overflowY = pageHeight - viewport.height;
    if (overflowY <= 0) {
      dy = (viewport.height - pageHeight) / 2 + topShift;
    } else {
      final slackY = math.min(viewCenter.dy, overflowY);
      dy = offset.dy
          .clamp(
            viewport.height - pageHeight - slackY + topShift,
            slackY + topShift,
          )
          .toDouble();
    }
    return Offset(dx, dy);
  }

  void _scheduleZoomPublish() {
    final notifier = widget.zoomNotifier;
    if (notifier == null) return;
    if ((notifier.value - _zoom).abs() < 0.000001) return;
    if (_zoomPublishScheduled) return;
    _zoomPublishScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _zoomPublishScheduled = false;
      if (!mounted) return;
      widget.zoomNotifier?.value = _zoom;
    });
  }

  void _syncLiveInkFields() {
    final activePoints = _shaping
        ? _shapePreview
        : (_snappedShapePoints ?? _points);
    _liveInk.points = activePoints;
    _liveInk.pressures = (_shaping || _snappedShapePoints != null)
        ? List<double>.filled(activePoints.length, 1.0)
        : _pressures;
    _liveInk.liveTip =
        (_drawing && !_shaping && _snappedShapePoints == null)
            ? _liveRawTip
            : null;
    _liveInk.color = _drawingColor;
    _liveInk.width = _drawingWidth;
    _liveInk.highlighter = _shaping ? false : _drawingHighlighter;
    _liveInk.brush = (_shaping || _snappedShapePoints != null)
        ? (() {
            final b = _shaping ? controller.brushState.penBrush : _drawingBrush;
            return (b == BrushKind.dashed || b == BrushKind.tape)
                ? b
                : BrushKind.ballpoint;
          })()
        : (_drawingHighlighter ? BrushKind.ballpoint : _drawingBrush);
    _liveInk.lasso = _lasso;
    _liveInk.eraserCursor = _eraserCursor;
    _liveInk.eraserRadius = controller.eraserRadius;
    _liveInk.hoverCursor = _hoverCursor;
    final hoverStylusTool = controller.stylusTool;
    _liveInk.hoverRadius = _hoverEraser
        ? controller.eraserRadius
        : math.max(
            2.0,
            (hoverStylusTool == EditorTool.highlighter
                    ? controller.highlighterWidth
                    : controller.penWidth) *
                0.55,
          );
    _liveInk.hoverColor = _hoverEraser
        ? const Color(0x9957534E)
        : (hoverStylusTool == EditorTool.highlighter
              ? controller.highlighterColor.withValues(alpha: 0.7)
              : controller.penColor.withValues(alpha: 0.85));
    _liveInk.zoomWindowBox =
        (!_isInfinite &&
                _interactionPolicy.allowsInkMutation &&
                controller.brushState.zoomWindowOpen)
            ? controller.brushState.zoomWindowBox
            : null;
    _liveInk.rulerState =
        (_interactionPolicy.allowsInkMutation &&
                !controller.readOnly &&
                controller.brushState.rulerOpen)
            ? controller.brushState.rulerState
            : null;
    _liveInk.laserTrail = List.of(_laserTrail);
    _liveInk.laserNowMs = DateTime.now().millisecondsSinceEpoch;
  }

  void _ensureLaserTicker() {
    _laserTicker ??= createTicker(_onLaserTick);
    if (!_laserTicker!.isActive) {
      _laserTicker!.start();
    }
  }

  void _onLaserTick(Duration _) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _laserTrail.removeWhere(
      (p) => now - p.timeMs > CanvasViewState._kLaserFadeMs,
    );
    if (_laserTrail.isEmpty && !_laserDrawing) {
      _laserTicker?.stop();
    }
    _notifyLiveInk();
  }

  void _clearLaserTrail() {
    final had = _laserTrail.isNotEmpty || _laserDrawing;
    _laserDrawing = false;
    _laserTrail.clear();
    _laserTicker?.stop();
    if (had) _notifyLiveInk();
  }

  void _notifyLiveInk() {
    _syncLiveInkFields();
    _liveInk.bump();
  }

  Map<String, ui.Image> _resolveImages(PageModel page) =>
      _pageImages.resolve(controller.assetCache, page);

  List<ReaderSearchHighlight> _searchHighlightsFor(PageModel page) =>
      collectSearchHighlights(
        controller.bookSearchResult,
        sourceIndex: controller.currentSourceIndex,
        activeMatchIndex: controller.activeSearchMatchIndex,
      );
}
