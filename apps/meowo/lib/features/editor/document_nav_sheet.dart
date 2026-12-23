import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../ui/controls.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import 'backlinks_sheet.dart';
import 'editor_controller.dart';
import 'editor_panels.dart';
import 'reader_sheets.dart';

enum DocumentNavTab { pages, outline, bookmarks, annotations, links }

/// Harmonious left-docked navigation inspector combining Pages (页面) and
/// Outline (目录). Matches the tonal surface language of [LayersPanel] and keeps
/// both tab trees mounted via [IndexedStack] so switching tabs preserves scroll
/// offset, search queries, and cached thumbnails without jarring reloads.
class DocumentNavPanel extends StatelessWidget {
  const DocumentNavPanel({
    super.key,
    required this.controller,
    required this.tab,
    required this.onTabChanged,
    required this.onClose,
    this.onSelectPage,
    this.onOpenMemo,
    this.onOpenDocument,
    this.onSynthesizeMindmap,
    this.docked = false,
    this.active = true,
  });

  final EditorController controller;
  final DocumentNavTab tab;
  final ValueChanged<DocumentNavTab> onTabChanged;
  final VoidCallback onClose;
  final ValueChanged<int>? onSelectPage;
  final ValueChanged<String>? onOpenMemo;
  final ValueChanged<String>? onOpenDocument;
  final SynthesizeMindmapCallback? onSynthesizeMindmap;
  final bool docked;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final isBook = controller.meta.isBook;
    final isInfinite = controller.meta.isInfinite;
    final pagesLabel = isInfinite
        ? l10n.infiniteSheetsTitle
        : l10n.pagePickerTitle;
    final effectiveTab = isBook
        ? tab
        : isInfinite
        ? (tab == DocumentNavTab.links
            ? DocumentNavTab.links
            : DocumentNavTab.pages)
        : (tab == DocumentNavTab.annotations || tab == DocumentNavTab.links
            ? tab
            : DocumentNavTab.pages);

    final bookTabIndex = switch (effectiveTab) {
      DocumentNavTab.pages => 0,
      DocumentNavTab.outline => 1,
      DocumentNavTab.bookmarks => 2,
      DocumentNavTab.annotations => 3,
      DocumentNavTab.links => 4,
    };

    final infiniteTabIndex = effectiveTab == DocumentNavTab.links ? 1 : 0;

    final noteTabIndex = switch (effectiveTab) {
      DocumentNavTab.pages => 0,
      DocumentNavTab.annotations => 1,
      DocumentNavTab.links => 2,
      _ => 0,
    };

    final (activeTitle, activeIcon) = switch (effectiveTab) {
      DocumentNavTab.pages => (pagesLabel, Icons.grid_view_outlined),
      DocumentNavTab.outline => (l10n.readerOutline, Icons.toc),
      DocumentNavTab.bookmarks => (
        l10n.readerBookmarks,
        Icons.bookmarks_outlined,
      ),
      DocumentNavTab.annotations => (
        l10n.navTabAnnotations,
        Icons.draw_outlined,
      ),
      DocumentNavTab.links => (
        l10n.backlinksTitle,
        Icons.hub_outlined,
      ),
    };

    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final shortViewport = MediaQuery.sizeOf(context).height < 520;
    final segmentHeight = shortViewport ? 32.0 : MeowoControl.compactHeight;
    final content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: shortViewport
                  ? 38.0
                  : MeowoControl.inspectorHeaderHeight,
            ),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(14, 0, 6, 0),
              child: Row(
                children: [
                  MeowoIconSwap(
                    child: Icon(
                      activeIcon,
                      key: ValueKey(effectiveTab),
                      size: MeowoIconSize.md,
                      color: scheme.primary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: MeowoMotion.reduce(context)
                          ? Duration.zero
                          : MeowoMotion.enterFast,
                      layoutBuilder: (currentChild, previousChildren) => Stack(
                        alignment: AlignmentDirectional.centerStart,
                        children: [...previousChildren, ?currentChild],
                      ),
                      child: Text(
                        activeTitle,
                        key: ValueKey(effectiveTab),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('page-picker-close'),
                    tooltip: l10n.close,
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: MeowoControl.toolbarIconConstraints,
                    onPressed: onClose,
                    icon: const Icon(Icons.close, size: MeowoIconSize.md),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(12, 0, 12, shortViewport ? 6 : 8),
            child: isBook
                ? MeowoSegmentedControl<DocumentNavTab>(
                    value: effectiveTab,
                    onChanged: onTabChanged,
                    height: segmentHeight,
                    segments: [
                      MeowoSegment(
                        key: const ValueKey('nav-tab-pages'),
                        value: DocumentNavTab.pages,
                        icon: Icons.grid_view_outlined,
                        label: l10n.pagePickerTitle,
                        iconOnly: true,
                      ),
                      MeowoSegment(
                        key: const ValueKey('nav-tab-outline'),
                        value: DocumentNavTab.outline,
                        icon: Icons.toc,
                        label: l10n.readerOutline,
                        iconOnly: true,
                      ),
                      MeowoSegment(
                        key: const ValueKey('nav-tab-bookmarks'),
                        value: DocumentNavTab.bookmarks,
                        icon: Icons.bookmarks_outlined,
                        label: l10n.readerBookmarks,
                        iconOnly: true,
                      ),
                      MeowoSegment(
                        key: const ValueKey('nav-tab-annotations'),
                        value: DocumentNavTab.annotations,
                        icon: Icons.draw_outlined,
                        label: l10n.navTabAnnotations,
                        iconOnly: true,
                      ),
                      MeowoSegment(
                        key: const ValueKey('nav-tab-links'),
                        value: DocumentNavTab.links,
                        icon: Icons.hub_outlined,
                        label: l10n.navTabLinks,
                        iconOnly: true,
                      ),
                    ],
                  )
                : isInfinite
                ? MeowoSegmentedControl<DocumentNavTab>(
                    value: effectiveTab,
                    onChanged: onTabChanged,
                    height: segmentHeight,
                    segments: [
                      MeowoSegment(
                        key: const ValueKey('nav-tab-pages'),
                        value: DocumentNavTab.pages,
                        icon: Icons.grid_view_outlined,
                        label: pagesLabel,
                        iconOnly: true,
                      ),
                      MeowoSegment(
                        key: const ValueKey('nav-tab-links'),
                        value: DocumentNavTab.links,
                        icon: Icons.hub_outlined,
                        label: l10n.navTabLinks,
                        iconOnly: true,
                      ),
                    ],
                  )
                : MeowoSegmentedControl<DocumentNavTab>(
                    value: effectiveTab,
                    onChanged: onTabChanged,
                    height: segmentHeight,
                    segments: [
                      MeowoSegment(
                        key: const ValueKey('nav-tab-pages'),
                        value: DocumentNavTab.pages,
                        icon: Icons.grid_view_outlined,
                        label: pagesLabel,
                        iconOnly: true,
                      ),
                      MeowoSegment(
                        key: const ValueKey('nav-tab-annotations'),
                        value: DocumentNavTab.annotations,
                        icon: Icons.draw_outlined,
                        label: l10n.navTabAnnotations,
                        iconOnly: true,
                      ),
                      MeowoSegment(
                        key: const ValueKey('nav-tab-links'),
                        value: DocumentNavTab.links,
                        icon: Icons.hub_outlined,
                        label: l10n.navTabLinks,
                        iconOnly: true,
                      ),
                    ],
                  ),
          ),
          Divider(
            height: 1,
            color: MeowoSurface.dividerColor(scheme),
          ),
          Expanded(
            child: isBook
                ? _AnimatedNavTabBody(
                    index: bookTabIndex,
                    children: [
                      KeyedSubtree(
                        key: const ValueKey('page-picker-sheet'),
                        child: PagePickerSheet(
                          key: const ValueKey('nav-body-pages'),
                          controller: controller,
                          embedded: true,
                          active: active && effectiveTab == DocumentNavTab.pages,
                          onSelectPage: docked ? onSelectPage : null,
                          keepOpenOnInsert: docked,
                        ),
                      ),
                      KeyedSubtree(
                        key: const ValueKey('outline-sheet'),
                        child: OutlineSheet(
                          key: const ValueKey('nav-body-outline'),
                          controller: controller,
                          embedded: true,
                          keepOpenOnNavigate: docked,
                          onSynthesizeMindmap: onSynthesizeMindmap,
                        ),
                      ),
                      KeyedSubtree(
                        key: const ValueKey('bookmarks-nav-tab'),
                        child: BookmarksSheet(
                          key: const ValueKey('nav-body-bookmarks'),
                          controller: controller,
                          embedded: true,
                          onSelectPage: docked ? onSelectPage : null,
                          keepOpenOnNavigate: docked,
                        ),
                      ),
                      KeyedSubtree(
                        key: const ValueKey('annotations-nav-tab'),
                        child: AnnotationsIndexSheet(
                          key: const ValueKey('nav-body-annotations'),
                          controller: controller,
                          embedded: true,
                          onSelectPage: docked ? onSelectPage : null,
                          keepOpenOnNavigate: docked,
                          onSynthesizeMindmap: onSynthesizeMindmap,
                        ),
                      ),
                      KeyedSubtree(
                        key: const ValueKey('links-nav-tab'),
                        child: BacklinksInspectorTab(
                          key: const ValueKey('nav-body-links'),
                          controller: controller,
                          onSelectPage: docked ? onSelectPage : null,
                          onOpenMemo: onOpenMemo,
                          onOpenDocument: onOpenDocument,
                          keepOpenOnNavigate: docked,
                        ),
                      ),
                    ],
                  )
                : isInfinite
                ? _AnimatedNavTabBody(
                    index: infiniteTabIndex,
                    children: [
                      KeyedSubtree(
                        key: const ValueKey('page-picker-sheet'),
                        child: PagePickerSheet(
                          key: const ValueKey('nav-body-pages'),
                          controller: controller,
                          embedded: true,
                          active: active && effectiveTab == DocumentNavTab.pages,
                          onSelectPage: docked ? onSelectPage : null,
                          keepOpenOnInsert: docked,
                        ),
                      ),
                      KeyedSubtree(
                        key: const ValueKey('links-nav-tab'),
                        child: BacklinksInspectorTab(
                          key: const ValueKey('nav-body-links'),
                          controller: controller,
                          onSelectPage: docked ? onSelectPage : null,
                          onOpenMemo: onOpenMemo,
                          onOpenDocument: onOpenDocument,
                          keepOpenOnNavigate: docked,
                        ),
                      ),
                    ],
                  )
                : _AnimatedNavTabBody(
                    index: noteTabIndex,
                    children: [
                      KeyedSubtree(
                        key: const ValueKey('page-picker-sheet'),
                        child: PagePickerSheet(
                          key: const ValueKey('nav-body-pages'),
                          controller: controller,
                          embedded: true,
                          active: active && effectiveTab == DocumentNavTab.pages,
                          onSelectPage: docked ? onSelectPage : null,
                          keepOpenOnInsert: docked,
                        ),
                      ),
                      KeyedSubtree(
                        key: const ValueKey('annotations-nav-tab'),
                        child: AnnotationsIndexSheet(
                          key: const ValueKey('nav-body-annotations'),
                          controller: controller,
                          embedded: true,
                          onSelectPage: docked ? onSelectPage : null,
                          keepOpenOnNavigate: docked,
                        ),
                      ),
                      KeyedSubtree(
                        key: const ValueKey('links-nav-tab'),
                        child: BacklinksInspectorTab(
                          key: const ValueKey('nav-body-links'),
                          controller: controller,
                          onSelectPage: docked ? onSelectPage : null,
                          onOpenMemo: onOpenMemo,
                          onOpenDocument: onOpenDocument,
                          keepOpenOnNavigate: docked,
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      );
    return Material(
      color: docked
          ? MeowoSurface.chromeColor(scheme)
          : MeowoSurface.floatingColor(scheme),
      surfaceTintColor: Colors.transparent,
      child: docked
          ? SafeArea(
              top: false,
              left: !isRtl,
              right: isRtl,
              child: content,
            )
          : content,
    );
  }
}

/// Modal side-over presentation used on narrow phone screens where a persistent
/// docked sidebar would leave too little room for the document. Uses asymmetric
/// enter/exit durations and RTL-aware slide direction.
Future<int?> showDocumentNavigationSideSheet(
  BuildContext context, {
  required EditorController controller,
  DocumentNavTab initialTab = DocumentNavTab.pages,
  ValueChanged<DocumentNavTab>? onTabChanged,
  ValueChanged<String>? onOpenMemo,
  ValueChanged<String>? onOpenDocument,
  SynthesizeMindmapCallback? onSynthesizeMindmap,
}) {
  final reduced = MeowoMotion.reduce(context);
  final effectiveTab = controller.meta.isBook
      ? initialTab
      : controller.meta.isInfinite
      ? (initialTab == DocumentNavTab.links
            ? DocumentNavTab.links
            : DocumentNavTab.pages)
      : (initialTab == DocumentNavTab.annotations ||
            initialTab == DocumentNavTab.links
            ? initialTab
            : DocumentNavTab.pages);
  return Navigator.of(context, rootNavigator: true).push<int>(
    PageRouteBuilder<int>(
      opaque: false,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black.withValues(alpha: 0.34),
      transitionDuration: reduced
          ? MeowoMotion.exitFast
          : MeowoMotion.enterMedium,
      reverseTransitionDuration: MeowoMotion.exitFast,
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return _ModalDocumentNavSheet(
          controller: controller,
          initialTab: effectiveTab,
          onTabChanged: onTabChanged,
          onOpenMemo: onOpenMemo,
          onOpenDocument: onOpenDocument,
          onSynthesizeMindmap: onSynthesizeMindmap,
        );
      },
      transitionsBuilder: (dialogContext, animation, secondaryAnimation, child) {
        final isReversing = animation.status == AnimationStatus.reverse;
        final guarded = IgnorePointer(ignoring: isReversing, child: child);
        if (reduced) {
          return FadeTransition(opacity: animation, child: guarded);
        }
        final isRtl = Directionality.of(dialogContext) == TextDirection.rtl;
        final curved = animation.drive(
          CurveTween(
            curve: isReversing ? MeowoMotion.exit : MeowoMotion.standard,
          ),
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: Offset(isRtl ? 1.0 : -1.0, 0.0),
            end: Offset.zero,
          ).animate(curved),
          child: guarded,
        );
      },
    ),
  );
}

class _ModalDocumentNavSheet extends StatefulWidget {
  const _ModalDocumentNavSheet({
    required this.controller,
    required this.initialTab,
    this.onTabChanged,
    this.onOpenMemo,
    this.onOpenDocument,
    this.onSynthesizeMindmap,
  });

  final EditorController controller;
  final DocumentNavTab initialTab;
  final ValueChanged<DocumentNavTab>? onTabChanged;
  final ValueChanged<String>? onOpenMemo;
  final ValueChanged<String>? onOpenDocument;
  final SynthesizeMindmapCallback? onSynthesizeMindmap;

  @override
  State<_ModalDocumentNavSheet> createState() => _ModalDocumentNavSheetState();
}

class _ModalDocumentNavSheetState extends State<_ModalDocumentNavSheet> {
  late DocumentNavTab _tab = widget.initialTab;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final media = MediaQuery.of(context);
    final screenWidth = media.size.width;
    final panelWidth = math.min(380.0, screenWidth * 0.90);

    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Material(
        color: MeowoSurface.floatingColor(scheme),
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shadowColor: scheme.shadow.withValues(alpha: 0.22),
        clipBehavior: Clip.antiAlias,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadiusDirectional.horizontal(
            end: Radius.circular(26),
          ),
        ),
        child: SizedBox(
          width: panelWidth,
          height: double.infinity,
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
              child: DocumentNavPanel(
                controller: widget.controller,
                tab: _tab,
                onOpenMemo: widget.onOpenMemo,
                onOpenDocument: widget.onOpenDocument,
                onSynthesizeMindmap: widget.onSynthesizeMindmap,
                onTabChanged: (next) {
                  if (next != _tab) {
                    setState(() => _tab = next);
                    widget.onTabChanged?.call(next);
                  }
                },
                onClose: () {
                  if (ModalRoute.of(context)?.isCurrent ?? false) {
                    Navigator.of(context).pop();
                  }
                },
                docked: false,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Keeps both Pages and Outline subtrees persistently mounted (offstage when
/// settled inactive) so scroll offsets, cached thumbnails, and filter queries
/// survive tab swaps, while animating directional horizontal slide + fade on
/// GPU compositor layers whenever the active tab changes.
class _AnimatedNavTabBody extends StatefulWidget {
  const _AnimatedNavTabBody({
    required this.index,
    required this.children,
  });

  final int index;
  final List<Widget> children;

  @override
  State<_AnimatedNavTabBody> createState() => _AnimatedNavTabBodyState();
}

class _AnimatedNavTabBodyState extends State<_AnimatedNavTabBody>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 210),
    value: 1.0,
  )..addStatusListener(_onStatus);
  late final CurvedAnimation _slideCurve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );
  late final CurvedAnimation _inFadeCurve = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.12, 1.0, curve: Curves.easeOut),
  );
  late final CurvedAnimation _outFadeCurve = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.0, 0.55, curve: Curves.easeIn),
  );

  late int _currentIndex = widget.index;
  int? _outgoingIndex;
  double _direction = 1.0;

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _outgoingIndex != null) {
      if (mounted) {
        setState(() => _outgoingIndex = null);
      }
    }
  }

  @override
  void didUpdateWidget(covariant _AnimatedNavTabBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index != _currentIndex) {
      final prev = _currentIndex;
      _direction = widget.index > prev ? 1.0 : -1.0;
      _currentIndex = widget.index;
      if (MeowoMotion.reduce(context)) {
        _outgoingIndex = null;
        _controller.value = 1.0;
      } else {
        _outgoingIndex = prev;
        _controller.forward(from: 0.0);
      }
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_onStatus);
    _outFadeCurve.dispose();
    _inFadeCurve.dispose();
    _slideCurve.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final dir = _direction * (isRtl ? -1.0 : 1.0);
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          for (var i = 0; i < widget.children.length; i++)
            _buildPane(
              index: i,
              child: widget.children[i],
              dir: dir,
            ),
        ],
      ),
    );
  }

  Widget _buildPane({
    required int index,
    required Widget child,
    required double dir,
  }) {
    final isCurrent = index == _currentIndex;
    final isOutgoing = index == _outgoingIndex;
    final visible = isCurrent || isOutgoing;

    // Keep the exact same widget tree topology across idle & animating states
    // so PagePickerSheet / OutlineSheet NEVER remount and thumbnails NEVER
    // flicker on tab switch, while excluding focus/semantics on inactive tabs.
    final Animation<double> opacity;
    final Animation<Offset> position;
    if (isCurrent && _outgoingIndex != null) {
      opacity = _inFadeCurve;
      position = Tween<Offset>(
        begin: Offset(0.14 * dir, 0),
        end: Offset.zero,
      ).animate(_slideCurve);
    } else if (isOutgoing) {
      opacity = Tween<double>(begin: 1.0, end: 0.0).animate(_outFadeCurve);
      position = Tween<Offset>(
        begin: Offset.zero,
        end: Offset(-0.10 * dir, 0),
      ).animate(_slideCurve);
    } else {
      opacity = kAlwaysCompleteAnimation;
      position = const AlwaysStoppedAnimation<Offset>(Offset.zero);
    }

    return TickerMode(
      enabled: visible,
      child: ExcludeFocus(
        excluding: !isCurrent,
        child: ExcludeSemantics(
          excluding: !isCurrent,
          child: Offstage(
            offstage: !visible,
            child: IgnorePointer(
              ignoring: !isCurrent,
              child: FadeTransition(
                opacity: opacity,
                child: SlideTransition(
                  position: position,
                  child: RepaintBoundary(child: child),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
