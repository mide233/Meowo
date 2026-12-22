import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';

void main() {
  group('Sprint 6-7 element geometry regressions', () {
    test('rotation epsilon normalizes negative zero and wraps 360 cleanly', () {
      expect(normalizeElementRotation(-1e-16), 0.0);
      expect(normalizeElementRotation(360.0), 0.0);
      expect(normalizeElementRotation(-90.0), 270.0);
    });
  });
}
