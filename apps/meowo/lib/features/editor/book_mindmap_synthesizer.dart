import 'dart:math' as math;
import 'dart:ui';

import '../../core/ids.dart';
import '../../core/models.dart';
import 'study_board_logic.dart';
import 'wiki_link_parser.dart';

/// A single book highlight, study-tape excerpt, or page text note to be placed
/// into the synthesized Liquid Study Board Mindmap.
class MindmapExcerptInput {
  const MindmapExcerptInput({
    required this.pageIndex,
    required this.pageLabel,
    required this.text,
    this.accentColor,
    this.isNote = false,
  });

  /// 0-based document page index inside the source book.
  final int pageIndex;
  final String pageLabel;
  final String text;
  final Color? accentColor;
  final bool isNote;
}

/// Pure output of [synthesizeBookMindmapPlan], ready to commit onto an Infinite
/// Study Board in a single atomic Undoable step.
class MindmapSynthesisPlan {
  const MindmapSynthesisPlan({
    required this.newCards,
    required this.newConnectors,
    required this.chaptersAdded,
    required this.excerptsAdded,
    required this.skippedDuplicates,
    this.rootAdded = false,
  });

  final List<TextElement> newCards;
  final List<StrokeElement> newConnectors;
  final int chaptersAdded;
  final int excerptsAdded;
  final int skippedDuplicates;
  final bool rootAdded;

  int get cardsAdded => newCards.length;
  bool get isEmpty => newCards.isEmpty && newConnectors.isEmpty;
}

class _OutlineBranch {
  _OutlineBranch({
    required this.key,
    required this.title,
    required this.depth,
    required this.docPageIndex,
    this.parentKey,
    this.pageBucket,
  });

  final String key;
  final String title;
  final int depth; // 1 = top-level chapter, 2 = section, 3 = subsection
  final int docPageIndex;
  final String? parentKey;
  final int? pageBucket; // Non-null only for fallback 10-page clusters.
  final List<_OutlineBranch> children = <_OutlineBranch>[];
  final List<MindmapExcerptInput> excerpts = <MindmapExcerptInput>[];

  bool get hasAnyExcerpts {
    if (excerpts.isNotEmpty) return true;
    for (final c in children) {
      if (c.hasAnyExcerpts) return true;
    }
    return false;
  }
}

class _LayoutNode {
  _LayoutNode({
    required this.key,
    required this.depth,
    required this.element,
    this.existing = false,
    this.parent,
  });

  final String key;
  final int depth;
  TextElement element;
  final bool existing;
  final _LayoutNode? parent;
  final List<_LayoutNode> children = <_LayoutNode>[];
  double subtreeHeight = 0;
}

const double _kRootWidth = 280.0;
const double _kBranchWidth = 248.0;
const double _kExcerptWidth = 276.0;
const double _kColumnStepX = 336.0;
const double _kRowGapY = 24.0;
const double _kOriginX = 56.0;
const double _kOriginY = 56.0;
const int _kMaxOutlineNodes = 80;
const int _kMaxExcerpts = 180;
const int _kMaxDepth = 3;

String _normalizeFingerprint(String raw) =>
    raw.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();

String _sanitizeSingleLine(String raw, {bool stripLeadingHashes = false}) {
  var s = raw
      .replaceAll('\r\n', ' ')
      .replaceAll('\r', ' ')
      .replaceAll('\n', ' ')
      .replaceAll(RegExp(r'[\u2028\u2029\t]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (stripLeadingHashes) {
    s = s.replaceFirst(RegExp(r'^#+\s*'), '').trim();
  }
  return s;
}

String _excerptFingerprint(String link, String text) {
  final normText = _normalizeFingerprint(text);
  // Use full normalized text (bounded at 512 chars + length + hash) so distinct
  // passages sharing a 72-char prefix are never falsely collapsed as duplicates.
  final body = normText.length <= 512
      ? normText
      : '${normText.substring(0, 512)}#${normText.length}:${normText.hashCode}';
  return '${_normalizeFingerprint(link)}|$body';
}

String _branchIdentityKey(String normalizedHeading, String link) {
  final normLink = _normalizeFingerprint(link);
  return '$normalizedHeading|$normLink';
}

double _estimateCardHeight(String markdown, double width, double fontSize) {
  final usableWidth = math.max(120.0, width - 24.0);
  final charsPerLine = math.max(12.0, usableWidth / (fontSize * 0.68));
  var lines = 0;
  for (final rawLine in markdown.split('\n')) {
    if (rawLine.trim().isEmpty) {
      lines += 1;
    } else {
      // Account for wide CJK glyphs (~1.7x Latin width).
      var units = 0.0;
      for (final rune in rawLine.runes) {
        units += rune > 0x2E7F ? 1.7 : 1.0;
      }
      lines += math.max(1, (units / charsPerLine).ceil());
    }
  }
  final lineH = fontSize * 1.48;
  return (lines * lineH + 26.0).clamp(64.0, 380.0).toDouble();
}

/// Counts total outline nodes (capped at [_kMaxOutlineNodes] and depth <= 3)
/// for preview summaries before synthesis.
int countMindmapOutlineNodes(List<BookOutlineNode> outline) {
  var count = 0;
  void walk(List<BookOutlineNode> nodes, int depth) {
    if (depth > _kMaxDepth || count >= _kMaxOutlineNodes) return;
    for (final n in nodes) {
      if (count >= _kMaxOutlineNodes) return;
      if (_sanitizeSingleLine(n.title, stripLeadingHashes: true).isNotEmpty) {
        count++;
      }
      if (n.children.isNotEmpty) walk(n.children, depth + 1);
    }
  }

  walk(outline, 1);
  return count;
}

int? _firstValidDescendantDocPage(
  BookOutlineNode node,
  Map<int, int> sourceToDocIndex,
  int? maxValidDocIndex,
) {
  for (final child in node.children) {
    final mapped = _resolveOutlineDocPage(
      child.pageIndex,
      sourceToDocIndex,
      maxValidDocIndex,
    );
    if (mapped != null) return mapped;
    final nested = _firstValidDescendantDocPage(
      child,
      sourceToDocIndex,
      maxValidDocIndex,
    );
    if (nested != null) return nested;
  }
  return null;
}

int? _resolveOutlineDocPage(
  int? sourcePage,
  Map<int, int> sourceToDocIndex,
  int? maxValidDocIndex,
) {
  if (sourcePage == null || sourcePage < 0) return null;
  if (sourceToDocIndex.isNotEmpty) {
    final mapped = sourceToDocIndex[sourcePage];
    if (mapped != null && mapped >= 0) return mapped;
    if (maxValidDocIndex != null) {
      return sourcePage.clamp(0, maxValidDocIndex);
    }
    return null;
  }
  return sourcePage;
}

bool _isFiniteRect(Rect r) =>
    r.left.isFinite &&
    r.top.isFinite &&
    r.right.isFinite &&
    r.bottom.isFinite &&
    r.width >= 0 &&
    r.height >= 0;

/// Synthesizes a structured, non-overlapping Book-to-Mindmap DAG on [boardPage]
/// from [outline] and harvested [excerpts], with non-destructive incremental
/// deduplication against any cards already on [boardPage].
MindmapSynthesisPlan synthesizeBookMindmapPlan({
  required PageModel boardPage,
  required String bookTitle,
  String? bookAuthor,
  required List<BookOutlineNode> outline,
  required Map<int, int> sourceToDocIndex,
  required List<MindmapExcerptInput> excerpts,
  bool populatedChaptersOnly = true,
  bool darkPaper = false,
  String untitledFallback = 'Untitled',
  String Function(int startPage, int endPage)? pageGroupLabel,
}) {
  final rawTitle = _sanitizeSingleLine(bookTitle, stripLeadingHashes: true);
  final cleanTitle = rawTitle.isEmpty
      ? _sanitizeSingleLine(untitledFallback, stripLeadingHashes: true)
      : rawTitle;
  final effectiveTitle = cleanTitle.isEmpty ? 'Untitled' : cleanTitle;
  final cleanAuthor = _sanitizeSingleLine(
    bookAuthor ?? '',
  ).replaceAll('*', '');

  // Deduplicate input excerpts FIRST (stable page order), then cap at _kMaxExcerpts.
  final indexedExcerpts = <(int origIdx, MindmapExcerptInput ex)>[
    for (var i = 0; i < excerpts.length; i++)
      if (excerpts[i].text.trim().isNotEmpty) (i, excerpts[i]),
  ]..sort((a, b) {
    final cmp = a.$2.pageIndex.compareTo(b.$2.pageIndex);
    return cmp != 0 ? cmp : a.$1.compareTo(b.$1);
  });

  final dedupedInputExcerpts = <MindmapExcerptInput>[];
  final seenInputFps = <String>{};
  for (final item in indexedExcerpts) {
    final ex = item.$2;
    final exLink = formatPageWikiLink(effectiveTitle, ex.pageIndex);
    final fp = _excerptFingerprint(exLink, ex.text.trim());
    if (seenInputFps.add(fp)) {
      dedupedInputExcerpts.add(ex);
      if (dedupedInputExcerpts.length >= _kMaxExcerpts) break;
    }
  }

  final maxValidDocIndex = sourceToDocIndex.isEmpty
      ? null
      : sourceToDocIndex.values.reduce(math.max);

  // 1. Build branch tree from PDF/EPUB outline (or fallback 10-page clusters).
  final allBranches = <_OutlineBranch>[];
  final rootBranches = <_OutlineBranch>[];
  var branchSeq = 0;

  void collectOutline(
    List<BookOutlineNode> nodes,
    int depth,
    _OutlineBranch? parent,
  ) {
    if (depth > _kMaxDepth || allBranches.length >= _kMaxOutlineNodes) return;
    int? prevSiblingPage;
    for (final node in nodes) {
      if (allBranches.length >= _kMaxOutlineNodes) return;
      final title = _sanitizeSingleLine(node.title, stripLeadingHashes: true);
      if (title.isEmpty) continue;
      final directPage = _resolveOutlineDocPage(
        node.pageIndex,
        sourceToDocIndex,
        maxValidDocIndex,
      );
      final inferredPage =
          directPage ??
          _firstValidDescendantDocPage(
            node,
            sourceToDocIndex,
            maxValidDocIndex,
          ) ??
          prevSiblingPage ??
          parent?.docPageIndex ??
          0;
      prevSiblingPage = inferredPage;
      final branch = _OutlineBranch(
        key: 'ch-${branchSeq++}',
        title: title,
        depth: depth,
        docPageIndex: math.max(0, inferredPage),
        parentKey: parent?.key,
      );
      allBranches.add(branch);
      if (parent == null) {
        rootBranches.add(branch);
      } else {
        parent.children.add(branch);
      }
      if (node.children.isNotEmpty) {
        collectOutline(node.children, depth + 1, branch);
      }
    }
  }

  collectOutline(outline, 1, null);

  if (allBranches.isNotEmpty) {
    // Map each excerpt to the deepest branch whose docPageIndex <= excerpt.pageIndex
    // and starts closest before the excerpt (preferring earlier branches on equal
    // depth/page so later page-less Part containers never steal front-matter).
    for (final ex in dedupedInputExcerpts) {
      _OutlineBranch? best;
      for (final b in allBranches) {
        if (b.docPageIndex <= ex.pageIndex) {
          if (best == null ||
              b.docPageIndex > best.docPageIndex ||
              (b.docPageIndex == best.docPageIndex && b.depth > best.depth)) {
            best = b;
          }
        }
      }
      best ??= allBranches.first;
      best.excerpts.add(ex);
    }
  } else if (dedupedInputExcerpts.isNotEmpty) {
    // Book has no embedded outline: cluster excerpts into clean 10-page groups.
    final groups = <int, List<MindmapExcerptInput>>{};
    for (final ex in dedupedInputExcerpts) {
      final bucket = math.max(0, ex.pageIndex) ~/ 10;
      groups.putIfAbsent(bucket, () => <MindmapExcerptInput>[]).add(ex);
    }
    final sortedBuckets = groups.keys.toList()..sort();
    for (final bucket in sortedBuckets) {
      final items = groups[bucket]!;
      final startP = bucket * 10 + 1;
      final endP = bucket * 10 + 10;
      final title = _sanitizeSingleLine(
        pageGroupLabel != null
            ? pageGroupLabel(startP, endP)
            : 'Pages $startP–$endP',
        stripLeadingHashes: true,
      );
      final branch = _OutlineBranch(
        key: 'pg-$bucket',
        title: title,
        depth: 1,
        docPageIndex: items.first.pageIndex,
        pageBucket: bucket,
      )..excerpts.addAll(items);
      allBranches.add(branch);
      rootBranches.add(branch);
    }
  }

  // Filter out empty chapters if requested (keeping ancestors of populated nodes).
  List<_OutlineBranch> filterBranches(List<_OutlineBranch> list) {
    if (!populatedChaptersOnly) return list;
    final out = <_OutlineBranch>[];
    for (final b in list) {
      if (!b.hasAnyExcerpts) continue;
      final keptChildren = filterBranches(b.children);
      final clone = _OutlineBranch(
        key: b.key,
        title: b.title,
        depth: b.depth,
        docPageIndex: b.docPageIndex,
        parentKey: b.parentKey,
        pageBucket: b.pageBucket,
      )
        ..children.addAll(keptChildren)
        ..excerpts.addAll(b.excerpts);
      out.add(clone);
    }
    return out;
  }

  final activeRoots = filterBranches(rootBranches);
  if (activeRoots.isEmpty && dedupedInputExcerpts.isEmpty) {
    return const MindmapSynthesisPlan(
      newCards: [],
      newConnectors: [],
      chaptersAdded: 0,
      excerptsAdded: 0,
      skippedDuplicates: 0,
    );
  }

  // 2. Scan existing cards on boardPage for non-destructive incremental sync!
  final existingCards = <TextElement>[];
  final occupiedRects = <Rect>[];
  var existingMaxY = _kOriginY;
  var hasExistingContent = false;
  for (final layer in boardPage.layers) {
    if (!layer.visible) continue;
    for (final el in layer.elements) {
      final bounds = connectorElementBounds(el);
      if (_isFiniteRect(bounds)) {
        occupiedRects.add(bounds);
        if (bounds.bottom > existingMaxY) existingMaxY = bounds.bottom;
        hasExistingContent = true;
      }
      if (el is TextElement) existingCards.add(el);
    }
  }

  final rootLink = formatPageWikiLink(effectiveTitle, 0);
  final rootHeadingNorm = _normalizeFingerprint('# $effectiveTitle');
  TextElement? existingRoot;
  // Disambiguated by `heading|link` (plus a fallback bucket-by-link map for
  // locale-independent page-group matching when switching EN <-> ZH!).
  final existingBranchByKey = <String, List<TextElement>>{};
  final existingPageGroupByBucket = <int, TextElement>{};
  final existingExcerptFingerprints = <String>{};

  for (final card in existingCards) {
    final md = card.markdown;
    final norm = _normalizeFingerprint(md);
    if (existingRoot == null &&
        norm.startsWith(rootHeadingNorm) &&
        (rootLink.isEmpty || norm.contains(_normalizeFingerprint(rootLink)))) {
      existingRoot = card;
    }

    final lines = md
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    String? heading;
    String cardLink = '';
    for (final line in lines) {
      if (heading == null &&
          (line.startsWith('## ') || line.startsWith('### '))) {
        heading = _normalizeFingerprint(
          line.replaceFirst(RegExp(r'^#{2,3}\s+'), ''),
        );
      } else if (cardLink.isEmpty && line.contains('[[')) {
        cardLink = line;
      }
    }
    if (heading != null && heading.isNotEmpty) {
      final idKey = _branchIdentityKey(heading, cardLink);
      existingBranchByKey
          .putIfAbsent(idKey, () => <TextElement>[])
          .add(card);
      // Locale-independent page-group recovery via `[[Title#pN]]` anchor!
      final linkMatch = RegExp(r'#p(\d+)\]\]').firstMatch(cardLink);
      if (linkMatch != null) {
        final oneBased = int.tryParse(linkMatch.group(1) ?? '');
        if (oneBased != null && oneBased >= 1) {
          final bucket = (oneBased - 1) ~/ 10;
          existingPageGroupByBucket.putIfAbsent(bucket, () => card);
        }
      }
    }

    // Extract excerpt fingerprint (works even if bookTitle produced empty wiki-link).
    if (lines.length >= 2 && lines.first.contains('[[')) {
      final quoteBody = lines
          .skip(1)
          .map((l) => l.startsWith('>') ? l.substring(1).trim() : l)
          .join(' ');
      existingExcerptFingerprints.add(
        _excerptFingerprint(lines.first, quoteBody),
      );
    } else if (lines.isNotEmpty && lines.first.startsWith('>')) {
      final quoteBody = lines
          .map((l) => l.startsWith('>') ? l.substring(1).trim() : l)
          .join(' ');
      existingExcerptFingerprints.add(_excerptFingerprint('', quoteBody));
    }
  }

  // 3. Build layout tree & track new cards + directed edges.
  final newCards = <TextElement>[];
  final edges = <({TextElement from, TextElement to, Color? color})>[];
  var chaptersAdded = 0;
  var excerptsAdded = 0;
  var skippedDuplicates = 0;

  // Calibrated WCAG-safe palettes for both Light & Dark Study Board paper tones!
  final rootColor = darkPaper
      ? const Color(0xFFF2EFEA)
      : const Color(0xFF1F1D1B);
  final excerptColor = darkPaper
      ? const Color(0xFFE5E2DC)
      : const Color(0xFF23201E);
  final defaultConnectorColor = darkPaper
      ? const Color(0xFFD98A48)
      : const Color(0xFFB4692A);
  final branchColorByDepth = darkPaper
      ? const <Color>[
          Color(0xFFF0B27A), // Warm apricot chapter heading on dark slate
          Color(0xFF7FD1A0), // Mint emerald section heading
          Color(0xFF93B8EA), // Soft sky indigo subsection heading
        ]
      : const <Color>[
          Color(0xFF8A4B16), // Warm amber-terracotta chapter heading
          Color(0xFF285E40), // Forest emerald section heading
          Color(0xFF334E73), // Slate indigo subsection heading
        ];

  final rootMd = StringBuffer('# $effectiveTitle');
  if (cleanAuthor.isNotEmpty) {
    rootMd.write('\n*$cleanAuthor*');
  }
  if (rootLink.isNotEmpty) {
    rootMd.write('\n\n$rootLink');
  }
  final rootAdded = existingRoot == null;
  final rootCard = existingRoot ??
      TextElement(
        id: IdGenerator.next(),
        x: _kOriginX,
        y: _kOriginY,
        w: _kRootWidth,
        h: _estimateCardHeight(rootMd.toString(), _kRootWidth - 20.0, 16.0) + 16.0,
        markdown: rootMd.toString(),
        fontSize: 16.0,
        lineHeight: 1.4,
        color: rootColor,
        cardTint: CardTint.amber,
      );
  if (rootAdded) newCards.add(rootCard);

  final rootNode = _LayoutNode(
    key: 'root',
    depth: 0,
    element: rootCard,
    existing: !rootAdded,
  );

  // Track consumed existing branch cards by occurrence so duplicate headings on
  // the same page never alias onto a single card in two subtrees!
  final usedBranchKeyCount = <String, int>{};

  void populateTree(_OutlineBranch branch, _LayoutNode parentLayout) {
    final link = formatPageWikiLink(effectiveTitle, branch.docPageIndex);
    final branchKey = _branchIdentityKey(
      _normalizeFingerprint(branch.title),
      link,
    );
    final occ = usedBranchKeyCount[branchKey] ?? 0;
    usedBranchKeyCount[branchKey] = occ + 1;

    TextElement? existingBranch;
    final candidates = existingBranchByKey[branchKey];
    if (candidates != null && occ < candidates.length) {
      existingBranch = candidates[occ];
    } else if (branch.pageBucket != null && occ == 0) {
      existingBranch = existingPageGroupByBucket[branch.pageBucket!];
    }

    final prefix = branch.depth == 1 ? '## ' : '### ';
    final branchMd = link.isEmpty
        ? '$prefix${branch.title}'
        : '$prefix${branch.title}\n\n$link';
    final colorIdx = (branch.depth - 1).clamp(0, branchColorByDepth.length - 1);
    const branchTintByDepth = <CardTint>[
      CardTint.amber,
      CardTint.sage,
      CardTint.sky,
    ];

    final TextElement branchCard;
    final bool isExistingBranch = existingBranch != null;
    if (isExistingBranch) {
      branchCard = existingBranch;
    } else {
      branchCard = TextElement(
        id: IdGenerator.next(),
        x: _kOriginX,
        y: _kOriginY,
        w: _kBranchWidth,
        h: _estimateCardHeight(branchMd, _kBranchWidth - 20.0, 14.5) + 16.0,
        markdown: branchMd,
        fontSize: 14.5,
        lineHeight: 1.38,
        color: branchColorByDepth[colorIdx],
        cardTint: branchTintByDepth[colorIdx],
      );
      newCards.add(branchCard);
      chaptersAdded++;
      edges.add((
        from: parentLayout.element,
        to: branchCard,
        color: branchColorByDepth[colorIdx],
      ));
    }

    final branchLayout = _LayoutNode(
      key: branch.key,
      depth: branch.depth,
      element: branchCard,
      existing: isExistingBranch,
      parent: parentLayout,
    );
    parentLayout.children.add(branchLayout);

    for (final child in branch.children) {
      populateTree(child, branchLayout);
    }

    for (final ex in branch.excerpts) {
      final exLink = formatPageWikiLink(effectiveTitle, ex.pageIndex);
      final cleanExText = ex.text.trim();
      if (cleanExText.isEmpty) continue;
      final fp = _excerptFingerprint(exLink, cleanExText);
      if (existingExcerptFingerprints.contains(fp)) {
        skippedDuplicates++;
        continue;
      }
      existingExcerptFingerprints.add(fp);

      final exMd = formatStudyBoardExcerptMarkdown(
        sourceTitle: effectiveTitle,
        sourcePageIndex: ex.pageIndex,
        excerpt: cleanExText,
      );
      final exCard = TextElement(
        id: IdGenerator.next(),
        x: _kOriginX,
        y: _kOriginY,
        w: _kExcerptWidth,
        h: _estimateCardHeight(exMd, _kExcerptWidth - 20.0, 13.5) + 16.0,
        markdown: exMd,
        fontSize: 13.5,
        lineHeight: 1.4,
        color: excerptColor,
        cardTint: ex.isNote
            ? CardTint.lavender
            : CardTint.fromAccentColor(ex.accentColor),
      );
      newCards.add(exCard);
      excerptsAdded++;
      edges.add((
        from: branchCard,
        to: exCard,
        color: ex.accentColor ?? (ex.isNote ? branchColorByDepth[colorIdx] : null),
      ));
      branchLayout.children.add(
        _LayoutNode(
          key: 'ex-${exCard.id}',
          depth: branch.depth + 1,
          element: exCard,
          existing: false,
          parent: branchLayout,
        ),
      );
    }
  }

  for (final rb in activeRoots) {
    populateTree(rb, rootNode);
  }

  if (newCards.isEmpty) {
    return MindmapSynthesisPlan(
      newCards: const [],
      newConnectors: const [],
      chaptersAdded: 0,
      excerptsAdded: 0,
      skippedDuplicates: skippedDuplicates,
    );
  }

  // 4. Compute zero-overlap left-to-right Mindmap coordinates for all NEW cards
  //    (while keeping existing cards 100% untouched!).
  final placedById = <String, TextElement>{
    for (final c in existingCards) c.id: c,
  };

  if (rootAdded) {
    // First mindmap on this board (even if user previously pinned stray cards):
    // run the full balanced tree layout starting cleanly below any existing items!
    final startTopY = hasExistingContent ? existingMaxY + 64.0 : _kOriginY;

    double measure(_LayoutNode node) {
      if (node.children.isEmpty) {
        node.subtreeHeight = node.element.h;
        return node.subtreeHeight;
      }
      var sum = 0.0;
      for (var i = 0; i < node.children.length; i++) {
        if (i > 0) sum += _kRowGapY;
        sum += measure(node.children[i]);
      }
      node.subtreeHeight = math.max(node.element.h, sum);
      return node.subtreeHeight;
    }

    void place(_LayoutNode node, double topY) {
      final x = _kOriginX + node.depth * _kColumnStepX;
      final y = topY + (node.subtreeHeight - node.element.h) * 0.5;
      final positioned = node.element.copyWith(x: x, y: y);
      node.element = positioned;
      placedById[positioned.id] = positioned;

      if (node.children.isEmpty) return;
      var childrenSum = 0.0;
      for (var i = 0; i < node.children.length; i++) {
        if (i > 0) childrenSum += _kRowGapY;
        childrenSum += node.children[i].subtreeHeight;
      }
      var childY = topY + (node.subtreeHeight - childrenSum) * 0.5;
      for (final child in node.children) {
        place(child, childY);
        childY += child.subtreeHeight + _kRowGapY;
      }
    }

    measure(rootNode);
    place(rootNode, startTopY);
  } else {
    // Incremental sync onto an EXISTING mindmap: place each new node near its
    // parent's Y band (shifting downward cleanly past any occupied rectangles
    // so new cards NEVER overlap existing cards or shoot across the whole map!).
    final placedRects = List<Rect>.of(occupiedRects);

    Rect findNonOverlappingSlot(double desiredX, double desiredY, double w, double h) {
      var y = desiredY;
      for (var attempt = 0; attempt < 160; attempt++) {
        final candidate = Rect.fromLTWH(desiredX, y, w, h);
        Rect? hit;
        for (final other in placedRects) {
          if (candidate.inflate(8.0).overlaps(other)) {
            hit = other;
            break;
          }
        }
        if (hit == null) return candidate;
        y = hit.bottom + _kRowGapY;
      }
      return Rect.fromLTWH(desiredX, existingMaxY + 48.0, w, h);
    }

    void appendNearParent(_LayoutNode node) {
      if (!node.existing) {
        final parentPlaced = node.parent != null
            ? (placedById[node.parent!.element.id] ?? node.parent!.element)
            : null;
        final desiredX = parentPlaced != null
            ? math.max(
                _kOriginX + node.depth * _kColumnStepX,
                parentPlaced.x + parentPlaced.w + 64.0,
              )
            : _kOriginX + node.depth * _kColumnStepX;
        final desiredY = parentPlaced != null ? parentPlaced.y : existingMaxY + 48.0;
        final slot = findNonOverlappingSlot(
          desiredX,
          desiredY,
          node.element.w,
          node.element.h,
        );
        final positioned = node.element.copyWith(x: slot.left, y: slot.top);
        node.element = positioned;
        placedById[positioned.id] = positioned;
        placedRects.add(slot);
        if (slot.bottom > existingMaxY) existingMaxY = slot.bottom;
      }
      for (final child in node.children) {
        appendNearParent(child);
      }
    }

    appendNearParent(rootNode);
  }

  final finalNewCards = <TextElement>[
    for (final c in newCards) placedById[c.id] ?? c,
  ];

  // 5. Route live auto-updating horizontal Bézier arrows between placed cards!
  final newConnectors = <StrokeElement>[];
  for (final edge in edges) {
    final fromEl = placedById[edge.from.id] ?? edge.from;
    final toEl = placedById[edge.to.id] ?? edge.to;
    final pts = buildConnectorArrowPoints(
      connectorElementBounds(fromEl),
      connectorElementBounds(toEl),
      forceHorizontal: true,
    );
    newConnectors.add(
      StrokeElement(
        id: IdGenerator.next(),
        color: edge.color ?? defaultConnectorColor,
        width: 2.2,
        opacity: 0.85,
        highlighter: false,
        points: pts,
        fromElementId: fromEl.id,
        toElementId: toEl.id,
      ),
    );
  }

  return MindmapSynthesisPlan(
    newCards: List.unmodifiable(finalNewCards),
    newConnectors: List.unmodifiable(newConnectors),
    chaptersAdded: chaptersAdded,
    excerptsAdded: excerptsAdded,
    skippedDuplicates: skippedDuplicates,
    rootAdded: rootAdded,
  );
}
