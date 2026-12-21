import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models.dart';
import '../../l10n/count_text.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import 'editor_bars.dart';
import 'editor_controller.dart';

/// Requests reader info (and therefore PDF page labels) once for a reading
/// book when no request is cached, loading or failed. Safe to call from a
/// mounted widget's post-frame callback; never writes or persists anything.
void maybeAutoLoadReaderInfo(EditorController controller) {
  if (controller.isDisposed) return;
  if (!controller.meta.isBook) return;
  if (controller.readerInfo != null ||
      controller.readerInfoLoading ||
      controller.readerInfoError != null) {
    return;
  }
  unawaited(controller.loadReaderInfo());
}

Future<bool> copyTextToClipboard(String text) async {
  try {
    await Clipboard.setData(ClipboardData(text: text));
    return true;
  } catch (_) {
    return false;
  }
}

const double kReaderSnackBottomMargin = 86;
const double _readerBottomChromeMinHeight = 54;
const double _readerSearchBarSnapshotHeight = 48;
const double _readerSnackClearanceGap = 16;

/// Conservative bottom margin that clears the reader bottom chrome and a
/// persistent [ReaderSearchMatchBar], including a wrapped two-line status at
/// the current text scale. Used when the bar is temporarily hidden by the
/// search sheet but will be visible when the SnackBar appears.
double readerSearchSnackBottomMarginEstimate(BuildContext context) {
  final textScaler = MediaQuery.textScalerOf(context);
  final bottomInset = MediaQuery.paddingOf(context).bottom;
  final estimatedBarHeight = math.max(
    _readerSearchBarSnapshotHeight,
    textScaler.scale(12) * 1.5 * 2 + 8,
  );
  final required =
      _readerBottomChromeMinHeight +
      bottomInset +
      estimatedBarHeight +
      _readerSnackClearanceGap;
  return math.max(kReaderSnackBottomMargin, required);
}

void showReaderSnack(
  BuildContext context,
  String message, {
  double bottomMargin = kReaderSnackBottomMargin,
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        margin: EdgeInsets.fromLTRB(16, 0, 16, bottomMargin),
        duration: const Duration(seconds: 2),
      ),
    );
}

/// Compact persistent search status bar shown in book reader mode while a
/// search is active (hidden while the search sheet is open). It reuses the
/// existing search strings and only exposes the stored-text fallback as an
/// info icon so it never duplicates the navigation SnackBar text.
class ReaderSearchMatchBar extends StatelessWidget {
  const ReaderSearchMatchBar({
    super.key,
    required this.controller,
    required this.onPrevious,
    required this.onNext,
    required this.onClear,
  });

  final EditorController controller;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final status = controller.bookSearchStatus;
    final result = controller.bookSearchResult;
    final matches = result?.matches ?? const <BookSearchMatch>[];
    final active = controller.activeSearchMatchIndex;
    final controlsEnabled =
        status == BookSearchStatus.ready && matches.isNotEmpty;
    final String statusText;
    switch (status) {
      case BookSearchStatus.loading:
        statusText = l10n.searchLoading;
      case BookSearchStatus.error:
        statusText = errorCodeText(l10n, controller.bookSearchError ?? '');
      case BookSearchStatus.ready:
        if (matches.isEmpty) {
          statusText = l10n.searchNoResults;
        } else if (active >= 0 && active < matches.length) {
          statusText = l10n.searchMatchPosition(active + 1, matches.length);
        } else {
          statusText = searchMatchCountText(l10n, matches.length);
        }
      case BookSearchStatus.idle:
        statusText = matches.isEmpty
            ? l10n.searchNoResults
            : searchMatchCountText(l10n, matches.length);
    }
    final textOnly = result?.textOnly ?? false;
    return Material(
      key: const ValueKey('reader-search-bar'),
      color: scheme.surface.withValues(alpha: 0.94),
      elevation: 2,
      child: SafeArea(
        top: false,
        bottom: false,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    statusText,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
                if (textOnly)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Tooltip(
                      message: l10n.searchTextOnlyNotice,
                      excludeFromSemantics: true,
                      child: Semantics(
                        label: l10n.searchTextOnlyNotice,
                        child: Icon(
                          Icons.info_outline,
                          key: const ValueKey('reader-search-text-only'),
                          size: 18,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                IconButton(
                  key: const ValueKey('reader-search-prev'),
                  tooltip: l10n.previousMatch,
                  onPressed: controlsEnabled ? onPrevious : null,
                  constraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 44,
                  ),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.keyboard_arrow_up),
                ),
                IconButton(
                  key: const ValueKey('reader-search-next'),
                  tooltip: l10n.nextMatch,
                  onPressed: controlsEnabled ? onNext : null,
                  constraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 44,
                  ),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.keyboard_arrow_down),
                ),
                IconButton(
                  key: const ValueKey('reader-search-clear'),
                  tooltip: l10n.searchClear,
                  onPressed: onClear,
                  constraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 44,
                  ),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.clear),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ReaderTopChrome extends StatelessWidget {
  const ReaderTopChrome({
    super.key,
    required this.controller,
    required this.actions,
    required this.onExitReadingMode,
    this.onSelectText,
    this.onToggleReaderLayout,
    this.onToggleEpubReflow,
    this.onScrollAnnotate,
    this.onPickPageMargins,
  });

  final EditorController controller;
  final EditorScreenActions actions;
  final VoidCallback onExitReadingMode;
  final VoidCallback? onSelectText;
  final VoidCallback? onToggleReaderLayout;
  final VoidCallback? onToggleEpubReflow;
  final VoidCallback? onScrollAnnotate;
  final VoidCallback? onPickPageMargins;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Material(
          key: const ValueKey('reader-top-bar'),
          color: scheme.surface.withValues(alpha: 0.84),
          elevation: 0,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: scheme.outlineVariant.withValues(alpha: 0.45),
                  width: 0.8,
                ),
              ),
            ),
            child: SafeArea(
              bottom: false,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Row(
                  children: [
                    IconButton(
                      key: const ValueKey('reader-back'),
                      tooltip: l10n.backToLibrary,
                      onPressed: actions.onBack,
                      icon: const Icon(Icons.arrow_back),
                    ),
                    Expanded(
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        controller.meta.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    if (controller.readOnly)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Semantics(
                          label: l10n.readOnlyBanner,
                          child: Icon(Icons.lock_outline, size: 16, color: scheme.outline),
                        ),
                      ),
                  ],
                ),
              ),
              if (controller.saveStatus == SaveStatus.failed)
                IconButton(
                  key: const ValueKey('reader-save-failed'),
                  tooltip: l10n.saveFailedBody,
                  onPressed: controller.retrySave,
                  icon: Icon(Icons.error_outline, color: scheme.error),
                ),
              IconButton(
                key: const ValueKey('reader-search'),
                tooltip: l10n.readerSearch,
                onPressed: actions.onOpenSearch,
                icon: const Icon(Icons.search),
              ),
              IconButton(
                key: const ValueKey('reader-outline'),
                tooltip: l10n.readerOutline,
                onPressed: actions.onOpenOutline,
                icon: const Icon(Icons.toc),
              ),
              IconButton(
                key: const ValueKey('reader-bookmark'),
                tooltip: controller.isCurrentPageBookmarked
                    ? l10n.readerBookmarkRemove
                    : l10n.readerBookmarkAdd,
                onPressed: controller.readOnly ? null : actions.onToggleBookmark,
                icon: Icon(
                  controller.isCurrentPageBookmarked
                      ? Icons.bookmark
                      : Icons.bookmark_border,
                ),
              ),
              PopupMenuButton<String>(
                key: const ValueKey('reader-more'),
                tooltip: l10n.more,
                icon: const Icon(Icons.more_vert),
                onSelected: (value) {
                  switch (value) {
                    case 'pageText':
                      actions.onOpenPageText();
                    case 'overview':
                      actions.onOpenPagePicker();
                    case 'bookmarks':
                      actions.onOpenBookmarks();
                    case 'selectText':
                      if (onSelectText != null) {
                        onSelectText!();
                      } else {
                        controller.setTool(EditorTool.textSelect);
                      }
                    case 'hand':
                      controller.setTool(EditorTool.hand);
                    case 'toggleLayout':
                      onToggleReaderLayout?.call();
                    case 'epubReflow':
                      onToggleEpubReflow?.call();
                    case 'scrollAnnotate':
                      onScrollAnnotate?.call();
                    case 'margins':
                      onPickPageMargins?.call();
                    case 'markdown':
                      actions.onExportMarkdown();
                    case 'annotate':
                      onExitReadingMode();
                  }
                },
                itemBuilder: (context) => [
                  PopupMenuItem(value: 'pageText', child: Text(l10n.readerPageText)),
                  PopupMenuItem(value: 'overview', child: Text(l10n.pageOverview)),
                  PopupMenuItem(value: 'bookmarks', child: Text(l10n.readerBookmarks)),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: 'selectText',
                    child: Text(l10n.readerSelectText),
                  ),
                  PopupMenuItem(value: 'hand', child: Text(l10n.readerHand)),
                  if (controller.meta.isBook)
                    PopupMenuItem(
                      key: const ValueKey('reader-layout-toggle'),
                      value: 'toggleLayout',
                      child: Text(
                        controller.readerLayout == ReaderLayout.scroll
                            ? l10n.readerLayoutPaged
                            : l10n.readerLayoutScroll,
                      ),
                    ),
                  if (controller.meta.isBook &&
                      controller.readerLayout == ReaderLayout.scroll &&
                      !controller.readOnly)
                    PopupMenuItem(
                      key: const ValueKey('reader-scroll-annotate'),
                      value: 'scrollAnnotate',
                      child: Text(l10n.scrollAnnotate),
                    ),
                  if (controller.meta.book?.format == 'epub')
                    PopupMenuItem(
                      key: const ValueKey('reader-epub-reflow-toggle'),
                      value: 'epubReflow',
                      child: Text(l10n.epubReflowMode),
                    ),
                  if (!controller.readOnly && !controller.meta.isInfinite)
                    PopupMenuItem(
                      key: const ValueKey('reader-page-margins'),
                      value: 'margins',
                      child: Text(l10n.pageMargins),
                    ),
                  PopupMenuItem(
                    value: 'markdown',
                    child: Text(l10n.exportMarkdown),
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: 'annotate',
                    child: Text(controller.readOnly ? l10n.readerTools : l10n.readerAnnotate),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
    ),
    ),
    );
  }
}

class ReaderBottomChrome extends StatefulWidget {
  const ReaderBottomChrome({
    super.key,
    required this.controller,
    required this.onOpenPages,
    required this.onAnnotate,
    this.onPrevious,
    this.onNext,
    this.onJumpToPage,
    this.onJumpBack,
  });

  final EditorController controller;
  final VoidCallback onOpenPages;
  final VoidCallback onAnnotate;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final ValueChanged<int>? onJumpToPage;
  final VoidCallback? onJumpBack;

  @override
  State<ReaderBottomChrome> createState() => _ReaderBottomChromeState();
}

class _ReaderBottomChromeState extends State<ReaderBottomChrome> {
  bool _disposed = false;
  int? _scrubPageIndex;

  EditorController get controller => widget.controller;
  VoidCallback get onOpenPages => widget.onOpenPages;
  VoidCallback get onAnnotate => widget.onAnnotate;
  VoidCallback? get onPrevious => widget.onPrevious;
  VoidCallback? get onNext => widget.onNext;

  int _indexForLocalDx(double dx, double width, int total) {
    if (total <= 1 || width <= 0) return 0;
    final t = (dx / width).clamp(0.0, 1.0);
    return (t * (total - 1)).round().clamp(0, total - 1);
  }

  void _commitScrub() {
    final target = _scrubPageIndex;
    if (target == null) return;
    setState(() => _scrubPageIndex = null);
    if (target == controller.pageIndex) return;
    if (widget.onJumpToPage != null) {
      widget.onJumpToPage!(target);
    } else {
      unawaited(controller.jumpToPage(target));
    }
  }

  @override
  void initState() {
    super.initState();
    _scheduleReaderInfoLoad();
  }

  @override
  void didUpdateWidget(covariant ReaderBottomChrome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _scheduleReaderInfoLoad();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _scheduleReaderInfoLoad() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _disposed) return;
      maybeAutoLoadReaderInfo(widget.controller);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final total = controller.pages.length;
    final displayIndex = (_scrubPageIndex ?? controller.pageIndex)
        .clamp(0, math.max(0, total - 1))
        .toInt();
    final current = displayIndex + 1;
    final pageToken = total > 0
        ? controller.pageLabelOrNumber(displayIndex)
        : '0';
    final fraction = total <= 0 ? 0.0 : (current / total).clamp(0.0, 1.0);
    final backIndex = controller.jumpBackPageIndex;
    final showJumpBack =
        backIndex != null &&
        backIndex >= 0 &&
        backIndex < total &&
        backIndex != controller.pageIndex;
    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Material(
          key: const ValueKey('reader-bottom-bar'),
          color: scheme.surface.withValues(alpha: 0.84),
          elevation: 0,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: scheme.outlineVariant.withValues(alpha: 0.45),
                  width: 0.8,
                ),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showJumpBack)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ActionChip(
                    key: const ValueKey('reader-jump-back'),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    avatar: const Icon(Icons.undo, size: 15),
                    label: Text(
                      l10n.readerJumpBack(
                        controller.pageLabelOrNumber(backIndex),
                      ),
                    ),
                    onPressed:
                        widget.onJumpBack ?? () => unawaited(controller.jumpBack()),
                  ),
                ),
              ),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 140),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: _scrubPageIndex != null
                  ? Padding(
                      key: const ValueKey('reader-scrub-preview-pill'),
                      padding: const EdgeInsets.only(top: 6, bottom: 2),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Text(
                          l10n.readingProgressFormat(pageToken, total),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: scheme.onPrimaryContainer,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 54),
              child: Row(
                children: [
                  IconButton(
                    key: const ValueKey('reader-prev'),
                    tooltip: l10n.previousPage,
                    onPressed: controller.previousSummary != null
                        ? (onPrevious ?? () => controller.turnPage(-1))
                        : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final trackWidth = constraints.maxWidth;
                        return GestureDetector(
                          key: const ValueKey('reader-page-scrubber'),
                          behavior: HitTestBehavior.translucent,
                          onHorizontalDragStart: total > 1
                              ? (details) {
                                  unawaited(HapticFeedback.selectionClick());
                                  setState(() {
                                    _scrubPageIndex = _indexForLocalDx(
                                      details.localPosition.dx,
                                      trackWidth,
                                      total,
                                    );
                                  });
                                }
                              : null,
                          onHorizontalDragUpdate: total > 1
                              ? (details) {
                                  final next = _indexForLocalDx(
                                    details.localPosition.dx,
                                    trackWidth,
                                    total,
                                  );
                                  if (next != _scrubPageIndex) {
                                    unawaited(HapticFeedback.selectionClick());
                                    setState(() => _scrubPageIndex = next);
                                  }
                                }
                              : null,
                          onHorizontalDragEnd: total > 1
                              ? (_) => _commitScrub()
                              : null,
                          onHorizontalDragCancel: () {
                            if (_scrubPageIndex != null) {
                              setState(() => _scrubPageIndex = null);
                            }
                          },
                          child: Semantics(
                            button: true,
                            label: l10n.pageOverview,
                            child: InkWell(
                              key: const ValueKey('reader-page-button'),
                              onTap: onOpenPages,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 6,
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      l10n.readingProgressFormat(
                                        pageToken,
                                        total,
                                      ),
                                      textAlign: TextAlign.center,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context).textTheme.labelLarge,
                                    ),
                                    const SizedBox(height: 4),
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(2),
                                      child: LinearProgressIndicator(
                                        value: fraction,
                                        minHeight: _scrubPageIndex != null ? 5 : 3,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('reader-next'),
                    tooltip: l10n.nextPage,
                    onPressed: controller.nextSummary != null
                        ? (onNext ?? () => controller.turnPage(1))
                        : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                  IconButton(
                    key: const ValueKey('reader-annotate'),
                    tooltip: controller.readOnly ? l10n.readerTools : l10n.readerAnnotate,
                    onPressed: onAnnotate,
                    icon: Icon(controller.readOnly ? Icons.build_outlined : Icons.edit_outlined),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
    ),
    ),
    );
  }
}

Future<void> showExternalLinkDialog(BuildContext context, String url) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => _ExternalLinkDialog(url: url),
  );
}

class _ExternalLinkDialog extends StatefulWidget {
  const _ExternalLinkDialog({required this.url});

  final String url;

  @override
  State<_ExternalLinkDialog> createState() => _ExternalLinkDialogState();
}

class _ExternalLinkDialogState extends State<_ExternalLinkDialog> {
  bool _copied = false;

  Future<void> _copy() async {
    final ok = await copyTextToClipboard(widget.url);
    if (!mounted) return;
    setState(() => _copied = ok);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.externalLinkTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.externalLinkBody),
            const SizedBox(height: 12),
            SelectableText(
              widget.url,
              key: const ValueKey('external-link-url'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.close),
        ),
        FilledButton.icon(
          key: const ValueKey('external-link-copy'),
          onPressed: _copy,
          icon: const Icon(Icons.copy_outlined, size: 18),
          label: Text(_copied ? l10n.copied : l10n.copy),
        ),
      ],
    );
  }
}
