import 'dart:math' as math;
import 'dart:ui';

import '../../app/workspace_controller.dart';
import '../../core/models.dart';
import '../editor/editor_controller.dart';

/// Origin of a harvested knowledge card/highlight/memo in [KnowledgeDigestScreen].
enum DigestSourceKind { canvasCard, noteBody, memo }

/// A single highlight, Study Board card, note excerpt, or Memo harvested across
/// the local workspace for daily resurfacing and `#tag` exploration.
class KnowledgeDigestItem {
  const KnowledgeDigestItem({
    required this.id,
    required this.sourceKind,
    required this.bodyMarkdown,
    required this.plainPreview,
    required this.tags,
    required this.cardTint,
    required this.sourceTitle,
    required this.updatedAt,
    this.documentId,
    this.documentKind,
    this.pageIndex,
    this.elementId,
    this.worldCenter,
    this.memoId,
  });

  final String id;
  final DigestSourceKind sourceKind;
  final String bodyMarkdown;
  final String plainPreview;
  final List<String> tags;
  final CardTint cardTint;
  final String sourceTitle;
  final int updatedAt;
  final String? documentId;
  final DocumentKind? documentKind;
  final int? pageIndex;
  final String? elementId;
  final Offset? worldCenter;
  final String? memoId;

  bool get isMemo => sourceKind == DigestSourceKind.memo;
}

/// Aggregated cross-library knowledge digest snapshot.
class KnowledgeDigestSnapshot {
  const KnowledgeDigestSnapshot({
    required this.items,
    required this.tagCounts,
  });

  final List<KnowledgeDigestItem> items;

  /// Tag display name -> item count, sorted descending by frequency.
  final Map<String, int> tagCounts;
}

final RegExp _hexColorTagRe = RegExp(
  r'^[0-9a-fA-F]{3}(?:[0-9a-fA-F]{3})?(?:[0-9a-fA-F]{2})?$',
);
final RegExp _pageAnchorTagRe = RegExp(r'^p\d+(?:@.*)?$', caseSensitive: false);
final RegExp _inlineTagRe = RegExp(
  r'(?:^|[\s(\[（【,，;；:：*、。「《])#([A-Za-z0-9_\-\u4E00-\u9FFF\u3040-\u30FF\uAC00-\uD7AF][A-Za-z0-9_\-/\u4E00-\u9FFF\u3040-\u30FF\uAC00-\uD7AF]{0,39})',
);
final RegExp _urlRe = RegExp(r'https?://\S+', caseSensitive: false);
final RegExp _mdLinkTargetRe = RegExp(r'\]\([^)\n]*\)');
final RegExp _wikiLinkRe = RegExp(r'\[\[[^\]]+\]\]');
final RegExp _standaloneWikiLineRe = RegExp(r'^\[\[[^\]]+\]\]$');
final RegExp _displayMathRe = RegExp(r'\$\$[\s\S]*?\$\$');
final RegExp _inlineMathRe = RegExp(r'(?<!\$)\$(?!\$)[^$\n]+?\$(?!\$)');

bool _allSameChar(String s) {
  if (s.isEmpty) return false;
  final first = s.codeUnitAt(0);
  for (var i = 1; i < s.length; i++) {
    if (s.codeUnitAt(i) != first) return false;
  }
  return true;
}

/// Extracts `#tag` tokens from Markdown while safely ignoring:
/// - Fenced code blocks (` ``` ` / `~~~`) and inline backtick code spans
/// - Display & inline LaTeX math (`$$...$$`, `$...$`)
/// - Markdown headings (`# Heading`, `## Subheading`)
/// - URLs (`https://...#frag`) & relative Markdown links (`[Jump](#section)`)
/// - `[[Book#p12]]` wiki-links and `#p12` page anchors
/// - CSS hex colors (`#fff`, `#FFF`, `#eee`, `#FFAA00`, `#1F1D1B80`)
/// - Purely numeric tokens (`#123`, `#2026`)
///
/// Full Unicode & CJK tag support (`#physics`, `#exam-prep`, `#物理`, `#读书笔记`).
List<String> extractMarkdownTags(String markdown) {
  if (!markdown.contains('#')) return const [];
  final stripped = _stripProtectedForTags(markdown);
  if (!stripped.contains('#')) return const [];

  final seenLower = <String>{};
  final tags = <String>[];
  for (final m in _inlineTagRe.allMatches(stripped)) {
    final rawTag = m.group(1)!.replaceAll(RegExp(r'[-_/]+$'), '');
    if (rawTag.isEmpty) continue;
    // Reject pure numbers (`#1`, `#2026`), CSS hex colors (`#fff`, `#ffaa00`),
    // and `#p12` page anchors while preserving real English words like `#bed`.
    if (RegExp(r'^\d+$').hasMatch(rawTag)) continue;
    if (_hexColorTagRe.hasMatch(rawTag) &&
        (rawTag.length == 3 || rawTag.length == 6 || rawTag.length == 8) &&
        (RegExp(r'[0-9]').hasMatch(rawTag) ||
            _allSameChar(rawTag.toLowerCase()) ||
            rawTag == rawTag.toUpperCase())) {
      continue;
    }
    if (_pageAnchorTagRe.hasMatch(rawTag)) continue;
    final norm = rawTag.toLowerCase();
    if (seenLower.add(norm)) {
      tags.add(rawTag);
    }
  }
  return List.unmodifiable(tags);
}

String _stripProtectedForTags(String input) {
  final normalized = input.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final withoutDisplayMath = normalized.replaceAll(_displayMathRe, ' ');
  final out = StringBuffer();
  final lines = withoutDisplayMath.split('\n');
  String? openFence;
  var openRun = 0;

  for (var li = 0; li < lines.length; li++) {
    final line = lines[li];
    final trimmedLeft = line.trimLeft();
    if (openFence != null) {
      if (trimmedLeft.startsWith(openFence * openRun)) {
        var run = 0;
        while (run < trimmedLeft.length && trimmedLeft[run] == openFence) {
          run++;
        }
        if (run >= openRun && trimmedLeft.substring(run).trim().isEmpty) {
          openFence = null;
          openRun = 0;
        }
      }
      continue;
    }
    if (trimmedLeft.startsWith('```') || trimmedLeft.startsWith('~~~')) {
      final ch = trimmedLeft[0];
      var run = 0;
      while (run < trimmedLeft.length && trimmedLeft[run] == ch) {
        run++;
      }
      if (run >= 3) {
        openFence = ch;
        openRun = run;
        continue;
      }
    }
    // Strip ATX heading prefix `# `, `## `, keeping trailing text intact so
    // `# Title #tag` still extracts `#tag` while ignoring the leading `# `.
    final withoutHeading = line.replaceFirst(RegExp(r'^\s{0,3}#{1,6}\s+'), '');
    // Strip inline code spans, inline LaTeX math, Markdown link targets, URLs,
    // and [[wiki-links]].
    final noCode = _stripInlineCode(withoutHeading);
    final noLinks = noCode
        .replaceAll(_inlineMathRe, ' ')
        .replaceAll(_mdLinkTargetRe, ']')
        .replaceAll(_wikiLinkRe, ' ')
        .replaceAll(_urlRe, ' ');
    if (li > 0) out.writeln();
    out.write(noLinks);
  }
  return out.toString();
}

String _stripInlineCode(String line) {
  if (!line.contains('`')) return line;
  final buf = StringBuffer();
  var i = 0;
  while (i < line.length) {
    if (line[i] == '`') {
      var ticks = 0;
      while (i + ticks < line.length && line[i + ticks] == '`') {
        ticks++;
      }
      final close = line.indexOf('`' * ticks, i + ticks);
      if (close >= 0) {
        buf.write(' ');
        i = close + ticks;
        continue;
      }
      buf.write(line.substring(i, i + ticks));
      i += ticks;
    } else {
      buf.write(line[i]);
      i++;
    }
  }
  return buf.toString();
}

String _plainDigestPreview(String markdown) {
  final kept = <String>[];
  String? fallbackWikiLine;
  final normalized = markdown.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  for (final raw in normalized.split('\n')) {
    var line = raw.trim();
    if (line.isEmpty) continue;
    // Skip standalone citation-only wiki-link lines like `[[Book#p78]]` so the
    // real excerpt/note takes line 1; fall back only if the whole card is a link.
    if (_standaloneWikiLineRe.hasMatch(line)) {
      fallbackWikiLine ??= line;
      continue;
    }
    line = line
        .replaceFirst(RegExp(r'^#{1,6}\s+'), '')
        .replaceFirst(RegExp(r'^>+\s*'), '')
        .replaceAll(RegExp(r'\*\*|\*|__|~~|`'), '')
        .trim();
    if (line.isNotEmpty) kept.add(line);
  }
  final joined = (kept.isNotEmpty ? kept.join('\n') : (fallbackWikiLine ?? ''))
      .trim();
  if (joined.length <= 280) return joined;
  var end = 280;
  final last = joined.codeUnitAt(end - 1);
  if (last >= 0xD800 && last <= 0xDBFF) end--;
  return '${joined.substring(0, end)}…';
}

/// Bounded O(1) in-memory per-document harvest cache keyed by
/// `(workspaceEpoch, docId, updatedAt)`.
class KnowledgeDigestCache {
  int _epoch = -1;
  final Map<String, ({int updatedAt, List<KnowledgeDigestItem> items})>
  _byDocId = {};

  void clear() {
    _epoch = -1;
    _byDocId.clear();
  }

  void invalidateDoc(String docId) => _byDocId.remove(docId);

  void _ensureEpoch(int epoch) {
    if (_epoch != epoch) {
      _epoch = epoch;
      _byDocId.clear();
    }
  }

  List<KnowledgeDigestItem>? get(int epoch, String docId, int updatedAt) {
    _ensureEpoch(epoch);
    final entry = _byDocId[docId];
    if (entry != null && entry.updatedAt == updatedAt) return entry.items;
    return null;
  }

  void put(
    int epoch,
    String docId,
    int updatedAt,
    List<KnowledgeDigestItem> items,
  ) {
    _ensureEpoch(epoch);
    if (_byDocId.length > 120) _byDocId.clear();
    _byDocId[docId] = (
      updatedAt: updatedAt,
      items: List<KnowledgeDigestItem>.unmodifiable(items),
    );
  }
}

List<KnowledgeDigestItem> _extractItemsFromPage({
  required PageModel page,
  required String docId,
  required DocumentKind docKind,
  required String docTitle,
  required int updatedAt,
}) {
  final out = <KnowledgeDigestItem>[];
  final bodyMd = page.body?.markdown.trim() ?? '';
  if (bodyMd.length >= 12) {
    final preview = _plainDigestPreview(bodyMd);
    if (preview.isNotEmpty) {
      out.add(
        KnowledgeDigestItem(
          id: 'body:$docId:${page.index}',
          sourceKind: DigestSourceKind.noteBody,
          bodyMarkdown: bodyMd,
          plainPreview: preview,
          tags: extractMarkdownTags(bodyMd),
          cardTint: CardTint.none,
          sourceTitle: docTitle,
          updatedAt: updatedAt,
          documentId: docId,
          documentKind: docKind,
          pageIndex: page.index,
        ),
      );
    }
  }
  for (final layer in page.layers) {
    if (!layer.visible) continue;
    for (final el in layer.elements) {
      if (el is! TextElement) continue;
      final md = el.markdown.trim();
      if (md.length < 8) continue;
      final preview = _plainDigestPreview(md);
      if (preview.isEmpty) continue;
      out.add(
        KnowledgeDigestItem(
          id: 'card:$docId:${page.index}:${el.id}',
          sourceKind: DigestSourceKind.canvasCard,
          bodyMarkdown: md,
          plainPreview: preview,
          tags: extractMarkdownTags(md),
          cardTint: el.cardTint,
          sourceTitle: docTitle,
          updatedAt: updatedAt,
          documentId: docId,
          documentKind: docKind,
          pageIndex: page.index,
          elementId: el.id,
          worldCenter: el.bounds.center,
        ),
      );
    }
  }
  return out;
}

/// Harvests highlights, Study Board cards, note excerpts, and Memos across the
/// local workspace (100% read-only safe; never mutates SQLite).
KnowledgeDigestSnapshot harvestKnowledgeDigest({
  required WorkspaceController workspace,
  KnowledgeDigestCache? cache,
  int maxDocuments = 40,
  int maxPagesPerDoc = 20,
  int maxMemos = 100,
}) {
  final effectiveCache = cache ?? workspace.knowledgeDigestCache;
  final epoch = workspace.workspaceEpoch;
  final allItems = <KnowledgeDigestItem>[];

  final openTabsById = <String, EditorController>{
    for (final t in workspace.tabs)
      if (!t.isDisposed) t.documentId: t,
  };

  final docs = workspace.allActiveDocuments.toList()
    ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  // Prioritize all currently open tabs first so edited open documents are
  // never truncated behind maxDocuments on huge libraries.
  final seenDocIds = <String>{};
  final orderedDocs = <DocumentSummary>[
    for (final d in docs)
      if (openTabsById.containsKey(d.id) && seenDocIds.add(d.id)) d,
    for (final d in docs)
      if (seenDocIds.add(d.id)) d,
  ];

  for (final doc in orderedDocs.take(math.max(maxDocuments, openTabsById.length))) {
    final openTab = openTabsById[doc.id];
    if (openTab != null) {
      var scanned = 0;
      for (var i = 0; i < openTab.pages.length && scanned < maxPagesPerDoc; i++) {
        final summary = openTab.pages[i];
        final cachedPage = openTab.peekReaderPage(i);
        final worthLoading =
            summary.hasBody ||
            summary.annotationCount > 0 ||
            doc.kind == DocumentKind.infinite;
        if (cachedPage == null && !worthLoading) continue;
        PageModel? page = cachedPage;
        if (page == null) {
          try {
            page = workspace.repository.getPage(doc.id, pageIndex: i);
          } catch (_) {}
        }
        if (page == null) continue;
        scanned++;
        allItems.addAll(
          _extractItemsFromPage(
            page: page,
            docId: doc.id,
            docKind: doc.kind,
            docTitle: openTab.meta.title,
            updatedAt: doc.updatedAt,
          ),
        );
      }
      continue;
    }

    final cachedDocItems = effectiveCache.get(epoch, doc.id, doc.updatedAt);
    if (cachedDocItems != null) {
      allItems.addAll(cachedDocItems);
      continue;
    }

    final docItems = <KnowledgeDigestItem>[];
    try {
      final opened = workspace.repository.openDocument(doc.id);
      var scanned = 0;
      for (var i = 0; i < opened.pages.length && scanned < maxPagesPerDoc; i++) {
        final summary = opened.pages[i];
        final worthLoading =
            summary.hasBody ||
            summary.annotationCount > 0 ||
            doc.kind == DocumentKind.infinite;
        if (!worthLoading) continue;
        final page = workspace.repository.getPage(doc.id, pageIndex: i);
        scanned++;
        docItems.addAll(
          _extractItemsFromPage(
            page: page,
            docId: doc.id,
            docKind: doc.kind,
            docTitle: doc.title,
            updatedAt: doc.updatedAt,
          ),
        );
      }
      // Only cache after a clean read so transient errors never poison cache!
      effectiveCache.put(epoch, doc.id, doc.updatedAt, docItems);
    } catch (_) {}
    allItems.addAll(docItems);
  }

  // Harvest Memos as first-class knowledge snippets & #tag carriers.
  try {
    final memos = workspace.repository.listMemos(limit: maxMemos).memos;
    for (final m in memos) {
      final combined = [
        if (m.basicMarkdown.trim().isNotEmpty) m.basicMarkdown.trim(),
        if (m.detailMarkdown.trim().isNotEmpty) m.detailMarkdown.trim(),
      ].join('\n\n');
      if (combined.length < 4) continue;
      final preview = _plainDigestPreview(combined);
      if (preview.isEmpty) continue;
      allItems.add(
        KnowledgeDigestItem(
          id: 'memo:${m.id}',
          sourceKind: DigestSourceKind.memo,
          bodyMarkdown: combined,
          plainPreview: preview,
          tags: extractMarkdownTags(combined),
          cardTint: CardTint.none,
          sourceTitle: '',
          updatedAt: m.updatedAt,
          memoId: m.id,
        ),
      );
    }
  } catch (_) {}

  allItems.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  // Aggregate #tag frequencies (case-insensitive merge, preserving display casing).
  final tagFreq = <String, int>{};
  final tagDisplay = <String, String>{};
  for (final item in allItems) {
    for (final t in item.tags) {
      final lower = t.toLowerCase();
      tagFreq[lower] = (tagFreq[lower] ?? 0) + 1;
      tagDisplay.putIfAbsent(lower, () => t);
    }
  }
  final sortedTagEntries = tagFreq.entries.toList()
    ..sort((a, b) {
      final cmp = b.value.compareTo(a.value);
      return cmp != 0 ? cmp : a.key.compareTo(b.key);
    });
  final orderedTags = <String, int>{
    for (final e in sortedTagEntries) tagDisplay[e.key]!: e.value,
  };

  return KnowledgeDigestSnapshot(
    items: List<KnowledgeDigestItem>.unmodifiable(allItems),
    tagCounts: Map<String, int>.unmodifiable(orderedTags),
  );
}

/// Deterministically selects up to [count] daily resurfaced knowledge echoes
/// for [day] (+ optional [shuffleSalt] for the "Shuffle" button).
List<KnowledgeDigestItem> pickDailyEchoes(
  List<KnowledgeDigestItem> items, {
  DateTime? day,
  int count = 5,
  int shuffleSalt = 0,
}) {
  if (items.isEmpty || count <= 0) return const [];
  if (items.length <= count) return List<KnowledgeDigestItem>.unmodifiable(items);
  final now = day ?? DateTime.now();
  final dateSeed = now.year * 10000 + now.month * 100 + now.day;
  final rng = math.Random(dateSeed ^ (shuffleSalt * 2654435761));
  final pool = List<KnowledgeDigestItem>.of(items);
  // Partial Fisher-Yates for O(count) deterministic draw.
  final take = math.min(count, pool.length);
  for (var i = 0; i < take; i++) {
    final j = i + rng.nextInt(pool.length - i);
    final tmp = pool[i];
    pool[i] = pool[j];
    pool[j] = tmp;
  }
  return List<KnowledgeDigestItem>.unmodifiable(pool.take(take));
}

/// Deep-jumps directly to the exact Memo, Paged Note page, or Infinite Study
/// Board card (auto-unfolding folded Mindmap ancestors and centering the card).
Future<bool> openKnowledgeDigestItem({
  required WorkspaceController workspace,
  required KnowledgeDigestItem item,
}) async {
  if (item.isMemo) {
    final id = item.memoId;
    if (id == null) return false;
    return workspace.openSourceRef(SourceRef(memoId: id));
  }
  final docId = item.documentId;
  if (docId == null) return false;
  await workspace.openDocument(docId);
  final tab = workspace.activeTab;
  if (tab == null || tab.isDisposed || tab.documentId != docId) return false;
  final pIdx = item.pageIndex ?? 0;
  if (pIdx >= 0 && pIdx < tab.pages.length && tab.pageIndex != pIdx) {
    final moved = await tab.goToPage(pIdx);
    if (!moved || tab.isDisposed) return false;
  }
  if (item.elementId != null && tab.meta.isInfinite) {
    tab.expandAncestorsOf(item.elementId!);
  }
  if (item.worldCenter != null) {
    tab.requestFocusWorldPoint(item.worldCenter!);
  }
  return true;
}
