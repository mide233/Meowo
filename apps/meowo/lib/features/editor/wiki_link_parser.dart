/// Pure Dart parser and formatter for Meowo `[[Wiki-Link]]` targets,
/// including page-anchored deep links (`[[Title#p12]]` / `[[Title#p12|Alias]]`).
class ParsedWikiLink {
  const ParsedWikiLink({
    required this.title,
    this.pageIndex,
    this.pageLabel,
  });

  /// Normalized target document title (without trailing `#pN` page anchor).
  final String title;

  /// Optional 0-based target page index parsed from `#pN` (1-based).
  final int? pageIndex;

  /// Human-readable page badge such as `p.12`, or `null` when unanchored.
  final String? pageLabel;

  bool get hasPageAnchor => pageIndex != null;
}

final RegExp _pageAnchorSuffixPattern = RegExp(r'^[pP]([1-9][0-9]{0,5})$');

/// Parses a raw wiki-link target (the part before `|alias`).
///
/// Only a valid trailing `#p<digits>` (1..6 digits, starting with 1-9) is
/// stripped as a page anchor; literal `#` inside titles like `C# Basics` or
/// `Issue #42` is preserved verbatim.
ParsedWikiLink parseWikiLinkTarget(String rawTarget) {
  final trimmed = rawTarget.trim();
  if (trimmed.isEmpty) {
    return const ParsedWikiLink(title: '');
  }
  final hash = trimmed.lastIndexOf('#');
  if (hash > 0 && hash + 2 <= trimmed.length) {
    final suffix = trimmed.substring(hash + 1);
    final match = _pageAnchorSuffixPattern.firstMatch(suffix);
    if (match != null) {
      final prefix = trimmed.substring(0, hash).trim();
      final pageNumber = int.tryParse(match.group(1)!);
      if (prefix.isNotEmpty && pageNumber != null && pageNumber > 0) {
        return ParsedWikiLink(
          title: prefix,
          pageIndex: pageNumber - 1,
          pageLabel: 'p.$pageNumber',
        );
      }
    }
  }
  return ParsedWikiLink(title: trimmed);
}

/// Formats the clean visible label for a wiki-link pill/link.
///
/// Explicit aliases always win; otherwise anchored links display
/// `Title · p.12` instead of raw `#p12`.
String formatWikiLinkDisplayLabel(String rawTarget, {String? alias}) {
  final cleanAlias = alias?.trim() ?? '';
  if (cleanAlias.isNotEmpty) return cleanAlias;
  final parsed = parseWikiLinkTarget(rawTarget);
  if (parsed.title.isEmpty) return rawTarget.trim();
  if (parsed.pageLabel != null) {
    return '${parsed.title} · ${parsed.pageLabel}';
  }
  return parsed.title;
}

/// Formats a copyable `[[Title#pN]]` deep-link for the current document page.
String formatPageWikiLink(
  String title,
  int pageIndex, {
  bool isInfinite = false,
}) {
  final cleanTitle = title
      .replaceAll('[', '')
      .replaceAll(']', '')
      .replaceAll('|', ' ')
      .replaceAll('`', '')
      .replaceAll('\r', ' ')
      .replaceAll('\n', ' ')
      .trim();
  if (cleanTitle.isEmpty) return '';
  if (isInfinite || pageIndex < 0) {
    return '[[$cleanTitle]]';
  }
  return '[[$cleanTitle#p${pageIndex + 1}]]';
}
