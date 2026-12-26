import 'dart:math' as math;
import 'dart:ui';

/// 1D One-Euro adaptive low-pass filter for low-latency, jitter-free ink input.
///
/// At low writing speed the cutoff drops to [minCutoff] to suppress hand/digitizer
/// tremor; at high speed it scales up linearly with [beta] so fast strokes never
/// lag behind the stylus tip.
class OneEuroFilter1D {
  OneEuroFilter1D({
    this.minCutoff = 1.6,
    this.beta = 0.04,
    this.dCutoff = 1.0,
  });

  double minCutoff;
  double beta;
  double dCutoff;

  bool _initialized = false;
  double _prevValue = 0;
  double _prevDerivative = 0;

  void reset() {
    _initialized = false;
    _prevValue = 0;
    _prevDerivative = 0;
  }

  double filter(double value, double dtSeconds) {
    if (!value.isFinite) return _prevValue;
    if (!_initialized || dtSeconds <= 1e-6) {
      _initialized = true;
      _prevValue = value;
      _prevDerivative = 0;
      return value;
    }
    final derivative = (value - _prevValue) / dtSeconds;
    final alphaD = _alpha(dCutoff, dtSeconds);
    final smoothedD = _prevDerivative + alphaD * (derivative - _prevDerivative);
    final cutoff = math.max(0.05, minCutoff + beta * smoothedD.abs());
    final alpha = _alpha(cutoff, dtSeconds);
    final result = _prevValue + alpha * (value - _prevValue);
    _prevValue = result;
    _prevDerivative = smoothedD;
    return result;
  }

  static double _alpha(double cutoff, double dtSeconds) {
    final tau = 1.0 / (2.0 * math.pi * cutoff);
    return 1.0 / (1.0 + tau / dtSeconds);
  }
}

/// Real-time isotropic 2D One-Euro ink smoother and velocity-modulated pressure
/// synthesizer.
///
/// Using a single scalar 2D speed estimate and ONE shared cutoff/alpha for both
/// X and Y ensures circular strokes stay truly round instead of squaring off
/// when one axis velocity passes through zero.
///
/// Reused identically by `CanvasView`, `ZoomWindow`, and future scroll/spread
/// writing surfaces so ink feel stays 100% consistent everywhere.
class InkSmoother {
  InkSmoother({double smoothing = 0.25}) : _smoothing = smoothing.clamp(0.0, 1.0) {
    _configureFilters();
  }

  double _minCutoff = 11.4;
  double _beta = 0.068;
  static const double _dCutoff = 1.5;

  bool _initialized = false;
  Offset _prevPoint = Offset.zero;
  double _prevSpeed = 0;

  double _smoothing;
  Duration? _lastTime;
  Offset? _lastRaw;
  double _smoothedSpeed = 0;

  double get smoothing => _smoothing;

  set smoothing(double value) {
    final clamped = value.clamp(0.0, 1.0).toDouble();
    if ((clamped - _smoothing).abs() < 1e-6) return;
    _smoothing = clamped;
    _configureFilters();
  }

  void _configureFilters() {
    // smoothing 0.0 -> bypassed; 0.25 -> crisp, zero-lag natural ink; 1.0 -> strong stabilization
    final s = _smoothing;
    _minCutoff = 14.0 - s * 10.5; // 14.0 Hz down to 3.5 Hz
    _beta = 0.035 + (1.0 - s) * 0.045; // 0.08 down to 0.035
  }

  void reset() {
    _initialized = false;
    _prevPoint = Offset.zero;
    _prevSpeed = 0;
    _lastTime = null;
    _lastRaw = null;
    _smoothedSpeed = 0;
  }

  /// Filters a raw page-space [point] sampled at [timeStamp].
  /// Returns the smoothed point and a velocity-adjusted effective pressure when
  /// [simulateVelocityPressure] is true (e.g. fountain/brush pen on touch/mouse
  /// where Android capacitive screens report fixed or narrow non-stylus pressures).
  ({Offset point, double pressure}) sample(
    Offset point,
    double rawPressure,
    Duration timeStamp, {
    bool simulateVelocityPressure = false,
    bool forceVelocityPressure = false,
  }) {
    final dt = _lastTime == null
        ? 0.0
        : ((timeStamp - _lastTime!).inMicroseconds / 1000000.0).clamp(0.0, 0.2);
    if (_lastRaw != null && dt > 1e-4) {
      final instantSpeed = (point - _lastRaw!).distance / dt;
      _smoothedSpeed = _smoothedSpeed * 0.72 + instantSpeed * 0.28;
    }
    _lastTime = timeStamp;
    _lastRaw = point;

    final Offset outPoint;
    if (_smoothing <= 0.01 || !point.dx.isFinite || !point.dy.isFinite) {
      outPoint = point;
      _initialized = true;
      _prevPoint = point;
      _prevSpeed = 0;
    } else if (!_initialized || dt <= 1e-6) {
      outPoint = point;
      _initialized = true;
      _prevPoint = point;
      _prevSpeed = 0;
    } else {
      final delta = point - _prevPoint;
      final instantSpeed = delta.distance / dt;
      final alphaD = OneEuroFilter1D._alpha(_dCutoff, dt);
      _prevSpeed = _prevSpeed + alphaD * (instantSpeed - _prevSpeed);
      final cutoff = math.max(1.0, _minCutoff + _beta * _prevSpeed);
      final alpha = OneEuroFilter1D._alpha(cutoff, dt);
      outPoint = Offset(
        _prevPoint.dx + alpha * delta.dx,
        _prevPoint.dy + alpha * delta.dy,
      );
      _prevPoint = outPoint;
    }

    var outPressure =
        rawPressure.isFinite ? rawPressure.clamp(0.05, 1.0).toDouble() : 1.0;
    if (simulateVelocityPressure &&
        (forceVelocityPressure || (outPressure - 1.0).abs() < 0.02)) {
      // Faster strokes narrow the nib; slower deliberate strokes widen it.
      final speedFactor = (_smoothedSpeed / 900.0).clamp(0.0, 1.0);
      outPressure = (0.94 - speedFactor * 0.56).clamp(0.28, 0.96);
    }
    return (point: outPoint, pressure: outPressure);
  }

  /// Computes a short 1-frame lookahead tip position (in page space) based on
  /// recent pointer velocity to reduce perceived 60Hz stylus/touch latency.
  /// Used purely for live visual preview and never persisted to disk.
  Offset? predictNext(Offset current, Offset? previous, double dtSeconds) {
    if (previous == null || dtSeconds <= 1e-4 || dtSeconds > 0.06) return null;
    final delta = current - previous;
    final dist = delta.distance;
    if (dist < 0.8 || dist > 48.0) return null;
    // Project ~0.55 of the latest frame step, clamped to avoid overshoot.
    final step = delta * 0.55;
    if (step.distance > 18.0) {
      return current + step * (18.0 / step.distance);
    }
    return current + step;
  }
}
