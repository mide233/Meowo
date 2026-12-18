import 'dart:math';

/// Generates time-ordered UUIDv7 strings for pages, layers and elements.
class IdGenerator {
  static final Random _random = Random.secure();
  static int _lastMs = 0;
  static int _counter = 0;

  static String next() {
    var ms = DateTime.now().millisecondsSinceEpoch;
    if (ms <= _lastMs) {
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
    final randA = (_counter & 0x0fff) | ((_random.nextInt(0x1000)) & 0x0fff);
    final randB = _random.nextInt(1 << 30) << 32 | _random.nextInt(1 << 32);
    String hex(int value, int digits) => value.toRadixString(16).padLeft(digits, '0');
    final b = randB;
    return '${hex(time >> 16, 8)}-${hex(time & 0xffff, 4)}-'
        '${hex(0x7000 | randA, 4)}-'
        '${hex(0x8000 | ((b >> 48) & 0x0fff), 4)}-'
        '${hex(b & 0xffffffffffff, 12)}';
  }
}
