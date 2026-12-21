import 'dart:convert';
import 'dart:ui' show Color, ColorFilter;

import 'reader_models.dart';

const String readingKeyPrefix = 'reading.';
const String bookmarksKeyPrefix = 'bookmarks.';

/// Reader presentation layout preference (workspace-global setting, never
/// stored inside `.meowo` snapshots and never purged with a document).
enum ReaderLayout { paged, scroll, spread }

const String readerLayoutSettingKey = 'reader.layout';

/// Decodes the layout setting defensively. Missing, unknown or corrupt values
/// fall back to the default [ReaderLayout.paged].
ReaderLayout decodeReaderLayout(String? raw) => switch (raw) {
  'scroll' => ReaderLayout.scroll,
  'spread' => ReaderLayout.spread,
  _ => ReaderLayout.paged,
};

/// Canonical wire value for [readerLayoutSettingKey].
String encodeReaderLayout(ReaderLayout layout) => switch (layout) {
  ReaderLayout.paged => 'paged',
  ReaderLayout.scroll => 'scroll',
  ReaderLayout.spread => 'spread',
};

/// Zero-FBO reading color theme for PDF & EPUB pages (workspace-global setting,
/// applied via direct `Paint.colorFilter` on raster/page draws so Impeller
/// OpenGLES allocates zero extra offscreen FBOs).
enum ReadingTheme {
  paper,
  sepia,
  mint,
  dark;

  bool get isDark => this == ReadingTheme.dark;

  Color get pageBackdropColor => switch (this) {
    ReadingTheme.paper => const Color(0xFFFFFFFF),
    ReadingTheme.sepia => const Color(0xFFF5ECD8),
    ReadingTheme.mint => const Color(0xFFE5F2E8),
    ReadingTheme.dark => const Color(0xFF1C1E22),
  };

  Color get marginBackdropColor => switch (this) {
    ReadingTheme.paper => const Color(0xFFFFFCF7),
    ReadingTheme.sepia => const Color(0xFFEDE2C8),
    ReadingTheme.mint => const Color(0xFFD8EADD),
    ReadingTheme.dark => const Color(0xFF15171A),
  };

  /// Direct `Paint.colorFilter` matrix applied to book raster images (0 FBO).
  ColorFilter? get pageColorFilter => switch (this) {
    ReadingTheme.paper => null,
    ReadingTheme.sepia => const ColorFilter.matrix(<double>[
      0.96, 0, 0, 0, 0,
      0, 0.92, 0, 0, 0,
      0, 0, 0.84, 0, 0,
      0, 0, 0, 1, 0,
    ]),
    ReadingTheme.mint => const ColorFilter.matrix(<double>[
      0.90, 0, 0, 0, 0,
      0, 0.95, 0, 0, 0,
      0, 0, 0.91, 0, 0,
      0, 0, 0, 1, 0,
    ]),
    ReadingTheme.dark => const ColorFilter.matrix(<double>[
      -0.86, 0, 0, 0, 232,
      0, -0.86, 0, 0, 232,
      0, 0, -0.86, 0, 232,
      0, 0, 0, 1, 0,
    ]),
  };
}

const String readerThemeSettingKey = 'reader.theme';

ReadingTheme decodeReadingTheme(String? raw) => switch (raw) {
  'sepia' => ReadingTheme.sepia,
  'mint' => ReadingTheme.mint,
  'dark' => ReadingTheme.dark,
  _ => ReadingTheme.paper,
};

String encodeReadingTheme(ReadingTheme theme) => theme.name;

/// Persisted paper tone for notebook pages & infinite canvases (Paper Studio).
const String paperToneSettingKey = 'editor.paperTone';

enum PaperTone { paper, ivory, sage, slate }

PaperTone decodePaperTone(String? raw) => switch (raw) {
  'ivory' => PaperTone.ivory,
  'sage' => PaperTone.sage,
  'slate' => PaperTone.slate,
  _ => PaperTone.paper,
};

String encodePaperTone(PaperTone tone) => tone.name;

extension PaperToneStyle on PaperTone {
  Color get fillColor => switch (this) {
    PaperTone.paper => const Color(0xFFFFFCF7),
    PaperTone.ivory => const Color(0xFFF6EEDC),
    PaperTone.sage => const Color(0xFFEAF2EC),
    PaperTone.slate => const Color(0xFF1F2125),
  };

  Color get lineColor => switch (this) {
    PaperTone.paper => const Color(0xFFB9CEDB),
    PaperTone.ivory => const Color(0xFFCBB99C),
    PaperTone.sage => const Color(0xFFA7C2AE),
    PaperTone.slate => const Color(0xFF5C6370),
  };

  bool get isDark => this == PaperTone.slate;
}

const int maxReadingPositionBytes = 128;
const int maxBookmarkCount = 40;
const int maxBookmarkLabelScalars = 40;
const int maxBookmarkLabelBytes = 120;
const int maxBookmarksValueBytes = 4096;

String readingSettingKey(String documentId) => '$readingKeyPrefix$documentId';
String bookmarksSettingKey(String documentId) => '$bookmarksKeyPrefix$documentId';

class ReadingPosition {
  const ReadingPosition({required this.pageId, required this.pageIndex});

  final String pageId;
  final int pageIndex;
}

ReadingPosition? decodeReadingPosition(String? raw) {
  if (raw == null) return null;
  if (utf8.encode(raw).length > maxReadingPositionBytes) return null;
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return null;
  }
  if (decoded is! Map) return null;
  final version = decoded['v'];
  if (version is! int || version != 1) return null;
  final pageId = decoded['pageId'];
  final pageIndex = decoded['pageIndex'];
  if (pageId is! String || pageId.isEmpty) return null;
  if (pageIndex is! int || pageIndex < 0) return null;
  return ReadingPosition(pageId: pageId, pageIndex: pageIndex);
}

String? encodeReadingPosition(ReadingPosition position) {
  if (position.pageId.isEmpty || position.pageIndex < 0) return null;
  final encoded = jsonEncode({
    'v': 1,
    'pageId': position.pageId,
    'pageIndex': position.pageIndex,
  });
  if (utf8.encode(encoded).length > maxReadingPositionBytes) return null;
  return encoded;
}

/// Trims [label] and returns it when it fits the bookmark label limits
/// (≤40 Unicode scalars and ≤120 UTF-8 bytes). Returns null when invalid.
String? normalizeBookmarkLabel(String label) {
  final trimmed = label.trim();
  if (trimmed.runes.length > maxBookmarkLabelScalars) return null;
  if (utf8.encode(trimmed).length > maxBookmarkLabelBytes) return null;
  return trimmed;
}

/// Parses the bookmarks setting defensively.
///
/// Corrupt JSON or an unsupported version yields an empty list instead of
/// throwing. Malformed or out-of-range entries are skipped, duplicate page ids
/// keep the first entry, and at most [maxBookmarkCount] entries are returned.
List<BookmarkEntry> decodeBookmarks(String? raw) {
  if (raw == null) return const [];
  if (utf8.encode(raw).length > maxBookmarksValueBytes) return const [];
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return const [];
  }
  if (decoded is! Map) return const [];
  final version = decoded['v'];
  if (version is! int || version != 1) return const [];
  final marks = decoded['marks'];
  if (marks is! List) return const [];
  final entries = <BookmarkEntry>[];
  final seen = <String>{};
  for (final rawEntry in marks) {
    if (entries.length >= maxBookmarkCount) break;
    if (rawEntry is! Map) continue;
    final pageId = rawEntry['p'];
    final rawLabel = rawEntry['label'];
    if (pageId is! String || pageId.isEmpty || rawLabel is! String) continue;
    final label = normalizeBookmarkLabel(rawLabel);
    if (label == null) continue;
    if (!seen.add(pageId)) continue;
    entries.add(BookmarkEntry(pageId: pageId, label: label));
  }
  return List.unmodifiable(entries);
}

/// Encodes bookmarks into the compact v1 setting value, enforcing label
/// normalization and the 40-entry / 4096-byte limits. Returns null when the
/// input violates any limit so callers can surface a stable error code.
String? encodeBookmarks(Iterable<BookmarkEntry> bookmarks) {
  final list = bookmarks.toList(growable: false);
  if (list.length > maxBookmarkCount) return null;
  final marks = <Map<String, dynamic>>[];
  final seen = <String>{};
  for (final entry in list) {
    if (entry.pageId.isEmpty) return null;
    if (!seen.add(entry.pageId)) return null;
    final label = normalizeBookmarkLabel(entry.label);
    if (label == null) return null;
    marks.add({'p': entry.pageId, 'label': label});
  }
  final encoded = jsonEncode({'v': 1, 'marks': marks});
  if (utf8.encode(encoded).length > maxBookmarksValueBytes) return null;
  return encoded;
}
