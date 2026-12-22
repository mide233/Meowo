import 'dart:convert';

import '../../core/models.dart';

/// Maximum number of custom PDF page labels accepted from reader info.
const int maxReaderPageLabels = 5000;

/// Maximum UTF-8 byte length of a single custom page label.
const int maxPageLabelBytes = 128;

const Set<String> _kFilenamePageLabelExtensions = {
  'pdg',
  'jpg',
  'jpeg',
  'png',
  'tif',
  'tiff',
  'bmp',
  'gif',
  'webp',
  'jp2',
  'j2k',
  'pdf',
  'djvu',
  'svg',
  'eps',
  'ps',
  'html',
  'xhtml',
  'xml',
  'txt',
  'doc',
  'docx',
  'rtf',
  'odt',
  'jfif',
  'heic',
  'avif',
  'ppm',
  'pgm',
  'pbm',
  'raw',
};

/// Rejects scanner/converter artifact page labels such as `leg001.pdg`,
/// `cov001.jpg`, or Windows paths accidentally written into PDF `/PageLabels`.
bool _looksLikeFilenamePageLabel(String value) {
  if (value.contains('\\')) return true;
  final dot = value.lastIndexOf('.');
  if (dot <= 0 || dot + 1 >= value.length) return false;
  final ext = value.substring(dot + 1).toLowerCase();
  return _kFilenamePageLabelExtensions.contains(ext);
}

/// Normalizes a custom PDF page label for display.
///
/// Returns `null` when the label is unusable: malformed UTF-16 (unpaired
/// surrogates), contains C0/C1 control characters (including newline, tab and
/// DEL), is empty after trimming surrounding whitespace, looks like a raw
/// scanned source filename (e.g. `leg001.pdg`), or exceeds
/// [maxPageLabelBytes] UTF-8 bytes. Content after trimming is preserved as-is,
/// including internal whitespace.
String? normalizeReaderPageLabel(String raw) {
  if (!_hasWellFormedUtf16(raw)) return null;
  for (final rune in raw.runes) {
    if (rune < 0x20 || (rune >= 0x7F && rune <= 0x9F)) return null;
  }
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (!_hasVisibleLabelRune(trimmed)) return null;
  if (_looksLikeFilenamePageLabel(trimmed)) return null;
  if (utf8.encode(trimmed).length > maxPageLabelBytes) return null;
  return trimmed;
}

/// Whether [value] contains at least one visible (non-whitespace,
/// non-format/invisible) rune. Labels consisting solely of zero-width spaces,
/// byte-order marks or bidi controls would render as blank tokens, so they are
/// treated as unusable and fall back to the numeric page number.
bool _hasVisibleLabelRune(String value) {
  for (final rune in value.runes) {
    if (_isInvisibleOrWhitespaceRune(rune)) continue;
    return true;
  }
  return false;
}

bool _isInvisibleOrWhitespaceRune(int rune) {
  if (rune <= 0x20) return true;
  if (rune >= 0x7F && rune <= 0xA0) return true;
  if (rune == 0x00AD || rune == 0x061C || rune == 0x180E) return true;
  if (rune >= 0x2000 && rune <= 0x200F) return true;
  if (rune >= 0x2028 && rune <= 0x202F) return true;
  if (rune >= 0x205F && rune <= 0x206F) return true;
  if (rune == 0x1680 || rune == 0x3000 || rune == 0xFEFF) return true;
  if (rune >= 0xFFF9 && rune <= 0xFFFB) return true;
  if (rune >= 0xE0000 && rune <= 0xE007F) return true;
  return false;
}

bool _hasWellFormedUtf16(String value) {
  for (var i = 0; i < value.length; i++) {
    final codeUnit = value.codeUnitAt(i);
    if (codeUnit >= 0xD800 && codeUnit <= 0xDBFF) {
      if (i + 1 >= value.length) return false;
      final next = value.codeUnitAt(i + 1);
      if (next < 0xDC00 || next > 0xDFFF) return false;
      i++;
    } else if (codeUnit >= 0xDC00 && codeUnit <= 0xDFFF) {
      return false;
    }
  }
  return true;
}

/// Immutable custom page-label index derived from a [BookReaderInfo].
///
/// Labels are only usable when reader info is available and its label list
/// matches `pageCount`. Labels are normalized, and any normalized label that
/// occurs more than once across source pages is treated as unusable (all of
/// its occurrences fall back to the numeric document page number).
class ReaderPageLabelIndex {
  const ReaderPageLabelIndex._(this._labels);

  static const ReaderPageLabelIndex empty = ReaderPageLabelIndex._({});

  final Map<int, String> _labels;

  factory ReaderPageLabelIndex.fromInfo(BookReaderInfo? info) {
    if (info == null || !info.available) return empty;
    final rawLabels = info.pageLabels;
    if (rawLabels.isEmpty) return empty;
    if (rawLabels.length != info.pageCount) return empty;
    if (rawLabels.length > maxReaderPageLabels) return empty;
    final normalized = <int, String?>{};
    final counts = <String, int>{};
    for (var sourceIndex = 0; sourceIndex < rawLabels.length; sourceIndex++) {
      final label = normalizeReaderPageLabel(rawLabels[sourceIndex]);
      normalized[sourceIndex] = label;
      if (label != null) {
        counts[label] = (counts[label] ?? 0) + 1;
      }
    }
    final usable = <int, String>{};
    for (final entry in normalized.entries) {
      final label = entry.value;
      if (label != null && counts[label] == 1) {
        usable[entry.key] = label;
      }
    }
    if (usable.isEmpty) return empty;
    return ReaderPageLabelIndex._(Map.unmodifiable(usable));
  }

  bool get isEmpty => _labels.isEmpty;

  int get length => _labels.length;

  String? customLabelForSourceIndex(int? sourceIndex) {
    if (sourceIndex == null || sourceIndex < 0) return null;
    return _labels[sourceIndex];
  }

  String? customLabelForDocumentIndex(
    int documentIndex,
    List<PageSummary> pages,
  ) {
    if (documentIndex < 0 || documentIndex >= pages.length) return null;
    final page = pages[documentIndex];
    if (page.isNotePage) return null;
    return customLabelForSourceIndex(page.sourceIndex);
  }
}
