import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/workspace_controller.dart';
import '../../core/models.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../ui/home_chrome.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import 'editor_controller.dart';

int _resolveLivePageIndex(
  EditorController controller, {
  int? pageIndexOverride,
}) {
  final raw =
      pageIndexOverride ??
      (controller.readerMode &&
              controller.meta.isBook &&
              controller.readerLayout == ReaderLayout.scroll
          ? controller.scrollAnchorIndex
          : controller.pageIndex);
  final maxIdx = controller.pages.isEmpty ? 0 : controller.pages.length - 1;
  return raw.clamp(0, maxIdx);
}

/// 1-Tap Mobile Reader↔Note Companion Peek Sheet for phones & narrow viewports
/// (`< 680dp`), letting readers stay on their book page while viewing &
/// appending deep-linked (`[[Book#pN]]`) notes to their companion Study Board.
Future<void> showMobileCompanionPeekSheet(
  BuildContext context, {
  required WorkspaceController workspace,
  required EditorController bookController,
  int? pageIndexOverride,
}) {
  final effectiveIdx = _resolveLivePageIndex(
    bookController,
    pageIndexOverride: pageIndexOverride,
  );
  final boardSuffix = context.l10n.studyBoardSuffix;
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _MobileCompanionPeekSheet(
      workspace: workspace,
      bookController: bookController,
      pageIndex: effectiveIdx,
      boardSuffix: boardSuffix,
    ),
  );
}

class _MobileCompanionPeekSheet extends StatefulWidget {
  const _MobileCompanionPeekSheet({
    required this.workspace,
    required this.bookController,
    required this.pageIndex,
    required this.boardSuffix,
  });

  final WorkspaceController workspace;
  final EditorController bookController;
  final int pageIndex;
  final String boardSuffix;

  @override
  State<_MobileCompanionPeekSheet> createState() =>
      _MobileCompanionPeekSheetState();
}

class _MobileCompanionPeekSheetState extends State<_MobileCompanionPeekSheet> {
  final TextEditingController _composer = TextEditingController();
  bool _saving = false;
  bool _loadingSnapshot = false;
  int _snapshotGen = 0;
  String? _errorMessage;
  String? _companionDocId;
  String? _companionTitle;
  List<String> _recentCards = const [];

  @override
  void initState() {
    super.initState();
    _loadCompanionSnapshot();
  }

  @override
  void dispose() {
    _composer.dispose();
    super.dispose();
  }

  void _extractCardsFromPage(PageModel page) {
    final cards = <String>[];
    if (page.body != null && page.body!.markdown.trim().isNotEmpty) {
      cards.add(page.body!.markdown.trim());
    }
    outer:
    for (final layer in page.layers) {
      if (!layer.visible) continue;
      for (final el in layer.elements.reversed) {
        if (el is TextElement && el.markdown.trim().isNotEmpty) {
          cards.add(el.markdown.trim());
          if (cards.length >= 20) break outer;
        }
      }
    }
    _recentCards = List.unmodifiable(cards);
  }

  void _loadCompanionSnapshot({EditorController? preferredBoard}) {
    if (preferredBoard != null && !preferredBoard.isDisposed) {
      _snapshotGen++;
      _loadingSnapshot = false;
      _companionDocId = preferredBoard.documentId;
      _companionTitle = preferredBoard.meta.title;
      final page = preferredBoard.page;
      if (page != null) {
        _extractCardsFromPage(page);
        return;
      }
    }

    final ws = widget.workspace;
    final book = widget.bookController;
    final rawBase = book.meta.title.trim().isEmpty
        ? 'Notes'
        : book.meta.title.trim();
    final canonicalTitle = '$rawBase — ${widget.boardSuffix}';
    final canonicalLower = canonicalTitle.toLowerCase();
    final prefixLower = '$rawBase —'.toLowerCase();

    EditorController? openBoard = ws.companionTabFor(book);
    if (openBoard != null &&
        (openBoard.isDisposed ||
            openBoard.meta.isBook ||
            openBoard.documentId == book.documentId)) {
      openBoard = null;
    }
    openBoard ??= ws.tabs.where((t) {
      if (t.isDisposed || t.meta.isBook || t.documentId == book.documentId) {
        return false;
      }
      final lower = t.meta.title.trim().toLowerCase();
      return lower == canonicalLower || lower.startsWith(prefixLower);
    }).firstOrNull;

    if (openBoard != null && openBoard.page != null) {
      _snapshotGen++;
      _loadingSnapshot = false;
      _companionDocId = openBoard.documentId;
      _companionTitle = openBoard.meta.title;
      _extractCardsFromPage(openBoard.page!);
      return;
    }

    DocumentSummary? found;
    DocumentSummary? prefixMatch;
    for (final doc in ws.allActiveDocuments) {
      if (doc.id == book.documentId || doc.kind == DocumentKind.book) continue;
      final lower = doc.title.trim().toLowerCase();
      if (lower == canonicalLower) {
        found = doc;
        break;
      }
      if (prefixMatch == null && lower.startsWith(prefixLower)) {
        prefixMatch = doc;
      }
    }
    found ??= prefixMatch;
    if (found == null) {
      _snapshotGen++;
      _loadingSnapshot = false;
      _companionDocId = null;
      _companionTitle = null;
      _recentCards = const [];
      return;
    }
    _companionDocId = found.id;
    _companionTitle = found.title;
    _loadingSnapshot = true;
    final gen = ++_snapshotGen;
    unawaited(_fetchClosedBoardPage(found.id, gen));
  }

  Future<void> _fetchClosedBoardPage(String docId, int gen) async {
    try {
      final page = await widget.workspace.repository.getPageAsync(
        docId,
        pageIndex: 0,
      );
      if (!mounted || gen != _snapshotGen) return;
      setState(() {
        _extractCardsFromPage(page);
        _loadingSnapshot = false;
      });
    } catch (_) {
      if (!mounted || gen != _snapshotGen) return;
      setState(() {
        _recentCards = const [];
        _loadingSnapshot = false;
      });
    }
  }

  Future<void> _submitQuickNote() async {
    final text = _composer.text.trim();
    if (text.isEmpty || _saving || widget.workspace.readOnly) return;
    setState(() {
      _saving = true;
      _errorMessage = null;
    });
    try {
      final book = widget.bookController;
      final effectiveWidth = widget.workspace.isSplitScreen
          ? MediaQuery.sizeOf(context).width
          : 360.0;
      final pinned = await widget.workspace.pinExcerptToStudyBoard(
        sourceDocId: book.documentId,
        sourceTitle: book.meta.title,
        sourcePageIndex: widget.pageIndex,
        excerpt: text,
        viewportWidth: effectiveWidth,
        isInfiniteSource: book.meta.isInfinite,
        boardSuffix: widget.boardSuffix,
      );
      if (!mounted) return;
      if (pinned == null) {
        setState(() => _errorMessage = context.l10n.errorGeneric);
        return;
      }
      _composer.clear();
      unawaited(HapticFeedback.selectionClick());
      setState(() {
        _errorMessage = null;
        _loadCompanionSnapshot(preferredBoard: pinned.board);
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = describeError(context.l10n, error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openFullBoard(BuildContext sheetContext) async {
    final id = _companionDocId;
    if (id == null) return;
    final messenger = ScaffoldMessenger.maybeOf(sheetContext);
    final l10n = sheetContext.l10n;
    Navigator.of(sheetContext).pop();
    try {
      await widget.workspace.openDocument(id);
    } catch (error) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(describeError(l10n, error))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final pageLabel = widget.bookController.pageLabelOrNumber(widget.pageIndex);

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: DraggableScrollableSheet(
        initialChildSize: 0.56,
        minChildSize: 0.34,
        maxChildSize: 0.90,
        expand: false,
        builder: (context, scrollController) {
          return Material(
            key: const ValueKey('mobile-companion-peek-sheet'),
            color: MeowoSurface.floatingColor(scheme),
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(MeowoRadius.xl),
            ),
            elevation: 10,
            child: Column(
              children: [
                const MeowoSheetHandle(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 10, 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.sticky_note_2_outlined,
                        size: 20,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _companionTitle ?? l10n.companionPeekTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            Text(
                              '${widget.bookController.meta.title} · ${l10n.pageShort(pageLabel)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MeowoType.captionStyle(
                                scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_companionDocId != null)
                        TextButton(
                          key: const ValueKey('companion-peek-open-full'),
                          onPressed: () => unawaited(_openFullBoard(context)),
                          child: Text(l10n.companionPeekOpenFull),
                        ),
                    ],
                  ),
                ),
                Divider(height: 1, color: MeowoSurface.dividerColor(scheme)),
                Expanded(
                  child: _loadingSnapshot && _recentCards.isEmpty
                      ? const Center(
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : _recentCards.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              widget.workspace.readOnly
                                  ? l10n.readOnlyBanner
                                  : l10n.companionPeekEmpty,
                              textAlign: TextAlign.center,
                              style: MeowoType.captionStyle(
                                scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        )
                      : ListView.separated(
                          controller: scrollController,
                          padding: const EdgeInsets.all(14),
                          itemCount: _recentCards.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, idx) {
                            return Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: MeowoSurface.floatingTileColor(scheme),
                                borderRadius: BorderRadius.circular(
                                  MeowoRadius.md,
                                ),
                                border: Border.all(
                                  color: scheme.outlineVariant.withValues(
                                    alpha: 0.45,
                                  ),
                                ),
                              ),
                              child: SelectableText(
                                _recentCards[idx],
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                            );
                          },
                        ),
                ),
                if (_errorMessage != null)
                  Container(
                    key: const ValueKey('companion-peek-error'),
                    width: double.infinity,
                    color: scheme.errorContainer,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    child: Text(
                      _errorMessage!,
                      style: TextStyle(
                        color: scheme.onErrorContainer,
                        fontSize: 12,
                      ),
                    ),
                  ),
                if (!widget.workspace.readOnly) ...[
                  Divider(height: 1, color: MeowoSurface.dividerColor(scheme)),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const ValueKey('companion-peek-input'),
                            controller: _composer,
                            minLines: 1,
                            maxLines: 3,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => unawaited(_submitQuickNote()),
                            decoration: InputDecoration(
                              hintText: l10n.companionPeekInputHint(pageLabel),
                              isDense: true,
                              filled: true,
                              fillColor: MeowoSurface.floatingTileColor(scheme),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(20),
                                borderSide: BorderSide.none,
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _composer,
                          builder: (context, value, _) {
                            final canSend =
                                !_saving && value.text.trim().isNotEmpty;
                            return IconButton.filled(
                              key: const ValueKey('companion-peek-send'),
                              tooltip: l10n.companionPeekSave,
                              onPressed: canSend
                                  ? () => unawaited(_submitQuickNote())
                                  : null,
                              icon: _saving
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.arrow_upward_rounded,
                                      size: 18,
                                    ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
