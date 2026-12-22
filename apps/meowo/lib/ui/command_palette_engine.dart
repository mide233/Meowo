import 'dart:math' as math;

/// Filter scope modes for Meowo's Universal Command & Jump Studio (`Ctrl+K` 2.0).
enum PaletteFilterMode {
  /// Unified fuzzy search across commands, docs, outline, cards, tasks & memos.
  all,

  /// `>` prefix: workspace & active-document context commands only.
  commands,

  /// `#` prefix: active document TOC outline headings & bookmarks.
  outline,

  /// `?` prefix: FSRS-5 flashcards across decks.
  flashcards,

  /// `@` prefix: To Do items + Sprint 28 embedded Markdown note/memo tasks.
  tasks,
}

/// Parses optional prefix shortcuts (`>`, `#`, `?`, `@`) from raw input.
/// When [hasActiveDocument] is `false`, `#` does not lock into hidden outline
/// mode and falls back to [explicitMode].
({PaletteFilterMode mode, String query}) parsePaletteQuery(
  String raw, {
  PaletteFilterMode explicitMode = PaletteFilterMode.all,
  bool hasActiveDocument = true,
}) {
  final trimmed = raw.trimLeft();
  if (trimmed.isEmpty) {
    return (mode: explicitMode, query: '');
  }
  final first = trimmed[0];
  return switch (first) {
    '>' => (
      mode: PaletteFilterMode.commands,
      query: trimmed.substring(1).trim(),
    ),
    '#' when hasActiveDocument => (
      mode: PaletteFilterMode.outline,
      query: trimmed.substring(1).trim(),
    ),
    '?' => (
      mode: PaletteFilterMode.flashcards,
      query: trimmed.substring(1).trim(),
    ),
    '@' => (
      mode: PaletteFilterMode.tasks,
      query: trimmed.substring(1).trim(),
    ),
    _ => (mode: explicitMode, query: trimmed.trim()),
  };
}

final RegExp _tokenSplitRe = RegExp(r'[\s\u3000]+');

bool _isBoundaryChar(int codeUnit) {
  return codeUnit == 0x20 || // space
      codeUnit == 0x2D || // -
      codeUnit == 0x5F || // _
      codeUnit == 0x2F || // /
      codeUnit == 0x2E || // .
      codeUnit == 0x3A || // :
      codeUnit == 0x28 || // (
      codeUnit == 0x3000; // CJK full-width space
}

bool _isUpperAscii(int codeUnit) => codeUnit >= 0x41 && codeUnit <= 0x5A;

/// Fast, Unicode/CJK-safe fuzzy match scorer (safe against UTF-16 length
/// expansion under `toLowerCase()`, such as Turkish `\u0130` -> `i\u0307`).
///
/// Returns `-1` when [rawQuery] does not match [rawTarget]. Higher scores rank
/// better: exact > prefix > word-boundary substring > substring > subsequence.
int fuzzyMatchScore(String rawQuery, String rawTarget) {
  final q = rawQuery.trim().toLowerCase();
  if (q.isEmpty) return 0;
  final target = rawTarget.trim();
  if (target.isEmpty) return -1;
  final lower = target.toLowerCase();

  // 1. Exact equality.
  if (lower == q) return 2000;

  // 2. Prefix match (strongest practical match).
  if (lower.startsWith(q)) {
    return 1400 - (lower.length - q.length).clamp(0, 200);
  }

  // 3. Contiguous substring match with word-boundary boost.
  final subIdx = lower.indexOf(q);
  if (subIdx >= 0) {
    final atBoundary =
        subIdx == 0 || _isBoundaryChar(lower.codeUnitAt(subIdx - 1));
    return (atBoundary ? 1050 : 800) - subIdx.clamp(0, 180);
  }

  // 4. Multi-token AND match (ASCII whitespace + CJK full-width space).
  final tokens = q.split(_tokenSplitRe).where((t) => t.isNotEmpty).toList();
  if (tokens.length > 1) {
    var sum = 0;
    for (final tok in tokens) {
      final s = fuzzyMatchScore(tok, target);
      if (s < 0) return -1;
      sum += s;
    }
    return math.max(1, (sum ~/ tokens.length) - 40);
  }

  // 5. Ordered subsequence fuzzy match (great for abbreviations & CJK jumps).
  if (q.length > lower.length) return -1;
  final sameLength = lower.length == target.length;
  var qi = 0;
  var score = 200;
  var consecutive = 0;
  var firstMatchIdx = -1;
  for (var ti = 0; ti < lower.length && qi < q.length; ti++) {
    if (lower.codeUnitAt(ti) == q.codeUnitAt(qi)) {
      if (firstMatchIdx < 0) firstMatchIdx = ti;
      consecutive++;
      score += 18 + consecutive * 12;
      final isWordStart =
          ti == 0 ||
          _isBoundaryChar(lower.codeUnitAt(ti - 1)) ||
          (sameLength &&
              _isUpperAscii(target.codeUnitAt(ti)) &&
              !_isUpperAscii(target.codeUnitAt(ti - 1)));
      if (isWordStart) score += 45;
      qi++;
    } else {
      consecutive = 0;
    }
  }
  if (qi < q.length) return -1;
  return (score - (firstMatchIdx < 0 ? 0 : firstMatchIdx * 2)).clamp(1, 799);
}

/// Scores a multi-field item (title weighted higher than subtitle/keywords),
/// with cross-field multi-token fallback (e.g. `"physics heisenberg"` matching
/// deck in subtitle + prompt in title).
int fuzzyScoreEntry(
  String query, {
  required String title,
  String? subtitle,
  String? keywords,
}) {
  final trimmed = query.trim();
  if (trimmed.isEmpty) return 0;
  final tScore = fuzzyMatchScore(trimmed, title);
  final sScore = subtitle == null ? -1 : fuzzyMatchScore(trimmed, subtitle);
  final kScore = keywords == null ? -1 : fuzzyMatchScore(trimmed, keywords);
  var best = tScore;
  if (sScore >= 0) {
    final weighted = (sScore * 0.72).round();
    if (weighted > best) best = weighted;
  }
  if (kScore >= 0) {
    final weighted = (kScore * 0.65).round();
    if (weighted > best) best = weighted;
  }
  if (best < 0 && _tokenSplitRe.hasMatch(trimmed)) {
    final combined = '$title ${subtitle ?? ''} ${keywords ?? ''}'.trim();
    final cScore = fuzzyMatchScore(trimmed, combined);
    if (cScore >= 0) {
      best = math.max(1, (cScore * 0.55).round());
    }
  }
  return best;
}
