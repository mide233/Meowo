import 'dart:math';

/// Generates time-ordered UUIDv7 strings for pages, layers and elements.
class IdGenerator {
  static final Random _random = Random.secure();
  static int _lastMs = 0;
  static int _counter = 0;

  static String next() {
    var ms = DateTime.now().millisecondsSinceEpoch;
    if (ms <= _lastMs) {
      ms = _lastMs;
      _counter++;
      if (_counter > 0x0fff) {
        ms = _lastMs + 1;
        _lastMs = ms;
        _counter = 0;
      }
    } else {
      _lastMs = ms;
      _counter = 0;
    }
    final time = ms & 0xffffffffffff;
    // Keep randA strictly monotonic within the same millisecond.
    final randA = _counter & 0x0fff;
    final randBHigh = _random.nextInt(1 << 14);
    final randBMid = _random.nextInt(1 << 16);
    final randBLow = _random.nextInt(1 << 32);
    String hex(int value, int digits) => value.toRadixString(16).padLeft(digits, '0');
    return '${hex(time >> 16, 8)}-${hex(time & 0xffff, 4)}-'
        '${hex(0x7000 | randA, 4)}-'
        '${hex(0x8000 | (randBHigh & 0x3fff), 4)}-'
        '${hex(randBMid, 4)}${hex(randBLow, 8)}';
  }
}
