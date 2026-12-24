import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/workspace_controller.dart';
import '../../core/models.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import 'markdown_text.dart';
import 'wiki_link_parser.dart';

export 'wiki_link_parser.dart';

/// Active unclosed `[[query` span at the caret inside a Markdown editor.
class WikiLinkQuery {
  const WikiLinkQuery({
    required this.start,
    required this.end,
    required this.query,
  });

  /// Offset of the opening `[[`.
  final int start;

  /// Current caret offset.
  final int end;

  /// Partial title typed after `[[`.
  final String query;
}

/// Detects an active, unclosed `[[query` on the current line outside fenced
/// code blocks and inline backtick spans.
WikiLinkQuery? detectActiveWikiLinkQuery(String text, int cursorOffset) {
  if (text.isEmpty || cursorOffset < 2 || cursorOffset > text.length) {
    return null;
  }
  final lineStart =
      cursorOffset == 0 ? 0 : (text.lastIndexOf('\n', cursorOffset - 1) + 1);
  // CommonMark fenced code block check (requires matching fence char & length
  // and no trailing info string on the closing fence).
  var inFence = false;
  var fenceChar = '';
  var fenceLen = 0;
  for (final rawLine in text.substring(0, lineStart).split('\n')) {
    final line = rawLine.endsWith('\r')
        ? rawLine.substring(0, rawLine.length - 1)
        : rawLine;
    final trimmed = line.trimLeft();
    if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
      final ch = trimmed[0];
      var run = 0;
      while (run < trimmed.length && trimmed[run] == ch) {
        run++;
      }
      final rest = trimmed.substring(run).trim();
      if (!inFence) {
        inFence = true;
        fenceChar = ch;
        fenceLen = run;
      } else if (ch == fenceChar && run >= fenceLen && rest.isEmpty) {
        inFence = false;
        fenceChar = '';
        fenceLen = 0;
      }
    }
  }
  if (inFence) return null;

  final linePrefix = text.substring(lineStart, cursorOffset);
  // Skip if cursor is inside an unclosed inline backtick code span (ignoring `\` escapes).
  var backticks = 0;
  for (var i = 0; i < linePrefix.length; i++) {
    if (linePrefix[i] == r'\') {
      i++;
      continue;
    }
    if (linePrefix[i] == '`') backticks++;
  }
  if (backticks.isOdd) return null;

  final openRel = linePrefix.lastIndexOf('[[');
  if (openRel < 0) return null;
  final afterOpen = linePrefix.substring(openRel + 2);
  if (afterOpen.contains(']]') ||
      afterOpen.contains('[') ||
      afterOpen.contains(']') ||
      afterOpen.contains('|')) {
    return null;
  }
  if (afterOpen.length > 100) return null;
  return WikiLinkQuery(
    start: lineStart + openRel,
    end: cursorOffset,
    query: afterOpen,
  );
}

/// Replaces the active `[[query` with `[[targetTitle]] ` and advances caret.
TextEditingValue applyWikiLinkCompletion(
  TextEditingValue value,
  WikiLinkQuery active,
  String targetTitle,
) {
  final text = value.text;
  final safeStart = active.start.clamp(0, text.length);
  final safeEnd = active.end.clamp(safeStart, text.length);
  final cleanTitle = targetTitle
      .replaceAll(']', '')
      .replaceAll('[', '')
      .replaceAll('`', '')
      .replaceAll('\r', ' ')
      .replaceAll('\n', ' ')
      .trim();
  if (cleanTitle.isEmpty) return value;
  // If `]]` already follows the cursor (e.g. auto-closed brackets), consume it.
  final consumeClose =
      safeEnd + 2 <= text.length && text.substring(safeEnd, safeEnd + 2) == ']]';
  final tailStart = consumeClose ? safeEnd + 2 : safeEnd;
  final inserted = '[[$cleanTitle]] ';
  final nextText =
      '${text.substring(0, safeStart)}$inserted${text.substring(tailStart)}';
  final nextOffset = (safeStart + inserted.length).clamp(0, nextText.length);
  return TextEditingValue(
    text: nextText,
    selection: TextSelection.collapsed(offset: nextOffset),
  );
}

bool _wikiLinkOpening = false;
bool _wikiLinkPeeking = false;

DocumentSummary? _resolveWikiLinkDocument(
  WorkspaceController workspace,
  String title,
) {
  final lower = title.trim().toLowerCase();
  if (lower.isEmpty) return null;
  DocumentSummary? findMatch(Iterable<DocumentSummary> docs) {
    for (final doc in docs) {
      if (!doc.isDeleted && doc.title.trim().toLowerCase() == lower) {
        return doc;
      }
    }
    return null;
  }

  var match = findMatch(workspace.allActiveDocuments);
  if (match == null) {
    try {
      match = findMatch(workspace.repository.listDocuments(trash: false));
    } catch (_) {}
  }
  return match;
}

/// Resolves [rawTarget] checking for an exact literal title match FIRST (so
/// documents literally named e.g. `"Sprint #p2"` resolve cleanly), before
/// stripping any trailing `#pN` page anchor.
({DocumentSummary? match, ParsedWikiLink parsed}) _resolveWikiLinkTarget(
  WorkspaceController workspace,
  String rawTarget,
) {
  final trimmed = rawTarget.trim();
  if (trimmed.isEmpty) {
    return (match: null, parsed: const ParsedWikiLink(title: ''));
  }
  final parsed = parseWikiLinkTarget(trimmed);
  if (parsed.hasPageAnchor) {
    final exactLiteral = _resolveWikiLinkDocument(workspace, trimmed);
    if (exactLiteral != null) {
      return (match: exactLiteral, parsed: ParsedWikiLink(title: trimmed));
    }
  }
  final match = _resolveWikiLinkDocument(workspace, parsed.title);
  return (match: match, parsed: parsed);
}

/// Resolves a clicked `[[Target]]` or `[[Target#pN]]` wiki-link against
/// [workspace.allActiveDocuments]. Opens an existing matching Book/Note
/// immediately (jumping to the target page when anchored, or opening side by
/// side when [openInSplit] is true); if none exists and the workspace is
/// writable, offers 1-tap creation.
Future<void> openOrCreateWikiLink(
  BuildContext context,
  WorkspaceController workspace,
  String rawTarget, {
  bool openInSplit = false,
  bool skipCreateConfirm = false,
}) async {
  if (_wikiLinkOpening) return;
  final resolved = _resolveWikiLinkTarget(workspace, rawTarget);
  final parsed = resolved.parsed;
  final targetTitle = parsed.title;
  if (targetTitle.isEmpty) return;
  _wikiLinkOpening = true;
  final l10n = context.l10n;
  final nav = Navigator.of(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final wideEnoughForSplit =
      MediaQuery.maybeSizeOf(context)?.width != null &&
      MediaQuery.sizeOf(context).width >= kSplitScreenMinWidth;

  try {
    final match = resolved.match;
    if (match != null) {
      if (openInSplit && wideEnoughForSplit) {
        await workspace.openDocumentInSplitAtPage(
          match.id,
          pageIndex: parsed.pageIndex,
          focusNormalizedRegion: parsed.normalizedRegion,
        );
      } else {
        await workspace.openDocumentAtPage(
          match.id,
          pageIndex: parsed.pageIndex,
          focusNormalizedRegion: parsed.normalizedRegion,
        );
      }
      if (context.mounted) {
        nav.popUntil((r) => r.isFirst);
      }
      return;
    }
    if (workspace.readOnly) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(l10n.wikiLinkNotFound(targetTitle))),
        );
      return;
    }
    bool create = skipCreateConfirm;
    if (!create) {
      final confirmed = await showMeowoDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const ValueKey('wikilink-create-dialog'),
          title: Text(ctx.l10n.wikiLinkCreateTitle),
          content: Text(ctx.l10n.wikiLinkCreateBody(targetTitle)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(ctx.l10n.cancel),
            ),
            FilledButton(
              key: const ValueKey('wikilink-create-confirm'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(ctx.l10n.create),
            ),
          ],
        ),
      );
      create = confirmed == true;
    }
    if (!create || !context.mounted) return;
    await workspace.createDocument(title: targetTitle, kind: DocumentKind.paged);
    if (context.mounted) {
      nav.popUntil((r) => r.isFirst);
    }
  } catch (e) {
    if (context.mounted) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(describeError(l10n, e))));
    }
  } finally {
    _wikiLinkOpening = false;
  }
}

String _extractWikiLinkPagePreview(PageModel page) {
  final chunks = <String>[];
  for (final layer in page.layers) {
    if (!layer.visible) continue;
    for (final el in layer.elements) {
      if (el is TextElement && el.markdown.trim().isNotEmpty) {
        chunks.add(plainTextForSemantics(el.markdown));
      }
      if (chunks.length >= 4) break;
    }
    if (chunks.length >= 4) break;
  }
  if (chunks.isEmpty && page.textContent.trim().isNotEmpty) {
    chunks.add(page.textContent.trim());
  }
  final combined = chunks
      .join(' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (combined.length <= 240) return combined;
  return '${combined.substring(0, 239)}…';
}

enum _WikiLinkPeekAction { open, openSplit, create }

/// Shows an instant, read-only glass peek card for a tapped `[[Wiki-Link]]`
/// (with optional `#pN` page preview), offering 1-tap **Open**, **Split View**
/// (on wide screens `>= 680dp`), and **Copy Link** without interrupting the
/// user's current page until chosen.
Future<void> showWikiLinkPeekSheet(
  BuildContext context,
  WorkspaceController workspace,
  String rawTarget, {
  String? currentDocumentId,
  Future<bool> Function()? beforeNavigate,
}) async {
  if (_wikiLinkPeeking || _wikiLinkOpening) return;
  final resolved = _resolveWikiLinkTarget(workspace, rawTarget);
  final parsed = resolved.parsed;
  if (parsed.title.isEmpty) return;

  _wikiLinkPeeking = true;
  try {
    final match = resolved.match;
    String? previewText;
    int? resolvedPageNumber;
    int? totalPages;
    if (match != null) {
      final openTab = workspace.tabs
          .where((t) => t.documentId == match.id && !t.isDisposed)
          .firstOrNull;
      final liveCount = openTab != null && openTab.pages.isNotEmpty
          ? openTab.pages.length
          : (match.pageCount > 0 ? match.pageCount : 1);
      totalPages = liveCount;
      final targetIndex = (parsed.pageIndex ?? 0).clamp(0, totalPages - 1);
      resolvedPageNumber = targetIndex + 1;
      try {
        final PageModel? page =
            (openTab != null && openTab.pageIndex == targetIndex && openTab.page != null)
                ? openTab.page
                : await workspace.repository.getPageAsync(
                    match.id,
                    pageIndex: targetIndex,
                  );
        if (page != null) {
          final snippet = _extractWikiLinkPagePreview(page);
          if (snippet.isNotEmpty) previewText = snippet;
        }
      } catch (_) {
        // Preview is strictly best-effort and read-only.
      }
    }

    if (!context.mounted) return;
    final action = await showModalBottomSheet<_WikiLinkPeekAction>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) {
        final l10n = ctx.l10n;
        final scheme = Theme.of(ctx).colorScheme;
        final tt = Theme.of(ctx).textTheme;
        final wideEnough =
            MediaQuery.sizeOf(ctx).width >= kSplitScreenMinWidth;
        final canSplit = wideEnough &&
            match != null &&
            workspace.activeTab != null &&
            match.id != workspace.activeTab!.documentId &&
            match.id != currentDocumentId;
        final docIcon = match == null
            ? Icons.note_add_outlined
            : switch (match.kind) {
                DocumentKind.book => Icons.menu_book_outlined,
                DocumentKind.infinite => Icons.all_inclusive_rounded,
                DocumentKind.outline => Icons.account_tree_outlined,
                DocumentKind.paged => Icons.description_outlined,
              };
        final showPageBadge = match != null &&
            match.kind != DocumentKind.infinite &&
            resolvedPageNumber != null &&
            totalPages != null;
        final copyText = '[[${rawTarget.trim()}]]';

        return Padding(
          key: const ValueKey('wikilink-peek-sheet'),
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        docIcon,
                        size: 20,
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            match?.title ?? parsed.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: tt.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (showPageBadge)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                l10n.wikiLinkPeekPageBadge(
                                  resolvedPageNumber,
                                  totalPages,
                                ),
                                style: tt.labelMedium?.copyWith(
                                  color: scheme.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('wikilink-peek-copy'),
                      tooltip: l10n.copyPageLink,
                      icon: const Icon(Icons.copy_rounded, size: 19),
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.maybeOf(ctx);
                        try {
                          await Clipboard.setData(ClipboardData(text: copyText));
                          if (ctx.mounted) Navigator.of(ctx).pop();
                          messenger
                            ?..hideCurrentSnackBar()
                            ..showSnackBar(
                              SnackBar(content: Text(l10n.pageLinkCopied)),
                            );
                        } catch (_) {
                          if (ctx.mounted) Navigator.of(ctx).pop();
                          messenger
                            ?..hideCurrentSnackBar()
                            ..showSnackBar(
                              SnackBar(content: Text(l10n.copyFailed)),
                            );
                        }
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: MeowoSurface.floatingTileColor(scheme),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: scheme.outlineVariant.withValues(alpha: 0.65),
                    ),
                  ),
                  child: Text(
                    match == null
                        ? l10n.wikiLinkPeekMissing
                        : (previewText ?? l10n.wikiLinkPeekEmpty),
                    maxLines: 5,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodyMedium?.copyWith(
                      color: (match == null || previewText == null)
                          ? scheme.onSurfaceVariant
                          : scheme.onSurface,
                      height: 1.45,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    if (match != null) ...[
                      FilledButton.icon(
                        key: const ValueKey('wikilink-peek-open'),
                        onPressed: () =>
                            Navigator.of(ctx).pop(_WikiLinkPeekAction.open),
                        icon: const Icon(Icons.open_in_new_rounded, size: 18),
                        label: Text(l10n.open),
                      ),
                      if (canSplit)
                        FilledButton.tonalIcon(
                          key: const ValueKey('wikilink-peek-split'),
                          onPressed: () => Navigator.of(ctx).pop(
                            _WikiLinkPeekAction.openSplit,
                          ),
                          icon: const Icon(
                            Icons.vertical_split_rounded,
                            size: 18,
                          ),
                          label: Text(l10n.wikiLinkPeekOpenInSplit),
                        ),
                    ] else if (!workspace.readOnly)
                      FilledButton.icon(
                        key: const ValueKey('wikilink-peek-create'),
                        onPressed: () =>
                            Navigator.of(ctx).pop(_WikiLinkPeekAction.create),
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: Text(l10n.wikiLinkPeekCreate),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );

    if (action == null || !context.mounted) return;
    if (beforeNavigate != null) {
      try {
        final ok = await beforeNavigate();
        if (!ok || !context.mounted) return;
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.maybeOf(context)
            ?..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(content: Text(describeError(context.l10n, e))),
            );
        }
        return;
      }
    }
    switch (action) {
      case _WikiLinkPeekAction.open:
        await openOrCreateWikiLink(context, workspace, rawTarget);
      case _WikiLinkPeekAction.openSplit:
        await openOrCreateWikiLink(
          context,
          workspace,
          rawTarget,
          openInSplit: true,
        );
      case _WikiLinkPeekAction.create:
        await openOrCreateWikiLink(
          context,
          workspace,
          parsed.title,
          skipCreateConfirm: true,
        );
    }
  } finally {
    _wikiLinkPeeking = false;
  }
}

/// Compact inline `[[Wiki-Link]]` completion pill strip shown above Markdown
/// editors whenever the user types `[[`.
class WikiLinkSuggestionBar extends StatelessWidget {
  const WikiLinkSuggestionBar({
    super.key,
    required this.controller,
    required this.documents,
    this.onInserted,
  });

  final TextEditingController controller;
  final List<DocumentSummary> documents;
  final VoidCallback? onInserted;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final sel = value.selection;
        if (!sel.isValid || !sel.isCollapsed) return const SizedBox.shrink();
        final active = detectActiveWikiLinkQuery(value.text, sel.baseOffset);
        if (active == null) return const SizedBox.shrink();
        final q = active.query.trim().toLowerCase();
        final candidates = documents
            .where((d) => !d.isDeleted && d.title.trim().isNotEmpty)
            .where((d) => q.isEmpty || d.title.toLowerCase().contains(q))
            .toList(growable: false);
        if (candidates.isEmpty) return const SizedBox.shrink();
        // Rank prefix matches ahead of substring matches for snappier completion.
        if (q.isNotEmpty) {
          candidates.sort((a, b) {
            final aPrefix = a.title.toLowerCase().startsWith(q) ? 0 : 1;
            final bPrefix = b.title.toLowerCase().startsWith(q) ? 0 : 1;
            if (aPrefix != bPrefix) return aPrefix.compareTo(bPrefix);
            return b.updatedAt.compareTo(a.updatedAt);
          });
        }
        final matches = candidates.take(8).toList(growable: false);

        final scheme = Theme.of(context).colorScheme;
        return Container(
          key: const ValueKey('wikilink-suggestion-bar'),
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: MeowoSurface.floatingColor(scheme),
            borderRadius: BorderRadius.circular(MeowoRadius.md),
            border: Border.all(
              color: scheme.primary.withValues(alpha: 0.35),
              width: 1,
            ),
            boxShadow: MeowoSurface.elevatedShadows(context),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.link_rounded, size: 15, color: scheme.primary),
                const SizedBox(width: 6),
                for (final doc in matches)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 6),
                    child: ActionChip(
                      key: ValueKey('wikilink-opt-${doc.id}'),
                      visualDensity: VisualDensity.standard,
                      avatar: Icon(
                        switch (doc.kind) {
                          DocumentKind.book => Icons.menu_book_outlined,
                          DocumentKind.infinite => Icons.open_with,
                          DocumentKind.outline => Icons.account_tree_outlined,
                          DocumentKind.paged => Icons.description_outlined,
                        },
                        size: 14,
                        color: scheme.primary,
                      ),
                      label: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 160),
                        child: Text(
                          doc.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ),
                      onPressed: () {
                        controller.value = applyWikiLinkCompletion(
                          controller.value,
                          active,
                          doc.title,
                        );
                        onInserted?.call();
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
