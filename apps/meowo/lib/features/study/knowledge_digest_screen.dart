import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/workspace_controller.dart';
import '../../core/models.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../ui/surfaces.dart';
import '../../ui/text_limits.dart';
import '../../ui/tokens.dart';
import '../editor/reader_ui.dart';
import 'knowledge_digest_harvester.dart';
import 'study_review_screen.dart';

/// Offline Knowledge Digest & Unified `#Tag` Studio:
/// - "Today's Echoes": 5 deterministic daily resurfaced highlights/cards
///   with 1-tap Jump to Source, Create FSRS-5 Flashcard, Copy, and Shuffle.
/// - Unified `#Tag` chip bar + Semantic `CardTint` filter + live search across
///   every Book, Note, Infinite Study Board, and Memo in the local library.
class KnowledgeDigestScreen extends StatefulWidget {
  const KnowledgeDigestScreen({
    super.key,
    required this.workspace,
    this.initialTag,
  });

  final WorkspaceController workspace;
  final String? initialTag;

  @override
  State<KnowledgeDigestScreen> createState() => _KnowledgeDigestScreenState();
}

class _KnowledgeDigestScreenState extends State<KnowledgeDigestScreen> {
  final TextEditingController _search = TextEditingController();
  late KnowledgeDigestSnapshot _snapshot;
  late List<KnowledgeDigestItem> _echoes;
  int _echoIndex = 0;
  int _shuffleSalt = 0;
  String? _selectedTagLower;
  CardTint? _selectedTint;
  String _query = '';
  bool _openingItem = false;
  bool _creatingFlashcard = false;
  final Set<String> _createdFlashcardItemIds = {};

  @override
  void initState() {
    super.initState();
    _selectedTagLower = widget.initialTag?.trim().toLowerCase();
    _reload();
  }

  @override
  void didUpdateWidget(covariant KnowledgeDigestScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspace != widget.workspace) {
      _createdFlashcardItemIds.clear();
      _reload();
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _reload({bool clearCache = false}) {
    if (clearCache) {
      widget.workspace.knowledgeDigestCache.clear();
    }
    _snapshot = harvestKnowledgeDigest(workspace: widget.workspace);
    _echoes = pickDailyEchoes(_snapshot.items, shuffleSalt: _shuffleSalt);
    _echoIndex = 0;
    if (_selectedTagLower != null) {
      final stillExists = _snapshot.tagCounts.keys.any(
        (k) => k.toLowerCase() == _selectedTagLower,
      );
      if (!stillExists) _selectedTagLower = null;
    }
  }

  void _shuffleEchoes() {
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      _shuffleSalt++;
      _echoes = pickDailyEchoes(_snapshot.items, shuffleSalt: _shuffleSalt);
      _echoIndex = 0;
    });
  }

  bool get _hasActiveFilters =>
      _selectedTagLower != null ||
      _selectedTint != null ||
      _query.trim().isNotEmpty;

  List<KnowledgeDigestItem> get _filteredItems {
    final q = _query.trim().toLowerCase();
    return [
      for (final item in _snapshot.items)
        if (_matchesFilters(item, q)) item,
    ];
  }

  bool _matchesFilters(KnowledgeDigestItem item, String q) {
    if (_selectedTagLower != null) {
      final hasTag = item.tags.any((t) => t.toLowerCase() == _selectedTagLower);
      if (!hasTag) return false;
    }
    if (_selectedTint != null && item.cardTint != _selectedTint) {
      return false;
    }
    if (q.isNotEmpty) {
      final inBody = item.plainPreview.toLowerCase().contains(q);
      final inSrc = item.sourceTitle.toLowerCase().contains(q);
      final inTag = item.tags.any((t) => t.toLowerCase().contains(q));
      if (!inBody && !inSrc && !inTag) return false;
    }
    return true;
  }

  String _sourceLabel(AppLocalizations l10n, KnowledgeDigestItem item) {
    if (item.isMemo) return l10n.navMemo;
    final title = item.sourceTitle.trim().isEmpty
        ? l10n.untitled
        : item.sourceTitle.trim();
    if (item.pageIndex != null && item.documentKind != DocumentKind.infinite) {
      return '$title · p.${item.pageIndex! + 1}';
    }
    return title;
  }

  String _tintLabel(AppLocalizations l10n, CardTint tint) => switch (tint) {
    CardTint.none => l10n.cardTintNone,
    CardTint.paper => l10n.cardTintPaper,
    CardTint.amber => l10n.cardTintAmber,
    CardTint.sage => l10n.cardTintSage,
    CardTint.sky => l10n.cardTintSky,
    CardTint.lavender => l10n.cardTintLavender,
    CardTint.rose => l10n.cardTintRose,
  };

  void _toggleTag(String tag) {
    final lower = tag.toLowerCase();
    setState(() {
      _selectedTagLower = _selectedTagLower == lower ? null : lower;
    });
  }

  Future<void> _openItem(KnowledgeDigestItem item) async {
    if (_openingItem) return;
    _openingItem = true;
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = context.l10n;
    try {
      final opened = await openKnowledgeDigestItem(
        workspace: widget.workspace,
        item: item,
      );
      if (!mounted) return;
      if (opened) {
        nav.pop();
      } else {
        messenger
          ?..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(l10n.sourceLinkOpenFailed)));
      }
    } catch (error) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(describeError(l10n, error))));
    } finally {
      _openingItem = false;
    }
  }

  Future<void> _copyItem(KnowledgeDigestItem item) async {
    final ok = await copyTextToClipboard(item.bodyMarkdown);
    if (!mounted) return;
    final l10n = context.l10n;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(ok ? l10n.copied : l10n.copyFailed)),
      );
  }

  Future<void> _makeFlashcard(KnowledgeDigestItem item) async {
    if (widget.workspace.readOnly ||
        _creatingFlashcard ||
        _createdFlashcardItemIds.contains(item.id)) {
      return;
    }
    _creatingFlashcard = true;
    final l10n = context.l10n;
    final rawDeck = item.isMemo
        ? l10n.navMemo
        : (item.sourceTitle.trim().isEmpty
              ? l10n.untitled
              : item.sourceTitle.trim());
    final safeDeck = truncateUtf8(rawDeck, 64).trim();
    final lines = item.plainPreview
        .split('\n')
        .where((l) => l.trim().isNotEmpty)
        .toList();
    final front = lines.length >= 2
        ? '**$safeDeck**\n\n${lines.first}'
        : '**$safeDeck**\n\n${l10n.digestFlashcardPrompt}';
    final back = item.bodyMarkdown;
    final SourceRef? sourceRef;
    if (item.isMemo) {
      sourceRef = item.memoId != null ? SourceRef(memoId: item.memoId) : null;
    } else if (item.documentId != null) {
      sourceRef = SourceRef(
        documentId: item.documentId,
        documentTitle: truncateUtf8(item.sourceTitle.trim(), 240),
        pageIndex: item.pageIndex ?? 0,
      );
    } else {
      sourceRef = null;
    }
    try {
      widget.workspace.repository.createFlashcard(
        frontMarkdown: truncateUtf8(front, 32000),
        backMarkdown: truncateUtf8(back, 64000),
        deck: safeDeck,
        sourceRef: sourceRef,
      );
      if (!mounted) return;
      setState(() => _createdFlashcardItemIds.add(item.id));
      unawaited(HapticFeedback.selectionClick());
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(l10n.digestFlashcardCreated),
            action: SnackBarAction(
              label: l10n.mindmapQuizStudyNow,
              onPressed: () {
                if (!mounted) return;
                unawaited(
                  Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => StudyReviewScreen(
                        workspace: widget.workspace,
                        initialDeck: safeDeck.isEmpty ? null : safeDeck,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(describeError(l10n, error))));
    } finally {
      _creatingFlashcard = false;
    }
  }

  Widget _buildDailyEchoCard(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (_echoes.isEmpty) return const SizedBox.shrink();
    final current = _echoes[_echoIndex.clamp(0, _echoes.length - 1)];
    final tintFill = current.cardTint == CardTint.none
        ? scheme.primaryContainer.withValues(alpha: isDark ? 0.28 : 0.45)
        : current.cardTint.fillColor(darkSurface: isDark);
    final tintBorder = current.cardTint == CardTint.none
        ? scheme.primary.withValues(alpha: 0.35)
        : current.cardTint.borderColor(darkSurface: isDark);
    final alreadyCarded = _createdFlashcardItemIds.contains(current.id);

    return Container(
      key: const ValueKey('digest-daily-echo-card'),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: tintFill,
        borderRadius: BorderRadius.circular(MeowoRadius.lg),
        border: Border.all(color: tintBorder, width: 1.1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, size: 17, color: scheme.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  l10n.digestDailyEchoes,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: scheme.primary,
                  ),
                ),
              ),
              Text(
                '${_echoIndex + 1} / ${_echoes.length}',
                key: const ValueKey('digest-echo-counter'),
                style: MeowoType.captionStyle(
                  scheme.onSurfaceVariant,
                  weight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                key: const ValueKey('digest-echo-shuffle'),
                tooltip: l10n.digestShuffle,
                visualDensity: VisualDensity.compact,
                constraints: MeowoControl.toolbarIconConstraints,
                padding: EdgeInsets.zero,
                onPressed: _shuffleEchoes,
                icon: const Icon(Icons.shuffle_rounded, size: 18),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            current.plainPreview,
            maxLines: 5,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              height: 1.48,
              color: scheme.onSurface,
            ),
          ),
          if (current.tags.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final tag in current.tags.take(4))
                  ActionChip(
                    label: Text('#$tag', style: const TextStyle(fontSize: 11)),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: EdgeInsets.zero,
                    onPressed: () => _toggleTag(tag),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  _sourceLabel(l10n, current),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeowoType.captionStyle(scheme.onSurfaceVariant),
                ),
              ),
              IconButton(
                key: const ValueKey('digest-echo-open'),
                tooltip: l10n.todoJumpToSource,
                visualDensity: VisualDensity.compact,
                constraints: MeowoControl.toolbarIconConstraints,
                padding: EdgeInsets.zero,
                onPressed: () => unawaited(_openItem(current)),
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
              ),
              if (!widget.workspace.readOnly)
                IconButton(
                  key: const ValueKey('digest-echo-flashcard'),
                  tooltip: l10n.studyAddFlashcard,
                  visualDensity: VisualDensity.compact,
                  constraints: MeowoControl.toolbarIconConstraints,
                  padding: EdgeInsets.zero,
                  onPressed: alreadyCarded
                      ? null
                      : () => unawaited(_makeFlashcard(current)),
                  icon: Icon(
                    alreadyCarded ? Icons.style_rounded : Icons.style_outlined,
                    size: 18,
                    color: alreadyCarded ? scheme.primary : null,
                  ),
                ),
              IconButton(
                key: const ValueKey('digest-echo-copy'),
                tooltip: l10n.copy,
                visualDensity: VisualDensity.compact,
                constraints: MeowoControl.toolbarIconConstraints,
                padding: EdgeInsets.zero,
                onPressed: () => unawaited(_copyItem(current)),
                icon: const Icon(Icons.copy_rounded, size: 17),
              ),
              if (_echoes.length > 1)
                IconButton(
                  key: const ValueKey('digest-echo-next'),
                  tooltip: l10n.mindmapNextStep,
                  visualDensity: VisualDensity.compact,
                  constraints: MeowoControl.toolbarIconConstraints,
                  padding: EdgeInsets.zero,
                  onPressed: () {
                    unawaited(HapticFeedback.selectionClick());
                    setState(
                      () => _echoIndex = (_echoIndex + 1) % _echoes.length,
                    );
                  },
                  icon: const Icon(Icons.arrow_forward_rounded, size: 19),
                ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final filtered = _filteredItems;
    final allTags = _snapshot.tagCounts.entries.toList();
    final visibleTags = allTags.take(20).toList();
    if (_selectedTagLower != null &&
        !visibleTags.any((e) => e.key.toLowerCase() == _selectedTagLower)) {
      final activeEntry = allTags
          .where((e) => e.key.toLowerCase() == _selectedTagLower)
          .firstOrNull;
      if (activeEntry != null) visibleTags.insert(0, activeEntry);
    }
    final hasAccentTints = _snapshot.items.any(
      (i) => i.cardTint != CardTint.none && i.cardTint != CardTint.paper,
    );

    return Scaffold(
      key: const ValueKey('knowledge-digest-screen'),
      backgroundColor: scheme.surface,
      appBar: AppBar(
        title: Text(l10n.digestStudioTitle),
        actions: [
          IconButton(
            tooltip: l10n.retry,
            onPressed: () => setState(() => _reload(clearCache: true)),
            icon: const Icon(Icons.refresh_rounded, size: 20),
          ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          // Show Daily Echoes hero card in default unfiltered view so active
          // #tag / color / search filtering jumps straight to matches!
          if (_echoes.isNotEmpty && !_hasActiveFilters)
            SliverToBoxAdapter(child: _buildDailyEchoCard(context)),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: TextField(
                key: const ValueKey('digest-search-input'),
                controller: _search,
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                  hintText: l10n.digestSearchHint,
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          tooltip: l10n.clearSelection,
                          onPressed: () {
                            _search.clear();
                            setState(() => _query = '');
                          },
                          icon: const Icon(Icons.close_rounded, size: 18),
                        )
                      : null,
                  isDense: true,
                  filled: true,
                  fillColor: scheme.surfaceContainerHigh,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
          ),
          if (visibleTags.isNotEmpty || hasAccentTints)
            SliverToBoxAdapter(
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.35,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Row(
                    children: [
                      ChoiceChip(
                        key: const ValueKey('digest-tag-all'),
                        label: Text(
                          '${l10n.paletteModeAll} (${_snapshot.items.length})',
                        ),
                        selected:
                            _selectedTagLower == null && _selectedTint == null,
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => setState(() {
                          _selectedTagLower = null;
                          _selectedTint = null;
                        }),
                      ),
                      for (final entry in visibleTags) ...[
                        const SizedBox(width: 6),
                        ChoiceChip(
                          key: ValueKey('digest-tag-${entry.key.toLowerCase()}'),
                          label: Text('#${entry.key} (${entry.value})'),
                          selected:
                              _selectedTagLower == entry.key.toLowerCase(),
                          showCheckmark: false,
                          visualDensity: VisualDensity.compact,
                          onSelected: (sel) => setState(() {
                            _selectedTagLower = sel
                                ? entry.key.toLowerCase()
                                : null;
                          }),
                        ),
                      ],
                      if (hasAccentTints) ...[
                        const SizedBox(width: 8),
                        for (final tint in const [
                          CardTint.amber,
                          CardTint.sage,
                          CardTint.sky,
                          CardTint.lavender,
                          CardTint.rose,
                        ])
                          Builder(
                            builder: (context) {
                              final label = _tintLabel(l10n, tint);
                              final selected = _selectedTint == tint;
                              return Tooltip(
                                message: label,
                                excludeFromSemantics: true,
                                child: Semantics(
                                  button: true,
                                  selected: selected,
                                  label: label,
                                  child: InkWell(
                                    key: ValueKey('digest-tint-${tint.name}'),
                                    customBorder: const CircleBorder(),
                                    onTap: () => setState(() {
                                      _selectedTint = selected ? null : tint;
                                    }),
                                    child: SizedBox(
                                      width: 40,
                                      height: 40,
                                      child: Center(
                                        child: Container(
                                          width: 24,
                                          height: 24,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            color: tint.fillColor(
                                              darkSurface: isDark,
                                            ),
                                            border: Border.all(
                                              color: selected
                                                  ? scheme.primary
                                                  : tint.borderColor(
                                                      darkSurface: isDark,
                                                    ),
                                              width: selected ? 2.4 : 1.1,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          if (filtered.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.auto_awesome_outlined,
                        size: 36,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        l10n.digestEmpty,
                        textAlign: TextAlign.center,
                        style: MeowoType.captionStyle(scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              sliver: SliverList.separated(
                itemCount: filtered.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, idx) {
                  final item = filtered[idx];
                  final hasTint = item.cardTint != CardTint.none;
                  return Material(
                    key: ValueKey('digest-item-${item.id}'),
                    color: hasTint
                        ? item.cardTint.fillColor(darkSurface: isDark)
                        : MeowoSurface.cardColor(scheme),
                    borderRadius: BorderRadius.circular(MeowoRadius.md),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(MeowoRadius.md),
                      onTap: () => unawaited(_openItem(item)),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(MeowoRadius.md),
                          border: Border.all(
                            color: hasTint
                                ? item.cardTint.borderColor(darkSurface: isDark)
                                : MeowoSurface.dividerColor(scheme),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.plainPreview,
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodyMedium
                                  ?.copyWith(height: 1.45),
                            ),
                            if (item.tags.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  for (final tag in item.tags.take(5))
                                    InkWell(
                                      borderRadius: BorderRadius.circular(12),
                                      onTap: () => _toggleTag(tag),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: scheme.secondaryContainer
                                              .withValues(alpha: 0.65),
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                        child: Text(
                                          '#$tag',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: scheme.onSecondaryContainer,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Icon(
                                  item.isMemo
                                      ? Icons.chat_bubble_outline_rounded
                                      : (item.documentKind ==
                                                DocumentKind.infinite
                                            ? Icons.all_inclusive_rounded
                                            : Icons.description_outlined),
                                  size: 14,
                                  color: scheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    _sourceLabel(l10n, item),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: MeowoType.captionStyle(
                                      scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
