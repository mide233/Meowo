import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../../core/models.dart';
import 'canvas_ruler.dart';

/// Focused reactive slice for brush style, ink stabilization, and the
/// GoodNotes-style magnified Zoom Window.
///
/// Widgets that only depend on brush kind or zoom window geometry listen here
/// instead of rebuilding on unrelated `EditorController` page/search/save updates.
class BrushState extends ChangeNotifier {
  BrushKind _penBrush = BrushKind.ballpoint;
  double _inkSmoothing = 0.35;
  bool _scribbleToErase = true;
  bool _smartStraightHighlighter = true;
  bool _multiFingerGestures = true;
  bool _quickShape = true;

  bool _zoomWindowOpen = false;
  Rect _zoomWindowBox = const Rect.fromLTWH(48, 120, 260, 110);
  double _zoomWindowScale = 2.5;
  double _zoomLineStartX = 48;

  bool _rulerOpen = false;
  CanvasRulerState _rulerState = const CanvasRulerState(
    center: Offset(280, 320),
    angleRadians: 0.0,
    length: 420.0,
    thickness: 46.0,
  );

  BrushKind get penBrush => _penBrush;
  double get inkSmoothing => _inkSmoothing;
  bool get scribbleToErase => _scribbleToErase;
  bool get smartStraightHighlighter => _smartStraightHighlighter;
  bool get multiFingerGestures => _multiFingerGestures;
  bool get quickShape => _quickShape;
  bool get zoomWindowOpen => _zoomWindowOpen;
  Rect get zoomWindowBox => _zoomWindowBox;
  double get zoomWindowScale => _zoomWindowScale;
  bool get rulerOpen => _rulerOpen;
  CanvasRulerState get rulerState => _rulerState;

  void setRulerOpen(bool open, {Offset? center}) {
    if (_rulerOpen == open && center == null) return;
    _rulerOpen = open;
    if (open && center != null && center.dx.isFinite && center.dy.isFinite) {
      _rulerState = _rulerState.copyWith(center: center);
    }
    notifyListeners();
  }

  void toggleRuler({Offset? center}) =>
      setRulerOpen(!_rulerOpen, center: center);

  void setRulerState(CanvasRulerState next) {
    if (!next.center.dx.isFinite ||
        !next.center.dy.isFinite ||
        !next.angleRadians.isFinite) {
      return;
    }
    _rulerState = next;
    notifyListeners();
  }

  void setPenBrush(BrushKind kind) {
    if (_penBrush == kind) return;
    _penBrush = kind;
    notifyListeners();
  }

  void setInkSmoothing(double value) {
    final clamped = value.clamp(0.0, 1.0).toDouble();
    if ((clamped - _inkSmoothing).abs() < 1e-4) return;
    _inkSmoothing = clamped;
    notifyListeners();
  }

  void setScribbleToErase(bool enabled) {
    if (_scribbleToErase == enabled) return;
    _scribbleToErase = enabled;
    notifyListeners();
  }

  void setSmartStraightHighlighter(bool enabled) {
    if (_smartStraightHighlighter == enabled) return;
    _smartStraightHighlighter = enabled;
    notifyListeners();
  }

  void setMultiFingerGestures(bool enabled) {
    if (_multiFingerGestures == enabled) return;
    _multiFingerGestures = enabled;
    notifyListeners();
  }

  void setQuickShape(bool enabled) {
    if (_quickShape == enabled) return;
    _quickShape = enabled;
    notifyListeners();
  }

  void hydrateInkGesturePrefs({
    required bool scribbleToErase,
    required bool smartStraightHighlighter,
    bool multiFingerGestures = true,
    bool quickShape = true,
  }) {
    if (_scribbleToErase == scribbleToErase &&
        _smartStraightHighlighter == smartStraightHighlighter &&
        _multiFingerGestures == multiFingerGestures &&
        _quickShape == quickShape) {
      return;
    }
    _scribbleToErase = scribbleToErase;
    _smartStraightHighlighter = smartStraightHighlighter;
    _multiFingerGestures = multiFingerGestures;
    _quickShape = quickShape;
    notifyListeners();
  }

  void setZoomWindowOpen(bool open, {Size? pageSize}) {
    if (_zoomWindowOpen == open) return;
    _zoomWindowOpen = open;
    if (open && pageSize != null && !pageSize.isEmpty) {
      _zoomWindowBox = _clampBoxToPage(_zoomWindowBox, pageSize);
      _zoomLineStartX = _zoomWindowBox.left;
    }
    notifyListeners();
  }

  void toggleZoomWindow({Size? pageSize}) =>
      setZoomWindowOpen(!_zoomWindowOpen, pageSize: pageSize);

  void setZoomWindowScale(double scale, {Size? pageSize}) {
    final clamped = scale.clamp(1.5, 4.5).toDouble();
    if ((clamped - _zoomWindowScale).abs() < 1e-3) return;
    final ratio = _zoomWindowScale / clamped;
    _zoomWindowScale = clamped;
    final nextW = (_zoomWindowBox.width * ratio).clamp(110.0, 480.0);
    final nextH = (_zoomWindowBox.height * ratio).clamp(56.0, 260.0);
    var next = Rect.fromLTWH(_zoomWindowBox.left, _zoomWindowBox.top, nextW, nextH);
    if (pageSize != null && !pageSize.isEmpty) {
      next = _clampBoxToPage(next, pageSize);
    }
    _zoomWindowBox = next;
    notifyListeners();
  }

  void setZoomWindowBox(Rect box, {Size? pageSize, bool updateLineStart = false}) {
    if (!box.left.isFinite ||
        !box.top.isFinite ||
        !box.width.isFinite ||
        !box.height.isFinite ||
        box.width < 40 ||
        box.height < 24) {
      return;
    }
    final next = pageSize != null && !pageSize.isEmpty
        ? _clampBoxToPage(box, pageSize)
        : box;
    if (next == _zoomWindowBox) return;
    _zoomWindowBox = next;
    if (updateLineStart) _zoomLineStartX = next.left;
    notifyListeners();
  }

  /// Synchronizes the target box dimensions to match the Zoom Window panel's
  /// actual viewport aspect ratio and [zoomWindowScale] without shifting its
  /// top-left anchor unless clamping against [pageSize] requires it.
  void syncZoomWindowGeometry(
    double width,
    double height, {
    required Size pageSize,
  }) {
    if (!width.isFinite ||
        !height.isFinite ||
        width < 40 ||
        height < 24 ||
        pageSize.isEmpty) {
      return;
    }
    final next = _clampBoxToPage(
      Rect.fromLTWH(_zoomWindowBox.left, _zoomWindowBox.top, width, height),
      pageSize,
    );
    if ((next.left - _zoomWindowBox.left).abs() < 0.5 &&
        (next.top - _zoomWindowBox.top).abs() < 0.5 &&
        (next.width - _zoomWindowBox.width).abs() < 0.5 &&
        (next.height - _zoomWindowBox.height).abs() < 0.5) {
      return;
    }
    _zoomWindowBox = next;
    notifyListeners();
  }

  /// Translates the zoom box by [delta] in page coordinates.
  void moveZoomWindowBy(Offset delta, {Size? pageSize}) {
    setZoomWindowBox(
      _zoomWindowBox.shift(delta),
      pageSize: pageSize,
      updateLineStart: true,
    );
  }

  /// Advances the zoom box rightward by 65% of its width, wrapping smoothly to
  /// the next line when hitting the right page margin.
  void advanceZoomWindow(Size pageSize) {
    if (pageSize.isEmpty) return;
    const margin = 24.0;
    final stepX = _zoomWindowBox.width * 0.65;
    if (_zoomWindowBox.right + stepX * 0.35 < pageSize.width - margin) {
      setZoomWindowBox(
        _zoomWindowBox.shift(Offset(stepX, 0)),
        pageSize: pageSize,
      );
    } else {
      nextLineZoomWindow(pageSize);
    }
  }

  /// Steps the zoom box leftward by 50% of its width.
  void stepBackZoomWindow(Size pageSize) {
    if (pageSize.isEmpty) return;
    final stepX = _zoomWindowBox.width * 0.5;
    setZoomWindowBox(
      _zoomWindowBox.shift(Offset(-stepX, 0)),
      pageSize: pageSize,
    );
  }

  /// Moves the zoom box back to the remembered left line margin and down by
  /// 80% of its height (GoodNotes carriage return).
  void nextLineZoomWindow(Size pageSize) {
    if (pageSize.isEmpty) return;
    final stepY = _zoomWindowBox.height * 0.80;
    final targetX = _zoomLineStartX
        .clamp(16.0, math.max(16.0, pageSize.width - _zoomWindowBox.width))
        .toDouble();
    final next = Rect.fromLTWH(
      targetX,
      _zoomWindowBox.top + stepY,
      _zoomWindowBox.width,
      _zoomWindowBox.height,
    );
    setZoomWindowBox(next, pageSize: pageSize);
  }

  static Rect _clampBoxToPage(Rect box, Size pageSize) {
    final maxW = math.max(80.0, pageSize.width - 16.0);
    final maxH = math.max(48.0, pageSize.height - 16.0);
    final w = box.width.clamp(80.0, maxW).toDouble();
    final h = box.height.clamp(48.0, maxH).toDouble();
    final x = box.left.clamp(0.0, math.max(0.0, pageSize.width - w)).toDouble();
    final y = box.top.clamp(0.0, math.max(0.0, pageSize.height - h)).toDouble();
    return Rect.fromLTWH(x, y, w, h);
  }
}
