part of 'canvas_view.dart';

extension _CanvasViewGestures on CanvasViewState {
  bool _checkDrawingAllowed() {
    if (controller.requestDrawingAllowed()) return true;
    if (!controller.readOnly && mounted) {
      unawaited(HapticFeedback.lightImpact());
    }
    return false;
  }

  bool _checkErasingAllowed() {
    if (controller.requestErasingAllowed()) return true;
    if (!controller.readOnly && mounted) {
      unawaited(HapticFeedback.lightImpact());
    }
    return false;
  }

  ({Rect bounds, double radians})? _singleRotatedSelectionFrame() {
    final single = controller.singleSelectedElement;
    if (single == null) return null;
    final double deg = switch (single) {
      TextElement() => normalizeElementRotation(single.rotation),
      ImageElement() => normalizeElementRotation(single.rotation),
      AttachmentElement() => normalizeElementRotation(single.rotation),
      StrokeElement() => 0.0,
    };
    if (deg <= 1e-3 || (360.0 - deg) <= 1e-3) return null;
    return (bounds: single.bounds, radians: deg * math.pi / 180.0);
  }

  Offset _toSelectionLocalPoint(Offset point, Rect bounds, double radians) {
    if (radians.abs() <= 1e-4) return point;
    final pivot = bounds.center;
    final cosA = math.cos(-radians);
    final sinA = math.sin(-radians);
    final dx = point.dx - pivot.dx;
    final dy = point.dy - pivot.dy;
    return Offset(
      pivot.dx + dx * cosA - dy * sinA,
      pivot.dy + dx * sinA + dy * cosA,
    );
  }

  void _resetTextSelectionGesture() {
    _textSelecting = false;
    _textSelectMoved = false;
    _textSelectCreatedSelection = false;
    _textHandleIndex = -1;
    _textSelectStart = null;
    _textHandleGrabOffset = Offset.zero;
    if (!controller.isDisposed) controller.endSelectionHandleDrag();
  }

  void _resetRulerGesture({bool clearStroke = true}) {
    final hadLive =
        _liveInk.rulerActiveEdge != 0 || _liveInk.rulerStrokeLengthMm != null;
    _rulerPointer = -1;
    _rulerPointerKind = null;
    _rulerGesture = '';
    _rulerDragLast = null;
    if (clearStroke) {
      _rulerStrokeEdgeSign = 0;
      _rulerStrokeOrigin = null;
      _liveInk.rulerActiveEdge = 0;
      _liveInk.rulerStrokeLengthMm = null;
      if (hadLive) _notifyLiveInk();
    }
  }

  bool _tryStartRulerPointer(PointerDownEvent event, Offset point) {
    if (controller.readerMode ||
        controller.readOnly ||
        !controller.brushState.rulerOpen) {
      return false;
    }
    final ruler = controller.brushState.rulerState;
    final knob = ruler.hitTestRotateKnob(point, scale: _lastScale);
    if (knob != 0) {
      _rulerPointer = event.pointer;
      _rulerPointerKind = event.kind;
      _rulerGesture = 'rotate';
      _rulerRotateStartAngle = math.atan2(
        point.dy - ruler.center.dy,
        point.dx - ruler.center.dx,
      );
      _rulerStartAngleRadians = ruler.angleRadians;
      _rulerWasSnapped = true;
      return true;
    }
    final pointerTool = controller.effectiveToolForPointer(event.kind);
    final isDrawingTool =
        pointerTool == EditorTool.pen ||
        pointerTool == EditorTool.highlighter;
    if (ruler.hitTestBody(point, margin: isDrawingTool ? -6.0 : 6.0)) {
      _rulerPointer = event.pointer;
      _rulerPointerKind = event.kind;
      _rulerGesture = 'move';
      _rulerDragLast = point;
      return true;
    }
    return false;
  }

  void _cancelActiveGesture({bool preserveMultiTouchTap = false}) {
    _cancelQuickShapeTimer();
    _cancelHandLongPress();
    _clearLaserTrail();
    _resetRulerGesture();
    _snappedShapePoints = null;
    _quickShapeMatch = null;
    _quickShapeLastLocal = null;
    _touchStrokeStartTime = null;
    _draggingZoomBox = false;
    _zoomBoxDragLast = null;
    if (_swipePending || _swiping) {
      _endSwipe(cancelled: true);
      _resetHandGesture();
    }
    if (_drawing) {
      _drawing = false;
      _points.clear();
      _pressures.clear();
      _liveRawTip = null;
      _drawingNotifier.value = false;
      _notifyLiveInk();
    }
    if (_shaping) {
      _setState(_clearShapeGesture);
    }
    if (_erasing) {
      _erasing = false;
      _invertedEraser = false;
      _eraseLast = null;
      _eraserCursor = null;
      _notifyLiveInk();
      controller.eraseEnd();
    }
    if (_selecting) {
      if (_selectGesture == 'move' ||
          _selectGesture == 'scale' ||
          _selectGesture == 'rotate' ||
          _selectGesture == 'reflow') {
        controller.endSelectionTransform();
      }
      _resetSelectionGesture();
    }
    if (_textSelecting) {
      if (_textSelectCreatedSelection && !controller.isDisposed) {
        controller.clearTextSelection();
      }
      _resetTextSelectionGesture();
    }
    if (_panning) {
      _setState(() => _panning = false);
      _panLast = null;
      _middlePan = false;
      _middlePanPointer = -1;
      _middleLast = null;
      _resetHandGesture();
    }
    _toolPointer = null;
    _toolKind = null;
    _activePointerTool = null;
    _draggingZoomBox = false;
    _zoomBoxDragLast = null;
    if (!preserveMultiTouchTap) {
      _touchTapStarts.clear();
      _touchTapMaxCount = 0;
    }
  }

  void _onDown(PointerDownEvent event) {
    Focus.maybeOf(context)?.requestFocus();
    if (event.kind == PointerDeviceKind.touch) {
      // Do not let a palm/finger contact interrupt an active stylus or mouse
      // gesture on the same canvas (including stylus ruler repositioning).
      if ((_toolPointer != null && _toolKind != PointerDeviceKind.touch) ||
          (_rulerPointer != -1 &&
              _rulerPointerKind != null &&
              _rulerPointerKind != PointerDeviceKind.touch)) {
        return;
      }
      _touches[event.pointer] = event.localPosition;
      if (_touches.length == 1) {
        _touchTapDownTime = DateTime.now();
        _touchTapStarts
          ..clear()
          ..[event.pointer] = event.localPosition;
        _touchTapMaxCount = 1;
        _touchTapMoved = false;
      } else {
        _touchTapStarts[event.pointer] = event.localPosition;
        if (_touches.length > _touchTapMaxCount) {
          _touchTapMaxCount = _touches.length;
        }
      }
      if (_touches.length >= 2) {
        if (!_viewGesture) _startViewGesture();
        return;
      }
    }
    // Palm-before-stylus preemption: if a stylus touches down within 120ms of
    // a stray touch stroke, cancel the stray touch stroke cleanly.
    if ((event.kind == PointerDeviceKind.stylus ||
            event.kind == PointerDeviceKind.invertedStylus) &&
        _drawing &&
        _toolKind == PointerDeviceKind.touch &&
        _touchStrokeStartTime != null &&
        DateTime.now().difference(_touchStrokeStartTime!) <=
            const Duration(milliseconds: 120)) {
      _cancelQuickShapeTimer();
      _drawing = false;
      _drawingNotifier.value = false;
      _points.clear();
      _pressures.clear();
      _liveRawTip = null;
      _snappedShapePoints = null;
      _quickShapeMatch = null;
      _quickShapeLastLocal = null;
      _touchStrokeStartTime = null;
      _toolPointer = null;
      _toolKind = null;
      _touches.clear();
      _resetRulerGesture();
      _notifyLiveInk();
    }
    if (event.kind == PointerDeviceKind.mouse &&
        (event.buttons & kMiddleMouseButton) != 0) {
      _cancelActiveGesture();
      _middlePan = true;
      _middlePanPointer = event.pointer;
      _middleLast = event.localPosition;
      return;
    }
    if (event.kind == PointerDeviceKind.mouse &&
        (event.buttons & kPrimaryButton) == 0) {
      if (_shaping) {
        _setState(_clearShapeGesture);
        _toolPointer = null;
        _toolKind = null;
      }
      return;
    }
    // Inverted stylus end acts as a temporary eraser without changing tool.
    final effectiveTool = controller.effectiveToolForPointer(event.kind);
    if (event.kind == PointerDeviceKind.invertedStylus &&
        effectiveTool != EditorTool.eraser &&
        _interactionPolicy.allowsInkMutation) {
      if (!_checkErasingAllowed()) return;
      final point = _toPage(event.localPosition);
      _toolPointer = event.pointer;
      _toolKind = event.kind;
      _invertedEraser = true;
      _erasing = true;
      _eraseLast = point;
      _eraserCursor = point;
      controller.eraseBegin();
      controller.eraseAt(point);
      _notifyLiveInk();
      return;
    }
    _activePointerTool = effectiveTool;
    if (effectiveTool == EditorTool.hand) {
      final handPagePt = _toPage(event.localPosition);
      if (controller.readerMode &&
          controller.meta.isBook &&
          controller.hasTextSelection) {
        final handle = _hitTextHandle(handPagePt);
        if (handle >= 0) {
          _cancelHandLongPress();
          _handLongPressTriggered = false;
          _toolPointer = event.pointer;
          _toolKind = event.kind;
          _activePointerTool = EditorTool.textSelect;
          _textSelecting = true;
          _textHandleIndex = handle;
          _textSelectCreatedSelection = false;
          _textSelectStart = handPagePt;
          _textSelectMoved = false;
          _textHandleGrabOffset = _computeHandleGrabOffset(handle, handPagePt);
          controller.beginSelectionHandleDrag(isStart: handle == 0);
          return;
        }
      }
      if (_tryStartRulerPointer(event, handPagePt)) {
        return;
      }
      // Allow dragging the Zoom Window target box directly on the main canvas.
      if (!_isInfinite &&
          _interactionPolicy.allowsInkMutation &&
          controller.brushState.zoomWindowOpen) {
        if (controller.brushState.zoomWindowBox.inflate(10 / math.max(_lastScale, 0.25)).contains(handPagePt)) {
          _draggingZoomBox = true;
          _zoomBoxDragLast = handPagePt;
          _handPointer = event.pointer;
          return;
        }
      }
      _cancelHandLongPress();
      _handLongPressTriggered = false;
      _handPointer = event.pointer;
      _handDownLocal = event.localPosition;
      _handMovedEnough = false;
      if (controller.readerMode &&
          controller.meta.isBook &&
          controller.currentSourceIndex != null) {
        final downPos = event.localPosition;
        _handLongPressTimer = Timer(
          const Duration(milliseconds: 450),
          () => _onHandLongPress(downPos),
        );
      }
      if (_canSwipePage(event)) {
        _swipePending = true;
        _swiping = false;
        _swipePointer = event.pointer;
        _swipeStart = event.localPosition;
        _swipeDx = 0;
        _swipeSamples
          ..clear()
          ..add((dx: 0, time: event.timeStamp));
        return;
      }
      _setState(() => _panning = true);
      _panLast = event.localPosition;
      return;
    }
    final point = _toPage(event.localPosition);
    if (_tryStartRulerPointer(event, point)) {
      return;
    }
    switch (effectiveTool) {
      case EditorTool.select:
        _toolPointer = event.pointer;
        _toolKind = event.kind;
        _pointerSelectDown(point);
      case EditorTool.textSelect:
        _toolPointer = event.pointer;
        _toolKind = event.kind;
        _pointerTextSelectDown(point);
      case EditorTool.eraser:
        if (!_checkErasingAllowed()) return;
        _toolPointer = event.pointer;
        _toolKind = event.kind;
        _invertedEraser = false;
        _erasing = true;
        _eraseLast = point;
        _eraserCursor = point;
        controller.eraseBegin();
        controller.eraseAt(point);
        _notifyLiveInk();
      case EditorTool.pen:
      case EditorTool.highlighter:
        if (!_checkDrawingAllowed()) return;
        _toolPointer = event.pointer;
        _toolKind = event.kind;
        _cancelQuickShapeTimer();
        _snappedShapePoints = null;
        _quickShapeMatch = null;
        _quickShapeLastLocal = event.localPosition;
        _touchStrokeStartTime =
            event.kind == PointerDeviceKind.touch ? DateTime.now() : null;
        final isHighlighter = effectiveTool == EditorTool.highlighter;
        final strokeColor = isHighlighter
            ? controller.highlighterColor
            : controller.penColor;
        final strokeWidth = isHighlighter
            ? controller.highlighterWidth
            : controller.penWidth;
        final activeBrush = isHighlighter
            ? BrushKind.ballpoint
            : controller.brushState.penBrush;
        _smoother.smoothing = controller.brushState.inkSmoothing;
        _smoother.reset();
        final isNonStylus =
            event.kind == PointerDeviceKind.touch ||
            event.kind == PointerDeviceKind.mouse;
        var strokeStartPt = point;
        _rulerStrokeEdgeSign = 0;
        _rulerStrokeOrigin = null;
        if (!controller.readerMode && controller.brushState.rulerOpen) {
          final ruler = controller.brushState.rulerState;
          final proj = ruler.projectDrawingPoint(
            point,
            snapMargin: 16.0 / math.max(_lastScale, 0.25),
            penHalfWidth: strokeWidth * 0.5 + 1.0,
          );
          if (proj.snapped) {
            strokeStartPt = proj.projected;
            _rulerStrokeEdgeSign = proj.edgeSign;
            _rulerStrokeOrigin = proj.projected;
            _liveInk.rulerActiveEdge = proj.edgeSign;
            _liveInk.rulerStrokeLengthMm = 0.0;
            unawaited(HapticFeedback.selectionClick());
          }
        }
        final firstSample = _smoother.sample(
          strokeStartPt,
          _pressureOf(event),
          event.timeStamp,
          simulateVelocityPressure:
              !isHighlighter &&
              (activeBrush == BrushKind.fountain ||
                  activeBrush == BrushKind.brush ||
                  activeBrush == BrushKind.pencil),
          forceVelocityPressure: isNonStylus,
        );
        _drawing = true;
        _drawingHighlighter = isHighlighter;
        _drawingBrush = activeBrush;
        _drawingColor = strokeColor;
        _drawingWidth = strokeWidth;
        _points
          ..clear()
          ..add(firstSample.point);
        _pressures
          ..clear()
          ..add(firstSample.pressure);
        _liveRawTip = strokeStartPt;
        _drawingNotifier.value = true;
        _notifyLiveInk();
      case EditorTool.shape:
        if (!_checkDrawingAllowed()) return;
        final page = controller.page;
        if (page == null) return;
        _toolPointer = event.pointer;
        _toolKind = event.kind;
        _setState(() {
          _shaping = true;
          _shapeStart = point;
          _shapeKind = controller.shapeKind;
          _shapePreview = const [];
          _shapePage = page;
          _shapeMinimumExtent = _shapeMinExtentForScale(_lastScale);
          _drawingColor = controller.penColor;
          _drawingWidth = controller.penWidth;
          _drawingHighlighter = false;
        });
      case EditorTool.laser:
        _toolPointer = event.pointer;
        _toolKind = event.kind;
        _laserDrawing = true;
        _laserStrokeGen++;
        _laserTrail.add((
          point: point,
          timeMs: DateTime.now().millisecondsSinceEpoch,
          strokeId: _laserStrokeGen,
        ));
        _ensureLaserTicker();
        _notifyLiveInk();
      case EditorTool.hand:
        break;
    }
  }

  bool _canSwipePage(PointerDownEvent event) {
    if (_isInfinite || !_atFitZoom) return false;
    if (event.kind == PointerDeviceKind.touch ||
        event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus) {
      return true;
    }
    return (event.buttons & kPrimaryButton) != 0;
  }

  void _onMove(PointerMoveEvent event) {
    if (_touches.containsKey(event.pointer)) {
      _touches[event.pointer] = event.localPosition;
      final startPos = _touchTapStarts[event.pointer];
      if (startPos != null &&
          (event.localPosition - startPos).distance > 14.0) {
        _touchTapMoved = true;
      }
    }
    if (_middlePan) {
      final last = _middleLast;
      if (last != null) _panBy(event.localPosition - last);
      _middleLast = event.localPosition;
      return;
    }
    if (_viewGesture) {
      if (_touches.containsKey(event.pointer)) {
        _updateViewGesture();
      }
      return;
    }
    if (_invertedEraser) {
      if (!_erasing || event.pointer != _toolPointer) return;
      final point = _toPage(event.localPosition);
      final prev = _eraseLast ?? point;
      if ((point - prev).distance > 1.0 / math.max(_lastScale, 0.01)) {
        _eraseLast = point;
        controller.eraseSegment(prev, point);
      }
      _eraserCursor = point;
      _notifyLiveInk();
      return;
    }
    if (_draggingZoomBox && event.pointer == _handPointer) {
      final pagePt = _toPage(event.localPosition);
      final prev = _zoomBoxDragLast;
      if (prev != null) {
        controller.brushState.moveZoomWindowBy(
          pagePt - prev,
          pageSize: _pageSize,
        );
      }
      _zoomBoxDragLast = pagePt;
      return;
    }
    if (_swipePending || _swiping) {
      if (event.pointer != _swipePointer) return;
      final delta = event.localPosition - _swipeStart;
      if (_swipePending) {
        if (delta.distance < 8) return;
        _cancelHandLongPress();
        _handMovedEnough = true;
        if (delta.dx.abs() >= delta.dy.abs() * 1.15) {
          _swipePending = false;
          _swiping = true;
        } else {
          _swipePending = false;
          _panLast = event.localPosition;
          _setState(() => _panning = true);
          return;
        }
      }
      _swipeSamples.add((dx: delta.dx, time: event.timeStamp));
      while (_swipeSamples.length > 2 &&
          event.timeStamp - _swipeSamples.first.time > const Duration(milliseconds: 120)) {
        _swipeSamples.removeAt(0);
      }
      _swipeDx = delta.dx;
      return;
    }
    if (_panning) {
      if (_handPointer != -1 && event.pointer != _handPointer) return;
      final down = _handDownLocal;
      if (!_handMovedEnough) {
        if (down != null && (event.localPosition - down).distance <= 8) {
          return;
        }
        _cancelHandLongPress();
        _handMovedEnough = true;
        _panLast = down ?? _panLast;
      }
      final last = _panLast;
      if (last != null) _panBy(event.localPosition - last);
      _panLast = event.localPosition;
      return;
    }
    final point = _toPage(event.localPosition);
    if (_rulerPointer != -1 && event.pointer == _rulerPointer) {
      final ruler = controller.brushState.rulerState;
      if (_rulerGesture == 'move') {
        final last = _rulerDragLast;
        if (last != null) {
          final next = ruler.copyWith(center: ruler.center + (point - last));
          controller.brushState.setRulerState(next);
        }
        _rulerDragLast = point;
      } else if (_rulerGesture == 'rotate') {
        final currAngle = math.atan2(
          point.dy - ruler.center.dy,
          point.dx - ruler.center.dx,
        );
        final rawAngle =
            _rulerStartAngleRadians + (currAngle - _rulerRotateStartAngle);
        final snap = CanvasRulerState.snapAngle(
          rawAngle,
          strict15Deg: HardwareKeyboard.instance.isShiftPressed,
        );
        if (snap.snapped && !_rulerWasSnapped) {
          unawaited(HapticFeedback.selectionClick());
        }
        _rulerWasSnapped = snap.snapped;
        final next = ruler.copyWith(angleRadians: snap.radians);
        controller.brushState.setRulerState(next);
      }
      return;
    }
    final activeTool = _activePointerTool ?? controller.tool;
    switch (activeTool) {
      case EditorTool.select:
        if (event.pointer != _toolPointer) return;
        _pointerSelectMove(point);
      case EditorTool.textSelect:
        if (event.pointer != _toolPointer) return;
        _pointerTextSelectMove(point, event.localPosition);
      case EditorTool.eraser:
        if (!_erasing || event.pointer != _toolPointer) return;
        final prev = _eraseLast ?? point;
        if ((point - prev).distance > 1.0 / math.max(_lastScale, 0.01)) {
          _eraseLast = point;
          controller.eraseSegment(prev, point);
        }
        _eraserCursor = point;
        _notifyLiveInk();
      case EditorTool.pen:
      case EditorTool.highlighter:
        if (!_drawing || event.pointer != _toolPointer) return;
        if (_quickShapeMatch != null) {
          _snappedShapePoints = refineQuickShape(_quickShapeMatch!, point);
          _notifyLiveInk();
          return;
        }
        final isNonStylus =
            event.kind == PointerDeviceKind.touch ||
            event.kind == PointerDeviceKind.mouse;
        var sampleInput = point;
        if (_rulerStrokeEdgeSign != 0 && controller.brushState.rulerOpen) {
          final ruler = controller.brushState.rulerState;
          final proj = ruler.projectDrawingPoint(
            point,
            lockedEdgeSign: _rulerStrokeEdgeSign,
            penHalfWidth: _drawingWidth * 0.5 + 1.0,
          );
          sampleInput = proj.projected;
          if (_rulerStrokeOrigin != null) {
            _liveInk.rulerStrokeLengthMm =
                (sampleInput - _rulerStrokeOrigin!).distance /
                kPointsPerMillimeter;
          }
        }
        final sample = _smoother.sample(
          sampleInput,
          _pressureOf(event),
          event.timeStamp,
          simulateVelocityPressure:
              !_drawingHighlighter &&
              (_drawingBrush == BrushKind.fountain ||
                  _drawingBrush == BrushKind.brush ||
                  _drawingBrush == BrushKind.pencil),
          forceVelocityPressure: isNonStylus,
        );
        _points.add(sample.point);
        _pressures.add(sample.pressure);
        _liveRawTip = sampleInput;
        if (_quickShapeLastLocal == null ||
            (event.localPosition - _quickShapeLastLocal!).distance > 6.0) {
          _quickShapeLastLocal = event.localPosition;
          _scheduleQuickShapeTimer();
        }
        _notifyLiveInk();
      case EditorTool.shape:
        if (!_shaping || event.pointer != _toolPointer) return;
        if (!identical(_shapePage, controller.page)) {
          _clearShapeGesture();
          _toolPointer = null;
          _toolKind = null;
          _notifyLiveInk();
          return;
        }
        final start = _shapeStart;
        if (start == null) return;
        final kind = _shapeKind ?? controller.shapeKind;
        _shapePreview = shapePolyline(
              kind,
              start,
              point,
              minimumExtent: _shapeMinimumExtent,
              constrain: HardwareKeyboard.instance.isShiftPressed,
            ) ??
            const <Offset>[];
        _notifyLiveInk();
      case EditorTool.laser:
        if (!_laserDrawing || event.pointer != _toolPointer) return;
        _laserTrail.add((
          point: point,
          timeMs: DateTime.now().millisecondsSinceEpoch,
          strokeId: _laserStrokeGen,
        ));
        if (_laserTrail.length > 180) {
          _laserTrail.removeRange(0, _laserTrail.length - 180);
        }
        _ensureLaserTicker();
        _notifyLiveInk();
      case EditorTool.hand:
        break;
    }
  }

  void _onUp(PointerUpEvent event) {
    if (_middlePan &&
        (_middlePanPointer == -1 || event.pointer == _middlePanPointer)) {
      _middlePan = false;
      _middlePanPointer = -1;
      _middleLast = null;
      return;
    }
    final wasTouch = _touches.remove(event.pointer) != null;
    if (_viewGesture) {
      if (_touches.length < 2) {
        // Keep any remaining touch tracked so a subsequent second finger can
        // start a fresh pinch instead of being treated as a single-finger tool
        // gesture.
        _viewGesture = false;
      }
      if (wasTouch && _touches.isEmpty) {
        _maybeHandleMultiFingerTap();
      }
      return;
    }
    if (wasTouch && _touches.isEmpty) {
      _maybeHandleMultiFingerTap();
    }
    if (_draggingZoomBox && event.pointer == _handPointer) {
      _draggingZoomBox = false;
      _zoomBoxDragLast = null;
      _handPointer = -1;
      return;
    }
    if (_rulerPointer != -1 && event.pointer == _rulerPointer) {
      _resetRulerGesture(clearStroke: false);
      return;
    }
    if (_invertedEraser && event.pointer == _toolPointer) {
      _toolPointer = null;
      _toolKind = null;
      _invertedEraser = false;
      if (_erasing) {
        _erasing = false;
        _eraseLast = null;
        _eraserCursor = null;
        _notifyLiveInk();
        controller.eraseEnd();
      }
      return;
    }
    if (_swipePending || _swiping) {
      if (event.pointer == _swipePointer) {
        final suppressed = _handLongPressTriggered;
        if (_swipePending) {
          final isHand =
              (_activePointerTool ?? controller.tool) == EditorTool.hand;
          final localPosition = event.localPosition;
          _endSwipe(cancelled: true);
          _resetHandGesture();
          _activePointerTool = null;
          if (isHand && !suppressed) _handleHandTap(localPosition);
        } else {
          _swipePending = false;
          _finishSwipe(_toPageDelta(event.localPosition - _swipeStart), event.timeStamp);
          _resetHandGesture();
          _activePointerTool = null;
        }
      }
      return;
    }
    if (_panning && (_handPointer == -1 || event.pointer == _handPointer)) {
      final suppressed = _handLongPressTriggered;
      final wasTap = !_handMovedEnough &&
          !suppressed &&
          (_handPointer == -1 || event.pointer == _handPointer);
      final localPosition = event.localPosition;
      final isHand =
          (_activePointerTool ?? controller.tool) == EditorTool.hand;
      _setState(() => _panning = false);
      _resetHandGesture();
      _activePointerTool = null;
      if (wasTap && isHand) {
        _handleHandTap(localPosition);
      }
      return;
    }
    if (_handLongPressTriggered && event.pointer == _handPointer) {
      _resetHandGesture();
      _activePointerTool = null;
      return;
    }
    final point = _toPage(event.localPosition);
    final activeTool = _activePointerTool ?? controller.tool;
    if (event.pointer == _toolPointer) {
      _activePointerTool = null;
    }
    switch (activeTool) {
      case EditorTool.select:
        if (event.pointer != _toolPointer) return;
        _toolPointer = null;
        _toolKind = null;
        _pointerSelectUp(point);
      case EditorTool.textSelect:
        if (event.pointer != _toolPointer) return;
        _toolPointer = null;
        _toolKind = null;
        _pointerTextSelectUp(point);
      case EditorTool.eraser:
        if (event.pointer != _toolPointer) return;
        _toolPointer = null;
        _toolKind = null;
        if (_erasing) {
          _erasing = false;
          _eraseLast = null;
          _eraserCursor = null;
          _notifyLiveInk();
          controller.eraseEnd();
        }
      case EditorTool.pen:
      case EditorTool.highlighter:
        if (event.pointer != _toolPointer) return;
        _toolPointer = null;
        _toolKind = null;
        _cancelQuickShapeTimer();
        _touchStrokeStartTime = null;
        if (!_drawing) return;
        final snapped = _snappedShapePoints;
        final wasRulerSnapped = _rulerStrokeEdgeSign != 0;
        final finalRawTip = _liveRawTip;
        _liveRawTip = null;
        var points = snapped != null
            ? List<Offset>.from(snapped)
            : List<Offset>.from(_points);
        var pressures = snapped != null
            ? List<double>.filled(snapped.length, 1.0)
            : List<double>.from(_pressures);
        final highlighter = _drawingHighlighter;
        final brush = _drawingBrush;
        final strokeWidth = _drawingWidth;
        if (!highlighter &&
            snapped == null &&
            finalRawTip != null &&
            points.isNotEmpty) {
          final gap = (finalRawTip - points.last).distance;
          if (gap > 0.5 && gap < 60.0) {
            points.add(finalRawTip);
            pressures.add(pressures.isNotEmpty ? pressures.last : 1.0);
          }
        }
        _snappedShapePoints = null;
        _quickShapeMatch = null;
        _quickShapeLastLocal = null;
        _rulerStrokeEdgeSign = 0;
        _rulerStrokeOrigin = null;
        _liveInk.rulerActiveEdge = 0;
        _liveInk.rulerStrokeLengthMm = null;
        _drawing = false;
        _points.clear();
        _pressures.clear();
        _drawingNotifier.value = false;
        _notifyLiveInk();
        if (points.isNotEmpty) {
          final processed = postProcessCompletedStroke(
            points: points,
            pressures: pressures,
            highlighter: highlighter,
            brush: brush,
            strokeWidth: strokeWidth,
            wasQuickShapeSnapped: snapped != null,
            wasRulerSnapped: wasRulerSnapped,
            scribbleToEraseEnabled: controller.brushState.scribbleToErase,
            smartStraightHighlighterEnabled:
                controller.brushState.smartStraightHighlighter,
            tryScribbleErase: (scribblePts, radius) =>
                controller.scribbleEraseIntersectingStrokes(
                  scribblePts,
                  extraRadius: radius,
                ),
          );
          if (processed.erasedCount > 0) {
            unawaited(HapticFeedback.mediumImpact());
            _showFeedbackBadge(
              context.l10n.scribbleErased(processed.erasedCount),
            );
            break;
          }
          final commitBrush = snapped != null
              ? ((brush == BrushKind.dashed || brush == BrushKind.tape)
                    ? brush
                    : BrushKind.ballpoint)
              : brush;
          controller.addStroke(
            processed.points,
            processed.pressures,
            highlighter,
            brush: commitBrush,
          );
        }
      case EditorTool.shape:
        if (event.pointer != _toolPointer) return;
        _toolPointer = null;
        _toolKind = null;
        if (!_shaping) return;
        final start = _shapeStart;
        final kind = _shapeKind ?? controller.shapeKind;
        final page = _shapePage;
        final minimumExtent = _shapeMinimumExtent;
        final currentPage = controller.page;
        _setState(_clearShapeGesture);
        if (start != null &&
            !controller.isDisposed &&
            currentPage != null &&
            identical(page, currentPage)) {
          controller.addShape(
            kind: kind,
            start: start,
            end: point,
            minimumExtent: minimumExtent,
            constrain: HardwareKeyboard.instance.isShiftPressed,
          );
        }
      case EditorTool.laser:
        if (event.pointer != _toolPointer) return;
        _toolPointer = null;
        _toolKind = null;
        _laserDrawing = false;
      case EditorTool.hand:
        break;
    }
  }

  void _maybeHandleMultiFingerTap() {
    final downAt = _touchTapDownTime;
    final maxCount = _touchTapMaxCount;
    final moved = _touchTapMoved;
    _touchTapDownTime = null;
    _touchTapMaxCount = 0;
    _touchTapMoved = false;
    _touchTapStarts.clear();
    if (moved || downAt == null || maxCount < 2 || maxCount > 3) return;
    if (!controller.brushState.multiFingerGestures ||
        !_interactionPolicy.allowsMultiFingerUndo ||
        controller.isDisposed ||
        controller.readOnly) {
      return;
    }
    if (DateTime.now().difference(downAt) > const Duration(milliseconds: 260)) {
      return;
    }
    if (maxCount == 2 && controller.canUndo) {
      controller.undo();
      unawaited(HapticFeedback.selectionClick());
      _showFeedbackBadge(context.l10n.undo);
    } else if (maxCount == 3 && controller.canRedo) {
      controller.redo();
      unawaited(HapticFeedback.selectionClick());
      _showFeedbackBadge(context.l10n.redo);
    }
  }

  void _handleHandTap(Offset localPosition) {
    if ((_activePointerTool ?? controller.tool) != EditorTool.hand) return;
    if (controller.hasTextSelection) {
      controller.clearTextSelection();
      return;
    }
    final pagePoint = _toPage(localPosition);
    // Ephemeral Study Tape peel/cover works in BOTH Annotate and Reader modes.
    if (controller.pageHasTapeStrokes && controller.tryToggleTapeAt(pagePoint)) {
      unawaited(HapticFeedback.selectionClick());
      return;
    }
    if (controller.meta.isBook && controller.readerMode) {
      final links = controller.currentBookLinks;
      if (links.isNotEmpty) {
        final tolerance = 4 / math.max(_lastScale, 0.01);
        for (final link in links.reversed) {
          if (link.rect.inflate(tolerance).contains(pagePoint)) {
            _activateBookLink(link);
            return;
          }
        }
      }
    }
    if (widget.onOpenWikiLink != null) {
      final wikiTarget = controller.hitTestWikiLinkAt(pagePoint);
      if (wikiTarget != null) {
        unawaited(HapticFeedback.selectionClick());
        widget.onOpenWikiLink!(wikiTarget);
        return;
      }
    }
    if (!controller.readerMode &&
        !controller.readOnly &&
        controller.tryToggleTaskCheckboxAt(pagePoint)) {
      unawaited(HapticFeedback.selectionClick());
      return;
    }
    // Tap-Stroke-to-Seek during active Audio Note playback/review!
    if (widget.onAudioSeekElementTap != null) {
      final page = controller.page;
      if (page != null) {
        final hitTol = math.max(10.0, 14.0 / math.max(_lastScale, 0.25));
        for (final layer in page.layers.reversed) {
          if (!layer.visible) continue;
          for (final el in layer.elements.reversed) {
            if (el is StrokeElement &&
                strokeTouches(el, pagePoint, hitTol + el.width * 0.5)) {
              if (widget.onAudioSeekElementTap!(el.id)) {
                unawaited(HapticFeedback.selectionClick());
                return;
              }
            } else if (el is TextElement &&
                rotatedRectContains(el.bounds, el.rotation, pagePoint)) {
              if (widget.onAudioSeekElementTap!(el.id)) {
                unawaited(HapticFeedback.selectionClick());
                return;
              }
            }
          }
        }
      }
    }
    if (!controller.readerMode) {
      final now = DateTime.now();
      final prevTime = _lastHandTapTime;
      final prevPos = _lastHandTapPos;
      if (prevTime != null &&
          prevPos != null &&
          now.difference(prevTime) <= const Duration(milliseconds: 280) &&
          (localPosition - prevPos).distance <= 24.0) {
        _lastHandTapTime = null;
        _lastHandTapPos = null;
        // Double-tap on a TextElement in Hand mode opens direct inline editing!
        if (!controller.readOnly) {
          final page = controller.page;
          if (page != null) {
            for (final layer in page.layers.reversed) {
              if (!layer.visible || layer.locked) continue;
              for (final el in layer.elements.reversed) {
                if (el is TextElement &&
                    rotatedRectContains(el.bounds, el.rotation, pagePoint, inflate: 4)) {
                  unawaited(HapticFeedback.selectionClick());
                  controller.beginInlineEditText(el.id);
                  return;
                }
              }
            }
          }
        }
        if (_isInfinite && !controller.readOnly) {
          unawaited(HapticFeedback.selectionClick());
          controller.addQuickCanvasCard(pagePoint);
          return;
        }
        unawaited(HapticFeedback.selectionClick());
        if (_atFitZoom) {
          _animateZoomAt(localPosition, 2.2);
        } else {
          animateResetToFit();
        }
        return;
      }
      _lastHandTapTime = now;
      _lastHandTapPos = localPosition;
      return;
    }
    if (_isInfinite) return;
    final width = _viewportSize.width;
    if (width > 0) {
      final edge = (width * 0.18).clamp(64.0, 120.0).toDouble();
      if (_atFitZoom) {
        if (localPosition.dx <= edge) {
          if (controller.previousSummary != null) {
            unawaited(_turnPageFromCanvas(-1));
          }
          return;
        }
        if (localPosition.dx >= width - edge) {
          if (controller.nextSummary != null) {
            unawaited(_turnPageFromCanvas(1));
          }
          return;
        }
      }
    }
    widget.onReaderChromeToggle?.call();
  }

  void _activateBookLink(BookLink link) {
    if (link.external) {
      // External links are never opened automatically; let the UI show a safe
      // dialog with the URL and a copy action.
      widget.onExternalLinkTap?.call(link);
      return;
    }
    if (link.pageIndex == null) return;
    unawaited(_followInternalBookLink(link));
  }

  Future<void> _followInternalBookLink(BookLink link) async {
    final navigated = await controller.goToBookLink(link);
    if (!navigated && controller.saveStatus == SaveStatus.failed) {
      widget.onSaveFailure?.call();
    }
  }

  Offset _toPageDelta(Offset delta) => delta / _lastScale;

  void _finishSwipe(Offset pageDelta, Duration timeStamp) {
    final dx = _swipeDx;
    final cutoff = timeStamp - const Duration(milliseconds: 120);
    _swipeSamples.removeWhere((sample) => sample.time < cutoff);
    final velocity = _swipeVelocity();
    _setState(() {
      _swiping = false;
      _swipePointer = -1;
      _swipeDx = 0;
    });
    final threshold = math.max(72.0, _viewportSize.width * 0.25);
    final isFling = velocity.abs() >= 700 && dx.abs() >= 40;
    final direction = dx < 0 ? 1 : -1;
    final flingMatches = (direction == 1 && velocity < 0) || (direction == -1 && velocity > 0);
    final targetAvailable = direction == 1
        ? controller.nextSummary != null
        : controller.previousSummary != null;
    if ((dx.abs() >= threshold || (isFling && flingMatches)) && targetAvailable) {
      unawaited(_turnPageFromCanvas(direction));
    }
    _swipeSamples.clear();
  }

  void _endSwipe({required bool cancelled}) {
    _swipePending = false;
    _swiping = false;
    _swipePointer = -1;
    _swipeSamples.clear();
    if (_swipeDx != 0) _setState(() => _swipeDx = 0);
  }

  double _swipeVelocity() {
    if (_swipeSamples.length < 2) return 0;
    final first = _swipeSamples.first;
    final last = _swipeSamples.last;
    final micros = (last.time - first.time).inMicroseconds;
    if (micros < 1000) return 0;
    return (last.dx - first.dx) * 1000000 / micros;
  }

  void _cancelPointer(int pointer) {
    _touches.remove(pointer);
    _touchTapStarts.remove(pointer);
    if (_touchTapStarts.isEmpty) {
      _touchTapMaxCount = 0;
    }
    if (_draggingZoomBox && (_handPointer == -1 || pointer == _handPointer)) {
      _draggingZoomBox = false;
      _zoomBoxDragLast = null;
    }
    if (_middlePan &&
        (_middlePanPointer == -1 || pointer == _middlePanPointer)) {
      _middlePan = false;
      _middlePanPointer = -1;
      _middleLast = null;
      return;
    }
    if ((_swipePending || _swiping) && pointer == _swipePointer) {
      _endSwipe(cancelled: true);
      _resetHandGesture();
      return;
    }
    if (_viewGesture) {
      if (_touches.length < 2) {
        _viewGesture = false;
      }
      return;
    }
    if (_rulerPointer != -1 && pointer == _rulerPointer) {
      _resetRulerGesture(clearStroke: false);
      return;
    }
    if (_panning && (_handPointer == -1 || pointer == _handPointer)) {
      _setState(() => _panning = false);
      _resetHandGesture();
      return;
    }
    if (_toolPointer != null && pointer != _toolPointer) return;
    _toolPointer = null;
    _toolKind = null;
    _activePointerTool = null;
    _cancelQuickShapeTimer();
    _resetRulerGesture();
    _snappedShapePoints = null;
    _quickShapeMatch = null;
    _quickShapeLastLocal = null;
    _clearLaserTrail();
    _touchStrokeStartTime = null;
    if (_erasing) {
      _erasing = false;
      _invertedEraser = false;
      _eraseLast = null;
      _eraserCursor = null;
      _notifyLiveInk();
      controller.eraseEnd();
    }
    if (_drawing) {
      _drawing = false;
      _points.clear();
      _pressures.clear();
      _liveRawTip = null;
      _drawingNotifier.value = false;
      _notifyLiveInk();
    }
    if (_shaping) {
      _setState(_clearShapeGesture);
    }
    if (_selecting) {
      if (_selectGesture == 'move' ||
          _selectGesture == 'scale' ||
          _selectGesture == 'rotate' ||
          _selectGesture == 'reflow') {
        controller.endSelectionTransform();
      }
      _resetSelectionGesture();
    }
    if (_textSelecting) {
      if (_textSelectCreatedSelection && !controller.isDisposed) {
        controller.clearTextSelection();
      }
      _resetTextSelectionGesture();
    }
  }

  double _pressureOf(PointerEvent event) {
    final pressure = event.pressure;
    if (pressure.isNaN || pressure <= 0) return 1.0;
    return pressure.clamp(0.05, 1.0).toDouble();
  }

  int _hitTextHandle(Offset pagePoint) {
    final start = controller.selectionStart;
    final end = controller.selectionEnd;
    if (start == null || end == null) return -1;
    final quads = controller.selectedTextQuads;
    final startAnchor = quads.isNotEmpty ? quads.first.ll : start;
    final endAnchor = quads.isNotEmpty ? quads.last.lr : end;
    final safeScale = math.max(_lastScale, 0.01);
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

  Offset _computeHandleGrabOffset(int handle, Offset pagePoint) {
    final quads = controller.selectedTextQuads;
    if (quads.isEmpty) return Offset.zero;
    final safeScale = math.max(_lastScale, 0.01);
    final quad = handle == 0 ? quads.first : quads.last;
    final anchor = handle == 0 ? quad.ll : quad.lr;
    if (pagePoint.dy <= anchor.dy + 2 / safeScale) return Offset.zero;
    final dy = (quad.center.dy - pagePoint.dy)
        .clamp(-28 / safeScale, 28 / safeScale)
        .toDouble();
    return Offset(0, dy);
  }

  void _pointerTextSelectDown(Offset point) {
    final handle = _hitTextHandle(point);
    _textSelectStart = point;
    _textSelectMoved = false;
    if (handle >= 0) {
      _textSelecting = true;
      _textHandleIndex = handle;
      _textSelectCreatedSelection = false;
      _textHandleGrabOffset = _computeHandleGrabOffset(handle, point);
      controller.beginSelectionHandleDrag(isStart: handle == 0);
      return;
    }
    _textHandleIndex = -1;
    _textHandleGrabOffset = Offset.zero;
    final began = controller.beginTextSelection(point);
    _textSelecting = began;
    _textSelectCreatedSelection = began;
  }

  void _pointerTextSelectMove(Offset point, Offset localPosition) {
    if (!_textSelecting) return;
    if (_textHandleIndex == 0 || _textHandleIndex == 1) {
      controller.updateSelectionHandleDrag(point + _textHandleGrabOffset);
      _textSelectMoved = true;
      return;
    }
    final start = _textSelectStart;
    if (start != null && (point - start).distance > 2 / math.max(_lastScale, 0.01)) {
      _textSelectMoved = true;
    }
    if (_textSelectMoved) controller.extendTextSelection(point);
  }

  void _pointerTextSelectUp(Offset point) {
    if (!_textSelecting) {
      _resetTextSelectionGesture();
      return;
    }
    if (_textHandleIndex == 0 || _textHandleIndex == 1) {
      controller.updateSelectionHandleDrag(point + _textHandleGrabOffset);
    } else if (!_textSelectMoved) {
      controller.selectWordAt(point);
    } else {
      controller.extendTextSelection(point);
    }
    _resetTextSelectionGesture();
  }

  bool _hitRotateHandle(Offset point, Rect bounds) {
    if (!controller.hasSelection || controller.isInlineEditing) return false;
    final center = Offset(bounds.center.dx, bounds.top - 24 / math.max(_lastScale, 0.01));
    final threshold = 16 / math.max(_lastScale, 0.01);
    return (point - center).distance <= threshold;
  }

  int _hitTextReflowHandle(Offset point, Rect bounds) {
    final single = controller.singleSelectedElement;
    if (single is! TextElement ||
        controller.isInlineEditing ||
        normalizeElementRotation(single.rotation) >= 1e-3) {
      return -1;
    }
    final threshold = 14 / math.max(_lastScale, 0.01);
    if ((point - bounds.centerLeft).distance <= threshold) return 0;
    if ((point - bounds.centerRight).distance <= threshold) return 1;
    return -1;
  }

  bool _beginSelectionTransform(Offset point) {
    final bounds = controller.selectionBounds;
    if (bounds == null || controller.readOnly) return false;
    final rotFrame = _singleRotatedSelectionFrame();
    final frameBounds = rotFrame?.bounds ?? bounds;
    final frameRad = rotFrame?.radians ?? 0.0;
    final localPt = _toSelectionLocalPoint(point, frameBounds, frameRad);
    if (_hitRotateHandle(localPt, frameBounds)) {
      controller.beginSelectionTransform();
      final pivot = frameBounds.center;
      _setState(() {
        _selecting = true;
        _selectGesture = 'rotate';
        _rotatePivot = pivot;
        _rotateBaseRadians = frameRad;
        _rotateStartAngle = math.atan2(point.dy - pivot.dy, point.dx - pivot.dx);
        _rotateLiveDegrees = normalizeElementRotation(frameRad * 180.0 / math.pi);
        _wasRotateSnapped = true;
        _liveInk.rotateLiveDegrees = _rotateLiveDegrees;
        _liveInk.rotateLiveRadians = frameRad;
        _liveInk.rotatePivot = pivot;
        _liveInk.rotateStartBounds = frameBounds;
      });
      _liveInk.bump();
      return true;
    }
    final reflowHandle = _hitTextReflowHandle(point, bounds);
    if (reflowHandle >= 0) {
      controller.beginSelectionTransform();
      _setState(() {
        _selecting = true;
        _selectGesture = 'reflow';
        _textReflowHandle = reflowHandle;
        _textReflowStartBounds = bounds;
      });
      return true;
    }
    final handle = _hitHandle(localPt, frameBounds);
    if (handle >= 0) {
      controller.beginSelectionTransform();
      _setState(() {
        _selecting = true;
        _selectGesture = 'scale';
        _scaleHandle = handle;
        _scaleStartBounds = frameBounds;
        _scaleBaseRadians = frameRad;
      });
      return true;
    }
    final tolerance = 8 / _lastScale;
    if (frameBounds.inflate(tolerance).contains(localPt)) {
      controller.beginSelectionTransform();
      final siblings = <Rect>[];
      final page = controller.page;
      if (page != null) {
        final selected = controller.selectedIds;
        for (final layer in page.layers) {
          if (!layer.visible) continue;
          for (final el in layer.elements) {
            if (!selected.contains(el.id)) {
              final b = el.visualBounds;
              if (!b.isEmpty && b.isFinite) siblings.add(b);
            }
          }
        }
      }
      _setState(() {
        _selecting = true;
        _selectGesture = 'move';
        _selectStart = point;
        _moveStartBounds = bounds;
        _moveSiblingBounds = siblings;
        _snapGuides = const [];
        _wasSnappedX = false;
        _wasSnappedY = false;
      });
      return true;
    }
    return false;
  }

  void _pointerSelectDown(Offset point) {
    final additive = _isAdditiveSelectionPressed();
    _selectAdditive = additive;
    if (!additive) {
      if (_beginSelectionTransform(point)) return;
      final hit = controller.selectAt(point);
      if (hit && !controller.readOnly && _beginSelectionTransform(point)) return;
      _setState(() {
        _selecting = true;
        _selectGesture = hit ? 'move-noop' : 'lasso';
        _selectStart = point;
        _lasso
          ..clear()
          ..add(point);
      });
      return;
    }
    // Additive gestures never start a move or handle scale; they toggle on a
    // click and union with a lasso on a drag.
    _setState(() {
      _selecting = true;
      _selectGesture = 'lasso';
      _selectStart = point;
      _lasso
        ..clear()
        ..add(point);
    });
  }

  void _pointerSelectMove(Offset point) {
    if (!_selecting) return;
    if (_selectGesture == 'move') {
      final start = _selectStart;
      if (start == null) return;
      final rawDelta = point - start;
      final startBounds = _moveStartBounds;
      if (startBounds != null) {
        final page = controller.page;
        final snap = computeTranslationSnap(
          startBounds: startBounds,
          rawDelta: rawDelta,
          pageSize: (!_isInfinite && page != null)
              ? Size(page.width, page.height)
              : null,
          siblingBounds: _moveSiblingBounds,
          threshold: 6.0 / math.max(_lastScale, 0.25),
          axisLock: HardwareKeyboard.instance.isShiftPressed,
        );
        if ((snap.snappedX && !_wasSnappedX) ||
            (snap.snappedY && !_wasSnappedY)) {
          unawaited(HapticFeedback.selectionClick());
        }
        _wasSnappedX = snap.snappedX;
        _wasSnappedY = snap.snappedY;
        _snapGuides = snap.guides;
        _liveInk.snapGuides = snap.guides;
        _liveInk.bump();
        controller.updateSelectionTranslation(snap.delta);
      } else {
        controller.updateSelectionTranslation(rawDelta);
      }
      return;
    }
    if (_selectGesture == 'scale') {
      final startBounds = _scaleStartBounds;
      if (startBounds == null) return;
      if (_scaleBaseRadians.abs() > 1e-4) {
        final localPt = _toSelectionLocalPoint(
          point,
          startBounds,
          _scaleBaseRadians,
        );
        final resizedLocal = _resizedBounds(startBounds, _scaleHandle, localPt);
        final dLocal = resizedLocal.center - startBounds.center;
        final cosA = math.cos(_scaleBaseRadians);
        final sinA = math.sin(_scaleBaseRadians);
        final worldCenter = startBounds.center +
            Offset(
              dLocal.dx * cosA - dLocal.dy * sinA,
              dLocal.dx * sinA + dLocal.dy * cosA,
            );
        controller.updateSingleRotatedElementFrame(
          Rect.fromCenter(
            center: worldCenter,
            width: resizedLocal.width,
            height: resizedLocal.height,
          ),
        );
      } else {
        controller.updateSelectionScale(
          _resizedBounds(startBounds, _scaleHandle, point),
        );
      }
      return;
    }
    if (_selectGesture == 'reflow') {
      final startBounds = _textReflowStartBounds;
      if (startBounds == null) return;
      const minW = 60.0;
      var left = startBounds.left;
      var right = startBounds.right;
      if (_textReflowHandle == 0) {
        left = math.min(point.dx, right - minW);
      } else {
        right = math.max(point.dx, left + minW);
      }
      controller.updateSelectionTextReflow(left, right);
      return;
    }
    if (_selectGesture == 'rotate') {
      final pivot = _rotatePivot;
      if (pivot == null) return;
      final rawDelta =
          math.atan2(point.dy - pivot.dy, point.dx - pivot.dx) -
          _rotateStartAngle;
      final rawTotal = _rotateBaseRadians + rawDelta;
      final snap = computeRotationSnap(
        rawTotal,
        strict15Deg: HardwareKeyboard.instance.isShiftPressed,
      );
      if (snap.snapped && !_wasRotateSnapped) {
        unawaited(HapticFeedback.selectionClick());
      }
      _wasRotateSnapped = snap.snapped;
      final totalRad = snap.radians;
      final deltaRad = totalRad - _rotateBaseRadians;
      _rotateLiveDegrees = normalizeElementRotation(totalRad * 180.0 / math.pi);
      _liveInk.rotateLiveDegrees = _rotateLiveDegrees;
      _liveInk.rotateLiveRadians = totalRad;
      _liveInk.bump();
      controller.updateSelectionRotation(deltaRad);
      return;
    }
    if (_selectGesture == 'lasso') {
      if (_lasso.isEmpty || (point - _lasso.last).distance > 1.5 / _lastScale) {
        _lasso.add(point);
        _notifyLiveInk();
      }
    }
  }

  void _pointerSelectUp(Offset point) {
    if (!_selecting) return;
    if (_selectGesture == 'move' ||
        _selectGesture == 'scale' ||
        _selectGesture == 'rotate' ||
        _selectGesture == 'reflow') {
      final wasTapMove =
          _selectGesture == 'move' &&
          _selectStart != null &&
          (point - _selectStart!).distance <= 6 / math.max(_lastScale, 0.25);
      controller.endSelectionTransform();
      _resetSelectionGesture();
      if (wasTapMove && !controller.readOnly && !controller.readerMode) {
        final single = controller.singleSelectedElement;
        if (single is TextElement) {
          final now = DateTime.now();
          if (_lastSelectTapId == single.id &&
              _lastSelectTapTime != null &&
              _lastSelectTapPos != null &&
              now.difference(_lastSelectTapTime!) <=
                  const Duration(milliseconds: 340) &&
              (point - _lastSelectTapPos!).distance <=
                  20 / math.max(_lastScale, 0.25)) {
            _lastSelectTapId = null;
            _lastSelectTapTime = null;
            _lastSelectTapPos = null;
            controller.beginInlineEditText(single.id);
          } else {
            _lastSelectTapId = single.id;
            _lastSelectTapTime = now;
            _lastSelectTapPos = point;
          }
        }
      }
      return;
    }
    if (_selectGesture == 'lasso') {
      if (_lasso.isEmpty || (point - _lasso.last).distance > 1.5 / _lastScale) {
        _lasso.add(point);
      }
      final start = _selectStart;
      final moved = start != null && (point - start).distance > 4 / _lastScale;
      if (start != null && moved && _lasso.length >= 2) {
        final polygon = controller.lassoRectangle
            ? [
                Rect.fromPoints(start, point).topLeft,
                Rect.fromPoints(start, point).topRight,
                Rect.fromPoints(start, point).bottomRight,
                Rect.fromPoints(start, point).bottomLeft,
              ]
            : List<Offset>.from(_lasso);
        if (polygon.length >= 3) {
          if (_selectAdditive) {
            controller.selectByPolygon(polygon, controller.lassoRectangle, additive: true);
          } else {
            controller.selectByPolygon(polygon, controller.lassoRectangle);
          }
        }
      } else if (_selectAdditive) {
        controller.selectAt(start ?? point, additive: true);
      } else {
        final hit = controller.selectAt(point);
        if (!hit &&
            _isInfinite &&
            !controller.readOnly &&
            !controller.readerMode) {
          final now = DateTime.now();
          if (_lastEmptyCanvasTapTime != null &&
              _lastEmptyCanvasTapPos != null &&
              now.difference(_lastEmptyCanvasTapTime!) <=
                  const Duration(milliseconds: 360) &&
              (point - _lastEmptyCanvasTapPos!).distance <=
                  24 / math.max(_lastScale, 0.25)) {
            _lastEmptyCanvasTapTime = null;
            _lastEmptyCanvasTapPos = null;
            unawaited(HapticFeedback.selectionClick());
            controller.addQuickCanvasCard(point);
          } else {
            _lastEmptyCanvasTapTime = now;
            _lastEmptyCanvasTapPos = point;
          }
        } else {
          _lastEmptyCanvasTapTime = null;
          _lastEmptyCanvasTapPos = null;
        }
      }
    }
    _resetSelectionGesture();
  }

  void _resetSelectionGesture() {
    if (!mounted) return;
    _setState(() {
      _selecting = false;
      _selectGesture = '';
      _selectStart = null;
      _scaleHandle = -1;
      _scaleStartBounds = null;
      _scaleBaseRadians = 0;
      _rotatePivot = null;
      _rotateBaseRadians = 0;
      _rotateStartAngle = 0;
      _rotateLiveDegrees = null;
      _moveStartBounds = null;
      _moveSiblingBounds = const [];
      _snapGuides = const [];
      _wasSnappedX = false;
      _wasSnappedY = false;
      _wasRotateSnapped = false;
      _liveInk.snapGuides = const [];
      _liveInk.rotateLiveDegrees = null;
      _liveInk.rotateLiveRadians = 0.0;
      _liveInk.rotatePivot = null;
      _liveInk.rotateStartBounds = null;
      _liveInk.bump();
      _textReflowHandle = -1;
      _textReflowStartBounds = null;
      _selectAdditive = false;
      _lasso.clear();
    });
  }

  int _hitHandle(Offset point, Rect bounds) {
    final corners = [
      bounds.topLeft,
      bounds.topRight,
      bounds.bottomRight,
      bounds.bottomLeft,
    ];
    final threshold = 14 / _lastScale;
    for (var i = 0; i < corners.length; i++) {
      if ((point - corners[i]).distance <= threshold) return i;
    }
    return -1;
  }

  Rect _resizedBounds(Rect start, int handle, Offset point) {
    var left = start.left;
    var top = start.top;
    var right = start.right;
    var bottom = start.bottom;
    switch (handle) {
      case 0:
        left = point.dx;
        top = point.dy;
      case 1:
        right = point.dx;
        top = point.dy;
      case 2:
        right = point.dx;
        bottom = point.dy;
      case 3:
        left = point.dx;
        bottom = point.dy;
    }
    const minimum = 16.0;
    if ((right - left).abs() < minimum) {
      if (handle == 0 || handle == 3) {
        left = right - minimum;
      } else {
        right = left + minimum;
      }
    }
    if ((bottom - top).abs() < minimum) {
      if (handle == 0 || handle == 1) {
        top = bottom - minimum;
      } else {
        bottom = top + minimum;
      }
    }
    return Rect.fromLTRB(
      math.min(left, right),
      math.min(top, bottom),
      math.max(left, right),
      math.max(top, bottom),
    );
  }
}
