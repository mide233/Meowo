import 'dart:math' as math;

import '../../core/models.dart';

const int _kDayMs = 86400000;

/// Exam Cram ordering & filtering strategy (strictly read-only, zero SM-2 writes).
enum CramFilter {
  /// All cards in the active deck, shuffled.
  all,

  /// Hardest / weakest cards first (lowest SM-2 ease & lapsed/new cards first).
  weakest,

  /// Only cards due now or within the next 7 days, soonest-first.
  dueSoon,
}

/// Pure retention diagnostics computed from existing SM-2 flashcard fields
/// (zero database schema changes).
class StudyDeckDiagnostics {
  const StudyDeckDiagnostics({
    required this.totalCount,
    required this.masteredCount,
    required this.learningCount,
    required this.newOrLapsedCount,
    required this.forecast7Days,
  });

  final int totalCount;
  final int masteredCount;
  final int learningCount;
  final int newOrLapsedCount;

  /// Length-7 list where index 0 = due today (or overdue) and index 1..6 = due
  /// on each of the next 6 local calendar days (DST-safe).
  final List<int> forecast7Days;

  int get maxForecastBucket {
    var m = 0;
    for (final v in forecast7Days) {
      if (v > m) m = v;
    }
    return m;
  }
}

/// Computes deck mastery tiers and a DST-safe 7-day due workload forecast
/// purely from [cards]' existing SM-2 scheduling fields.
StudyDeckDiagnostics computeStudyDiagnostics(
  List<FlashcardModel> cards, {
  int? nowMs,
}) {
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  final nowDt = DateTime.fromMillisecondsSinceEpoch(now);
  final todayUtc = DateTime.utc(nowDt.year, nowDt.month, nowDt.day);

  var mastered = 0;
  var learning = 0;
  var newOrLapsed = 0;
  final forecast = List<int>.filled(7, 0);

  for (final c in cards) {
    if (c.repetitions >= 2 && c.intervalDays >= 21) {
      mastered++;
    } else if (c.repetitions >= 1) {
      learning++;
    } else {
      newOrLapsed++;
    }

    if (c.dueAt <= now) {
      forecast[0]++;
    } else {
      final dueDt = DateTime.fromMillisecondsSinceEpoch(c.dueAt);
      final deltaDays = DateTime.utc(dueDt.year, dueDt.month, dueDt.day)
          .difference(todayUtc)
          .inDays;
      if (deltaDays >= 0 && deltaDays < 7) {
        forecast[deltaDays]++;
      }
    }
  }

  return StudyDeckDiagnostics(
    totalCount: cards.length,
    masteredCount: mastered,
    learningCount: learning,
    newOrLapsedCount: newOrLapsed,
    forecast7Days: List.unmodifiable(forecast),
  );
}

/// Builds an in-memory Exam Cram queue from [cards] according to [filter]
/// without ever mutating SM-2 fields.
List<FlashcardModel> buildCramQueue(
  List<FlashcardModel> cards,
  CramFilter filter, {
  int? nowMs,
  math.Random? random,
}) {
  if (cards.isEmpty) return <FlashcardModel>[];
  final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  switch (filter) {
    case CramFilter.all:
      final shuffled = List<FlashcardModel>.of(cards)
        ..shuffle(random ?? math.Random());
      return shuffled;
    case CramFilter.weakest:
      final sorted = List<FlashcardModel>.of(cards)
        ..sort((a, b) {
          final aEase = a.ease.isFinite ? a.ease : 2.5;
          final bEase = b.ease.isFinite ? b.ease : 2.5;
          final easeCmp = aEase.compareTo(bEase);
          if (easeCmp != 0) return easeCmp;
          final repCmp = a.repetitions.compareTo(b.repetitions);
          if (repCmp != 0) return repCmp;
          final ivCmp = a.intervalDays.compareTo(b.intervalDays);
          if (ivCmp != 0) return ivCmp;
          final dueCmp = a.dueAt.compareTo(b.dueAt);
          if (dueCmp != 0) return dueCmp;
          return a.id.compareTo(b.id);
        });
      return sorted;
    case CramFilter.dueSoon:
      final horizon = now + 7 * _kDayMs;
      final soon =
          cards.where((c) => c.dueAt <= horizon).toList()
            ..sort((a, b) {
              final dueCmp = a.dueAt.compareTo(b.dueAt);
              if (dueCmp != 0) return dueCmp;
              return a.id.compareTo(b.id);
            });
      return soon;
  }
}
