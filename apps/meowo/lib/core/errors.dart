/// Errors thrown by the native core or data layer.
class MeowoException implements Exception {
  MeowoException(this.code, this.message);

  /// Stable, machine-readable error code from the core protocol.
  final String code;

  /// English fallback message from the core; the UI maps [code] to localized
  /// text whenever possible.
  final String message;

  @override
  String toString() => message;
}
