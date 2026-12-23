import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/surfaces.dart';

/// A single in-document search hit inside a paged Note or Infinite Study Board.
class DocumentTextHit {
  const DocumentTextHit({
    required this.pageIndex,
    required this.pageId,
    required this.elementId,
    required this.snippet,
    required this.worldCenter,
    this.inFoldedBranch = false,
  });

  final int pageIndex;
  final String pageId;

  /// Element ID of the matched [TextElement], or `null` when matched inside
  /// the paged [BodyText] block.
  final String? elementId;
  final String snippet;
  final Offset worldCenter;
  final bool inFoldedBranch;
}

String _makeSnippet(String raw, int matchStart, int matchLen) {
  final clean = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (clean.isEmpty) return '';
  final safeStart = matchStart.clamp(0, clean.length);
  final start = math.max(0, safeStart - 24);
  final end = math.min(clean.length, safeStart + matchLen + 42);
  final prefix = start > 0 ? '…' : '';
  final suffix = end < clean.length ? '…' : '';
  return '$prefix${clean.substring(start, end)}$suffix';
}

/// Searches [page] (both its [BodyText] and all visible [TextElement] cards)
/// case-insensitively for [query]. Pure and read-only safe!
List<DocumentTextHit> searchPageTextHits(
  PageModel page,
  String query, {
  int? pageIndexOverride,
  Set<String> hiddenIds = const {},
}) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return const [];
  final pIdx = pageIndexOverride ?? page.index;
  final hits = <DocumentTextHit>[];

  final body = page.body;
  if (body != null && body.markdown.trim().isNotEmpty) {
    final normalized = body.markdown.replaceAll(RegExp(r'\s+'), ' ');
    final idx = normalized.toLowerCase().indexOf(needle);
    if (idx >= 0) {
      hits.add(
        DocumentTextHit(
          pageIndex: pIdx,
          pageId: page.id,
          elementId: null,
          snippet: _makeSnippet(normalized, idx, needle.length),
          worldCenter: Offset(body.x + body.w * 0.5, body.y + body.h * 0.5),
        ),
      );
    }
  }

  for (final layer in page.layers) {
    if (!layer.visible) continue;
    for (final el in layer.elements) {
      if (el is! TextElement || el.markdown.trim().isEmpty) continue;
      final normalized = el.markdown.replaceAll(RegExp(r'\s+'), ' ');
      final idx = normalized.toLowerCase().indexOf(needle);
      if (idx < 0) continue;
      final b = el.visualBounds;
      hits.add(
        DocumentTextHit(
          pageIndex: pIdx,
          pageId: page.id,
          elementId: el.id,
          snippet: _makeSnippet(normalized, idx, needle.length),
          worldCenter: b.center,
          inFoldedBranch: hiddenIds.contains(el.id),
        ),
      );
    }
  }
  return hits;
}

/// Compact floating `Ctrl+F` search bar for Paged Notes & Infinite Study Boards.
///
/// Fits cleanly at `360x800@200%` text scaling, deduplicates desktop hardware
/// `Enter` vs IME `onSubmitted`, supports `Shift+Enter` reverse stepping &
/// `Escape` close, and works cleanly in read-only mode.
class NoteSearchBar extends StatefulWidget {
  const NoteSearchBar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.hitCount,
    required this.activeIndex,
    required this.searching,
    required this.onQueryChanged,
    required this.onPrev,
    required this.onNext,
    required this.onClose,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final int hitCount;
  final int activeIndex;
  final bool searching;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onClose;

  @override
  State<NoteSearchBar> createState() => _NoteSearchBarState();
}

class _NoteSearchBarState extends State<NoteSearchBar> {
  DateTime? _lastHardwareEnterAt;

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      widget.onClose();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      _lastHardwareEnterAt = DateTime.now();
      if (HardwareKeyboard.instance.isShiftPressed) {
        widget.onPrev();
      } else {
        widget.onNext();
      }
      widget.focusNode.requestFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _handleSubmitted(String _) {
    final last = _lastHardwareEnterAt;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(milliseconds: 80)) {
      // Already handled by hardware Enter on desktop — prevent double-step!
      widget.focusNode.requestFocus();
      return;
    }
    widget.onNext();
    widget.focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final hasQuery = widget.controller.text.trim().isNotEmpty;
    final statusText = widget.searching
        ? '…'
        : (!hasQuery
              ? ''
              : (widget.hitCount == 0
                    ? '0/0'
                    : '${widget.activeIndex + 1}/${widget.hitCount}'));

    return Material(
      key: const ValueKey('note-search-bar'),
      color: MeowoSurface.floatingColor(scheme).withValues(alpha: 0.97),
      elevation: 6,
      shadowColor: scheme.shadow.withValues(alpha: 0.22),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: 0.6),
          width: 0.9,
        ),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.search, size: 18, color: scheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Expanded(
                child: Focus(
                  onKeyEvent: _handleKeyEvent,
                  child: TextField(
                    key: const ValueKey('note-search-field'),
                    controller: widget.controller,
                    focusNode: widget.focusNode,
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    onChanged: widget.onQueryChanged,
                    onSubmitted: _handleSubmitted,
                    style: Theme.of(context).textTheme.bodyMedium,
                    decoration: InputDecoration(
                      isDense: true,
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      hintText: l10n.noteSearchHint,
                      contentPadding: const EdgeInsets.symmetric(vertical: 8),
                    ),
                  ),
                ),
              ),
              if (statusText.isNotEmpty)
                MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.4,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      statusText,
                      key: const ValueKey('note-search-count'),
                      maxLines: 1,
                      softWrap: false,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: (hasQuery &&
                                widget.hitCount == 0 &&
                                !widget.searching)
                            ? scheme.error
                            : scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              IconButton(
                key: const ValueKey('note-search-prev'),
                tooltip: l10n.previousMatch,
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                padding: EdgeInsets.zero,
                onPressed: widget.hitCount > 0 ? widget.onPrev : null,
                icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 20),
              ),
              IconButton(
                key: const ValueKey('note-search-next'),
                tooltip: l10n.nextMatch,
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                padding: EdgeInsets.zero,
                onPressed: widget.hitCount > 0 ? widget.onNext : null,
                icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
              ),
              IconButton(
                key: const ValueKey('note-search-close'),
                tooltip: l10n.close,
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                padding: EdgeInsets.zero,
                onPressed: widget.onClose,
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
