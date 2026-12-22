import 'dart:convert';
import 'dart:math' as math;

import '../../core/models.dart';
import '../../data/repository.dart';
import '../editor/audio_notes.dart';
import '../editor/bookmarks_markdown.dart';
import 'study_diagnostics.dart';

const String kStudyActivityLogKey = 'study.activityLog.v1';
const String kStudyDailyGoalKey = 'study.dailyGoal';

/// Formats a local calendar [DateTime] into a stable `YYYY-MM-DD` bucket key.
String studyDayKey(DateTime dt) {
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

/// Parses a `YYYY-MM-DD` key into a UTC calendar date for DST-safe day diffs.
DateTime? parseStudyDayUtc(String key) {
  final parts = key.split('-');
  if (parts.length != 3) return null;
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final d = int.tryParse(parts[2]);
  if (y == null || m == null || d == null) return null;
  if (m < 1 || m > 12 || d < 1 || d > 31) return null;
  final dt = DateTime.utc(y, m, d);
  if (dt.year != y || dt.month != m || dt.day != d) return null;
  return dt;
}

/// Aggregated offline learning telemetry for one local calendar day.
class StudyDayBucket {
  const StudyDayBucket({
    this.focusMin = 0,
    this.reviews = 0,
    this.pagesRead = 0,
    this.audioMin = 0,
  });

  final int focusMin;
  final int reviews;
  final int pagesRead;
  final int audioMin;

  int get activityScore => focusMin + reviews + pagesRead * 2 + audioMin * 2;
  bool get hasActivity => activityScore > 0;

  StudyDayBucket add({
    int focusMin = 0,
    int reviews = 0,
    int pagesRead = 0,
    int audioMin = 0,
  }) {
    return StudyDayBucket(
      focusMin: math.max(0, this.focusMin + focusMin),
      reviews: math.max(0, this.reviews + reviews),
      pagesRead: math.max(0, this.pagesRead + pagesRead),
      audioMin: math.max(0, this.audioMin + audioMin),
    );
  }

  Map<String, dynamic> toJson() => {
    if (focusMin > 0) 'f': focusMin,
    if (reviews > 0) 'r': reviews,
    if (pagesRead > 0) 'p': pagesRead,
    if (audioMin > 0) 'a': audioMin,
  };

  static StudyDayBucket? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    int readPos(Object? v) => v is int && v > 0 ? v : 0;
    final b = StudyDayBucket(
      focusMin: readPos(raw['f']),
      reviews: readPos(raw['r']),
      pagesRead: readPos(raw['p']),
      audioMin: readPos(raw['a']),
    );
    return b.hasActivity ? b : null;
  }
}

/// Configurable daily study targets driving the concentric goal rings.
class StudyDailyGoal {
  const StudyDailyGoal({
    this.focusMinutes = 25,
    this.reviewCards = 20,
    this.pagesRead = 10,
  });

  final int focusMinutes;
  final int reviewCards;
  final int pagesRead;

  static const StudyDailyGoal light = StudyDailyGoal(
    focusMinutes: 15,
    reviewCards: 10,
    pagesRead: 5,
  );
  static const StudyDailyGoal standard = StudyDailyGoal();
  static const StudyDailyGoal deep = StudyDailyGoal(
    focusMinutes: 50,
    reviewCards: 40,
    pagesRead: 25,
  );

  Map<String, dynamic> toJson() => {
    'v': 1,
    'focusMinutes': focusMinutes,
    'reviewCards': reviewCards,
    'pagesRead': pagesRead,
  };

  static StudyDailyGoal decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return standard;
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return standard;
      final f = map['focusMinutes'];
      final r = map['reviewCards'];
      final p = map['pagesRead'];
      return StudyDailyGoal(
        focusMinutes: f is int ? f.clamp(5, 360) : 25,
        reviewCards: r is int ? r.clamp(5, 500) : 20,
        pagesRead: p is int ? p.clamp(1, 500) : 10,
      );
    } catch (_) {
      return standard;
    }
  }
}

/// One cell in the 12-week interactive heatmap grid.
class StudyHeatmapCell {
  const StudyHeatmapCell({
    required this.dayKey,
    required this.dateUtc,
    required this.bucket,
    required this.level,
    required this.isFuture,
    required this.isToday,
  });

  final String dayKey;
  final DateTime dateUtc;
  final StudyDayBucket bucket;
  final int level; // 0..4
  final bool isFuture;
  final bool isToday;
}

/// Reading progress and finish ETA for one book document.
class StudyBookProgress {
  const StudyBookProgress({
    required this.document,
    required this.currentPage,
    required this.totalPages,
    required this.estimatedMinutesRemaining,
  });

  final DocumentSummary document;
  final int currentPage; // 1-based display page
  final int totalPages;
  final int estimatedMinutesRemaining;

  int get remainingPages => math.max(0, totalPages - currentPage);
  double get fraction =>
      totalPages > 0 ? (currentPage / totalPages).clamp(0.0, 1.0) : 0.0;
}

/// Full offline analytics snapshot rendered by `StudyInsightsScreen`.
class StudyInsightsSnapshot {
  const StudyInsightsSnapshot({
    required this.ledger,
    required this.goal,
    required this.diagnostics,
    required this.books,
    required this.totalAudioSessions,
    required this.totalAudioMinutes,
  });

  final StudyActivityLedger ledger;
  final StudyDailyGoal goal;
  final StudyDeckDiagnostics diagnostics;
  final List<StudyBookProgress> books;
  final int totalAudioSessions;
  final int totalAudioMinutes;
}

/// Pure, bounded 365-day offline study & reading telemetry ledger persisted in
/// workspace setting `study.activityLog.v1`. Strictly read-only safe!
class StudyActivityLedger {
  StudyActivityLedger(Map<String, StudyDayBucket> days)
    : days = Map.unmodifiable(days);

  static const int maxRetainedDays = 365;

  final Map<String, StudyDayBucket> days;

  // In-memory daily page-read deduplication so flipping back and forth on the
  // same book page doesn't inflate `pagesRead`.
  static final Set<String> _seenPageReads = <String>{};
  static String _seenPageReadDay = '';

  static void resetInMemoryDedupForTest() {
    _seenPageReads.clear();
    _seenPageReadDay = '';
  }

  static StudyActivityLedger decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return StudyActivityLedger(const {});
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map || decoded['v'] != 1) {
        return StudyActivityLedger(const {});
      }
      final rawDays = decoded['days'];
      if (rawDays is! Map) return StudyActivityLedger(const {});
      final out = <String, StudyDayBucket>{};
      for (final entry in rawDays.entries) {
        final key = entry.key;
        if (key is! String || parseStudyDayUtc(key) == null) continue;
        final bucket = StudyDayBucket.tryFromJson(entry.value);
        if (bucket != null) out[key] = bucket;
      }
      return StudyActivityLedger(out);
    } catch (_) {
      return StudyActivityLedger(const {});
    }
  }

  String encode({DateTime? now}) {
    final pruned = _prunedMap(now ?? DateTime.now());
    return jsonEncode({
      'v': 1,
      'days': {for (final e in pruned.entries) e.key: e.value.toJson()},
    });
  }

  Map<String, StudyDayBucket> _prunedMap(DateTime now) {
    final todayUtc = DateTime.utc(now.year, now.month, now.day);
    final cutoff = todayUtc.subtract(const Duration(days: maxRetainedDays));
    final out = <String, StudyDayBucket>{};
    for (final e in days.entries) {
      final dt = parseStudyDayUtc(e.key);
      if (dt != null && !dt.isBefore(cutoff) && e.value.hasActivity) {
        out[e.key] = e.value;
      }
    }
    return out;
  }

  StudyDayBucket bucketFor(DateTime dt) =>
      days[studyDayKey(dt)] ?? const StudyDayBucket();

  StudyActivityLedger withIncrement(
    DateTime dt, {
    int focusMin = 0,
    int reviews = 0,
    int pagesRead = 0,
    int audioMin = 0,
  }) {
    final key = studyDayKey(dt);
    final next = Map<String, StudyDayBucket>.of(days);
    final updated = (next[key] ?? const StudyDayBucket()).add(
      focusMin: focusMin,
      reviews: reviews,
      pagesRead: pagesRead,
      audioMin: audioMin,
    );
    if (updated.hasActivity) {
      next[key] = updated;
    }
    return StudyActivityLedger(next);
  }

  /// Consecutive active days ending today (or yesterday if today hasn't started
  /// yet, so an active streak doesn't falsely show 0 at 8 AM!).
  int currentStreakDays({DateTime? now}) {
    final n = now ?? DateTime.now();
    var cursor = DateTime.utc(n.year, n.month, n.day);
    if (!(days[studyDayKey(cursor)]?.hasActivity ?? false)) {
      cursor = cursor.subtract(const Duration(days: 1));
    }
    var streak = 0;
    while (days[studyDayKey(cursor)]?.hasActivity ?? false) {
      streak++;
      cursor = cursor.subtract(const Duration(days: 1));
      if (streak > maxRetainedDays) break;
    }
    return streak;
  }

  int longestStreakDays() {
    final activeDates = <DateTime>[];
    for (final e in days.entries) {
      if (!e.value.hasActivity) continue;
      final dt = parseStudyDayUtc(e.key);
      if (dt != null) activeDates.add(dt);
    }
    if (activeDates.isEmpty) return 0;
    activeDates.sort();
    var best = 1;
    var run = 1;
    for (var i = 1; i < activeDates.length; i++) {
      final gap = activeDates[i].difference(activeDates[i - 1]).inDays;
      if (gap == 1) {
        run++;
        if (run > best) best = run;
      } else if (gap > 1) {
        run = 1;
      }
    }
    return best;
  }

  StudyDayBucket lastNDaysTotals(int count, {DateTime? now}) {
    final n = now ?? DateTime.now();
    final todayUtc = DateTime.utc(n.year, n.month, n.day);
    var total = const StudyDayBucket();
    for (var i = 0; i < count; i++) {
      final d = todayUtc.subtract(Duration(days: i));
      final b = days[studyDayKey(d)];
      if (b != null) {
        total = total.add(
          focusMin: b.focusMin,
          reviews: b.reviews,
          pagesRead: b.pagesRead,
          audioMin: b.audioMin,
        );
      }
    }
    return total;
  }

  /// Builds a Mon..Sun aligned [weeks]×7 heatmap matrix ending on the week
  /// containing [now]. Returns columns (oldest week first, 7 cells per column).
  List<List<StudyHeatmapCell>> buildHeatmapColumns({
    int weeks = 12,
    DateTime? now,
  }) {
    final n = now ?? DateTime.now();
    final todayUtc = DateTime.utc(n.year, n.month, n.day);
    // Align grid end to Sunday of the current week (weekday: Mon=1..Sun=7).
    final daysUntilSunday = 7 - todayUtc.weekday;
    final gridEnd = todayUtc.add(Duration(days: daysUntilSunday));
    final gridStart = gridEnd.subtract(Duration(days: weeks * 7 - 1));

    var maxScore = 0;
    for (var i = 0; i < weeks * 7; i++) {
      final d = gridStart.add(Duration(days: i));
      final score = days[studyDayKey(d)]?.activityScore ?? 0;
      if (score > maxScore) maxScore = score;
    }

    int levelFor(int score) {
      if (score <= 0) return 0;
      if (maxScore <= 4) return math.min(4, score);
      final ratio = score / maxScore;
      if (ratio >= 0.75) return 4;
      if (ratio >= 0.45) return 3;
      if (ratio >= 0.20) return 2;
      return 1;
    }

    final columns = <List<StudyHeatmapCell>>[];
    for (var w = 0; w < weeks; w++) {
      final col = <StudyHeatmapCell>[];
      for (var r = 0; r < 7; r++) {
        final d = gridStart.add(Duration(days: w * 7 + r));
        final key = studyDayKey(d);
        final b = days[key] ?? const StudyDayBucket();
        col.add(
          StudyHeatmapCell(
            dayKey: key,
            dateUtc: d,
            bucket: b,
            level: levelFor(b.activityScore),
            isFuture: d.isAfter(todayUtc),
            isToday: d == todayUtc,
          ),
        );
      }
      columns.add(List.unmodifiable(col));
    }
    return List.unmodifiable(columns);
  }

  /// Loads ledger from workspace settings safely.
  static StudyActivityLedger loadFrom(MeowoRepository repo) {
    try {
      return decode(repo.getSetting(kStudyActivityLogKey));
    } catch (_) {
      return StudyActivityLedger(const {});
    }
  }

  static StudyDailyGoal loadGoalFrom(MeowoRepository repo) {
    try {
      return StudyDailyGoal.decode(repo.getSetting(kStudyDailyGoalKey));
    } catch (_) {
      return StudyDailyGoal.standard;
    }
  }

  static void saveGoalTo(
    MeowoRepository repo,
    StudyDailyGoal goal, {
    required bool readOnly,
  }) {
    if (readOnly) return;
    try {
      repo.setSetting(kStudyDailyGoalKey, jsonEncode(goal.toJson()));
    } catch (_) {}
  }

  static void _recordDelta(
    MeowoRepository repo, {
    required bool readOnly,
    int focusMin = 0,
    int reviews = 0,
    int pagesRead = 0,
    int audioMin = 0,
    DateTime? now,
  }) {
    if (readOnly) return;
    if (focusMin <= 0 && reviews <= 0 && pagesRead <= 0 && audioMin <= 0) {
      return;
    }
    try {
      final ts = now ?? DateTime.now();
      final current = loadFrom(repo);
      final updated = current.withIncrement(
        ts,
        focusMin: focusMin,
        reviews: reviews,
        pagesRead: pagesRead,
        audioMin: audioMin,
      );
      repo.setSetting(kStudyActivityLogKey, updated.encode(now: ts));
    } catch (_) {
      // Telemetry is strictly best-effort and must never disrupt core editing.
    }
  }

  static void recordReview(
    MeowoRepository repo, {
    required bool readOnly,
    DateTime? now,
  }) => _recordDelta(repo, readOnly: readOnly, reviews: 1, now: now);

  static void recordFocusMinutes(
    MeowoRepository repo,
    int minutes, {
    required bool readOnly,
    DateTime? now,
  }) {
    if (minutes <= 0) return;
    _recordDelta(
      repo,
      readOnly: readOnly,
      focusMin: minutes.clamp(1, 360),
      now: now,
    );
  }

  static void recordAudioMinutes(
    MeowoRepository repo,
    int minutes, {
    required bool readOnly,
    DateTime? now,
  }) {
    if (minutes <= 0) return;
    _recordDelta(
      repo,
      readOnly: readOnly,
      audioMin: minutes.clamp(1, 360),
      now: now,
    );
  }

  static void recordPageRead(
    MeowoRepository repo,
    String documentId,
    int pageIndex, {
    required bool readOnly,
    DateTime? now,
  }) {
    if (readOnly || documentId.isEmpty || pageIndex < 0) return;
    final ts = now ?? DateTime.now();
    final day = studyDayKey(ts);
    if (_seenPageReadDay != day) {
      _seenPageReadDay = day;
      _seenPageReads.clear();
    }
    final dedupKey = '${identityHashCode(repo)}:$documentId:$pageIndex';
    if (_seenPageReads.length >= 5000 && !_seenPageReads.contains(dedupKey)) {
      return;
    }
    if (!_seenPageReads.add(dedupKey)) return;
    _recordDelta(repo, readOnly: readOnly, pagesRead: 1, now: ts);
  }
}

/// Computes the complete Study & Reading Insights snapshot strictly offline.
StudyInsightsSnapshot computeStudyInsightsSnapshot({
  required MeowoRepository repository,
  required List<DocumentSummary> documents,
  required ReadingPosition? Function(String docId) readingPositionFor,
  DateTime? now,
}) {
  final ts = now ?? DateTime.now();
  var ledger = StudyActivityLedger.loadFrom(repository);
  final goal = StudyActivityLedger.loadGoalFrom(repository);

  // Merge O(1) SQLite FSRS review heatmap & diagnostics so existing users
  // immediately see their full review history & streak on Day 1!
  StudyDeckDiagnostics? diagnostics;
  try {
    final hm = repository.getStudyHeatmap(
      days: 84,
      tzOffsetMinutes: ts.timeZoneOffset.inMinutes,
    );
    if (hm.days.isNotEmpty) {
      final merged = Map<String, StudyDayBucket>.of(ledger.days);
      for (final d in hm.days) {
        if (d.count <= 0 || parseStudyDayUtc(d.dayIso) == null) continue;
        final existing = merged[d.dayIso] ?? const StudyDayBucket();
        if (d.count > existing.reviews) {
          merged[d.dayIso] = StudyDayBucket(
            focusMin: existing.focusMin,
            reviews: d.count,
            pagesRead: existing.pagesRead,
            audioMin: existing.audioMin,
          );
        }
      }
      ledger = StudyActivityLedger(merged);
    }
    final hmDiag = hm.diagnostics;
    if (hmDiag != null && hmDiag.forecast7Days.length == 7) {
      diagnostics = StudyDeckDiagnostics(
        totalCount: hmDiag.totalCount,
        masteredCount: hmDiag.masteredCount,
        learningCount: hmDiag.learningCount,
        newOrLapsedCount: hmDiag.newOrLapsedCount,
        forecast7Days: List.unmodifiable(hmDiag.forecast7Days),
      );
    }
  } catch (_) {}

  if (diagnostics == null) {
    List<FlashcardModel> allCards = const [];
    try {
      allCards = repository.listFlashcards(limit: 5000).flashcards;
    } catch (_) {}
    diagnostics = computeStudyDiagnostics(
      allCards,
      nowMs: ts.millisecondsSinceEpoch,
    );
  }

  // Active books with progress & conservative 1.8 min/page finish ETA.
  final books = <StudyBookProgress>[];
  var audioSessions = 0;
  var audioMs = 0;

  for (final doc in documents) {
    if (doc.isDeleted) continue;
    // Scan audio notes across all non-trashed documents.
    try {
      final sessions = decodeAudioNotes(
        repository.getSetting(audioNotesSettingKey(doc.id)),
      );
      audioSessions += sessions.length;
      for (final s in sessions) {
        audioMs += s.durationMs;
      }
    } catch (_) {}

    if (doc.kind != DocumentKind.book || doc.pageCount <= 0) continue;
    final pos = readingPositionFor(doc.id);
    // Unopened books display 0% (0/totalPages) instead of 1%.
    final currentDisplay = pos != null
        ? (pos.pageIndex + 1).clamp(1, doc.pageCount)
        : 0;
    final remaining = math.max(0, doc.pageCount - currentDisplay);
    final etaMin = (remaining * 1.8).round();
    books.add(
      StudyBookProgress(
        document: doc,
        currentPage: currentDisplay,
        totalPages: doc.pageCount,
        estimatedMinutesRemaining: etaMin,
      ),
    );
  }
  books.sort((a, b) {
    final aStarted = a.currentPage > 0 ? 1 : 0;
    final bStarted = b.currentPage > 0 ? 1 : 0;
    if (aStarted != bStarted) return bStarted.compareTo(aStarted);
    final aTs = a.document.lastOpened ?? a.document.updatedAt;
    final bTs = b.document.lastOpened ?? b.document.updatedAt;
    return bTs.compareTo(aTs);
  });

  return StudyInsightsSnapshot(
    ledger: ledger,
    goal: goal,
    diagnostics: diagnostics,
    books: List.unmodifiable(books),
    totalAudioSessions: audioSessions,
    totalAudioMinutes: (audioMs / 60000.0).round(),
  );
}

/// Builds a deterministic Markdown weekly report for Obsidian / PKM journals.
String buildWeeklyInsightsMarkdown(
  StudyInsightsSnapshot snapshot, {
  DateTime? now,
}) {
  final ts = now ?? DateTime.now();
  final todayUtc = DateTime.utc(ts.year, ts.month, ts.day);
  final endKey = studyDayKey(todayUtc);
  final startKey = studyDayKey(todayUtc.subtract(const Duration(days: 6)));
  final week = snapshot.ledger.lastNDaysTotals(7, now: ts);
  final streak = snapshot.ledger.currentStreakDays(now: ts);
  final best = snapshot.ledger.longestStreakDays();
  final diag = snapshot.diagnostics;
  final dueToday = diag.forecast7Days.isNotEmpty ? diag.forecast7Days.first : 0;

  final buf = StringBuffer()
    ..writeln('# Meowo Weekly Study & Reading Report ($startKey → $endKey)')
    ..writeln()
    ..writeln('- **Streak**: $streak day(s) (Best: $best day(s))')
    ..writeln('- **Focus**: ${week.focusMin} min')
    ..writeln('- **FSRS-5 Reviews**: ${week.reviews} card(s)')
    ..writeln('- **Pages Read**: ${week.pagesRead} page(s)')
    ..writeln(
      '- **Audio Notes**: ${week.audioMin} min this week (${snapshot.totalAudioSessions} recording(s) · ${snapshot.totalAudioMinutes} min total)',
    )
    ..writeln(
      '- **Flashcard Retention**: ${diag.masteredCount} mastered · ${diag.learningCount} learning · ${diag.newOrLapsedCount} new ($dueToday due today)',
    );

  if (snapshot.books.isNotEmpty) {
    buf
      ..writeln()
      ..writeln('## Reading Progress');
    for (final b in snapshot.books.take(6)) {
      final pct = (b.fraction * 100).round();
      final rawTitle = b.document.title.trim().isEmpty
          ? 'Untitled'
          : b.document.title.trim();
      final safeTitle = escapeBookmarksMarkdown(rawTitle);
      buf.writeln(
        '- **$safeTitle**: $pct% (${b.currentPage}/${b.totalPages}, ~${b.estimatedMinutesRemaining} min left)',
      );
    }
  }
  return buf.toString().trimRight();
}
