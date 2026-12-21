import 'package:flutter/material.dart';

import '../../app/workspace_controller.dart';
import '../../core/models.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';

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

/// Resolves a clicked `[[Target]]` wiki-link against [workspace.allActiveDocuments].
/// Opens an existing matching Book/Note immediately; if none exists and the
/// workspace is writable, offers 1-tap creation (classic Obsidian workflow).
Future<void> openOrCreateWikiLink(
  BuildContext context,
  WorkspaceController workspace,
  String rawTarget,
) async {
  if (_wikiLinkOpening) return;
  final target = rawTarget.trim();
  if (target.isEmpty) return;
  _wikiLinkOpening = true;
  final l10n = context.l10n;
  final nav = Navigator.of(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final lower = target.toLowerCase();

  DocumentSummary? findMatch(Iterable<DocumentSummary> docs) {
    for (final doc in docs) {
      if (!doc.isDeleted && doc.title.trim().toLowerCase() == lower) {
        return doc;
      }
    }
    return null;
  }

  try {
    var match = findMatch(workspace.allActiveDocuments);
    if (match == null) {
      try {
        match = findMatch(workspace.repository.listDocuments(trash: false));
      } catch (_) {}
    }
    if (match != null) {
      await workspace.openDocument(match.id);
      if (context.mounted) {
        nav.popUntil((r) => r.isFirst);
      }
      return;
    }
    if (workspace.readOnly) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.wikiLinkNotFound(target))));
      return;
    }
    final create = await showMeowoDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('wikilink-create-dialog'),
        title: Text(ctx.l10n.wikiLinkCreateTitle),
        content: Text(ctx.l10n.wikiLinkCreateBody(target)),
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
    if (create != true || !context.mounted) return;
    await workspace.createDocument(title: target, kind: DocumentKind.paged);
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
                        doc.kind == DocumentKind.book
                            ? Icons.menu_book_outlined
                            : Icons.description_outlined,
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
