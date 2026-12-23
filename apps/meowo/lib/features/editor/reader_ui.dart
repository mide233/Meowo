import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models.dart';
import '../../l10n/count_text.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../platform/export_target.dart';
import '../../ui/anchored_menu.dart';
import '../../ui/controls.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import 'editor_bars.dart';
import 'editor_controller.dart';
import 'reader_spread_view.dart';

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
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: MeowoSurface.dividerColor(scheme),
              width: 0.8,
            ),
          ),
        ),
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
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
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
    this.onSelectReaderLayout,
    this.onToggleEpubReflow,
    this.onScrollAnnotate,
    this.onPickPageMargins,
    this.onSmartCrop,
    this.navPanelOpen = false,
    this.onToggleNavPanel,
    this.leadingTabsSlot,
    this.animateTrailing = false,
  });

  final EditorController controller;
  final EditorScreenActions actions;
  final VoidCallback onExitReadingMode;
  final VoidCallback? onSelectText;
  final ValueChanged<ReaderLayout>? onSelectReaderLayout;
  final VoidCallback? onToggleEpubReflow;
  final VoidCallback? onScrollAnnotate;
  final VoidCallback? onPickPageMargins;
  final VoidCallback? onSmartCrop;
  final bool navPanelOpen;
  final VoidCallback? onToggleNavPanel;
  final Widget? leadingTabsSlot;
  final bool animateTrailing;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Material(
      key: const ValueKey('reader-top-bar'),
      color: scheme.surface.withValues(alpha: 0.96),
      elevation: 0,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: MeowoSurface.dividerColor(scheme),
              width: 0.8,
            ),
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMeowoWorkspaceTopBarHeight,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                    children: [
                      IconButton(
                        key: const ValueKey('reader-back'),
                        tooltip: l10n.backToLibrary,
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: MeowoControl.toolbarIconConstraints,
                        onPressed: actions.onBack,
                        icon: const Icon(
                          Icons.arrow_back,
                          size: MeowoIconSize.md,
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('reader-outline'),
                        tooltip: l10n.readerOutline,
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: MeowoControl.toolbarIconConstraints,
                        isSelected: navPanelOpen,
                        onPressed: onToggleNavPanel ?? actions.onOpenOutline,
                        icon: Icon(
                          navPanelOpen
                              ? Icons.view_sidebar
                              : Icons.view_sidebar_outlined,
                          size: MeowoIconSize.md,
                          color: navPanelOpen ? scheme.primary : null,
                        ),
                      ),
                      if (leadingTabsSlot != null)
                        Expanded(child: leadingTabsSlot!)
                      else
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
                            child: Icon(
                              Icons.lock_outline,
                              size: MeowoIconSize.xs,
                              color: scheme.outline,
                            ),
                          ),
                        ),
              MeowoEntranceFadeSlide(
                enabled: animateTrailing,
                offset: const Offset(0.08, 0),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (controller.saveStatus == SaveStatus.failed)
                      IconButton(
                        key: const ValueKey('reader-save-failed'),
                        tooltip: l10n.saveFailedBody,
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: MeowoControl.toolbarIconConstraints,
                        onPressed: controller.retrySave,
                        icon: Icon(
                          Icons.error_outline,
                          size: MeowoIconSize.md,
                          color: scheme.error,
                        ),
                      ),
                    IconButton(
                      key: const ValueKey('reader-search'),
                      tooltip: l10n.readerSearch,
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: MeowoControl.toolbarIconConstraints,
                      onPressed: actions.onOpenSearch,
                      icon: const Icon(Icons.search, size: MeowoIconSize.md),
                    ),
              IconButton(
                key: const ValueKey('reader-bookmark'),
                tooltip: controller.isCurrentPageBookmarked
                    ? l10n.readerBookmarkRemove
                    : l10n.readerBookmarkAdd,
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: MeowoControl.toolbarIconConstraints,
                onPressed: controller.readOnly ? null : actions.onToggleBookmark,
                icon: MeowoIconSwap(
                  child: Icon(
                    controller.isCurrentPageBookmarked
                        ? Icons.bookmark
                        : Icons.bookmark_border,
                    key: ValueKey(controller.isCurrentPageBookmarked),
                    size: MeowoIconSize.md,
                    color: controller.isCurrentPageBookmarked
                        ? scheme.primary
                        : null,
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('reader-annotate'),
                tooltip: controller.readOnly
                    ? l10n.readerTools
                    : l10n.readerAnnotate,
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: MeowoControl.toolbarIconConstraints,
                onPressed: onExitReadingMode,
                icon: Icon(
                  controller.readOnly
                      ? Icons.build_outlined
                      : Icons.edit_outlined,
                  size: MeowoIconSize.md,
                ),
              ),
              MeowoAnchoredMenuButton<String>(
                key: const ValueKey('reader-more'),
                tooltip: l10n.more,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.more_vert, size: MeowoIconSize.md),
                iconSize: MeowoIconSize.md,
                constraints: const BoxConstraints(minWidth: 210, maxWidth: 280),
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
                    case 'themePaper':
                      controller.setReadingTheme(ReadingTheme.paper);
                    case 'themeSepia':
                      controller.setReadingTheme(ReadingTheme.sepia);
                    case 'themeMint':
                      controller.setReadingTheme(ReadingTheme.mint);
                    case 'themeDark':
                      controller.setReadingTheme(ReadingTheme.dark);
                    case 'epubReflow':
                      onToggleEpubReflow?.call();
                    case 'scrollAnnotate':
                      onScrollAnnotate?.call();
                    case 'margins':
                      onPickPageMargins?.call();
                    case 'smartCrop':
                      onSmartCrop?.call();
                    case 'markdown':
                      actions.onExportMarkdown();
                    case 'copyPageLink':
                      actions.onCopyPageLink?.call();
                    case 'clipRegion':
                      actions.onClipRegionToStudyBoard?.call();
                    case 'companionPeek':
                      actions.onPeekCompanionNote?.call();
                    case 'annotate':
                      onExitReadingMode();
                  }
                },
                itemBuilder: (context) {
                  final isScroll =
                      controller.readerLayout == ReaderLayout.scroll;
                  final isTextSelect =
                      controller.tool == EditorTool.textSelect;
                  final isHand = controller.tool == EditorTool.hand;
                  return [
                    if (controller.meta.isBook)
                      PopupMenuItem<String>(
                        enabled: false,
                        height: 46,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: _ReaderThemeSwatchRow(
                          current: controller.readingTheme,
                          onSelect: (theme) {
                            controller.setReadingTheme(theme);
                            Navigator.of(context).pop();
                          },
                        ),
                      ),
                    if (controller.meta.isBook &&
                        onSelectReaderLayout != null) ...[
                      const PopupMenuDivider(),
                      PopupMenuItem<String>(
                        enabled: false,
                        height: 48,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: _ReaderLayoutSelectorRow(
                          current: controller.readerLayout,
                          spreadSupported:
                              MediaQuery.sizeOf(context).width >=
                              kReaderSpreadMinWidth,
                          onSelect: (layout) {
                            Navigator.of(context).pop();
                            onSelectReaderLayout?.call(layout);
                          },
                        ),
                      ),
                    ],
                    if (controller.meta.isBook) const PopupMenuDivider(),
                    if (controller.meta.isBook &&
                        controller.readerLayout == ReaderLayout.paged &&
                        onSmartCrop != null)
                      PopupMenuItem(
                        key: const ValueKey('reader-smart-crop'),
                        value: 'smartCrop',
                        child: _ReaderMenuRow(
                          icon: Icons.crop_free_rounded,
                          label: l10n.readerSmartCrop,
                        ),
                      ),
                    if (controller.meta.isBook &&
                        isScroll &&
                        !controller.readOnly)
                      PopupMenuItem(
                        key: const ValueKey('reader-scroll-annotate'),
                        value: 'scrollAnnotate',
                        child: _ReaderMenuRow(
                          icon: Icons.draw_outlined,
                          label: l10n.scrollAnnotate,
                        ),
                      ),
                    if (controller.meta.book?.format == 'epub')
                      PopupMenuItem(
                        key: const ValueKey('reader-epub-reflow-toggle'),
                        value: 'epubReflow',
                        child: _ReaderMenuRow(
                          icon: Icons.format_size,
                          label: l10n.epubReflowMode,
                        ),
                      ),
                    if (!controller.readOnly && !controller.meta.isInfinite)
                      PopupMenuItem(
                        key: const ValueKey('reader-page-margins'),
                        value: 'margins',
                        child: _ReaderMenuRow(
                          icon: Icons.padding_outlined,
                          label: l10n.pageMargins,
                        ),
                      ),
                    const PopupMenuDivider(),
                    PopupMenuItem(
                      value: 'selectText',
                      child: _ReaderMenuRow(
                        icon: Icons.text_fields,
                        label: l10n.readerSelectText,
                        selected: isTextSelect,
                      ),
                    ),
                    PopupMenuItem(
                      value: 'hand',
                      child: _ReaderMenuRow(
                        icon: Icons.pan_tool_outlined,
                        label: l10n.readerHand,
                        selected: isHand,
                      ),
                    ),
                    PopupMenuItem(
                      value: 'pageText',
                      child: _ReaderMenuRow(
                        icon: Icons.article_outlined,
                        label: l10n.readerPageText,
                      ),
                    ),
                    const PopupMenuDivider(),
                    if (actions.onClipRegionToStudyBoard != null &&
                        controller.meta.isBook &&
                        !(controller.meta.book?.encrypted ?? false) &&
                        controller.repository.supportsNativeRgbaRender &&
                        !(controller.page?.isNotePage ?? true))
                      PopupMenuItem(
                        key: const ValueKey('reader-clip-region'),
                        value: 'clipRegion',
                        child: _ReaderMenuRow(
                          icon: Icons.screenshot_outlined,
                          label: l10n.clipRegionToClipboard,
                        ),
                      ),
                    if (actions.onCopyPageLink != null)
                      PopupMenuItem(
                        key: const ValueKey('reader-copy-page-link'),
                        value: 'copyPageLink',
                        child: _ReaderMenuRow(
                          icon: Icons.link_rounded,
                          label: l10n.copyPageLink,
                        ),
                      ),
                    if (actions.onPeekCompanionNote != null &&
                        controller.meta.isBook)
                      PopupMenuItem(
                        key: const ValueKey('reader-companion-peek'),
                        value: 'companionPeek',
                        child: _ReaderMenuRow(
                          icon: Icons.sticky_note_2_outlined,
                          label: l10n.companionPeekTitle,
                        ),
                      ),
                    PopupMenuItem(
                      value: 'markdown',
                      child: _ReaderMenuRow(
                        icon: Icons.description_outlined,
                        label: l10n.exportMarkdown,
                      ),
                    ),
                    PopupMenuItem(
                      value: 'annotate',
                      child: _ReaderMenuRow(
                        icon: Icons.edit_outlined,
                        label: controller.readOnly
                            ? l10n.readerTools
                            : l10n.readerAnnotate,
                        highlight: true,
                      ),
                    ),
                  ];
                },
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

class _ReaderMenuRow extends StatelessWidget {
  const _ReaderMenuRow({
    required this.icon,
    required this.label,
    this.selected = false,
    this.highlight = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = selected || highlight;
    return Row(
      children: [
        Icon(
          icon,
          size: MeowoIconSize.sm,
          color: accent ? scheme.primary : scheme.onSurfaceVariant,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MeowoType.bodyStyle(
              accent ? scheme.primary : scheme.onSurface,
              weight: accent ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
        if (selected) ...[
          const SizedBox(width: 8),
          Icon(Icons.check, size: MeowoIconSize.xs, color: scheme.primary),
        ],
      ],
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
  double _scrubTrackFraction = 0.5;
  final LinkedHashMap<int, ui.Image> _scrubThumbCache =
      LinkedHashMap<int, ui.Image>();
  int? _scrubThumbInFlightSourceIndex;
  int? _scrubThumbPendingSourceIndex;
  ui.Image? _lastScrubThumb;
  int _scrubThumbGeneration = 0;

  EditorController get controller => widget.controller;
  VoidCallback get onOpenPages => widget.onOpenPages;
  VoidCallback get onAnnotate => widget.onAnnotate;
  VoidCallback? get onPrevious => widget.onPrevious;
  VoidCallback? get onNext => widget.onNext;

  int _indexForLocalDx(
    double dx,
    double width,
    int total, {
    required bool isRtl,
  }) {
    if (total <= 1 || width <= 0) return 0;
    final raw = (dx / width).clamp(0.0, 1.0);
    final t = isRtl ? 1.0 - raw : raw;
    return (t * (total - 1)).round().clamp(0, total - 1);
  }

  final List<ui.Image> _retiredScrubThumbs = [];
  final List<Timer> _scrubRetireTimers = [];

  void _retireScrubThumb(ui.Image? img) {
    if (img == null) return;
    if (_disposed) {
      img.dispose();
      return;
    }
    _retiredScrubThumbs.add(img);
    late Timer timer;
    timer = Timer(const Duration(milliseconds: 240), () {
      _scrubRetireTimers.remove(timer);
      if (_retiredScrubThumbs.remove(img)) {
        img.dispose();
      }
    });
    _scrubRetireTimers.add(timer);
  }

  void _clearScrubThumbCache() {
    _scrubThumbInFlightSourceIndex = null;
    _scrubThumbPendingSourceIndex = null;
    _lastScrubThumb = null;
    _scrubThumbGeneration++;
    for (final timer in _scrubRetireTimers) {
      timer.cancel();
    }
    _scrubRetireTimers.clear();
    for (final img in _retiredScrubThumbs) {
      img.dispose();
    }
    _retiredScrubThumbs.clear();
    for (final img in _scrubThumbCache.values) {
      img.dispose();
    }
    _scrubThumbCache.clear();
  }

  int? _sourceIndexForPageIndex(int pageIndex) {
    if (pageIndex < 0 || pageIndex >= controller.pages.length) return null;
    final summary = controller.pages[pageIndex];
    if (summary.isNotePage) return null;
    return summary.sourceIndex;
  }

  ui.Image? _cachedScrubThumb(int? sourcePageIndex) {
    if (sourcePageIndex == null) return null;
    final img = _scrubThumbCache.remove(sourcePageIndex);
    if (img != null) {
      _scrubThumbCache[sourcePageIndex] = img;
      _lastScrubThumb = img;
    }
    return img;
  }

  void _scheduleScrubThumbLoad(int pageIndex) {
    if (!controller.meta.isBook || controller.isDisposed) return;
    final sourceIndex = _sourceIndexForPageIndex(pageIndex);
    if (sourceIndex == null) return;
    if (_scrubThumbCache.containsKey(sourceIndex)) {
      _lastScrubThumb = _scrubThumbCache[sourceIndex];
      return;
    }
    if (_scrubThumbInFlightSourceIndex == sourceIndex) return;
    if (_scrubThumbInFlightSourceIndex != null) {
      // Coalesce rapid scrub moves and fire the latest target immediately when
      // the in-flight render finishes (never starve continuous dragging!).
      _scrubThumbPendingSourceIndex = sourceIndex;
      return;
    }
    unawaited(_loadScrubThumb(sourceIndex));
  }

  Future<void> _loadScrubThumb(int sourcePageIndex) async {
    if (_disposed || !mounted || controller.isDisposed) return;
    if (_scrubThumbCache.containsKey(sourcePageIndex)) return;
    final gen = _scrubThumbGeneration;
    final docId = controller.documentId;
    _scrubThumbInFlightSourceIndex = sourcePageIndex;
    try {
      final rendered = await controller.repository.renderBookPageRgba(
        docId,
        sourcePageIndex,
        scale: 0.28,
      );
      if (rendered == null ||
          _disposed ||
          !mounted ||
          gen != _scrubThumbGeneration) {
        return;
      }
      final completer = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        rendered.pixels,
        rendered.width,
        rendered.height,
        ui.PixelFormat.rgba8888,
        completer.complete,
        rowBytes: rendered.stride,
      );
      final image = await completer.future;
      if (_disposed || !mounted || gen != _scrubThumbGeneration) {
        image.dispose();
        return;
      }
      _retireScrubThumb(_scrubThumbCache.remove(sourcePageIndex));
      _scrubThumbCache[sourcePageIndex] = image;
      _lastScrubThumb = image;
      while (_scrubThumbCache.length > 14) {
        final oldestKey = _scrubThumbCache.keys.first;
        final evicted = _scrubThumbCache.remove(oldestKey);
        if (identical(_lastScrubThumb, evicted)) {
          _lastScrubThumb = null;
        }
        _retireScrubThumb(evicted);
      }
      if (mounted && _scrubPageIndex != null) {
        setState(() {});
      }
    } catch (_) {
      // Best-effort live scrubber preview; text badge still updates cleanly.
    } finally {
      if (_scrubThumbInFlightSourceIndex == sourcePageIndex) {
        _scrubThumbInFlightSourceIndex = null;
      }
      final pending = _scrubThumbPendingSourceIndex;
      _scrubThumbPendingSourceIndex = null;
      if (pending != null &&
          !_disposed &&
          mounted &&
          _scrubPageIndex != null &&
          gen == _scrubThumbGeneration &&
          !_scrubThumbCache.containsKey(pending)) {
        unawaited(_loadScrubThumb(pending));
      }
    }
  }

  void _commitScrub() {
    _scrubThumbPendingSourceIndex = null;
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
      _clearScrubThumbCache();
      _scrubPageIndex = null;
      _scheduleReaderInfoLoad();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _clearScrubThumbCache();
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
    final scrubIndex = _scrubPageIndex;
    final scrubSourceIndex = scrubIndex == null
        ? null
        : _sourceIndexForPageIndex(scrubIndex);
    final scrubThumb =
        _cachedScrubThumb(scrubSourceIndex) ??
        (scrubSourceIndex != null ? _lastScrubThumb : null);
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final visualTrackFraction =
        isRtl ? (1.0 - _scrubTrackFraction) : _scrubTrackFraction;
    final scrubAlignX = (visualTrackFraction * 2.0 - 1.0).clamp(-0.86, 0.86);

    final reduced = MeowoMotion.reduce(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AnimatedSwitcher(
          duration: reduced ? MeowoMotion.exitFast : MeowoMotion.enterFast,
          reverseDuration: MeowoMotion.exitFast,
          switchInCurve: MeowoMotion.standard,
          switchOutCurve: MeowoMotion.exit,
          transitionBuilder: (child, anim) {
            if (reduced) {
              return FadeTransition(opacity: anim, child: child);
            }
            return FadeTransition(
              opacity: anim,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.96, end: 1.0).animate(anim),
                alignment: Alignment(scrubAlignX, 1.0),
                child: child,
              ),
            );
          },
          child: scrubIndex != null
              ? Padding(
                  key: const ValueKey('reader-scrub-preview-pill'),
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Align(
                    alignment: Alignment(scrubAlignX, 1.0),
                    child: Container(
                      width: controller.meta.isBook ? 132 : null,
                      decoration: BoxDecoration(
                        color: MeowoSurface.floatingColor(scheme),
                        borderRadius: BorderRadius.circular(16),
                        border: MeowoSurface.hairlineBorder(context),
                        boxShadow: MeowoSurface.elevatedShadows(
                          context,
                          floating: true,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (controller.meta.isBook)
                            SizedBox(
                              width: 132,
                              height: 164,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  ColoredBox(
                                    color: scrubThumb != null
                                        ? controller
                                              .readingTheme
                                              .pageBackdropColor
                                        : MeowoSurface.blockColor(scheme),
                                    child: scrubThumb != null
                                        ? RawImage(
                                            image: scrubThumb,
                                            fit: BoxFit.contain,
                                            filterQuality: FilterQuality.medium,
                                          )
                                        : Center(
                                            child: Icon(
                                              scrubSourceIndex == null
                                                  ? Icons.edit_note_outlined
                                                  : Icons.menu_book_outlined,
                                              size: 28,
                                              color: scheme.primary
                                                  .withValues(alpha: 0.55),
                                            ),
                                          ),
                                  ),
                                  MeowoSurface.imageInnerOutline(
                                    context,
                                    borderRadius: const BorderRadius.vertical(
                                      top: Radius.circular(13),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          Container(
                            width: controller.meta.isBook ? 132 : null,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 5,
                            ),
                            color: scheme.primaryContainer,
                            child: Text(
                              l10n.readingProgressFormat(pageToken, total),
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: scheme.onPrimaryContainer,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        Material(
          key: const ValueKey('reader-bottom-bar'),
          color: scheme.surface.withValues(alpha: 0.96),
          elevation: 0,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: MeowoSurface.dividerColor(scheme),
                  width: 0.8,
                ),
              ),
            ),
            child: SafeArea(
                  top: false,
                  minimum: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      MeowoReveal(
                        visible: showJumpBack,
                        slideOffset: const Offset(0, 0.25),
                        alignment: Alignment.topLeft,
                        child: showJumpBack
                            ? Padding(
                                padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                                child: Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: Material(
                                    key: const ValueKey('reader-jump-back'),
                                    color: scheme.secondaryContainer,
                                    shape: StadiumBorder(
                                      side: BorderSide(
                                        color: MeowoSurface.dividerColor(scheme),
                                        width: 0.7,
                                      ),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        InkWell(
                                          onTap:
                                              widget.onJumpBack ??
                                              () => unawaited(
                                                controller.jumpBack(),
                                              ),
                                          child: Padding(
                                            padding: const EdgeInsetsDirectional.fromSTEB(
                                              12,
                                              7,
                                              6,
                                              7,
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  Icons.undo,
                                                  size: 15,
                                                  color: scheme
                                                      .onSecondaryContainer,
                                                ),
                                                const SizedBox(width: 6),
                                                Text(
                                                  l10n.readerJumpBack(
                                                    controller
                                                        .pageLabelOrNumber(
                                                          backIndex,
                                                        ),
                                                  ),
                                                  style: TextStyle(
                                                    fontSize: 12.5,
                                                    fontWeight: FontWeight.w600,
                                                    color: scheme
                                                        .onSecondaryContainer,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        InkWell(
                                          key: const ValueKey(
                                            'reader-jump-back-dismiss',
                                          ),
                                          onTap: () {
                                            unawaited(
                                              HapticFeedback.selectionClick(),
                                            );
                                            controller.clearJumpBack();
                                          },
                                          child: Tooltip(
                                            message: l10n.clearSelection,
                                            child: Padding(
                                              padding: const EdgeInsetsDirectional.fromSTEB(
                                                4,
                                                7,
                                                10,
                                                7,
                                              ),
                                              child: Icon(
                                                Icons.close_rounded,
                                                size: 15,
                                                color: scheme
                                                    .onSecondaryContainer
                                                    .withValues(alpha: 0.78),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                      // Progress scrubber placed ABOVE the page controls and
                      // well clear of Android's bottom system gesture bar.
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 6, 18, 0),
                        child: Semantics(
                          slider: true,
                          enabled: total > 1,
                          value: l10n.pageIndicator(pageToken, total),
                          increasedValue: displayIndex + 1 < total
                              ? l10n.pageIndicator(
                                  controller.pageLabelOrNumber(displayIndex + 1),
                                  total,
                                )
                              : l10n.pageIndicator(pageToken, total),
                          decreasedValue: displayIndex > 0
                              ? l10n.pageIndicator(
                                  controller.pageLabelOrNumber(displayIndex - 1),
                                  total,
                                )
                              : l10n.pageIndicator(pageToken, total),
                          onIncrease: displayIndex + 1 < total
                              ? () => onNext?.call()
                              : null,
                          onDecrease: displayIndex > 0
                              ? () => onPrevious?.call()
                              : null,
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final trackWidth = constraints.maxWidth;
                              double fracForDx(double dx) {
                                if (trackWidth <= 0) return 0.5;
                                final raw = (dx / trackWidth).clamp(0.0, 1.0);
                                return isRtl ? 1.0 - raw : raw;
                              }

                              return GestureDetector(
                                key: const ValueKey('reader-page-scrubber'),
                                behavior: HitTestBehavior.opaque,
                                onTapUp: total > 1
                                    ? (details) {
                                        final next = _indexForLocalDx(
                                          details.localPosition.dx,
                                          trackWidth,
                                          total,
                                          isRtl: isRtl,
                                        );
                                        if (next != controller.pageIndex) {
                                          unawaited(
                                            HapticFeedback.selectionClick(),
                                          );
                                          if (widget.onJumpToPage != null) {
                                            widget.onJumpToPage!(next);
                                          } else {
                                            unawaited(
                                              controller.goToPage(next),
                                            );
                                          }
                                        }
                                      }
                                    : null,
                                onHorizontalDragStart: total > 1
                                    ? (details) {
                                        unawaited(
                                          HapticFeedback.selectionClick(),
                                        );
                                        final next = _indexForLocalDx(
                                          details.localPosition.dx,
                                          trackWidth,
                                          total,
                                          isRtl: isRtl,
                                        );
                                        final frac = fracForDx(
                                          details.localPosition.dx,
                                        );
                                        setState(() {
                                          _scrubPageIndex = next;
                                          _scrubTrackFraction = frac;
                                        });
                                        _scheduleScrubThumbLoad(next);
                                      }
                                    : null,
                                onHorizontalDragUpdate: total > 1
                                    ? (details) {
                                        final next = _indexForLocalDx(
                                          details.localPosition.dx,
                                          trackWidth,
                                          total,
                                          isRtl: isRtl,
                                        );
                                        final frac = fracForDx(
                                          details.localPosition.dx,
                                        );
                                        if (next != _scrubPageIndex) {
                                          unawaited(
                                            HapticFeedback.selectionClick(),
                                          );
                                          _scheduleScrubThumbLoad(next);
                                        }
                                        setState(() {
                                          _scrubPageIndex = next;
                                          _scrubTrackFraction = frac;
                                        });
                                      }
                                    : null,
                                onHorizontalDragEnd: total > 1
                                    ? (_) => _commitScrub()
                                    : null,
                                onHorizontalDragCancel: () {
                                  _scrubThumbPendingSourceIndex = null;
                                  if (_scrubPageIndex != null) {
                                    setState(() => _scrubPageIndex = null);
                                  }
                                },
                                child: SizedBox(
                                  height: 26,
                                  child: Center(
                                    child: TweenAnimationBuilder<double>(
                                      tween: Tween<double>(end: fraction),
                                      duration:
                                          _scrubPageIndex != null || reduced
                                          ? Duration.zero
                                          : MeowoMotion.enterFast,
                                      curve: MeowoMotion.standard,
                                      builder: (context, animVal, _) {
                                        return MeowoExpressiveScrubberTrack(
                                          value: animVal,
                                          active: _scrubPageIndex != null,
                                        );
                                      },
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 44),
                        child: Row(
                          children: [
                            IconButton(
                              key: const ValueKey('reader-prev'),
                              tooltip: l10n.previousPage,
                              onPressed: controller.previousSummary != null
                                  ? (onPrevious ??
                                        () => controller.turnPage(-1))
                                  : null,
                              icon: const Icon(Icons.chevron_left),
                            ),
                            Expanded(
                              child: Semantics(
                                button: true,
                                label: l10n.pageOverview,
                                child: InkWell(
                                  key: const ValueKey('reader-page-button'),
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: onOpenPages,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 8,
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        MeowoDirectionalTicker(
                                          valueKey: '$pageToken-$total',
                                          numericOrder: displayIndex,
                                          axis: Axis.horizontal,
                                          animate: _scrubPageIndex == null,
                                          child: Text(
                                            l10n.readingProgressFormat(
                                              pageToken,
                                              total,
                                            ),
                                            textAlign: TextAlign.center,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelLarge
                                                ?.copyWith(
                                                  fontFeatures: const [
                                                    FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                          ),
                                        ),
                                        if (controller.readingEtaMinutes != null)
                                          Text(
                                            key: const ValueKey('reader-eta-label'),
                                            controller.readingEtaMinutes == 0
                                                ? l10n.readerEtaLessThanMin
                                                : l10n.readerEtaMinutes(
                                                    controller.readingEtaMinutes!,
                                                  ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelSmall
                                                ?.copyWith(
                                                  fontSize: 10.5,
                                                  color: scheme.onSurfaceVariant,
                                                  fontFeatures: const [
                                                    FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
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
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
      ],
    );
  }
}

/// Expressive gapped-track superellipse progress scrubber used inside
/// [ReaderBottomChrome], matching [MeowoExpressiveSlider]'s visual grammar.
class MeowoExpressiveScrubberTrack extends StatefulWidget {
  const MeowoExpressiveScrubberTrack({
    super.key,
    required this.value,
    required this.active,
  });

  final double value;
  final bool active;

  @override
  State<MeowoExpressiveScrubberTrack> createState() =>
      _MeowoExpressiveScrubberTrackState();
}

class _MeowoExpressiveScrubberTrackState
    extends State<MeowoExpressiveScrubberTrack>
    with SingleTickerProviderStateMixin {
  late final AnimationController _activation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 110),
    value: widget.active ? 1.0 : 0.0,
  );

  @override
  void didUpdateWidget(covariant MeowoExpressiveScrubberTrack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active != oldWidget.active) {
      if (MeowoMotion.reduce(context)) {
        _activation.value = widget.active ? 1.0 : 0.0;
      } else if (widget.active) {
        _activation.forward();
      } else {
        _activation.reverse();
      }
    }
  }

  @override
  void dispose() {
    _activation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return RepaintBoundary(
      child: CustomPaint(
        size: const Size(double.infinity, 24),
        painter: MeowoGappedTrackPainter(
          value: widget.value,
          activation: _activation,
          activeColor: scheme.primary,
          inactiveColor: scheme.surfaceContainerHighest,
          thumbColor: scheme.primary,
          textDirection: Directionality.of(context),
          trackHeight: 5.5,
          thumbHeight: 15.0,
          gap: 4.5,
        ),
      ),
    );
  }
}

Future<void> showExternalLinkDialog(BuildContext context, String url) {
  return showMeowoDialog<void>(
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
  bool _opening = false;
  bool _openFailed = false;

  Future<void> _copy() async {
    final ok = await copyTextToClipboard(widget.url);
    if (!mounted) return;
    setState(() => _copied = ok);
  }

  Future<void> _openInBrowser() async {
    if (_opening) return;
    setState(() {
      _opening = true;
      _openFailed = false;
    });
    try {
      await openExternalUrl(widget.url);
      if (!mounted) return;
      Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _opening = false;
        _openFailed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final canOpen = isOpenableExternalUrl(widget.url);
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 12),
      contentPadding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
      actionsPadding: const EdgeInsets.fromLTRB(22, 8, 22, 18),
      title: MeowoDialogHeader(
        icon: Icons.open_in_new_rounded,
        title: l10n.externalLinkTitle,
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.externalLinkBody),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: MeowoSurface.floatingTileColor(scheme),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: MeowoSurface.dividerColor(scheme),
                  width: 0.8,
                ),
              ),
              child: SelectableText(
                widget.url,
                key: const ValueKey('external-link-url'),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
              ),
            ),
            if (_openFailed) ...[
              const SizedBox(height: 10),
              Text(
                l10n.openExternalLinkFailed,
                key: const ValueKey('external-link-open-error'),
                style: MeowoType.captionStyle(scheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (canOpen)
          TextButton.icon(
            key: const ValueKey('external-link-open'),
            style: TextButton.styleFrom(
              foregroundColor: scheme.onSurfaceVariant,
            ),
            onPressed: _opening ? null : _openInBrowser,
            icon: const Icon(Icons.open_in_new, size: 16),
            label: Text(l10n.openInBrowser),
          ),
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

class _ReaderThemeSwatchRow extends StatelessWidget {
  const _ReaderThemeSwatchRow({
    required this.current,
    required this.onSelect,
  });

  final ReadingTheme current;
  final ValueChanged<ReadingTheme> onSelect;

  String _labelFor(AppLocalizations l10n, ReadingTheme theme) {
    switch (theme) {
      case ReadingTheme.paper:
        return l10n.readerThemePaper;
      case ReadingTheme.sepia:
        return l10n.readerThemeSepia;
      case ReadingTheme.mint:
        return l10n.readerThemeMint;
      case ReadingTheme.dark:
        return l10n.readerThemeDark;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: Text(
            l10n.readerTheme,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: scheme.onSurface,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        const SizedBox(width: 8),
        for (final theme in ReadingTheme.values) ...[
          _swatch(context, l10n, scheme, theme),
          if (theme != ReadingTheme.values.last) const SizedBox(width: 6),
        ],
      ],
    );
  }

  Widget _swatch(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
    ReadingTheme theme,
  ) {
    final selected = theme == current;
    final label = _labelFor(l10n, theme);
    final fill = theme.pageBackdropColor;
    final checkColor = theme == ReadingTheme.dark
        ? const Color(0xFFE5E2DC)
        : scheme.primary;
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: ValueKey('reader-theme-${theme.name}'),
            customBorder: const CircleBorder(),
            onTap: () {
              unawaited(HapticFeedback.selectionClick());
              onSelect(theme);
            },
            child: SizedBox(
              width: 40,
              height: 40,
              child: Center(
                child: AnimatedContainer(
                  duration: MeowoMotion.reduce(context)
                      ? Duration.zero
                      : MeowoMotion.exitFast,
                  curve: Curves.easeOutCubic,
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: fill,
                    border: Border.all(
                      color: selected
                          ? scheme.primary
                          : MeowoSurface.dividerColor(scheme),
                      width: selected ? 2.2 : 1.0,
                    ),
                  ),
                  child: selected
                      ? Icon(Icons.check, size: 15, color: checkColor)
                      : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Clean, mutually-exclusive 3-way reading layout selector (Paged / Scroll /
/// Two-page spread) embedded directly in the reader overflow menu.
class _ReaderLayoutSelectorRow extends StatelessWidget {
  const _ReaderLayoutSelectorRow({
    required this.current,
    required this.spreadSupported,
    required this.onSelect,
  });

  final ReaderLayout current;
  final bool spreadSupported;
  final ValueChanged<ReaderLayout> onSelect;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final items = [
      (
        layout: ReaderLayout.paged,
        key: const ValueKey('reader-layout-paged'),
        icon: Icons.auto_stories_outlined,
        label: l10n.readerLayoutPagedShort,
        dimmed: false,
      ),
      (
        layout: ReaderLayout.scroll,
        key: const ValueKey('reader-layout-scroll'),
        icon: Icons.view_day_outlined,
        label: l10n.readerLayoutScrollShort,
        dimmed: false,
      ),
      (
        layout: ReaderLayout.spread,
        key: const ValueKey('reader-layout-spread'),
        icon: Icons.menu_book_outlined,
        label: l10n.readerLayoutSpreadShort,
        dimmed: !spreadSupported,
      ),
    ];

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: MeowoSurface.floatingTileColor(scheme),
        borderRadius: BorderRadius.circular(MeowoRadius.md),
      ),
      child: Row(
        children: [
          for (final item in items)
            Expanded(
              child: Semantics(
                button: true,
                selected: current == item.layout,
                label: item.label,
                child: Material(
                  key: item.key,
                  color: current == item.layout
                      ? scheme.primaryContainer
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(MeowoRadius.md - 2),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () {
                      unawaited(HapticFeedback.selectionClick());
                      onSelect(item.layout);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 7,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            item.icon,
                            size: 15,
                            color: (current == item.layout
                                    ? scheme.onPrimaryContainer
                                    : scheme.onSurfaceVariant)
                                .withValues(alpha: item.dimmed ? 0.55 : 1.0),
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: ExcludeSemantics(
                              child: Text(
                                item.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: MeowoType.captionStyle(
                                  (current == item.layout
                                          ? scheme.onPrimaryContainer
                                          : scheme.onSurface)
                                      .withValues(
                                        alpha: item.dimmed ? 0.55 : 1.0,
                                      ),
                                  weight: current == item.layout
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
