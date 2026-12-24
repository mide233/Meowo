import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

/// Immutable physics constants for [SpringThumbMixin].
class SpringThumbConfig {
  const SpringThumbConfig({
    required this.inset,
    required this.slideK,
    required this.slideC,
    required this.followK,
    required this.followC,
    required this.stretchK,
    required this.stretchC,
    required this.stretchGain,
    required this.reach,
  });

  final double inset;
  final double slideK;
  final double slideC;
  final double followK;
  final double followC;
  final double stretchK;
  final double stretchC;
  final double stretchGain;
  final double reach;
}

class _SpringThumbRepaint extends ChangeNotifier {
  void notify() => notifyListeners();
}

/// Spring-driven draggable thumb physics shared by segmented controls and
/// floating navigation bars. Keeps internal velocity/stretch state private.
mixin SpringThumbMixin<T extends StatefulWidget> on State<T>, TickerProvider {
  @protected
  SpringThumbConfig get springConfig;

  @protected
  int get springItemCount;

  final _SpringThumbRepaint _repaint = _SpringThumbRepaint();
  late final Ticker _ticker = createTicker(_tick);
  Duration _lastElapsed = Duration.zero;

  double _x = 0;
  double _vx = 0;
  double _stretch = 1.0;
  double _vstretch = 0;
  double _width = 0;
  double _slotWidth = 1;
  bool _rtl = false;
  bool _reduced = false;
  bool _dragging = false;
  double _grabOffset = 0;
  double _fingerX = 0;
  late int _targetIndex;
  int _lastHoverIndex = -1;

  @protected
  Listenable get springRepaint => _repaint;

  @protected
  double get springX => _x;

  @protected
  double get springStretch => _stretch;

  @protected
  double get springSlotWidth => _slotWidth;

  @protected
  bool get isSpringDragging => _dragging;

  @protected
  int get springTargetIndex => _targetIndex;

  @protected
  set springReduced(bool value) => _reduced = value;

  @protected
  void initSpringThumb(int target) {
    _targetIndex = target;
    _lastHoverIndex = target;
  }

  @protected
  void setSpringTarget(int target, {bool animate = true}) {
    final changed = target != _targetIndex;
    _targetIndex = target;
    if (animate && changed) {
      _wake();
    }
  }

  @protected
  void syncSpringGeometry({
    required double width,
    required double slotWidth,
    required bool rtl,
  }) {
    if (width != _width || slotWidth != _slotWidth || rtl != _rtl) {
      _width = width;
      _slotWidth = slotWidth;
      _rtl = rtl;
      if (!_ticker.isActive && !_dragging) {
        _x = _goalX;
      }
    }
  }

  double _centerOf(int index) {
    final center = springConfig.inset + (index + 0.5) * _slotWidth;
    return _rtl ? _width - center : center;
  }

  double get _leftmost => _centerOf(_rtl ? springItemCount - 1 : 0);
  double get _rightmost => _centerOf(_rtl ? 0 : springItemCount - 1);

  int _indexAt(double value) {
    final fromStart = _rtl ? _width - value : value;
    return ((fromStart - springConfig.inset) / _slotWidth).floor().clamp(
      0,
      springItemCount - 1,
    );
  }

  double get _goalX => _dragging
      ? _fingerX
      : _centerOf(
          springItemCount <= 0
              ? 0
              : _targetIndex.clamp(0, springItemCount - 1),
        );

  void _wake() {
    if (_reduced) {
      _snapToGoal();
      _repaint.notify();
    } else if (!_ticker.isActive) {
      _lastElapsed = Duration.zero;
      _ticker.start();
    }
  }

  void _snapToGoal() {
    _x = _goalX;
    _vx = 0;
    _stretch = 1.0;
    _vstretch = 0;
  }

  void _tick(Duration elapsed) {
    final cfg = springConfig;
    final dt = ((elapsed - _lastElapsed).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _lastElapsed = elapsed;
    if (dt > 0) {
      final steps = (dt / 0.004).ceil();
      final h = dt / steps;
      final k = _dragging ? cfg.followK : cfg.slideK;
      final c = _dragging ? cfg.followC : cfg.slideC;
      for (var i = 0; i < steps; i++) {
        _vx += (k * (_goalX - _x) - c * _vx) * h;
        _x += _vx * h;
        final targetStretch = 1.0 + cfg.stretchGain * _vx.abs();
        _vstretch +=
            (cfg.stretchK * (targetStretch - _stretch) - cfg.stretchC * _vstretch) *
            h;
        _stretch += _vstretch * h;
      }
    }
    if ((_goalX - _x).abs() < 0.05 &&
        _vx.abs() < 0.1 &&
        (_stretch - 1.0).abs() < 0.003 &&
        _vstretch.abs() < 0.05) {
      _snapToGoal();
      _ticker.stop();
    }
    _repaint.notify();
  }

  @protected
  void onSpringDragStart(DragStartDetails details) {
    if (springItemCount < 2) return;
    _dragging = true;
    _grabOffset = details.localPosition.dx - _x;
    _fingerX = _x;
    _lastHoverIndex = _indexAt(_x);
    _wake();
  }

  @protected
  void onSpringDragUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    final raw = details.localPosition.dx - _grabOffset;
    final reach = springConfig.reach;
    if (raw < _leftmost) {
      final over = _leftmost - raw;
      _fingerX = _leftmost - reach * (1 - 1 / (over * 0.05 + 1));
    } else if (raw > _rightmost) {
      final over = raw - _rightmost;
      _fingerX = _rightmost + reach * (1 - 1 / (over * 0.05 + 1));
    } else {
      _fingerX = raw;
    }
    final hovered = _indexAt(_fingerX);
    if (hovered != _lastHoverIndex) {
      _lastHoverIndex = hovered;
      unawaited(HapticFeedback.selectionClick());
    }
    _wake();
  }

  @protected
  int finishSpringDrag([int? index]) {
    _dragging = false;
    final clamped = (index ?? _indexAt(_fingerX)).clamp(0, springItemCount - 1);
    _targetIndex = clamped;
    _wake();
    return clamped;
  }

  @protected
  void disposeSpringThumb() {
    _ticker.dispose();
    _repaint.dispose();
  }
}
