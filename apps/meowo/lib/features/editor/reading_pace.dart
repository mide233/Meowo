/// Lightweight ephemeral in-memory reading pace estimator.
///
/// Tracks valid forward page dwell durations (`3s..120s`) in a bounded sliding
/// window of the last 8 turns so idle pauses, background suspends, and rapid
/// scrubbing never skew the remaining-time ETA. Writes zero persistent data.
class ReadingPaceTracker {
  ReadingPaceTracker({DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  static const int minDwellSeconds = 3;
  static const int maxDwellSeconds = 120;
  static const int maxSamples = 8;
  static const int minSamplesForEta = 2;

  final DateTime Function() _clock;
  final List<double> _samplesSeconds = <double>[];
  DateTime? _pageEnteredAt;
  int? _currentPage;

  int get sampleCount => _samplesSeconds.length;

  double? get averageSecondsPerPage {
    if (_samplesSeconds.length < minSamplesForEta) return null;
    var sum = 0.0;
    for (final s in _samplesSeconds) {
      sum += s;
    }
    return sum / _samplesSeconds.length;
  }

  /// Marks that the reader is now actively viewing [pageIndex].
  /// Forward page turns within `[minDwellSeconds, maxDwellSeconds]` contribute
  /// a normalized per-page dwell sample.
  void onPageVisible(int pageIndex) {
    final now = _clock();
    final prevPage = _currentPage;
    final enteredAt = _pageEnteredAt;
    _currentPage = pageIndex;
    _pageEnteredAt = now;

    if (prevPage == null || enteredAt == null) return;
    final pageDelta = pageIndex - prevPage;
    if (pageDelta <= 0 || pageDelta > 2) return;
    final dwellSec = now.difference(enteredAt).inMilliseconds / 1000.0;
    final perPageSec = dwellSec / pageDelta;
    if (perPageSec < minDwellSeconds || perPageSec > maxDwellSeconds) return;

    _samplesSeconds.add(perPageSec);
    if (_samplesSeconds.length > maxSamples) {
      _samplesSeconds.removeAt(0);
    }
  }

  /// Pauses active dwell timing (e.g., when switching documents or leaving reader).
  void pause() {
    _pageEnteredAt = null;
  }

  /// Resets all collected pace samples.
  void reset() {
    _samplesSeconds.clear();
    _pageEnteredAt = null;
    _currentPage = null;
  }

  /// Returns estimated minutes remaining for [remainingPages], or `null` when
  /// fewer than [minSamplesForEta] samples have been observed or no pages remain.
  /// Returns `0` to indicate `< 1 min left`.
  int? estimatedMinutesRemaining(int remainingPages) {
    if (remainingPages <= 0) return null;
    final avg = averageSecondsPerPage;
    if (avg == null) return null;
    final totalMinutes = (avg * remainingPages) / 60.0;
    if (totalMinutes < 1.0) return 0;
    return totalMinutes.round();
  }
}
