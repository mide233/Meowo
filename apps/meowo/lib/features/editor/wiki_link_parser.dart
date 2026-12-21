import 'dart:ui' show Rect;

/// Pure Dart parser and formatter for Meowo `[[Wiki-Link]]` targets,
/// including page-anchored deep links (`[[Title#p12]]`) and exact-region
/// back-jump links (`[[Title#p12@16,24,84,60]]` / `[[Title#p12|Alias]]`).
class ParsedWikiLink {
  const ParsedWikiLink({
    required this.title,
    this.pageIndex,
    this.pageLabel,
    this.normalizedRegion,
  });

  /// Normalized target document title (without trailing `#pN` page anchor).
  final String title;

  /// Optional 0-based target page index parsed from `#pN` (1-based).
  final int? pageIndex;

  /// Human-readable page badge such as `p.12`, or `null` when unanchored.
  final String? pageLabel;

  /// Optional normalized `[0, 1] x [0, 1]` source region for exact back-jump
  /// focus halos (`@l,t,r,b` percentage coordinates).
  final Rect? normalizedRegion;

  bool get hasPageAnchor => pageIndex != null;
  bool get hasRegionAnchor => normalizedRegion != null;
}

final RegExp _pageAnchorSuffixPattern = RegExp(
  r'^[pP]([1-9][0-9]{0,5})(?:@([0-9]{1,3}),([0-9]{1,3}),([0-9]{1,3}),([0-9]{1,3}))?$',
);

/// Parses a raw wiki-link target (the part before `|alias`).
///
/// Only a valid trailing `#p<digits>` or `#p<digits>@l,t,r,b` is stripped as a
/// page anchor; literal `#` inside titles like `C# Basics` or `Issue #42` is
/// preserved verbatim.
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
        Rect? region;
        if (match.group(2) != null) {
          final l = int.tryParse(match.group(2)!);
          final t = int.tryParse(match.group(3)!);
          final r = int.tryParse(match.group(4)!);
          final b = int.tryParse(match.group(5)!);
          if (l == null ||
              t == null ||
              r == null ||
              b == null ||
              l < 0 ||
              t < 0 ||
              r > 100 ||
              b > 100 ||
              l >= r ||
              t >= b) {
            return ParsedWikiLink(title: trimmed);
          }
          region = Rect.fromLTRB(l / 100.0, t / 100.0, r / 100.0, b / 100.0);
        }
        return ParsedWikiLink(
          title: prefix,
          pageIndex: pageNumber - 1,
          pageLabel: 'p.$pageNumber',
          normalizedRegion: region,
        );
      }
    }
  }
  return ParsedWikiLink(title: trimmed);
}

/// Formats the clean visible label for a wiki-link pill/link.
///
/// Explicit aliases always win; otherwise anchored links display
/// `Title · p.12` (hiding raw `@l,t,r,b` region coords).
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

/// Formats a copyable `[[Title#pN]]` or `[[Title#pN@l,t,r,b]]` deep-link for
/// the current document page (and optional normalized crop region).
String formatPageWikiLink(
  String title,
  int pageIndex, {
  bool isInfinite = false,
  Rect? normalizedRegion,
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
  if (normalizedRegion != null && normalizedRegion.isFinite) {
    var l = (normalizedRegion.left * 100).round().clamp(0, 99);
    var t = (normalizedRegion.top * 100).round().clamp(0, 99);
    var r = (normalizedRegion.right * 100).round().clamp(l + 1, 100);
    var b = (normalizedRegion.bottom * 100).round().clamp(t + 1, 100);
    if (l < r && t < b) {
      return '[[$cleanTitle#p${pageIndex + 1}@$l,$t,$r,$b]]';
    }
  }
  return '[[$cleanTitle#p${pageIndex + 1}]]';
}
