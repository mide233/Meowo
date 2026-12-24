part of 'canvas_view.dart';

extension _CanvasViewOverlays on CanvasViewState {
  Widget _buildCanvas(BuildContext context) {
    final page = controller.page;
    if (page == null) return const SizedBox.expand();
    if (_fittedPageId != null && _fittedPageId != page.id) {
      _resetViewForNewPage(keepZoom: controller.readerMode);
    }
    if (controller.tool != EditorTool.textSelect && _textSelecting) {
      _resetTextSelectionGesture();
      _toolPointer = null;
      _toolKind = null;
    }
    if (controller.tool != EditorTool.shape && _shaping) {
      _clearShapeGesture();
      _toolPointer = null;
      _toolKind = null;
    }
    if (controller.tool != EditorTool.laser &&
        (_laserDrawing || _laserTrail.isNotEmpty)) {
      _clearLaserTrail();
      _toolPointer = null;
      _toolKind = null;
    }
    if (_shaping && !identical(_shapePage, controller.page)) {
      _clearShapeGesture();
      _toolPointer = null;
      _toolKind = null;
    }
    final document = controller.meta;
    final pageSize = page.expandedSize;
    final pageMargins = page.margins;
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = Size(constraints.maxWidth, constraints.maxHeight);
        final previousViewport = _viewportSize;
        final previousPageSize = _pageSize;
        final previousMargins = _pageMargins;
        final previousOffset = _offset;
        final previousLastScale = _lastScale;
        final hadValidViewport = !previousViewport.isEmpty;
        final viewportChanged = previousViewport != viewport;
        final pageSizeChanged =
            previousPageSize != pageSize || previousMargins != pageMargins;
        _viewportSize = viewport;
        _pageSize = pageSize;
        _pageMargins = pageMargins;
        if (_isInfinite) {
          _fitScale = 1.0;
          if (_needsFit || _fittedPageId != page.id) {
            _zoom = 1.0;
            _lastScale = 1.0;
            if (hasInfiniteContent(
              page,
              hiddenIds: controller.hiddenMindmapElementIds,
            )) {
              _fitInfiniteContent(viewport, page);
            } else {
              _offset = _clampInfiniteOffset(kInfiniteOriginScreen, 1);
            }
            _needsFit = false;
            _fittedPageId = page.id;
          } else if (hadValidViewport && viewportChanged && previousLastScale > 0) {
            final centerWorld =
                (previousViewport.center(Offset.zero) - previousOffset) / previousLastScale;
            final nextScale = _zoom.clamp(kInfiniteMinZoom, kInfiniteMaxZoom).toDouble();
            _offset = viewport.center(Offset.zero) - centerWorld * nextScale;
            if (_isPresenting) {
              final pres = widget.presentation!;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && widget.presentation == pres) {
                  focusWorldRect(pres.currentCameraTarget);
                }
              });
            }
          }
          _lastScale = _zoom.clamp(kInfiniteMinZoom, kInfiniteMaxZoom).toDouble();
          _zoom = _lastScale;
          _offset = _clampInfiniteOffset(_offset, _lastScale);
        } else {
          _fitScale = pagedFitScale(viewport, pageSize);
          if (_needsFit || _fittedPageId != page.id) {
            if (controller.readerMode && _zoom > 1.01) {
              _zoom = _zoom.clamp(kPagedMinZoom, kPagedMaxZoom).toDouble();
              final nextScale = _fitScale * _zoom;
              _offset = _clampPagedOffset(
                _centeredPageOrigin(viewport, pageSize, nextScale),
                viewport,
                pageSize,
                nextScale,
              );
            } else {
              _zoom = 1.0;
              _offset = _centeredPageOrigin(viewport, pageSize, _fitScale);
            }
            _needsFit = false;
            _fittedPageId = page.id;
          } else if (hadValidViewport &&
              (viewportChanged || pageSizeChanged) &&
              previousLastScale > 0) {
            if (_zoom <= 1.01) {
              _zoom = 1.0;
              _offset = _centeredPageOrigin(viewport, pageSize, _fitScale);
            } else {
              final nextScale = _fitScale * _zoom;
              final centerPage =
                  (previousViewport.center(Offset.zero) - previousOffset) / previousLastScale;
              final nextOffset = viewport.center(Offset.zero) - centerPage * nextScale;
              _offset = _clampPagedOffset(nextOffset, viewport, pageSize, nextScale);
            }
          }
          _lastScale = _fitScale * _zoom;
        }
        _scheduleZoomPublish();

        if (!_isInfinite &&
            document.isBook &&
            !page.isNotePage &&
            _lastScale > 0 &&
            !viewport.isEmpty) {
          final dpr = MediaQuery.devicePixelRatioOf(context);
          final effectiveScale = _lastScale * dpr;
          final topLeft = _toPage(Offset.zero);
          final bottomRight = _toPage(Offset(viewport.width, viewport.height));
          controller.requestZoomTile(
            page,
            Rect.fromLTRB(topLeft.dx, topLeft.dy, bottomRight.dx, bottomRight.dy),
            effectiveScale,
          );
        }
        final images = _resolveImages(page);
        final raster = controller.currentRaster;
        final rasterTile = controller.currentZoomTile;
        final picture = _pictureFor(
          document.kind,
          document.paper,
          document.brushes,
          page,
          images,
          raster,
          rasterTile,
        );
        if (!_isInfinite &&
            _zoom <= 1.35 &&
            _staticKey != null &&
            !_zoomAnimController.isAnimating &&
            !_panning &&
            !_viewGesture) {
          final hasComplexStaticContent =
              page.background != PageBackground.blank ||
              (page.body?.markdown.trim().isNotEmpty ?? false) ||
              page.layers.any((l) => l.visible && l.elements.isNotEmpty) ||
              raster != null;
          if (hasComplexStaticContent) {
            _maybeBakeStaticBacking(
              picture,
              _staticKey!,
              page,
              _lastScale,
              MediaQuery.devicePixelRatioOf(context),
            );
          }
        }

        final cursor = _isPresenting
            ? SystemMouseCursors.grab
            : switch (controller.tool) {
                EditorTool.hand => SystemMouseCursors.grab,
                EditorTool.select => SystemMouseCursors.basic,
                EditorTool.textSelect => SystemMouseCursors.text,
                EditorTool.pen ||
                EditorTool.highlighter ||
                EditorTool.eraser ||
                EditorTool.shape ||
                EditorTool.laser => SystemMouseCursors.precise,
              };
        final searchHighlights = _searchHighlightsFor(page);
        final halo = controller.regionFocusHalo;
        final Rect? regionFocusRect =
            (!_isInfinite && halo != null && halo.pageIndex == controller.pageIndex)
                ? Rect.fromLTRB(
                    halo.normalizedRect.left * page.width,
                    halo.normalizedRect.top * page.height,
                    halo.normalizedRect.right * page.width,
                    halo.normalizedRect.bottom * page.height,
                  )
                : null;
        final textSelectionQuads = controller.selectedTextQuads;
        final textSelectionStart = controller.selectionStart;
        final textSelectionEnd = controller.selectionEnd;
        final bookLinks = controller.currentBookLinks;
        _syncLiveInkFields();
        final isDarkSurface =
            (controller.meta.isBook && !page.isNotePage)
                ? controller.readingTheme.isDark
                : controller.paperTone.isDark;
        ui.Image? usableBacking;
        List<StrokeElement> backingDeltaStrokes = const [];
        if (!_isInfinite &&
            _zoom <= 1.35 &&
            _staticBackingImage != null &&
            _staticKey != null) {
          if (_staticBackingImageKey == _staticKey) {
            usableBacking = _staticBackingImage;
          } else {
            final delta = _appendedTopStrokes(
              prevKey: _staticBackingImageKey,
              nextKey: _staticKey!,
              prevScale: _staticBackingScale,
              nextScale: _staticBackingScale,
            );
            if (delta != null) {
              usableBacking = _staticBackingImage;
              backingDeltaStrokes = delta;
            }
          }
        }
        final activeDeltaStrokes = _isInfinite
            ? _infiniteDeltaStrokes
            : backingDeltaStrokes;
        final revealedTapeSnapshot = activeDeltaStrokes.isEmpty
            ? const <String>{}
            : Set<String>.of(controller.revealedTapeIds);
        if (_isInfinite) _syncCachedPageMetrics(page);
        final infiniteBounds = _cachedEffectiveInfiniteBounds;
        return SizedBox(
          width: viewport.width,
          height: viewport.height,
          child: ClipRect(
            child: Stack(
              children: [
                Positioned.fill(
                  child: AnimatedBuilder(
                    animation: _pageTurnAnimController,
                    builder: (context, child) {
                      final t = MeowoMotion.standard.transform(
                        _pageTurnAnimController.value,
                      );
                      final dx = _pageTurnAnimController.isCompleted
                          ? 0.0
                          : (1.0 - t) * 28.0 * _pageTurnDirection;
                      return Transform.translate(
                        offset: Offset(dx, 0),
                        child: child,
                      );
                    },
                    child: MouseRegion(
                    cursor: cursor,
                    onExit: (_) {
                      if (_hoverCursor != null) {
                        _hoverCursor = null;
                        _notifyLiveInk();
                      }
                    },
                    child: Semantics(
                      container: true,
                      label: context.l10n.canvasLabel,
                      child: Listener(
                        behavior: HitTestBehavior.opaque,
                        onPointerHover: _onPointerHover,
                        onPointerSignal: _onPointerSignal,
                        onPointerPanZoomStart: _onPointerPanZoomStart,
                        onPointerPanZoomUpdate: _onPointerPanZoomUpdate,
                        onPointerDown: _onDown,
                        onPointerMove: _onMove,
                        onPointerUp: _onUp,
                        onPointerCancel: (event) => _cancelPointer(event.pointer),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            RepaintBoundary(
                              child: CustomPaint(
                                size: viewport,
                                painter: _CanvasStaticPainter(
                                  page: page,
                                  isInfinite: _isInfinite,
                                  offset: _offset,
                                  scale: _lastScale,
                                  staticPicture: picture,
                                  paperTone: controller.paperTone,
                                  staticBackingImage: usableBacking,
                                  staticBackingDeltaStrokes: activeDeltaStrokes,
                                  brushes: document.brushes,
                                  darkSurface: isDarkSurface,
                                  revealedTapeIds: revealedTapeSnapshot,
                                  originMinX: infiniteBounds.left,
                                  originMinY: infiniteBounds.top,
                                ),
                              ),
                            ),
                            RepaintBoundary(
                              child: CustomPaint(
                                key: const ValueKey('meowo-canvas'),
                                size: viewport,
                                painter: _CanvasPainter(
                                  liveInk: _liveInk,
                                  page: page,
                                  isInfinite: _isInfinite,
                                  offset: _offset,
                                  scale: _lastScale,
                                  swipeDx: 0,
                                  selectionBounds: controller.isInlineEditing
                                      ? null
                                      : controller.selectionBounds,
                                  accentColor:
                                      Theme.of(context).colorScheme.primary,
                                  showRotateHandle:
                                      !controller.readOnly &&
                                      !controller.isInlineEditing &&
                                      controller.hasSelection,
                                  showTextReflowHandles:
                                      !controller.readOnly &&
                                      !controller.isInlineEditing &&
                                      controller.singleSelectedElement
                                          is TextElement &&
                                      normalizeElementRotation(
                                            (controller.singleSelectedElement!
                                                    as TextElement)
                                                .rotation,
                                          ) <
                                          1e-3,
                                  rotateLiveDegrees: _rotateLiveDegrees,
                                  snapGuides: _snapGuides,
                                  lassoRectangle: controller.lassoRectangle,
                                  brushes: document.brushes,
                                  textSelectionQuads: textSelectionQuads,
                                  textSelectionStart: textSelectionStart,
                                  textSelectionEnd: textSelectionEnd,
                                  searchHighlights: searchHighlights,
                                  regionFocusRect: regionFocusRect,
                                  bookLinks: bookLinks,
                                  showLinkOverlays:
                                      controller.meta.isBook &&
                                      controller.readerMode,
                                  darkSurface: isDarkSurface,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                ),
                if (widget.presentation != null && _isInfinite)
                  Positioned.fill(
                    child: ListenableBuilder(
                      listenable: widget.presentation!,
                      builder: (context, _) => MindmapSpotlightVeilLayer(
                        page: page,
                        presentation: widget.presentation!,
                        canvasOffset: _offset,
                        scale: _lastScale,
                        viewport: viewport,
                        darkSurface: controller.paperTone.isDark,
                      ),
                    ),
                  ),
                if (_interactionPolicy.allowsInkMutation &&
                    !controller.isInlineEditing &&
                    _isInfinite &&
                    controller.pageHasMindmapConnectors &&
                    _lasso.isEmpty &&
                    _toolPointer == null)
                  Positioned.fill(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _drawingNotifier,
                      builder: (context, drawing, _) {
                        if (drawing) return const SizedBox.shrink();
                        return Stack(
                          fit: StackFit.expand,
                          children: _buildMindmapFoldPills(
                            context,
                            page: page,
                            viewport: viewport,
                          ),
                        );
                      },
                    ),
                  ),
                if (_interactionPolicy.allowsInkMutation &&
                    !controller.readOnly &&
                    !controller.isInlineEditing &&
                    controller.hasSelection &&
                    controller.selectionBounds != null &&
                    _lasso.isEmpty &&
                    _toolPointer == null)
                  Positioned.fill(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _drawingNotifier,
                      builder: (context, drawing, _) {
                        if (drawing) return const SizedBox.shrink();
                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            _buildSelectionFloatingPill(
                              context,
                              bounds: controller.selectionBounds!,
                              viewport: viewport,
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                if (_interactionPolicy.allowsInkMutation &&
                    !controller.readOnly &&
                    controller.inlineEditingElementId != null &&
                    page.elementById(controller.inlineEditingElementId!)
                        is TextElement)
                  InlineCanvasTextOverlay(
                    controller: controller,
                    element:
                        page.elementById(controller.inlineEditingElementId!)!
                            as TextElement,
                    canvasOffset: _offset,
                    scale: _lastScale,
                    viewport: viewport,
                  ),
                if (_interactionPolicy.allowsCanvasOverlays &&
                    (controller.pageHasTapeStrokes ||
                        (_isInfinite && controller.hasFoldedMindmapBranches)) &&
                    !controller.isInlineEditing)
                  Positioned(
                    top: 12,
                    right: 12,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: math.max(120.0, viewport.width - 24.0),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          if (controller.pageHasTapeStrokes)
                            ActionChip(
                              key: const ValueKey('canvas-tape-toggle-pill'),
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              avatar: Icon(
                                controller.allPageTapeRevealed
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                                size: 16,
                              ),
                              label: Text(
                                controller.allPageTapeRevealed
                                    ? context.l10n.tapeCoverAll
                                    : context.l10n.tapeRevealAll,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              onPressed: () {
                                unawaited(HapticFeedback.selectionClick());
                                controller.toggleAllTapeVisibility();
                              },
                            ),
                          if (_isInfinite &&
                              controller.hasFoldedMindmapBranches) ...[
                            if (controller.pageHasTapeStrokes)
                              const SizedBox(height: 6),
                            ActionChip(
                              key: const ValueKey('canvas-mindmap-expand-all'),
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              avatar: const Icon(
                                Icons.unfold_more_rounded,
                                size: 16,
                              ),
                              label: Text(
                                context.l10n.mindmapExpandAll,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              onPressed: () {
                                unawaited(HapticFeedback.selectionClick());
                                controller.expandAllMindmapBranches();
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                if (_interactionPolicy.allowsCanvasOverlays &&
                    _isInfinite &&
                    _minimapVisible &&
                    !controller.isInlineEditing &&
                    hasInfiniteContent(
                      page,
                      hiddenIds: controller.hiddenMindmapElementIds,
                    ))
                  Positioned(
                    right: 12,
                    bottom: widget.minimapBottomInset,
                    child: SpatialMinimap(
                      page: page,
                      hiddenIds: controller.hiddenMindmapElementIds,
                      visibleWorldRect: (_lastScale > 0 && !_viewportSize.isEmpty)
                          ? Rect.fromLTWH(
                              -_offset.dx / _lastScale,
                              -_offset.dy / _lastScale,
                              _viewportSize.width / _lastScale,
                              _viewportSize.height / _lastScale,
                            )
                          : Rect.zero,
                      darkSurface: controller.paperTone.isDark,
                      onJumpToWorldPoint: (pt) => centerOnWorldPoint(pt),
                      onClose: () {
                        _setState(() => _minimapVisible = false);
                        widget.onMinimapVisibilityChanged?.call(false);
                      },
                    ),
                  ),
                Positioned(
                  top: 12,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: ValueListenableBuilder<String?>(
                      valueListenable: _feedbackBadge,
                      builder: (context, label, _) {
                        final scheme = Theme.of(context).colorScheme;
                        final reduced = MeowoMotion.reduce(context);
                        return AnimatedSwitcher(
                          duration: reduced
                              ? MeowoMotion.exitFast
                              : MeowoMotion.enterFast,
                          reverseDuration: MeowoMotion.exitFast,
                          switchInCurve: MeowoMotion.standard,
                          switchOutCurve: MeowoMotion.exit,
                          transitionBuilder: (child, anim) {
                            if (reduced) {
                              return FadeTransition(opacity: anim, child: child);
                            }
                            return FadeTransition(
                              opacity: anim,
                              child: ScaleTransition(
                                scale: Tween<double>(
                                  begin: 0.94,
                                  end: 1.0,
                                ).animate(anim),
                                child: SlideTransition(
                                  position: Tween<Offset>(
                                    begin: const Offset(0, -0.18),
                                    end: Offset.zero,
                                  ).animate(anim),
                                  child: child,
                                ),
                              ),
                            );
                          },
                          child: label == null
                              ? const SizedBox.shrink()
                              : Center(
                                  key: ValueKey('canvas-feedback-$label'),
                                  child: Container(
                                    key: const ValueKey('canvas-feedback-badge'),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: scheme.inverseSurface
                                          .withValues(alpha: 0.90),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      label,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: scheme.onInverseSurface,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  int _syncSetVersion(
    Set<String> current,
    Set<String> cached,
    int version,
    void Function(Set<String> next, int nextVersion) commit,
  ) {
    if (identical(current, cached)) return version;
    if (current.length == cached.length &&
        (current.isEmpty || setEquals(current, cached))) {
      return version;
    }
    final nextVersion = version + 1;
    commit(
      current.isEmpty ? const <String>{} : Set<String>.unmodifiable(current),
      nextVersion,
    );
    return nextVersion;
  }

  ui.Picture _pictureFor(
    DocumentKind kind,
    PaperSpec paper,
    BrushSettings brushes,
    PageModel page,
    Map<String, ui.Image> images,
    BookRasterPage? raster,
    BookRasterTile? rasterTile,
  ) {
    final imageTokens = images.isEmpty
        ? const <String>[]
        : (<String>[
            for (final entry in images.entries)
              '${entry.key}:${identityHashCode(entry.value)}',
          ]..sort());
    final hiddenElementId =
        (!controller.readOnly && !controller.readerMode)
            ? controller.inlineEditingElementId
            : null;
    final hiddenMindmapIds = controller.hiddenMindmapElementIds;
    final hiddenMindmapVersion = _syncSetVersion(
      hiddenMindmapIds,
      _lastHiddenMindmapIds,
      _hiddenMindmapVersion,
      (next, ver) {
        _lastHiddenMindmapIds = next;
        _hiddenMindmapVersion = ver;
      },
    );
    final revealedTapeIds = controller.revealedTapeIds;
    final revealedTapeVersion = _syncSetVersion(
      revealedTapeIds,
      _lastRevealedTapeIds,
      _revealedTapeVersion,
      (next, ver) {
        _lastRevealedTapeIds = next;
        _revealedTapeVersion = ver;
      },
    );
    final audioDimmedIds = controller.audioDimmedElementIds;
    final audioDimmedVersion = _syncSetVersion(
      audioDimmedIds,
      _lastAudioDimmedIds,
      _audioDimmedVersion,
      (next, ver) {
        _lastAudioDimmedIds = next;
        _audioDimmedVersion = ver;
      },
    );
    // 120Hz viewport-culled static picture on mega Infinite Boards (>48 items)
    // and zoomed paged/book pages (>1.35× with >48 items): records a generous
    // padded chunk around the visible world so panning stays 120Hz with zero
    // pop-in while skipping offscreen strokes and cards.
    Rect? infiniteCullWorld;
    Rect? pagedCullWorld;
    _syncCachedPageMetrics(page);
    if (_isInfinite && _lastScale > 0 && !_viewportSize.isEmpty) {
      _cachedPagedCullWorld = null;
      _cachedPagedCullPageId = null;
      if (_cachedElementCount > 16) {
        final liveWorld = Rect.fromLTWH(
          -_offset.dx / _lastScale,
          -_offset.dy / _lastScale,
          _viewportSize.width / _lastScale,
          _viewportSize.height / _lastScale,
        );
        final cached = _cachedInfiniteCullWorld;
        if (cached != null &&
            cached.contains(liveWorld.topLeft) &&
            cached.contains(liveWorld.bottomRight) &&
            cached.width <= liveWorld.width * 5.0 &&
            cached.height <= liveWorld.height * 5.0) {
          infiniteCullWorld = cached;
        } else {
          final margin = math.max(liveWorld.width, liveWorld.height) * 0.85;
          infiniteCullWorld = liveWorld.inflate(margin);
          _cachedInfiniteCullWorld = infiniteCullWorld;
        }
      } else {
        _cachedInfiniteCullWorld = null;
      }
    } else if (!_isInfinite &&
        _zoom > 1.35 &&
        _lastScale > 0 &&
        !_viewportSize.isEmpty) {
      _cachedInfiniteCullWorld = null;
      if (_cachedElementCount > 48) {
        final liveWorld = Rect.fromLTWH(
          -_offset.dx / _lastScale,
          -_offset.dy / _lastScale,
          _viewportSize.width / _lastScale,
          _viewportSize.height / _lastScale,
        );
        final cached =
            _cachedPagedCullPageId == page.id ? _cachedPagedCullWorld : null;
        if (cached != null &&
            cached.contains(liveWorld.topLeft) &&
            cached.contains(liveWorld.bottomRight) &&
            cached.width <= liveWorld.width * 4.0 &&
            cached.height <= liveWorld.height * 4.0) {
          pagedCullWorld = cached;
        } else {
          final margin = math.max(liveWorld.width, liveWorld.height) * 0.85;
          pagedCullWorld = liveWorld.inflate(margin);
          _cachedPagedCullWorld = pagedCullWorld;
          _cachedPagedCullPageId = page.id;
        }
      } else {
        _cachedPagedCullWorld = null;
        _cachedPagedCullPageId = null;
      }
    } else {
      _cachedInfiniteCullWorld = null;
      _cachedPagedCullWorld = null;
      _cachedPagedCullPageId = null;
    }
    final infiniteHeaderTitle = _isInfinite
        ? (page.title.trim().isNotEmpty
            ? page.title.trim()
            : context.l10n.infiniteSheetDefaultName(controller.pageIndex + 1))
        : '';
    final key = _StaticSceneKey(
      kind: kind,
      paper: paper,
      brushes: brushes,
      page: page,
      raster: raster,
      rasterTile: rasterTile,
      imageTokens: imageTokens,
      readingTheme: controller.readingTheme,
      paperTone: controller.paperTone,
      hiddenElementId: hiddenElementId,
      hiddenElementsVersion: hiddenMindmapVersion,
      revealedTapeVersion: revealedTapeVersion,
      audioDimmedVersion: audioDimmedVersion,
      infiniteHeaderTitle: infiniteHeaderTitle,
      infiniteCullRect: infiniteCullWorld,
      pagedCullRect: pagedCullWorld,
    );
    if (_staticPicture != null && _staticKey == key) {
      _infiniteDeltaStrokes = const [];
      return _staticPicture!;
    }
    // O(1) incremental handwriting hot path on Infinite Canvas: when only
    // 1..24 strokes were appended to the topmost visible layer and the cull
    // window did not move, keep the recorded base ui.Picture intact and draw
    // only the delta strokes on top instead of re-recording O(N) strokes.
    if (_isInfinite && _staticPicture != null && _staticKey != null) {
      final delta = _appendedTopStrokes(
        prevKey: _staticKey,
        nextKey: key,
        prevScale: 1.0,
        nextScale: 1.0,
      );
      if (delta != null && delta.isNotEmpty && delta.length <= 24) {
        _infiniteDeltaStrokes = delta;
        return _staticPicture!;
      }
    }
    _infiniteDeltaStrokes = const [];
    _retireStaticPicture(_staticPicture);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    // paintPageLayers/paintPagedContent read the document kind, brushes and
    // page. Build a minimal scene document only when recording so meta updates
    // (title/updatedAt) never invalidate this cache.
    final sceneMeta = DocumentMeta(
      id: '',
      title: '',
      kind: kind,
      createdAt: 0,
      updatedAt: 0,
      paper: paper,
      brushes: brushes,
      book: null,
    );
    if (_isInfinite) {
      _paintOneNotePageHeader(
        canvas,
        title: infiniteHeaderTitle,
        createdAtMs: controller.meta.createdAt,
        page: page,
        darkSurface: controller.paperTone.isDark,
      );
      paintPageLayers(
        canvas,
        document: sceneMeta,
        page: page,
        images: images,
        paintStrokes: true,
        visibleWorld: infiniteCullWorld,
        hiddenElementId: hiddenElementId,
        hiddenElementIds: hiddenMindmapIds,
        revealedTapeIds: revealedTapeIds,
        audioDimmedElementIds: audioDimmedIds,
        darkSurface: controller.paperTone.isDark,
      );
    } else {
      paintPagedContent(
        canvas,
        document: sceneMeta,
        page: page,
        images: images,
        raster: raster,
        rasterTile: rasterTile,
        paintBackground: true,
        paintStrokes: true,
        visibleWorld: pagedCullWorld,
        readingTheme: controller.readingTheme,
        paperTone: controller.paperTone,
        hiddenElementId: hiddenElementId,
        hiddenElementIds: hiddenMindmapIds,
        revealedTapeIds: revealedTapeIds,
        audioDimmedElementIds: audioDimmedIds,
      );
    }
    _staticPicture = recorder.endRecording();
    final canIncrement = _appendedTopStrokes(
          prevKey: _staticBackingImageKey,
          nextKey: key,
          prevScale: _staticBackingScale,
          nextScale: _staticBackingScale,
        ) !=
        null;
    _staticKey = key;
    _staticRecordCount++;
    if (!canIncrement) {
      _clearStaticBacking();
    }
    return _staticPicture!;
  }

  List<Widget> _buildMindmapFoldPills(
    BuildContext context, {
    required PageModel page,
    required Size viewport,
  }) {
    final parents = controller.foldableMindmapParents;
    if (parents.isEmpty || _lastScale < 0.14) return const [];
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final folded = controller.foldedMindmapRoots;
    final pills = <Widget>[];
    for (final entry in parents.entries) {
      if (pills.length >= 40) break; // Bound overlay count for 120Hz fluidity.
      final el = page.elementById(entry.key);
      if (el == null) continue;
      final b = connectorElementBounds(el);
      final rightPx = _offset.dx + b.right * _lastScale;
      final centerYPx = _offset.dy + b.center.dy * _lastScale;
      if (rightPx < -24 ||
          rightPx > viewport.width + 24 ||
          centerYPx < -24 ||
          centerYPx > viewport.height + 24) {
        continue;
      }
      final isFolded = folded.contains(entry.key);
      final isSelected = controller.selectedIds.contains(entry.key);
      final count = entry.value;
      // Center the 44dp touch target right on the arrow exit port (`rightPx`)
      // so expanded `-` dots NEVER drift onto the next column's text at low
      // zoom, while still clearing the right text-reflow handle when selected!
      final anchorX = rightPx + (isFolded ? 12.0 : (isSelected ? 14.0 : 2.0));
      pills.add(
        Positioned(
          left: anchorX - 22.0,
          top: centerYPx - 22.0,
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.4,
            child: Semantics(
              button: true,
              label: isFolded
                  ? l10n.mindmapExpandBranch(count)
                  : l10n.mindmapCollapseBranch(count),
              child: GestureDetector(
                key: ValueKey('mindmap-fold-${entry.key}'),
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  unawaited(HapticFeedback.selectionClick());
                  controller.toggleMindmapFold(entry.key);
                },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 44,
                  ),
                  child: Center(
                    child: AnimatedContainer(
                      duration: MeowoMotion.reduce(context)
                          ? Duration.zero
                          : MeowoMotion.exitFast,
                      constraints: BoxConstraints(
                        minWidth: isFolded ? 22 : 16,
                        minHeight: isFolded ? 18 : 16,
                      ),
                      padding: EdgeInsets.symmetric(
                        horizontal: isFolded ? 5 : 3,
                        vertical: isFolded ? 1.5 : 0.5,
                      ),
                      decoration: BoxDecoration(
                        color: isFolded
                            ? scheme.primaryContainer
                            : MeowoSurface.floatingColor(scheme).withValues(
                                alpha: 0.92,
                              ),
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                          color: isFolded
                              ? scheme.primary
                              : scheme.outlineVariant.withValues(alpha: 0.85),
                          width: 0.9,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: scheme.shadow.withValues(alpha: 0.12),
                            blurRadius: 2.5,
                            offset: const Offset(0, 1),
                          ),
                        ],
                      ),
                      child: Text(
                        isFolded ? '+$count' : '−',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: isFolded ? 10.5 : 10,
                          height: 1.1,
                          fontWeight: FontWeight.w700,
                          color: isFolded
                              ? scheme.onPrimaryContainer
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return pills;
  }

  Widget _buildSelectionPickerBar(
    BuildContext context, {
    required double maxWidth,
    required Key barKey,
    required EdgeInsetsGeometry padding,
    required Widget child,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Material(
        key: barKey,
        color: MeowoSurface.floatingColor(scheme).withValues(alpha: 0.97),
        elevation: 6,
        shadowColor: scheme.shadow.withValues(alpha: 0.22),
        clipBehavior: Clip.antiAlias,
        shape: StadiumBorder(
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.6),
            width: 0.8,
          ),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: padding,
          child: child,
        ),
      ),
    );
  }

  Widget _buildSelectionFloatingPill(
    BuildContext context, {
    required Rect bounds,
    required Size viewport,
  }) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final leftPx = _offset.dx + bounds.left * _lastScale;
    final rightPx = _offset.dx + bounds.right * _lastScale;
    final topPx = _offset.dy + bounds.top * _lastScale;
    final bottomPx = _offset.dy + bounds.bottom * _lastScale;
    final centerX = (leftPx + rightPx) * 0.5;
    final singleEl = controller.singleSelectedElement;
    final hasTextEdit = singleEl is TextElement;
    final singleCardId =
        (singleEl is TextElement ||
            singleEl is ImageElement ||
            singleEl is AttachmentElement)
        ? singleEl!.id
        : null;
    final showMindmapBranchActions = _isInfinite && singleCardId != null;
    final showSelectBranch =
        showMindmapBranchActions &&
        controller.hasMindmapDescendants(singleCardId);
    final canConnect = controller.selectedConnectableCount >= 2;
    final hasSelectedTextCards = controller.selectedTextElements.isNotEmpty;
    final hasSelectedStrokes = controller.selectionHasStrokes;
    final showOutline =
        hasSelectedTextCards && widget.onCopySelectionOutline != null;
    final actionCount =
        3 + // duplicate + bringToFront + delete
        (hasTextEdit ? 1 : 0) +
        (hasSelectedTextCards ? 1 : 0) + // semantic card tint picker
        (hasSelectedStrokes ? 1 : 0) + // 1-tap stroke color & width
        (showMindmapBranchActions ? 2 : 0) + // +child +sibling
        (showSelectBranch ? 1 : 0) +
        (canConnect ? 2 : 0) + // connect + auto-arrange
        (showOutline ? 1 : 0);
    if (!hasSelectedTextCards && _tintPickerExpanded) {
      _tintPickerExpanded = false;
    }
    if (!hasSelectedStrokes && _strokeStylePickerExpanded) {
      _strokeStylePickerExpanded = false;
    }
    final maxPillWidth = math.max(144.0, viewport.width - 24.0);
    final pillEstWidth = math.min(maxPillWidth, actionCount * 40.0 + 16.0);
    const pillHeight = 40.0;
    final hasExpandedBar =
        (_tintPickerExpanded && hasSelectedTextCards) ||
        (_strokeStylePickerExpanded && hasSelectedStrokes);
    final totalOverlayHeight = hasExpandedBar ? pillHeight + 58.0 : pillHeight;
    final clampedLeft = (centerX - pillEstWidth * 0.5)
        .clamp(12.0, math.max(12.0, viewport.width - pillEstWidth - 12.0))
        .toDouble();
    final preferAbove = topPx - totalOverlayHeight - 28.0;
    final top = preferAbove >= 10.0
        ? preferAbove
        : (bottomPx + 14.0)
              .clamp(
                10.0,
                math.max(10.0, viewport.height - totalOverlayHeight - 10.0),
              )
              .toDouble();

    Widget pillAction({
      required Key key,
      required String semanticLabel,
      required IconData icon,
      required VoidCallback onTap,
      Color? color,
    }) {
      return Semantics(
        button: true,
        label: semanticLabel,
        child: InkWell(
          key: key,
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 38,
            height: 38,
            child: Icon(
              icon,
              size: 18,
              color: color ?? scheme.onSurface,
            ),
          ),
        ),
      );
    }

    return Positioned(
      left: clampedLeft,
      top: top,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxPillWidth),
            child: Material(
              key: const ValueKey('selection-floating-pill'),
              color: MeowoSurface.cardColor(scheme).withValues(alpha: 0.96),
              elevation: 4,
              shadowColor: scheme.shadow.withValues(alpha: 0.16),
              clipBehavior: Clip.antiAlias,
              shape: StadiumBorder(
                side: BorderSide(
                  color: MeowoSurface.dividerColor(scheme),
                  width: 0.85,
                ),
              ),
              child: SizedBox(
                height: pillHeight,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(width: 4),
                      if (hasTextEdit)
                        pillAction(
                          key: const ValueKey('selection-pill-edit'),
                          semanticLabel: l10n.textEditorEditTitle,
                          icon: Icons.edit_outlined,
                          onTap: () {
                            unawaited(HapticFeedback.selectionClick());
                            controller.beginInlineEditText(singleEl.id);
                          },
                        ),
                      if (hasSelectedTextCards)
                        pillAction(
                          key: const ValueKey('selection-pill-card-tint'),
                          semanticLabel: l10n.cardTintAction,
                          icon: _tintPickerExpanded
                              ? Icons.palette
                              : Icons.palette_outlined,
                          color: _tintPickerExpanded ? scheme.primary : null,
                          onTap: () {
                            unawaited(HapticFeedback.selectionClick());
                            _setState(() {
                              _tintPickerExpanded = !_tintPickerExpanded;
                              if (_tintPickerExpanded) {
                                _strokeStylePickerExpanded = false;
                              }
                            });
                          },
                        ),
                      if (hasSelectedStrokes)
                        pillAction(
                          key: const ValueKey('selection-pill-stroke-style'),
                          semanticLabel: l10n.strokeStyleAction,
                          icon: _strokeStylePickerExpanded
                              ? Icons.brush
                              : Icons.brush_outlined,
                          color: _strokeStylePickerExpanded
                              ? scheme.primary
                              : null,
                          onTap: () {
                            unawaited(HapticFeedback.selectionClick());
                            _setState(() {
                              _strokeStylePickerExpanded =
                                  !_strokeStylePickerExpanded;
                              if (_strokeStylePickerExpanded) {
                                _tintPickerExpanded = false;
                              }
                            });
                          },
                        ),
                  if (showMindmapBranchActions) ...[
                    pillAction(
                      key: const ValueKey('selection-pill-add-child'),
                      semanticLabel: l10n.mindmapAddChild,
                      icon: Icons.subdirectory_arrow_right_rounded,
                      color: scheme.primary,
                      onTap: () {
                        unawaited(HapticFeedback.selectionClick());
                        controller.addMindmapChildCard(parentId: singleCardId);
                      },
                    ),
                    pillAction(
                      key: const ValueKey('selection-pill-add-sibling'),
                      semanticLabel: l10n.mindmapAddSibling,
                      icon: Icons.add_box_outlined,
                      onTap: () {
                        unawaited(HapticFeedback.selectionClick());
                        controller.addMindmapSiblingCard(
                          siblingId: singleCardId,
                        );
                      },
                    ),
                  ],
                  if (showSelectBranch)
                    pillAction(
                      key: const ValueKey('selection-pill-select-branch'),
                      semanticLabel: l10n.mindmapSelectBranch,
                      icon: Icons.account_tree_outlined,
                      onTap: () {
                        unawaited(HapticFeedback.selectionClick());
                        final count = controller.selectMindmapBranch(
                          rootId: singleCardId,
                        );
                        if (count > 1) {
                          _showFeedbackBadge(l10n.mindmapBranchSelected(count));
                        }
                      },
                    ),
                  if (canConnect) ...[
                    pillAction(
                      key: const ValueKey('selection-pill-connect'),
                      semanticLabel: l10n.connectSelectedCards,
                      icon: Icons.hub_outlined,
                      color: scheme.primary,
                      onTap: () {
                        unawaited(HapticFeedback.selectionClick());
                        final n = controller.connectSelectedCards(
                          color: const Color(0xFFB4692A),
                        );
                        if (n > 0) {
                          _showFeedbackBadge(l10n.connectedCardsNotice(n));
                        }
                      },
                    ),
                    pillAction(
                      key: const ValueKey('selection-pill-auto-arrange'),
                      semanticLabel: l10n.autoArrangeCards,
                      icon: Icons.auto_awesome_mosaic_outlined,
                      onTap: () {
                        unawaited(HapticFeedback.selectionClick());
                        final n = controller.autoArrangeSelectedCards();
                        if (n > 0) {
                          _showFeedbackBadge(l10n.autoArrangedNotice(n));
                        }
                      },
                    ),
                  ],
                  if (showOutline)
                    pillAction(
                      key: const ValueKey('selection-pill-outline'),
                      semanticLabel: l10n.copySelectionOutline,
                      icon: Icons.summarize_outlined,
                      onTap: () {
                        unawaited(HapticFeedback.selectionClick());
                        widget.onCopySelectionOutline?.call();
                      },
                    ),
                  pillAction(
                    key: const ValueKey('selection-pill-duplicate'),
                    semanticLabel: '${l10n.copy} + ${l10n.paste}',
                    icon: Icons.content_copy_rounded,
                    onTap: () {
                      unawaited(HapticFeedback.selectionClick());
                      controller.duplicateSelection();
                    },
                  ),
                  pillAction(
                    key: const ValueKey('selection-pill-front'),
                    semanticLabel: l10n.bringToFront,
                    icon: Icons.layers_outlined,
                    onTap: () {
                      unawaited(HapticFeedback.selectionClick());
                      controller.bringSelectionToFront();
                    },
                  ),
                  pillAction(
                    key: const ValueKey('selection-pill-delete'),
                    semanticLabel: l10n.delete,
                    icon: Icons.delete_forever_outlined,
                    color: scheme.error,
                    onTap: () {
                      unawaited(HapticFeedback.mediumImpact());
                      controller.deleteSelection();
                    },
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ),
          ),
        ),
      ),
      if (_tintPickerExpanded && hasSelectedTextCards) ...[
        const SizedBox(height: 6),
        _buildSelectionPickerBar(
          context,
          maxWidth: maxPillWidth,
          barKey: const ValueKey('selection-card-tint-bar'),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final tint in CardTint.values)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Semantics(
                    button: true,
                    label: switch (tint) {
                      CardTint.none => l10n.cardTintNone,
                      CardTint.paper => l10n.cardTintPaper,
                      CardTint.amber => l10n.cardTintAmber,
                      CardTint.sage => l10n.cardTintSage,
                      CardTint.sky => l10n.cardTintSky,
                      CardTint.lavender => l10n.cardTintLavender,
                      CardTint.rose => l10n.cardTintRose,
                    },
                    child: InkWell(
                      key: ValueKey('card-tint-${tint.name}'),
                      customBorder: const CircleBorder(),
                      onTap: () {
                        unawaited(HapticFeedback.selectionClick());
                        controller.setSelectedCardTint(tint);
                        _setState(() => _tintPickerExpanded = false);
                      },
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: tint == CardTint.none
                              ? scheme.surface
                              : tint.fillColor(
                                  darkSurface: controller.paperTone.isDark,
                                ),
                          border: Border.all(
                            color: tint == CardTint.none
                                ? scheme.outline
                                : tint.borderColor(
                                    darkSurface:
                                        controller.paperTone.isDark,
                                  ),
                            width: 1.8,
                          ),
                        ),
                        child: tint == CardTint.none
                            ? Icon(
                                Icons.block_rounded,
                                size: 14,
                                color: scheme.onSurfaceVariant,
                              )
                            : null,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
      if (_strokeStylePickerExpanded && hasSelectedStrokes) ...[
        const SizedBox(height: 6),
        _buildSelectionPickerBar(
          context,
          maxWidth: maxPillWidth,
          barKey: const ValueKey('selection-stroke-style-bar'),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          child: Builder(
            builder: (context) {
              final sample = controller.firstSelectedStroke;
              final isHl = sample?.highlighter ?? false;
              final palette = isHl
                  ? AppColors.highlighterPalette
                  : AppColors.penPalette.take(6).toList(growable: false);
              final widths = isHl
                  ? const [12.0, 18.0, 26.0]
                  : const [1.5, 3.0, 5.5];
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < palette.length; i++)
                    Builder(
                      builder: (context) {
                        final color = palette[i];
                        final colorLabel = localizedColorName(l10n, color);
                        final selected =
                            sample != null &&
                            sample.color.toARGB32() == color.toARGB32();
                        return Tooltip(
                          message: colorLabel,
                          excludeFromSemantics: true,
                          child: Semantics(
                            button: true,
                            selected: selected,
                            label: colorLabel,
                            child: InkWell(
                              key: ValueKey('stroke-recolor-$i'),
                              customBorder: const CircleBorder(),
                              onTap: () {
                                unawaited(HapticFeedback.selectionClick());
                                controller.recolorSelectedStrokes(
                                  color,
                                  highlighterOnly: isHl,
                                );
                              },
                              child: SizedBox(
                                width: 40,
                                height: 40,
                                child: Center(
                                  child: Container(
                                    width: 26,
                                    height: 26,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: color,
                                      border: Border.all(
                                        color: selected
                                            ? scheme.primary
                                            : scheme.outline
                                                  .withValues(alpha: 0.4),
                                        width: selected ? 2.2 : 1.0,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Container(
                      width: 1,
                      height: 20,
                      color: scheme.outlineVariant,
                    ),
                  ),
                  for (final w in widths)
                    Builder(
                      builder: (context) {
                        final selected =
                            sample != null && (sample.width - w).abs() < 0.35;
                        final label =
                            '${w == w.roundToDouble() ? w.round() : w}pt';
                        return Tooltip(
                          message: label,
                          excludeFromSemantics: true,
                          child: Semantics(
                            button: true,
                            selected: selected,
                            label: label,
                            child: InkWell(
                              key: ValueKey(
                                'stroke-width-${w.toStringAsFixed(1)}',
                              ),
                              borderRadius: BorderRadius.circular(18),
                              onTap: () {
                                unawaited(HapticFeedback.selectionClick());
                                controller.setSelectedStrokesWidth(
                                  w,
                                  highlighterOnly: isHl,
                                );
                              },
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minWidth: 44,
                                  minHeight: 36,
                                ),
                                child: Container(
                                  alignment: Alignment.center,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(18),
                                    color: selected
                                        ? scheme.primaryContainer
                                        : Colors.transparent,
                                  ),
                                  child: Text(
                                    label,
                                    maxLines: 1,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: selected
                                          ? scheme.onPrimaryContainer
                                          : scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                ],
              );
            },
          ),
        ),
      ],
    ],
  ),
    );
  }

  void _onPointerHover(PointerHoverEvent event) {
    if (!_interactionPolicy.allowsStylusHover ||
        controller.isDisposed ||
        controller.readOnly) {
      if (_hoverCursor != null) {
        _hoverCursor = null;
        _notifyLiveInk();
      }
      return;
    }
    final isStylus = event.kind == PointerDeviceKind.stylus;
    final isInverted = event.kind == PointerDeviceKind.invertedStylus;
    if (!isStylus && !isInverted) {
      if (_hoverCursor != null) {
        _hoverCursor = null;
        _notifyLiveInk();
      }
      return;
    }
    final pt = _toPage(event.localPosition);
    _hoverCursor = pt;
    _hoverEraser = isInverted || controller.stylusTool == EditorTool.eraser;
    _notifyLiveInk();
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final keyboard = HardwareKeyboard.instance;
    final zoomModifier = keyboard.isControlPressed || keyboard.isMetaPressed;
    if (zoomModifier) {
      final delta = event.scrollDelta.dy != 0
          ? event.scrollDelta.dy
          : event.scrollDelta.dx;
      if (delta == 0) return;
      _zoomAt(event.localPosition, math.exp(-delta / 420));
      return;
    }
    final delta = event.scrollDelta;
    if (delta == Offset.zero) return;
    if (_isInfinite || !_atFitZoom) {
      _panBy(-delta);
      return;
    }
    _handleWheelPageTurn(delta);
  }

  void _onPointerPanZoomStart(PointerPanZoomStartEvent event) {
    _trackpadScale = 1.0;
  }

  void _onPointerPanZoomUpdate(PointerPanZoomUpdateEvent event) {
    if (event.scale > 0 && (event.scale - _trackpadScale).abs() > 0.0001) {
      final factor = event.scale / _trackpadScale;
      _trackpadScale = event.scale;
      _zoomAt(event.localPosition, factor);
    }
    if (event.panDelta != Offset.zero) {
      final keyboard = HardwareKeyboard.instance;
      if (_isInfinite ||
          !_atFitZoom ||
          keyboard.isControlPressed ||
          keyboard.isMetaPressed) {
        _panBy(-event.panDelta);
      } else {
        _handleWheelPageTurn(event.panDelta);
      }
    }
  }

  void _handleWheelPageTurn(Offset delta) {
    if (_viewportSize.isEmpty) return;
    final primary = delta.dy.abs() >= delta.dx.abs() ? delta.dy : delta.dx;
    if (primary == 0) return;
    final now = DateTime.now();
    final last = _lastWheelTurn;
    if (last != null &&
        now.difference(last) < const Duration(milliseconds: 280)) {
      return;
    }
    _wheelPageAccumulator += primary;
    if (_wheelPageAccumulator.abs() < 24) return;
    final direction = _wheelPageAccumulator > 0 ? 1 : -1;
    _wheelPageAccumulator = 0;
    _lastWheelTurn = now;
    final canTurn = direction == 1
        ? controller.nextSummary != null
        : controller.previousSummary != null;
    if (canTurn) unawaited(_turnPageFromCanvas(direction));
  }

  Future<void> _turnPageFromCanvas(int direction) async {
    final navigated = await controller.turnPage(direction);
    if (!navigated && controller.saveStatus == SaveStatus.failed) {
      widget.onSaveFailure?.call();
    }
  }

  Offset _pagedClampedOffset(Offset candidate, double zoom) {
    if (_viewportSize.isEmpty || _pageSize.isEmpty) return candidate;
    if (zoom <= 1.0001) {
      return _centeredPageOrigin(_viewportSize, _pageSize, _fitScale);
    }
    final scale = _fitScale * zoom.clamp(kPagedMinZoom, kPagedMaxZoom);
    return _clampPagedOffset(candidate, _viewportSize, _pageSize, scale);
  }

  void _zoomAt(Offset focus, double factor) {
    _stopZoomAnimation();
    final oldScale = _lastScale;
    if (oldScale <= 0) return;
    final pagePoint = (focus - _offset) / oldScale;
    final zoomingOut = factor < 1.0;
    var newZoom = _isInfinite
        ? (_zoom * factor).clamp(kInfiniteMinZoom, kInfiniteMaxZoom).toDouble()
        : (_zoom * factor).clamp(kPagedMinZoom, kPagedMaxZoom).toDouble();
    _setState(() {
      if (!_isInfinite && newZoom <= 1.0001) {
        newZoom = 1.0;
        _zoom = 1.0;
        _offset = _pagedClampedOffset(Offset.zero, 1.0);
        _lastScale = _fitScale;
        return;
      }
      _zoom = newZoom;
      final nextScale = _fitScale * _zoom;
      var nextOffset = focus - pagePoint * nextScale;
      if (zoomingOut && !_isInfinite) {
        nextOffset = _pagedOffsetForZoomOut(nextOffset, _zoom);
      }
      if (!_isInfinite) {
        nextOffset = _pagedClampedOffset(nextOffset, _zoom);
        _lastScale = nextScale;
      }
      _offset = nextOffset;
      if (_isInfinite) {
        _lastScale = nextScale;
        _offset = _clampInfiniteOffset(_offset, nextScale);
      }
    });
  }

  Offset _pagedOffsetForZoomOut(Offset focusOffset, double zoom) {
    if (_isInfinite || _viewportSize.isEmpty || _pageSize.isEmpty) return focusOffset;
    final pull = pagedCenterPull(zoom);
    if (pull <= 0) return focusOffset;
    final centered = _centeredPageOrigin(_viewportSize, _pageSize, _fitScale * zoom);
    if (pull >= 1) return centered;
    return Offset.lerp(focusOffset, centered, pull)!;
  }

  void _panBy(Offset delta) {
    _stopZoomAnimation();
    _setState(() {
      if (_isInfinite) {
        _offset = _clampInfiniteOffset(_offset + delta, _lastScale);
        return;
      }
      if (_zoom <= 1.0001) {
        _zoom = 1.0;
        _lastScale = _fitScale;
        _offset = _pagedClampedOffset(Offset.zero, 1.0);
        return;
      }
      _offset = _pagedClampedOffset(_offset + delta, _zoom);
    });
  }

  void _startViewGesture() {
    _stopZoomAnimation();
    _cancelActiveGesture();
    final points = _touches.values.take(2).toList();
    if (points.length < 2) return;
    _pinchLastCenter = (points[0] + points[1]) / 2;
    _pinchLastDistance = math.max(1.0, (points[0] - points[1]).distance);
    _viewGesture = true;
    _pinchZoomingOut = null;
    _panning = false;
  }

  void _updateViewGesture() {
    final points = _touches.values.take(2).toList();
    if (points.length < 2) return;
    final center = (points[0] + points[1]) / 2;
    final distance = math.max(1.0, (points[0] - points[1]).distance);
    final prevScale = _lastScale;
    if (prevScale <= 0) {
      _pinchLastCenter = center;
      _pinchLastDistance = distance;
      return;
    }
    final ratio = distance / math.max(1.0, _pinchLastDistance);
    final nextZoom = _isInfinite
        ? (_zoom * ratio).clamp(kInfiniteMinZoom, kInfiniteMaxZoom).toDouble()
        : (_zoom * ratio).clamp(kPagedMinZoom, kPagedMaxZoom).toDouble();
    final zoomDelta = nextZoom - _zoom;
    final intendedZoomOut = zoomDelta < -0.008
        ? true
        : (zoomDelta > 0.008 ? false : (_pinchZoomingOut ?? false));
    if (zoomDelta.abs() > 0.008) {
      _pinchZoomingOut = intendedZoomOut;
    }
    final zoomingOut = intendedZoomOut && zoomDelta < -0.001;
    // Anchor incrementally to the actual visible offset on the previous frame
    // so clamping never builds hidden drift or jumps when pageWidth crosses
    // viewport.width mid-pinch.
    final pagePoint = (_pinchLastCenter - _offset) / prevScale;
    _pinchLastCenter = center;
    _pinchLastDistance = distance;
    _setState(() {
      if (!_isInfinite && nextZoom <= 1.0001) {
        _zoom = 1.0;
        _lastScale = _fitScale;
        _offset = _pagedClampedOffset(Offset.zero, 1.0);
        return;
      }
      _zoom = nextZoom;
      final nextScale = _fitScale * _zoom;
      var nextOffset = center - pagePoint * nextScale;
      if (zoomingOut) nextOffset = _pagedOffsetForZoomOut(nextOffset, nextZoom);
      if (!_isInfinite) {
        nextOffset = _pagedClampedOffset(nextOffset, _zoom);
        _lastScale = nextScale;
      }
      _offset = nextOffset;
      if (_isInfinite) {
        _lastScale = nextScale;
        _offset = _clampInfiniteOffset(_offset, nextScale);
      }
    });
  }
}
