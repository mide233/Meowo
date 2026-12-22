import '../../core/models.dart';
import 'wiki_link_parser.dart';

/// Academic citation formats supported by Meowo's Citation Engine.
enum CitationStyle { bibtex, apa7, mla9, ieee, chicago }

/// Immutable bibliographic metadata extracted from a [DocumentMeta] and
/// optionally refined by the user in the Citation Sheet (purely in-memory,
/// 100% read-only safe).
class CitationMetadata {
  const CitationMetadata({
    required this.title,
    this.author = '',
    this.year = '',
    this.publisher = '',
    this.doi = '',
    this.pageLabel = '',
    this.bookFormat = '',
  });

  final String title;
  final String author;
  final String year;
  final String publisher;
  final String doi;
  final String pageLabel;
  final String bookFormat;

  CitationMetadata copyWith({
    String? title,
    String? author,
    String? year,
    String? publisher,
    String? doi,
    String? pageLabel,
    String? bookFormat,
  }) => CitationMetadata(
    title: title ?? this.title,
    author: author ?? this.author,
    year: year ?? this.year,
    publisher: publisher ?? this.publisher,
    doi: doi ?? this.doi,
    pageLabel: pageLabel ?? this.pageLabel,
    bookFormat: bookFormat ?? this.bookFormat,
  );

  /// Clean ASCII BibTeX citation key (e.g. `gurney2010color`, `newton1704optics`).
  String get citekey {
    final firstAuthor = author
        .split(RegExp(r';|\band\b', caseSensitive: false))
        .first
        .trim();
    final surnamePart = firstAuthor.contains(',')
        ? firstAuthor.split(',').first
        : firstAuthor.split(RegExp(r'\s+')).last;
    final authorToken = _firstAsciiWord(surnamePart);
    final yearToken =
        RegExp(r'\b([12]\d{3})\b').firstMatch(year)?.group(1) ?? '';
    final titleToken = _firstSignificantAsciiWord(title);
    final raw =
        '${authorToken.isEmpty ? 'ref' : authorToken}$yearToken$titleToken';
    final clean = raw.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_]'), '');
    return clean.isEmpty ? 'meowo_ref' : clean;
  }

  /// Extracts bibliographic metadata from [meta], optionally scanning a bounded
  /// slice of [samplePageText] (and optional [coverPageText]) for DOI & year.
  factory CitationMetadata.fromDocument(
    DocumentMeta meta, {
    String? pageLabel,
    String? samplePageText,
    String? coverPageText,
  }) {
    final book = meta.book;
    final rawTitle = (book != null && book.title.trim().isNotEmpty)
        ? book.title.trim()
        : meta.title.trim();
    final rawAuthor = (book?.author ?? '').trim();
    var detectedDoi = '';
    var detectedYear = '';

    void scan(String? text) {
      if (text == null || text.isEmpty) return;
      final slice = text.length > 4000 ? text.substring(0, 4000) : text;
      if (detectedDoi.isEmpty) {
        final doiMatch = _doiRe.firstMatch(slice);
        if (doiMatch != null) {
          detectedDoi = doiMatch
              .group(0)!
              .replaceAll(RegExp(r'[.,;)\]]+$'), '');
        }
      }
      if (detectedYear.isEmpty) {
        final yearMatch = _yearRe.firstMatch(slice);
        if (yearMatch != null) {
          detectedYear = yearMatch.group(1)!;
        }
      }
    }

    scan(samplePageText);
    if (detectedDoi.isEmpty || detectedYear.isEmpty) {
      scan(coverPageText);
    }
    if (detectedYear.isEmpty) {
      final titleYear = _yearRe.firstMatch(rawTitle);
      if (titleYear != null) detectedYear = titleYear.group(1)!;
    }

    return CitationMetadata(
      title: rawTitle.isEmpty ? 'Untitled' : rawTitle,
      author: rawAuthor,
      year: detectedYear,
      doi: detectedDoi,
      pageLabel: (pageLabel ?? '').trim(),
      bookFormat: (book?.format ?? '').trim().toUpperCase(),
    );
  }
}

final RegExp _doiRe = RegExp(r'\b10\.\d{4,9}/[-._;()/:A-Za-z0-9]+');
final RegExp _yearRe = RegExp(r'\b((?:19|20)\d{2})\b');
final RegExp _bibtexSpecialRe = RegExp(r'[\\{}%&#$_~^]');
final RegExp _doiPrefixRe = RegExp(
  r'^(?:https?://(?:dx\.)?doi\.org/|doi:\s*)',
  caseSensitive: false,
);
const Set<String> _stopWords = {
  'the',
  'a',
  'an',
  'of',
  'and',
  'in',
  'on',
  'to',
  'for',
  'with',
  'by',
  'from',
};

String _firstAsciiWord(String input) {
  final matches = RegExp(r'[A-Za-z]{2,}').allMatches(input);
  for (final m in matches) {
    return m.group(0)!.toLowerCase();
  }
  return '';
}

String _firstSignificantAsciiWord(String input) {
  final matches = RegExp(r'[A-Za-z]{2,}').allMatches(input);
  String? fallback;
  for (final m in matches) {
    final w = m.group(0)!.toLowerCase();
    fallback ??= w;
    if (!_stopWords.contains(w)) return w;
  }
  return fallback ?? '';
}

String _cleanOneLine(String raw) => raw
    .replaceAll(RegExp(r'[\r\n\u2028\u2029]+'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

String _normalizeDoi(String raw) {
  final oneLine = _cleanOneLine(raw);
  if (oneLine.isEmpty) return '';
  return oneLine.replaceFirst(_doiPrefixRe, '').trim();
}

/// Single-pass BibTeX/LaTeX escaping (never double-escapes `\textbackslash{}`).
String _escapeBibtex(String raw) {
  final oneLine = _cleanOneLine(raw);
  return oneLine.replaceAllMapped(_bibtexSpecialRe, (m) {
    return switch (m.group(0)!) {
      r'\' => r'\textbackslash{}',
      '{' => r'\{',
      '}' => r'\}',
      '%' => r'\%',
      '&' => r'\&',
      '#' => r'\#',
      r'$' => r'\$',
      '_' => r'\_',
      '~' => r'\textasciitilde{}',
      '^' => r'\textasciicircum{}',
      final other => other,
    };
  });
}

/// Preserves underscores & slashes in DOI identifiers while stripping braces.
String _escapeBibtexDoi(String doi) =>
    _normalizeDoi(doi).replaceAll(RegExp(r'[{}]'), '');

String _safeTruncate(String text, int maxCodeUnits) {
  if (text.length <= maxCodeUnits) return text;
  var end = maxCodeUnits;
  if (end > 0) {
    final lastUnit = text.codeUnitAt(end - 1);
    if (lastUnit >= 0xD800 && lastUnit <= 0xDBFF) {
      end--; // Do not split a UTF-16 surrogate pair!
    }
  }
  return '${text.substring(0, end)}…';
}

/// Formats [meta] into a publication-ready citation string in [style].
String formatCitation(CitationMetadata meta, CitationStyle style) {
  final title = _cleanOneLine(meta.title.isEmpty ? 'Untitled' : meta.title);
  final author = _cleanOneLine(meta.author);
  final year = _cleanOneLine(meta.year);
  final publisher = _cleanOneLine(meta.publisher);
  final doi = _normalizeDoi(meta.doi);
  final page = _cleanOneLine(meta.pageLabel);

  switch (style) {
    case CitationStyle.bibtex:
      final entryType = doi.isNotEmpty ? 'article' : 'book';
      final lines = <String>[
        '@$entryType{${meta.citekey},',
        '  title = {${_escapeBibtex(title)}},',
        if (author.isNotEmpty) '  author = {${_escapeBibtex(author)}},',
        if (year.isNotEmpty) '  year = {${_escapeBibtex(year)}},',
        if (publisher.isNotEmpty)
          '  publisher = {${_escapeBibtex(publisher)}},',
        if (page.isNotEmpty) '  pages = {${_escapeBibtex(page)}},',
        if (doi.isNotEmpty) '  doi = {${_escapeBibtexDoi(doi)}},',
        '}',
      ];
      return lines.join('\n');

    case CitationStyle.apa7:
      final parts = <String>[];
      if (author.isNotEmpty) {
        parts.add(author.endsWith('.') ? author : '$author.');
      }
      if (year.isNotEmpty) {
        parts.add('($year).');
      }
      final titleSeg = page.isNotEmpty ? '*$title* (p. $page).' : '*$title*.';
      parts.add(titleSeg);
      if (publisher.isNotEmpty) {
        parts.add(publisher.endsWith('.') ? publisher : '$publisher.');
      }
      if (doi.isNotEmpty) {
        parts.add('https://doi.org/$doi');
      }
      return parts.join(' ');

    case CitationStyle.mla9:
      final parts = <String>[];
      if (author.isNotEmpty) {
        parts.add(author.endsWith('.') ? author : '$author.');
      }
      parts.add('*$title*.');
      final pubBits = <String>[
        if (publisher.isNotEmpty) publisher,
        if (year.isNotEmpty) year,
        if (page.isNotEmpty) 'p. $page',
      ];
      if (pubBits.isNotEmpty) {
        parts.add('${pubBits.join(', ')}.');
      }
      if (doi.isNotEmpty) {
        parts.add('https://doi.org/$doi.');
      }
      return parts.join(' ');

    case CitationStyle.ieee:
      final bits = <String>[
        if (author.isNotEmpty) author,
        '*$title*',
        if (publisher.isNotEmpty) publisher,
        if (year.isNotEmpty) year,
        if (page.isNotEmpty) 'p. $page',
        if (doi.isNotEmpty) 'doi: $doi',
      ];
      return '${bits.join(', ')}.';

    case CitationStyle.chicago:
      final parts = <String>[];
      if (author.isNotEmpty) {
        parts.add(author.endsWith('.') ? author : '$author.');
      }
      parts.add('*$title*.');
      final tail = <String>[
        if (publisher.isNotEmpty) publisher,
        if (year.isNotEmpty) year,
      ];
      if (tail.isNotEmpty) parts.add('${tail.join(', ')}.');
      if (page.isNotEmpty) parts.add('p. $page.');
      if (doi.isNotEmpty) parts.add('https://doi.org/$doi.');
      return parts.join(' ');
  }
}

/// Formats a quoted passage alongside its formatted academic attribution.
String formatQuotedCitation(
  String quote,
  CitationMetadata meta,
  CitationStyle style,
) {
  final cleanQuote = quote.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
  final citation = formatCitation(meta, style);
  if (cleanQuote.isEmpty) return citation;
  final quotedLines = cleanQuote
      .split('\n')
      .map((l) => '> ${l.trimRight()}')
      .join('\n');
  if (style == CitationStyle.bibtex) {
    return '$quotedLines\n\n```bibtex\n$citation\n```';
  }
  return '$quotedLines\n\n— $citation';
}

String _yamlQuote(String raw) {
  final clean = _cleanOneLine(raw)
      .replaceAll(r'\', r'\\')
      .replaceAll('"', r'\"');
  return '"$clean"';
}

/// Page snapshot passed to [buildObsidianResearchMarkdown] (read-only projection).
class ResearchPageInput {
  const ResearchPageInput({
    required this.pageIndex,
    required this.pageLabel,
    required this.isNotePage,
    this.bodyMarkdown = '',
    this.textBoxes = const [],
    this.sourceExcerpt = '',
    this.annotationCount = 0,
  });

  final int pageIndex;
  final String pageLabel;
  final bool isNotePage;
  final String bodyMarkdown;
  final List<String> textBoxes;
  final String sourceExcerpt;
  final int annotationCount;
}

/// Builds an Obsidian & Notion-ready PKM Research Markdown bundle with YAML
/// frontmatter, BibTeX citekey, `[[Book#pN]]` deep-link callouts, bookmarks,
/// and preserved `- [ ]` tasks & `$$...$$` math.
String buildObsidianResearchMarkdown({
  required DocumentMeta meta,
  required CitationMetadata citation,
  required List<ResearchPageInput> pages,
  List<({int pageIndex, String pageLabel, String label})> bookmarks = const [],
  CitationStyle citationStyle = CitationStyle.apa7,
  DateTime? exportedAt,
}) {
  final buf = StringBuffer();
  final ts = (exportedAt ?? DateTime.now()).toIso8601String().split('T').first;
  final title = _cleanOneLine(
    citation.title.isEmpty ? 'Untitled' : citation.title,
  );
  final doi = _normalizeDoi(citation.doi);

  // 1. YAML frontmatter (Obsidian Properties / Notion-friendly).
  buf.writeln('---');
  buf.writeln('title: ${_yamlQuote(title)}');
  if (citation.author.trim().isNotEmpty) {
    buf.writeln('author: ${_yamlQuote(citation.author)}');
  }
  buf.writeln('citekey: ${citation.citekey}');
  if (citation.year.trim().isNotEmpty) {
    buf.writeln('year: ${_yamlQuote(citation.year)}');
  }
  if (doi.isNotEmpty) {
    buf.writeln('doi: ${_yamlQuote(doi)}');
  }
  if (meta.isBook && citation.bookFormat.isNotEmpty) {
    buf.writeln('source: ${_yamlQuote(citation.bookFormat)}');
  }
  buf.writeln('exported: $ts');
  buf.writeln('tags:');
  buf.writeln('  - meowo');
  buf.writeln('  - ${meta.isBook ? 'reading-notes' : 'notes'}');
  buf.writeln('---');
  buf.writeln();
  buf.writeln('# $title');
  buf.writeln();

  // 2. Formatted academic citation callout block.
  buf.writeln('> [!cite] Citation');
  for (final line in formatCitation(citation, citationStyle).split('\n')) {
    buf.writeln('> $line');
  }
  buf.writeln();

  // 3. Bookmarks section with [[Book#pN]] anchors.
  if (bookmarks.isNotEmpty) {
    buf.writeln('## Bookmarks');
    buf.writeln();
    for (final b in bookmarks) {
      final anchor = formatPageWikiLink(
        meta.title,
        b.pageIndex,
        isInfinite: meta.isInfinite,
      );
      final cleanPage = _cleanOneLine(b.pageLabel);
      final cleanLabel = _cleanOneLine(b.label);
      final prefix = anchor.isNotEmpty ? '$anchor (p. $cleanPage)' : 'p. $cleanPage';
      final suffix = cleanLabel.isNotEmpty ? ' — $cleanLabel' : '';
      buf.writeln('- $prefix$suffix');
    }
    buf.writeln();
  }

  // 4. Annotated pages & study notes as Obsidian callouts.
  final nonEmptyPages = pages.where(
    (p) =>
        p.bodyMarkdown.trim().isNotEmpty ||
        p.textBoxes.any((t) => t.trim().isNotEmpty) ||
        p.annotationCount > 0,
  );

  for (final p in nonEmptyPages) {
    final anchor = formatPageWikiLink(
      meta.title,
      p.pageIndex,
      isInfinite: meta.isInfinite,
    );
    final cleanPage = _cleanOneLine(p.pageLabel);
    buf.writeln(
      anchor.isNotEmpty ? '## Page $cleanPage · $anchor' : '## Page $cleanPage',
    );
    buf.writeln();
    final body = p.bodyMarkdown.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
    if (body.isNotEmpty) {
      buf.writeln(body);
      buf.writeln();
    }
    for (final box in p.textBoxes) {
      final trimmed = box.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
      if (trimmed.isEmpty) continue;
      buf.writeln('> [!note] Card');
      for (final line in trimmed.split('\n')) {
        buf.writeln('> $line');
      }
      buf.writeln();
    }
    if (meta.isBook &&
        !p.isNotePage &&
        p.annotationCount > 0 &&
        p.sourceExcerpt.trim().isNotEmpty) {
      final excerpt = p.sourceExcerpt
          .replaceAll('\r\n', '\n')
          .replaceAll('\r', '\n')
          .trim();
      final clipped = _safeTruncate(excerpt, 1200);
      buf.writeln('> [!quote] Source excerpt (p. $cleanPage)');
      for (final line in clipped.split('\n')) {
        buf.writeln('> $line');
      }
      buf.writeln();
    }
  }

  return buf.toString().trimRight();
}
