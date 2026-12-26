part of 'editor_controller.dart';

extension _EditorControllerSelection on EditorController {
  void _clearSelectionImpl() {
    if (_disposed) return;
    if (_transformBeforePage != null) endSelectionTransform();
    if (_selectedIds.isEmpty && _transformBeforePage == null) return;
    _selectedIds.clear();
    _resetTransformState();
    _notify();
  }

  bool _selectAtImpl(ui.Offset point, {bool additive = false}) {
    if (_disposed) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    for (final layer in page.layers.reversed) {
      if (!layer.visible || layer.locked) continue;
      for (final element in layer.elements.reversed) {
        final bool hit;
        switch (element) {
          case StrokeElement():
            hit = strokeTouches(
              element,
              point,
              math.max(8.0, element.width * 0.5 + 6.0),
            );
          case TextElement():
            hit = rotatedRectContains(
              element.bounds,
              element.rotation,
              point,
              inflate: 4,
            );
          case ImageElement():
            hit = rotatedRectContains(
              element.bounds,
              element.rotation,
              point,
              inflate: 4,
            );
          case AttachmentElement():
            hit = rotatedRectContains(
              element.bounds,
              element.rotation,
              point,
              inflate: 4,
            );
        }
        if (hit) {
          if (!additive) {
            _selectedIds
              ..clear()
              ..add(element.id);
          } else if (!_selectedIds.remove(element.id)) {
            _selectedIds.add(element.id);
          }
          _resetTransformState();
          _notify();
          return true;
        }
      }
    }
    for (final layer in page.layers.reversed) {
      if (!layer.visible || !layer.locked) continue;
      for (final element in layer.elements.reversed) {
        final bool hit;
        switch (element) {
          case StrokeElement():
            hit = strokeTouches(
              element,
              point,
              math.max(8.0, element.width * 0.5 + 6.0),
            );
          case TextElement():
            hit = rotatedRectContains(
              element.bounds,
              element.rotation,
              point,
              inflate: 4,
            );
          case ImageElement():
            hit = rotatedRectContains(
              element.bounds,
              element.rotation,
              point,
              inflate: 4,
            );
          case AttachmentElement():
            hit = rotatedRectContains(
              element.bounds,
              element.rotation,
              point,
              inflate: 4,
            );
        }
        if (hit) {
          _lastBlockedLayerId = layer.id;
          _notice('layer_locked');
          return false;
        }
      }
    }
    if (additive) return false;
    if (_selectedIds.isNotEmpty) {
      _selectedIds.clear();
      _notify();
    }
    return false;
  }

  void _selectByPolygonImpl(List<ui.Offset> polygon, bool rectangle, {bool additive = false}) {
    if (_disposed) return;
    _commitLiveGestures();
    final page = _page;
    if (page == null || polygon.length < 3) return;
    final bounds = boundsOfPoints(polygon);
    final hits = <String>{};
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) continue;
      for (final element in layer.elements) {
        final bool hit;
        if (element is StrokeElement) {
          hit = rectangle
              ? strokeIntersectsRect(element, bounds)
              : strokeIntersectsPolygon(element, polygon);
        } else {
          final double rot = switch (element) {
            TextElement() => element.rotation,
            ImageElement() => element.rotation,
            AttachmentElement() => element.rotation,
            StrokeElement() => 0,
          };
          hit = rotatedRectIntersectsPolygon(element.bounds, rot, polygon);
        }
        if (hit) hits.add(element.id);
      }
    }
    if (hits.isEmpty) {
      for (final layer in page.layers.reversed) {
        if (!layer.visible || !layer.locked) continue;
        for (final element in layer.elements) {
          final bool hit;
          if (element is StrokeElement) {
            hit = rectangle
                ? strokeIntersectsRect(element, bounds)
                : strokeIntersectsPolygon(element, polygon);
          } else {
            final double rot = switch (element) {
              TextElement() => element.rotation,
              ImageElement() => element.rotation,
              AttachmentElement() => element.rotation,
              StrokeElement() => 0,
            };
            hit = rotatedRectIntersectsPolygon(element.bounds, rot, polygon);
          }
          if (hit) {
            _lastBlockedLayerId = layer.id;
            _notice('layer_locked');
            return;
          }
        }
      }
    }
    if (additive) {
      if (hits.isEmpty) return;
      _selectedIds.addAll(hits);
      _pruneSelection();
    } else {
      _selectedIds
        ..clear()
        ..addAll(hits);
    }
    _resetTransformState();
    _notify();
  }

  bool _selectAllImpl() {
    if (_disposed) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    final next = <String>{};
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) continue;
      for (final element in layer.elements) {
        next.add(element.id);
      }
    }
    final changed = !setEquals(_selectedIds, next);
    if (!changed) return false;
    _selectedIds
      ..clear()
      ..addAll(next);
    _resetTransformState();
    _notify();
    return next.isNotEmpty;
  }

  bool _alignSelectionImpl(SelectionAlign align) {
    if (!_requireWritable()) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    final entries = _selectedVisibleEntries(page);
    if (entries.length < 2) return false;
    var union = entries.first.bounds;
    for (var i = 1; i < entries.length; i++) {
      union = union.expandToInclude(entries[i].bounds);
    }
    final replacements = <String, CanvasElement>{};
    for (final entry in entries) {
      final bounds = entry.bounds;
      final delta = switch (align) {
        SelectionAlign.left => ui.Offset(union.left - bounds.left, 0),
        SelectionAlign.centerHorizontal => ui.Offset(
          union.center.dx - bounds.center.dx,
          0,
        ),
        SelectionAlign.right => ui.Offset(union.right - bounds.right, 0),
        SelectionAlign.top => ui.Offset(0, union.top - bounds.top),
        SelectionAlign.centerVertical => ui.Offset(
          0,
          union.center.dy - bounds.center.dy,
        ),
        SelectionAlign.bottom => ui.Offset(0, union.bottom - bounds.bottom),
      };
      if (!delta.dx.isFinite || !delta.dy.isFinite) return false;
      if (delta.dx.abs() < 1e-9 && delta.dy.abs() < 1e-9) continue;
      replacements[entry.element.id] = entry.element.translated(delta);
    }
    if (replacements.isEmpty) return false;
    _applyPageChange(_replaceElements(page, replacements), label: 'arrange');
    return true;
  }

  bool _distributeSelectionImpl({required bool horizontal}) {
    if (!_requireWritable()) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return false;
    final entries = _selectedVisibleEntries(page);
    if (entries.length < 3) return false;
    double startOf(ui.Rect rect) => horizontal ? rect.left : rect.top;
    double endOf(ui.Rect rect) => horizontal ? rect.right : rect.bottom;
    double sizeOf(ui.Rect rect) => horizontal ? rect.width : rect.height;
    entries.sort((a, b) {
      final compare = startOf(a.bounds).compareTo(startOf(b.bounds));
      if (compare != 0) return compare;
      return a.element.id.compareTo(b.element.id);
    });
    var totalSize = 0.0;
    var maxEnd = -double.infinity;
    for (final entry in entries) {
      totalSize += sizeOf(entry.bounds);
      final e = endOf(entry.bounds);
      if (e > maxEnd) maxEnd = e;
    }
    final minStart = startOf(entries.first.bounds);
    final span = math.max(endOf(entries.last.bounds), maxEnd) - minStart;
    final gap = (span - totalSize) / (entries.length - 1);
    if (!gap.isFinite) return false;
    final replacements = <String, CanvasElement>{};
    var cursor = endOf(entries.first.bounds);
    for (var i = 1; i < entries.length - 1; i++) {
      final entry = entries[i];
      final targetStart = cursor + gap;
      final deltaValue = targetStart - startOf(entry.bounds);
      if (!deltaValue.isFinite) return false;
      cursor = targetStart + sizeOf(entry.bounds);
      if (deltaValue.abs() < 1e-9) continue;
      final delta = horizontal
          ? ui.Offset(deltaValue, 0)
          : ui.Offset(0, deltaValue);
      replacements[entry.element.id] = entry.element.translated(delta);
    }
    if (replacements.isEmpty) return false;
    _applyPageChange(_replaceElements(page, replacements), label: 'arrange');
    return true;
  }

  bool _reorderSelectionZ({required bool toFront}) {
    if (!_requireWritable()) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return false;
    var changed = false;
    final newLayers = <PageLayer>[];
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) {
        newLayers.add(layer);
        continue;
      }
      final selected = <CanvasElement>[];
      final unselected = <CanvasElement>[];
      for (final element in layer.elements) {
        if (_selectedIds.contains(element.id)) {
          selected.add(element);
        } else {
          unselected.add(element);
        }
      }
      if (selected.isEmpty || unselected.isEmpty) {
        newLayers.add(layer);
        continue;
      }
      final reordered = toFront
          ? <CanvasElement>[...unselected, ...selected]
          : <CanvasElement>[...selected, ...unselected];
      var sameOrder = true;
      for (var i = 0; i < reordered.length; i++) {
        if (reordered[i].id != layer.elements[i].id) {
          sameOrder = false;
          break;
        }
      }
      if (sameOrder) {
        newLayers.add(layer);
        continue;
      }
      changed = true;
      newLayers.add(layer.copyWith(elements: reordered));
    }
    if (!changed) return false;
    _applyPageChange(page.copyWith(layers: newLayers), label: 'arrange');
    return true;
  }

  Map<String, CanvasElement> _collectSelectedWithFoldedDescendants(
    PageModel page,
  ) {
    final originals = <String, CanvasElement>{};
    for (final id in _selectedIds) {
      final element = page.elementById(id);
      if (element != null) originals[id] = element;
    }
    return originals;
  }

  void _beginSelectionTransformImpl() {
    if (_disposed || readOnly) return;
    if (_transformBeforePage != null) endSelectionTransform();
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return;
    _transformBeforePage = page;
    _transformStartBounds = selectionBounds;
    _transformPivot = _transformStartBounds?.center;
    _transformOriginals = _collectSelectedWithFoldedDescendants(page);
  }

  void _updateSelectionRotationImpl(double radians) {
    if (_disposed || readOnly || !radians.isFinite) return;
    final before = _transformBeforePage;
    final originals = _transformOriginals;
    final pivot = _transformPivot;
    if (before == null || originals.isEmpty || pivot == null) return;
    final replacements = <String, CanvasElement>{};
    for (final entry in originals.entries) {
      final el = entry.value;
      if (el is StrokeElement &&
          el.isConnector &&
          !originals.containsKey(el.fromElementId) &&
          !originals.containsKey(el.toElementId)) {
        // Rotating a standalone connector detaches it so it won't snap back.
        replacements[entry.key] =
            el.rotated(pivot, radians).copyWith(clearConnector: true);
      } else {
        replacements[entry.key] = el.rotated(pivot, radians);
      }
    }
    if (replacements.isEmpty) return;
    final newPage = _replaceElements(before, replacements);
    _page = newPage;
    _cachePage(newPage);
    _notifyCanvasOnly();
  }

  void _updateSelectionTextReflowImpl(double left, double right) {
    if (_disposed || readOnly || !left.isFinite || !right.isFinite) return;
    final before = _transformBeforePage;
    final originals = _transformOriginals;
    if (before == null || originals.length != 1) return;
    final entry = originals.entries.first;
    final orig = entry.value;
    if (orig is! TextElement) return;
    final nextW = (right - left).clamp(60.0, 2400.0).toDouble();
    final metrics = measureMarkdownText(
      markdown: orig.markdown,
      maxWidth: nextW,
      fontSize: orig.fontSize,
      lineHeight: orig.lineHeight,
      color: orig.color,
      align: orig.align,
      opacity: orig.opacity,
    );
    final nextH = math.max(40.0, metrics.height + 12.0);
    final updated = orig.copyWith(x: left, w: nextW, h: nextH);
    final newPage = _replaceElements(before, {entry.key: updated});
    _page = newPage;
    _cachePage(newPage);
    _notifyCanvasOnly();
  }

  bool _recolorSelectedStrokesImpl(ui.Color color, {bool? highlighterOnly}) {
    if (!_requireWritable()) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return false;
    final replacements = <String, CanvasElement>{};
    for (final entry in _selectedVisibleEntries(page)) {
      final el = entry.element;
      if (el is StrokeElement &&
          (highlighterOnly == null || el.highlighter == highlighterOnly) &&
          el.color.toARGB32() != color.toARGB32()) {
        replacements[el.id] = el.copyWith(color: color);
      }
    }
    if (replacements.isEmpty) return false;
    _recordRecentColor(color);
    _applyPageChange(_replaceElements(page, replacements), label: 'style');
    return true;
  }

  bool _setSelectedStrokesWidthImpl(double width, {bool? highlighterOnly}) {
    if (!_requireWritable() || !width.isFinite) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return false;
    final clamped = width.clamp(0.5, 64.0).toDouble();
    final replacements = <String, CanvasElement>{};
    for (final entry in _selectedVisibleEntries(page)) {
      final el = entry.element;
      if (el is StrokeElement &&
          (highlighterOnly == null || el.highlighter == highlighterOnly) &&
          (el.width - clamped).abs() > 1e-4) {
        replacements[el.id] = el.copyWith(width: clamped);
      }
    }
    if (replacements.isEmpty) return false;
    _applyPageChange(_replaceElements(page, replacements), label: 'style');
    return true;
  }

  bool _setSelectedStrokesBrushImpl(BrushKind brush) {
    if (!_requireWritable()) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return false;
    final replacements = <String, CanvasElement>{};
    for (final entry in _selectedVisibleEntries(page)) {
      final el = entry.element;
      if (el is StrokeElement && !el.highlighter && el.brush != brush) {
        replacements[el.id] = el.copyWith(brush: brush);
      }
    }
    if (replacements.isEmpty) return false;
    _applyPageChange(_replaceElements(page, replacements), label: 'style');
    return true;
  }

  bool _convertSelectedStrokesToShapesImpl() {
    if (!_requireWritable()) return false;
    _commitLiveGestures();
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return false;
    final replacements = <String, CanvasElement>{};
    for (final entry in _selectedVisibleEntries(page)) {
      final el = entry.element;
      if (el is! StrokeElement || el.points.length < 4) continue;
      final snapped = recognizeQuickShape(
        [for (final p in el.points) p.offset],
        lineOnly: el.highlighter,
      );
      if (snapped == null || snapped.length < 2) continue;
      final normBrush =
          (el.brush == BrushKind.dashed || el.brush == BrushKind.tape)
              ? el.brush
              : BrushKind.ballpoint;
      replacements[el.id] = el.copyWith(
        brush: normBrush,
        points: [for (final o in snapped) StrokePoint(o, 1.0)],
      );
    }
    if (replacements.isEmpty) return false;
    _applyPageChange(_replaceElements(page, replacements), label: 'shape');
    return true;
  }

  void _updateSelectionTranslationImpl(ui.Offset totalDelta) {
    if (_disposed || readOnly) return;
    final before = _transformBeforePage;
    final originals = _transformOriginals;
    if (before == null || originals.isEmpty) return;
    final newPage = _replaceElements(
      before,
      originals.map((id, element) {
        if (element is StrokeElement &&
            element.isConnector &&
            !originals.containsKey(element.fromElementId) &&
            !originals.containsKey(element.toElementId)) {
          return MapEntry(
            id,
            element.translated(totalDelta).copyWith(clearConnector: true),
          );
        }
        return MapEntry(id, element.translated(totalDelta));
      }),
    );
    _page = newPage;
    _cachePage(newPage);
    _notifyCanvasOnly();
  }

  void _updateSelectionScaleImpl(ui.Rect bounds) {
    if (_disposed || readOnly) return;
    final before = _transformBeforePage;
    final originals = _transformOriginals;
    final start = _transformStartBounds;
    if (before == null || originals.isEmpty || start == null) return;
    if (start.width <= 0 || start.height <= 0) return;
    final newPage = _replaceElements(
      before,
      originals.map((id, element) {
        if (element is StrokeElement && element.isConnector) {
          final endpointMoving =
              originals.containsKey(element.fromElementId) ||
              originals.containsKey(element.toElementId);
          if (endpointMoving) {
            // Preserve crisp connector stroke width; _rerouteConnectedStrokes
            // regenerates its Bézier & arrowhead geometry cleanly.
            return MapEntry(id, element);
          }
          return MapEntry(
            id,
            element.scaled(start, bounds).copyWith(clearConnector: true),
          );
        }
        return MapEntry(id, element.scaled(start, bounds));
      }),
    );
    _page = newPage;
    _cachePage(newPage);
    _notifyCanvasOnly();
  }

  void _updateSingleRotatedElementFrameImpl(ui.Rect frame) {
    if (_disposed || readOnly) return;
    final before = _transformBeforePage;
    final originals = _transformOriginals;
    if (before == null || originals.length != 1) return;
    final entry = originals.entries.first;
    final el = entry.value;
    final w = math.max(12.0, frame.width);
    final h = math.max(12.0, frame.height);
    final x = frame.center.dx - w * 0.5;
    final y = frame.center.dy - h * 0.5;
    final CanvasElement updated;
    if (el is TextElement) {
      final sx = el.w > 0 ? w / el.w : 1.0;
      final sy = el.h > 0 ? h / el.h : 1.0;
      final uniform = (sx + sy) * 0.5;
      updated = el.copyWith(
        x: x,
        y: y,
        w: w,
        h: h,
        fontSize: (el.fontSize * uniform).clamp(4.0, 200.0),
      );
    } else if (el is ImageElement) {
      updated = el.copyWith(x: x, y: y, w: w, h: h);
    } else if (el is AttachmentElement) {
      updated = el.copyWith(x: x, y: y, w: w, h: h);
    } else {
      return;
    }
    final newPage = _replaceElements(before, {entry.key: updated});
    _page = newPage;
    _cachePage(newPage);
    _notifyCanvasOnly();
  }

  void _nudgeSelectionImpl(ui.Offset delta) {
    if (!_requireWritable()) return;
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return;
    final originals = _collectSelectedWithFoldedDescendants(page);
    if (originals.isEmpty) return;
    final after = _replaceElements(
      page,
      originals.map((id, element) {
        if (element is StrokeElement &&
            element.isConnector &&
            !originals.containsKey(element.fromElementId) &&
            !originals.containsKey(element.toElementId)) {
          return MapEntry(
            id,
            element.translated(delta).copyWith(clearConnector: true),
          );
        }
        return MapEntry(id, element.translated(delta));
      }),
    );
    _applyPageChange(after, label: 'transform');
  }

  PageModel _replaceElements(PageModel page, Map<String, CanvasElement> replacements) {
    final updated = page.copyWith(
      layers: [
        for (final layer in page.layers)
          if (layer.elements.any((element) => replacements.containsKey(element.id)))
            layer.copyWith(
              elements: [
                for (final element in layer.elements)
                  replacements[element.id] ?? element,
              ],
            )
          else
            layer,
      ],
    );
    return _rerouteConnectedStrokes(updated, replacements.keys);
  }

  /// Automatically re-routes any live Study Board connector [StrokeElement]
  /// whose source or target element moved, resized, or rotated. Fast O(1)
  /// skip when no connectors exist on the page.
  PageModel _rerouteConnectedStrokes(
    PageModel page,
    Iterable<String> movedIds,
  ) {
    final movedSet = movedIds is Set<String> ? movedIds : movedIds.toSet();
    if (movedSet.isEmpty) return page;
    var hasAffected = false;
    for (final layer in page.layers) {
      for (final el in layer.elements) {
        if (el is StrokeElement &&
            el.isConnector &&
            (movedSet.contains(el.fromElementId) ||
                movedSet.contains(el.toElementId))) {
          hasAffected = true;
          break;
        }
      }
      if (hasAffected) break;
    }
    if (!hasAffected) return page;

    final byId = <String, CanvasElement>{};
    for (final layer in page.layers) {
      for (final el in layer.elements) {
        byId[el.id] = el;
      }
    }

    return page.copyWith(
      layers: [
        for (final layer in page.layers)
          if (layer.locked)
            layer
          else
            layer.copyWith(
              elements: [
                for (final el in layer.elements)
                  if (el is StrokeElement &&
                      el.isConnector &&
                      (movedSet.contains(el.fromElementId) ||
                          movedSet.contains(el.toElementId)) &&
                      byId.containsKey(el.fromElementId) &&
                      byId.containsKey(el.toElementId))
                    el.copyWith(
                      points: buildConnectorArrowPoints(
                        connectorElementBounds(byId[el.fromElementId!]!),
                        connectorElementBounds(byId[el.toElementId!]!),
                      ),
                    )
                  else
                    el,
              ],
            ),
      ],
    );
  }

  TextElement? _addExcerptCardImpl({
    required String sourceTitle,
    required int sourcePageIndex,
    required String excerpt,
    bool isInfiniteSource = false,
  }) {
    if (!_requireWritable()) return null;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return null;
    var layer = _editableLayer(notify: false);
    if (layer == null) {
      for (final candidate in page.layers) {
        if (candidate.visible && !candidate.locked) {
          layer = candidate;
          break;
        }
      }
    }
    if (layer == null) {
      _editableLayer(notify: true);
      return null;
    }
    final markdown = formatStudyBoardExcerptMarkdown(
      sourceTitle: sourceTitle,
      sourcePageIndex: sourcePageIndex,
      excerpt: excerpt,
      isInfiniteSource: isInfiniteSource,
    );
    return addCustomMarkdownCard(markdown: markdown);
  }

  TextElement? _addCustomMarkdownCardImpl({required String markdown}) {
    if (!_requireWritable()) return null;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return null;
    var layer = _editableLayer(notify: false);
    if (layer == null) {
      for (final candidate in page.layers) {
        if (candidate.visible && !candidate.locked) {
          layer = candidate;
          break;
        }
      }
    }
    if (layer == null) {
      _editableLayer(notify: true);
      return null;
    }
    final trimmed = markdown.trim();
    if (trimmed.isEmpty) return null;
    final inkColor =
        _paperTone.isDark ? const ui.Color(0xFFE8E6E1) : AppColors.ink;
    final cardWidth = _meta.isInfinite
        ? 292.0
        : math.min(280.0, math.max(180.0, page.width - 72.0));
    final metrics = measureMarkdownText(
      markdown: trimmed,
      maxWidth: cardWidth,
      fontSize: 15.0,
      lineHeight: 1.45,
      color: inkColor,
      align: TextAlignment.left,
    );
    final cardHeight = (metrics.height + 16.0).clamp(64.0, 380.0).toDouble();
    final columns = _meta.isInfinite
        ? 3
        : ((page.width - 48.0 - 24.0) / (cardWidth + 28.0)).floor().clamp(
            1,
            3,
          );
    final origin = computeNextStudyBoardCardOrigin(
      page,
      cardWidth: cardWidth,
      cardHeight: cardHeight,
      columns: columns,
      packGaps: !_meta.isInfinite,
    );
    final x = _meta.isInfinite
        ? origin.dx
        : origin.dx.clamp(24.0, math.max(24.0, page.width - cardWidth - 24.0));
    final y = _meta.isInfinite
        ? origin.dy
        : origin.dy.clamp(24.0, math.max(24.0, page.height - cardHeight - 24.0));
    final card = TextElement(
      id: IdGenerator.next(),
      x: x.toDouble(),
      y: y.toDouble(),
      w: cardWidth,
      h: cardHeight,
      markdown: trimmed,
      fontSize: 15.0,
      lineHeight: 1.45,
      color: inkColor,
      align: TextAlignment.left,
      opacity: 1.0,
      cardTint: _meta.isInfinite ? CardTint.paper : CardTint.none,
    );
    final nextLayer = layer.copyWith(elements: [...layer.elements, card]);
    final after = page.copyWith(
      layers: [for (final l in page.layers) l.id == layer.id ? nextLayer : l],
    );
    _selectedIds
      ..clear()
      ..add(card.id);
    _applyPageChange(after, label: 'pin_excerpt');
    return card;
  }

  int _connectSelectedCardsImpl({ui.Color? color}) {
    if (!_requireWritable()) return 0;
    final page = _page;
    final layer = _editableLayer();
    if (page == null || layer == null || _selectedIds.length < 2) return 0;

    final cards = <CanvasElement>[];
    final connectors = <StrokeElement>[];
    final existingPairs = <String>{};
    for (final l in page.layers) {
      if (!l.visible) continue;
      for (final el in l.elements) {
        if (el is StrokeElement && el.isConnector) {
          connectors.add(el);
          existingPairs.add('${el.fromElementId}->${el.toElementId}');
        } else if (_selectedIds.contains(el.id) &&
            (el is TextElement || el is ImageElement || el is AttachmentElement)) {
          cards.add(el);
        }
      }
    }
    // Skip docked [[Book#pN]] captions paired with a selected visual image so
    // we connect card-to-card rather than image-to-its-own-caption.
    final captionPairs = detectVisualExcerptCaptionPairs(cards, connectors);
    final connectable = [
      for (final c in cards)
        if (!captionPairs.containsKey(c.id)) c,
    ];
    if (connectable.length < 2) return 0;
    final ordered = sortCardsInReadingOrder(connectable);
    final strokeColor = color ?? AppColors.accent;
    final created = <StrokeElement>[];
    for (var i = 0; i + 1 < ordered.length; i++) {
      final from = ordered[i];
      final to = ordered[i + 1];
      final key = '${from.id}->${to.id}';
      if (existingPairs.contains(key)) continue;
      existingPairs.add(key);
      created.add(
        StrokeElement(
          id: IdGenerator.next(),
          color: strokeColor,
          width: 2.2,
          opacity: 0.92,
          highlighter: false,
          brush: BrushKind.ballpoint,
          fromElementId: from.id,
          toElementId: to.id,
          points: buildConnectorArrowPoints(
            connectorElementBounds(from),
            connectorElementBounds(to),
          ),
        ),
      );
    }
    if (created.isEmpty) return 0;
    final nextLayer = layer.copyWith(elements: [...layer.elements, ...created]);
    final after = page.copyWith(
      layers: [for (final l in page.layers) l.id == layer.id ? nextLayer : l],
    );
    _applyPageChange(after, label: 'connect_cards');
    return created.length;
  }

  int _autoArrangeSelectedCardsImpl() {
    if (!_requireWritable()) return 0;
    _commitLiveGestures();
    final page = _page;
    if (page == null || _selectedIds.length < 2) return 0;
    final cards = <CanvasElement>[];
    final connectors = <StrokeElement>[];
    for (final layer in page.layers) {
      if (!layer.visible) continue;
      for (final el in layer.elements) {
        if (el is StrokeElement && el.isConnector) {
          connectors.add(el);
        } else if (!layer.locked &&
            _selectedIds.contains(el.id) &&
            (el is TextElement || el is ImageElement || el is AttachmentElement)) {
          cards.add(el);
        }
      }
    }
    if (cards.length < 2) return 0;
    final pageBounds = _meta.isInfinite
        ? null
        : ui.Rect.fromLTWH(
            16.0,
            16.0,
            math.max(64.0, page.width - 32.0),
            math.max(64.0, page.height - 32.0),
          );
    final deltas = computeAutoArrangeDeltas(
      cards,
      connectors,
      pageBounds: pageBounds,
    );
    if (deltas.isEmpty) return 0;
    final byId = {for (final c in cards) c.id: c};
    final replacements = <String, CanvasElement>{
      for (final entry in deltas.entries)
        if (byId.containsKey(entry.key))
          entry.key: byId[entry.key]!.translated(entry.value),
    };
    if (replacements.isEmpty) return 0;
    _applyPageChange(
      _replaceElements(page, replacements),
      label: 'auto_arrange',
    );
    final captionPairs = detectVisualExcerptCaptionPairs(cards, connectors);
    return math.max(1, cards.length - captionPairs.length);
  }

  ui.Color _canvasCardInkColor() =>
      _paperTone.isDark ? const ui.Color(0xFFE8E6E1) : AppColors.ink;

  PageLayer? _findWritableLayer(PageModel page) {
    final active = _editableLayer(notify: false);
    if (active != null) return active;
    for (final candidate in page.layers) {
      if (candidate.visible && !candidate.locked) return candidate;
    }
    _editableLayer(notify: true);
    return null;
  }

  TextElement? _addQuickCanvasCardImpl(
    ui.Offset worldPoint, {
    String initialMarkdown = '',
    bool startInlineEdit = true,
  }) {
    if (!_requireWritable() || !_meta.isInfinite) return null;
    if (!worldPoint.dx.isFinite || !worldPoint.dy.isFinite) return null;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return null;
    final layer = _findWritableLayer(page);
    if (layer == null) return null;
    const cardW = 340.0;
    const cardH = 60.0;
    final card = TextElement(
      id: IdGenerator.next(),
      x: worldPoint.dx - 16.0,
      y: worldPoint.dy - 22.0,
      w: cardW,
      h: cardH,
      markdown: initialMarkdown,
      fontSize: 15.5,
      lineHeight: 1.48,
      color: _canvasCardInkColor(),
      align: TextAlignment.left,
      opacity: 1.0,
      cardTint: CardTint.none,
    );
    final nextLayer = layer.copyWith(elements: [...layer.elements, card]);
    final after = page.copyWith(
      layers: [for (final l in page.layers) l.id == layer.id ? nextLayer : l],
    );
    _selectedIds
      ..clear()
      ..add(card.id);
    _applyPageChange(after, label: 'quick_canvas_card');
    onElementCommitted?.call(_pageIndex, card.id);
    if (startInlineEdit) {
      if (initialMarkdown.trim().isEmpty) {
        _ephemeralNewCardId = card.id;
        _ephemeralNewConnectorId = null;
      }
      beginInlineEditText(card.id);
    }
    return card;
  }

  String _buildSelectedCardsOutlineImpl() {
    final page = _page;
    if (page == null) return '';
    final cards = selectedTextElements;
    if (cards.isEmpty) return '';
    final connectors = <StrokeElement>[];
    for (final l in page.layers) {
      if (!l.visible) continue;
      for (final el in l.elements) {
        if (el is StrokeElement && el.isConnector) connectors.add(el);
      }
    }
    return synthesizeCardsToMarkdown(cards, connectors);
  }

  void _copySelectionImpl() {
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return;
    _clipboard.clear();
    for (final layer in page.layers) {
      for (final element in layer.elements) {
        if (_selectedIds.contains(element.id)) _clipboard.add(element);
      }
    }
    _clipboardPageId = page.id;
    _notify();
  }

  void _pasteClipboardImpl({ui.Offset? targetCenter}) {
    if (!_requireWritable()) return;
    final page = _page;
    final layer = _editableLayer();
    if (page == null || layer == null || _clipboard.isEmpty) return;
    final samePage = _clipboardPageId == page.id;
    ui.Offset shift = samePage ? const ui.Offset(12, 12) : ui.Offset.zero;
    if (targetCenter != null && _meta.isInfinite) {
      ui.Rect? clipBounds;
      for (final item in _clipboard) {
        final b = item.visualBounds;
        if (!b.isEmpty && b.isFinite) {
          clipBounds = clipBounds == null ? b : clipBounds.expandToInclude(b);
        }
      }
      if (clipBounds != null) {
        final dist = (clipBounds.center - targetCenter).distance;
        if (!samePage || dist > 480.0) {
          shift = targetCenter - clipBounds.center;
        }
      }
    }
    final idMap = <String, String>{};
    final clonedPairs = <({CanvasElement orig, CanvasElement cloned})>[];
    for (final item in _clipboard) {
      final moved = shift == ui.Offset.zero ? item : item.translated(shift);
      final cloned = _cloneWithNewId(moved);
      idMap[item.id] = cloned.id;
      clonedPairs.add((orig: item, cloned: cloned));
    }
    // Rebind pasted connectors when both of their endpoint cards were pasted
    // together so duplicating a connected cluster keeps live auto-routing!
    final newElements = <CanvasElement>[
      for (final pair in clonedPairs)
        if (pair.orig is StrokeElement &&
            (pair.orig as StrokeElement).isConnector &&
            idMap.containsKey((pair.orig as StrokeElement).fromElementId) &&
            idMap.containsKey((pair.orig as StrokeElement).toElementId))
          (pair.cloned as StrokeElement).copyWith(
            fromElementId: idMap[(pair.orig as StrokeElement).fromElementId],
            toElementId: idMap[(pair.orig as StrokeElement).toElementId],
          )
        else
          pair.cloned,
    ];
    final newLayer = layer.copyWith(elements: [...layer.elements, ...newElements]);
    final after = page.copyWith(
      layers: [for (final l in page.layers) l.id == layer.id ? newLayer : l],
    );
    _selectedIds
      ..clear()
      ..addAll(newElements.map((e) => e.id));
    _applyPageChange(after, label: 'paste');
  }

  Future<bool> _pasteClipboardSmartImpl({ui.Offset? center}) async {
    if (!_requireWritable()) return false;
    if (_clipboard.isNotEmpty) {
      pasteClipboard(targetCenter: center);
      return true;
    }
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (_disposed || readOnly) return false;
      final text = data?.text;
      if (text == null || text.trim().isEmpty) return false;
      addTextBox(
        text.trimRight(),
        center: center ?? ui.Offset.zero,
        infinite: _meta.isInfinite,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  void _deleteSelectionImpl() {
    if (!_requireWritable()) return;
    _commitLiveGestures();
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return;
    // Cascade-delete unlocked connectors whose endpoint card is being removed
    // (undoable atomically in one history step alongside the deleted cards).
    final toRemove = Set<String>.of(_selectedIds);
    for (final layer in page.layers) {
      if (layer.locked) continue;
      for (final el in layer.elements) {
        if (el is StrokeElement &&
            el.isConnector &&
            (toRemove.contains(el.fromElementId) ||
                toRemove.contains(el.toElementId))) {
          toRemove.add(el.id);
        }
      }
    }
    final after = page.copyWith(
      layers: [
        for (final layer in page.layers)
          if (layer.elements.any((element) => toRemove.contains(element.id)))
            layer.copyWith(
              elements: [
                for (final element in layer.elements)
                  if (!toRemove.contains(element.id)) element,
              ],
            )
          else
            layer,
      ],
    );
    _selectedIds.clear();
    _resetTransformState();
    _applyPageChange(after, label: 'delete');
  }

  CanvasElement _cloneWithNewId(CanvasElement element) {
    switch (element) {
      case StrokeElement():
        return StrokeElement(
          id: IdGenerator.next(),
          color: element.color,
          width: element.width,
          opacity: element.opacity,
          highlighter: element.highlighter,
          brush: element.brush,
          points: element.points,
        );
      case TextElement():
        return TextElement(
          id: IdGenerator.next(),
          x: element.x,
          y: element.y,
          w: element.w,
          h: element.h,
          markdown: element.markdown,
          fontSize: element.fontSize,
          lineHeight: element.lineHeight,
          color: element.color,
          align: element.align,
          rotation: element.rotation,
          opacity: element.opacity,
          cardTint: element.cardTint,
        );
      case ImageElement():
        return ImageElement(
          id: IdGenerator.next(),
          x: element.x,
          y: element.y,
          w: element.w,
          h: element.h,
          assetId: element.assetId,
          cropLeft: element.cropLeft,
          cropTop: element.cropTop,
          cropRight: element.cropRight,
          cropBottom: element.cropBottom,
          rotation: element.rotation,
          flipH: element.flipH,
          flipV: element.flipV,
          opacity: element.opacity,
        );
      case AttachmentElement():
        return AttachmentElement(
          id: IdGenerator.next(),
          x: element.x,
          y: element.y,
          w: element.w,
          h: element.h,
          assetId: element.assetId,
          name: element.name,
          mime: element.mime,
          size: element.size,
          rotation: element.rotation,
          opacity: element.opacity,
        );
    }
  }
}
