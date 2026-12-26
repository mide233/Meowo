part of 'meowo_app.dart';

class _TabsBar extends StatefulWidget {
  const _TabsBar({
    super.key,
    required this.workspace,
    this.inline = false,
    this.showLibraryTab = true,
    this.showSplitActions = true,
    this.showSaveIndicator = true,
    this.includeTopSafeArea = true,
    this.forceSplitChrome = false,
    this.tabsStripKey,
    this.tabsVisibility,
    this.scrollOffsetNotifier,
    required this.onShowLibrary,
    required this.onActivate,
    required this.onClose,
    required this.onToggleSplit,
    required this.onSwapSplit,
    this.onResetSplit,
    this.onPickSplitDocument,
  });

  final WorkspaceController workspace;
  final bool inline;
  final bool showLibraryTab;
  final bool showSplitActions;
  final bool showSaveIndicator;
  final bool includeTopSafeArea;
  final bool forceSplitChrome;
  final GlobalKey? tabsStripKey;
  final Animation<double>? tabsVisibility;
  final ValueNotifier<double>? scrollOffsetNotifier;
  final VoidCallback onShowLibrary;
  final ValueChanged<EditorController> onActivate;
  final ValueChanged<EditorController> onClose;
  final VoidCallback onToggleSplit;
  final VoidCallback onSwapSplit;
  final VoidCallback? onResetSplit;
  final VoidCallback? onPickSplitDocument;

  @override
  State<_TabsBar> createState() => _TabsBarState();
}

typedef _TabSnapshot = ({String id, String title, DocumentKind kind});

class _ClosingTabSlot {
  _ClosingTabSlot({
    required this.snapshot,
    required this.insertAfterId,
    required this.token,
  });
  final _TabSnapshot snapshot;
  final String? insertAfterId;
  final int token;
}

class _TabsBarState extends State<_TabsBar> {
  final GlobalKey _activeTabKey = GlobalKey();
  EditorController? _lastActive;
  int _lastCount = -1;
  List<_TabSnapshot> _prevSnapshots = const [];
  final Set<String> _knownTabIds = {};
  bool _initializedTabs = false;
  final List<_ClosingTabSlot> _closingSlots = [];
  int _closingSeq = 0;
  late final ScrollController _scrollCtrl;

  @override
  void initState() {
    super.initState();
    _scrollCtrl = ScrollController(
      initialScrollOffset: widget.scrollOffsetNotifier?.value ?? 0.0,
    )..addListener(_onScrollChanged);
    _syncTabsFromWorkspace(initial: true);
    widget.workspace.shellListenable.addListener(_onWorkspaceChanged);
  }

  void _onScrollChanged() {
    final notifier = widget.scrollOffsetNotifier;
    if (notifier == null || !_scrollCtrl.hasClients) return;
    final off = _scrollCtrl.offset;
    if ((notifier.value - off).abs() > 0.5) {
      notifier.value = off;
    }
  }

  @override
  void didUpdateWidget(covariant _TabsBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspace != widget.workspace) {
      oldWidget.workspace.shellListenable.removeListener(_onWorkspaceChanged);
      widget.workspace.shellListenable.addListener(_onWorkspaceChanged);
      _closingSlots.clear();
      _knownTabIds.clear();
      _initializedTabs = false;
      _syncTabsFromWorkspace(initial: true);
    } else {
      _syncTabsFromWorkspace(initial: false);
    }
  }

  @override
  void dispose() {
    _scrollCtrl.removeListener(_onScrollChanged);
    _scrollCtrl.dispose();
    widget.workspace.shellListenable.removeListener(_onWorkspaceChanged);
    super.dispose();
  }

  void _onWorkspaceChanged() {
    if (!mounted) return;
    setState(() {
      _syncTabsFromWorkspace(initial: false);
    });
  }

  void _syncTabsFromWorkspace({required bool initial}) {
    final tabs = widget.workspace.tabs;
    final currentIds = {for (final t in tabs) t.documentId};
    if (initial || !_initializedTabs) {
      _initializedTabs = true;
      _knownTabIds
        ..clear()
        ..addAll(currentIds);
      _prevSnapshots = [
        for (final t in tabs)
          (id: t.documentId, title: t.meta.title, kind: t.kind),
      ];
      _lastActive = widget.workspace.activeTab;
      _lastCount = tabs.length;
      return;
    }
    final reduced = mounted && MeowoMotion.reduce(context);
    if (reduced) {
      _closingSlots.clear();
    } else if (_prevSnapshots.isNotEmpty) {
      for (var i = 0; i < _prevSnapshots.length; i++) {
        final prev = _prevSnapshots[i];
        if (!currentIds.contains(prev.id)) {
          String? anchorId;
          for (var j = i - 1; j >= 0; j--) {
            if (currentIds.contains(_prevSnapshots[j].id)) {
              anchorId = _prevSnapshots[j].id;
              break;
            }
          }
          _closingSlots.add(
            _ClosingTabSlot(
              snapshot: prev,
              insertAfterId: anchorId,
              token: ++_closingSeq,
            ),
          );
        }
      }
    }
    _closingSlots.removeWhere((slot) => currentIds.contains(slot.snapshot.id));
    _prevSnapshots = [
      for (final t in tabs)
        (id: t.documentId, title: t.meta.title, kind: t.kind),
    ];
    if (_lastActive != widget.workspace.activeTab || _lastCount != tabs.length) {
      _lastActive = widget.workspace.activeTab;
      _lastCount = tabs.length;
      _scheduleEnsureActiveVisible();
    }
  }

  void _scheduleEnsureActiveVisible() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _activeTabKey.currentContext;
      if (target == null) return;
      final reduced = MeowoMotion.reduce(context);
      unawaited(
        Scrollable.ensureVisible(
          target,
          alignment: 0.5,
          duration: reduced ? Duration.zero : const Duration(milliseconds: 160),
          curve: MeowoMotion.standard,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final workspace = widget.workspace;
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final narrow = MediaQuery.sizeOf(context).width < 640;
    final importing = workspace.importing;
    final reduced = MeowoMotion.reduce(context);
    final tabHeight =
        (MediaQuery.textScalerOf(context).scale(MeowoType.label) * 1.35 + 16.0)
            .clamp(MeowoControl.tabHeight, MeowoControl.topBarHeight - 6.0);
    final homeSelected = workspace.activeTab == null && !widget.forceSplitChrome;
    final showSplitAsActive =
        workspace.isSplitScreen || widget.forceSplitChrome;
    final hasSplitActionsHost =
        workspace.activeTab != null || widget.forceSplitChrome;
    final row = Row(
      children: [
        if (!widget.inline && widget.showLibraryTab) ...[
          Tooltip(
            message: l10n.libraryTab,
            excludeFromSemantics: true,
            child: Semantics(
              button: true,
              enabled: !importing && !widget.forceSplitChrome,
              selected: homeSelected,
              label: l10n.libraryTab,
              child: MeowoPressScale(
                enabled: !importing && !widget.forceSplitChrome,
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: importing || widget.forceSplitChrome
                        ? null
                        : widget.onShowLibrary,
                    child: AnimatedContainer(
                      duration: reduced ? Duration.zero : MeowoMotion.exitFast,
                      curve: MeowoMotion.standard,
                      constraints: BoxConstraints(
                        minWidth: 44,
                        minHeight: tabHeight,
                        maxHeight: tabHeight,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: homeSelected
                            ? scheme.primaryContainer
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.auto_stories_outlined,
                        size: MeowoIconSize.sm,
                        color: homeSelected
                            ? scheme.onPrimaryContainer
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          const SizedBox(height: 22, child: VerticalDivider(width: 1)),
          const SizedBox(width: 4),
        ],
        Expanded(
          child: KeyedSubtree(
            key: widget.tabsStripKey,
            child: Builder(
              builder: (context) {
                final strip = LayoutBuilder(
                  builder: (context, constraints) {
                    // On narrow/portrait viewports (including 200% font scale),
                    // fit up to 2 tabs without clipping the trailing close button.
                    final count = workspace.tabs.length;
                    final double tabMaxWidth;
                    if (narrow &&
                        count > 0 &&
                        count <= 2 &&
                        constraints.maxWidth.isFinite) {
                      tabMaxWidth = (constraints.maxWidth / count).clamp(
                        112.0,
                        220.0,
                      );
                    } else {
                      tabMaxWidth = narrow
                          ? 168.0
                          : (count == 1 ? 280.0 : 220.0);
                    }
                    final children = <Widget>[];
                    void appendClosingAfter(String? anchorId) {
                      if (reduced) return;
                      for (final slot in _closingSlots) {
                        if (slot.insertAfterId == anchorId) {
                          children.add(
                            _ClosingTabPhantom(
                              key: ValueKey('closing-tab-${slot.token}'),
                              snapshot: slot.snapshot,
                              maxWidth: tabMaxWidth,
                              height: tabHeight,
                              onDone: () {
                                if (!mounted) return;
                                setState(() {
                                  _closingSlots.removeWhere(
                                    (s) => s.token == slot.token,
                                  );
                                });
                              },
                            ),
                          );
                        }
                      }
                    }

                    appendClosingAfter(null);
                    for (final tab in workspace.tabs) {
                      final isNewlyAdded = !_knownTabIds.contains(tab.documentId);
                      if (isNewlyAdded) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          _knownTabIds.add(tab.documentId);
                        });
                      }
                      children.add(
                        _TabEntrance(
                          key: ValueKey('tab-slot-${tab.documentId}'),
                          animateIn: isNewlyAdded && !reduced,
                          child: Padding(
                            padding: const EdgeInsetsDirectional.only(end: 4),
                            child: _buildTab(
                              context,
                              tab,
                              scheme,
                              active: tab == workspace.activeTab,
                              secondary: tab == workspace.secondaryTab,
                              importing: importing,
                              l10n: l10n,
                              maxWidth: tabMaxWidth,
                              height: tabHeight,
                            ),
                          ),
                        ),
                      );
                      appendClosingAfter(tab.documentId);
                    }
                    return SingleChildScrollView(
                      controller: _scrollCtrl,
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(children: children),
                    );
                  },
                );
                final vis = widget.tabsVisibility;
                return vis != null
                    ? FadeTransition(opacity: vis, child: strip)
                    : strip;
              },
            ),
          ),
        ),
        if (widget.inline &&
            widget.showSaveIndicator &&
            workspace.activeTab != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 4),
            child: EditorSaveIndicator(
              controller: workspace.activeTab!,
              compact: MediaQuery.sizeOf(context).width < 920,
            ),
          ),
        if (widget.showSplitActions &&
            MediaQuery.sizeOf(context).width >= 680 &&
            hasSplitActionsHost &&
            (!workspace.readOnly ||
                workspace.tabs.length >= 2 ||
                widget.forceSplitChrome)) ...[
          const SizedBox(height: 20, child: VerticalDivider(width: 1)),
          MeowoReveal(
            visible: showSplitAsActive,
            axis: Axis.horizontal,
            slideOffset: const Offset(0.15, 0),
            alignment: AlignmentDirectional.centerEnd,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  key: const ValueKey('tabs-split-swap'),
                  tooltip: l10n.splitScreenSwap,
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: MeowoControl.toolbarIconConstraints,
                  iconSize: MeowoIconSize.md,
                  onPressed:
                      importing ||
                          workspace.secondaryTab == null ||
                          widget.forceSplitChrome
                      ? null
                      : widget.onSwapSplit,
                  icon: const Icon(Icons.swap_horiz),
                ),
                MeowoAnchoredMenuButton<String>(
                  key: const ValueKey('tabs-split-menu'),
                  tooltip: l10n.more,
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  iconConstraints: MeowoControl.toolbarIconConstraints,
                  iconSize: MeowoIconSize.md,
                  icon: const Icon(Icons.tune_rounded),
                  onSelected: importing || widget.forceSplitChrome
                      ? null
                      : (action) {
                          switch (action) {
                            case 'pick':
                              widget.onPickSplitDocument?.call();
                            case 'swap':
                              widget.onSwapSplit();
                            case 'reset':
                              widget.onResetSplit?.call();
                            case 'close':
                              widget.onToggleSplit();
                          }
                        },
                  itemBuilder: (_) => [
                    if (widget.onPickSplitDocument != null)
                      PopupMenuItem(
                        value: 'pick',
                        child: MeowoMenuRow(
                          icon: Icons.folder_open_outlined,
                          label: l10n.open,
                        ),
                      ),
                    if (workspace.secondaryTab != null)
                      PopupMenuItem(
                        value: 'swap',
                        child: MeowoMenuRow(
                          icon: Icons.swap_horiz_rounded,
                          label: l10n.splitScreenSwap,
                        ),
                      ),
                    if (widget.onResetSplit != null)
                      const PopupMenuItem(
                        value: 'reset',
                        child: MeowoMenuRow(
                          icon: Icons.vertical_split_outlined,
                          label: '50 / 50',
                        ),
                      ),
                    const PopupMenuDivider(),
                    PopupMenuItem(
                      value: 'close',
                      child: MeowoMenuRow(
                        icon: Icons.close_rounded,
                        label: l10n.splitScreenClose,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            key: const ValueKey('tabs-split-toggle'),
            tooltip: showSplitAsActive
                ? l10n.splitScreenClose
                : l10n.splitScreenOpen,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: MeowoControl.toolbarIconConstraints,
            iconSize: MeowoIconSize.md,
            isSelected: showSplitAsActive,
            onPressed: importing || widget.forceSplitChrome
                ? null
                : widget.onToggleSplit,
            icon: MeowoIconSwap(
              child: Icon(
                showSplitAsActive
                    ? Icons.view_sidebar
                    : Icons.vertical_split_outlined,
                key: ValueKey(showSplitAsActive),
              ),
            ),
          ),
        ] else if (widget.inline && workspace.activeTab != null) ...[
          const SizedBox(height: 20, child: VerticalDivider(width: 1)),
        ],
      ],
    );
    if (widget.inline) {
      return row;
    }
    final wideLib = MediaQuery.sizeOf(context).width >= 900;
    return Material(
      color: scheme.surface,
      child: SafeArea(
        top: widget.includeTopSafeArea,
        bottom: false,
        child: Container(
          height: MeowoControl.topBarHeight,
          alignment: Alignment.center,
          padding: EdgeInsetsDirectional.symmetric(
            horizontal: widget.showLibraryTab ? 6 : (wideLib ? 24 : 14),
          ),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: MeowoSurface.dividerColor(scheme),
                width: 0.8,
              ),
            ),
          ),
          child: row,
        ),
      ),
    );
  }

  Widget _buildTab(
    BuildContext context,
    EditorController tab,
    ColorScheme scheme, {
    required bool active,
    required bool secondary,
    required bool importing,
    required AppLocalizations l10n,
    required double maxWidth,
    required double height,
  }) {
    final kindIcon = switch (tab.kind) {
      DocumentKind.book => Icons.menu_book_outlined,
      DocumentKind.infinite => Icons.open_with,
      DocumentKind.outline => Icons.account_tree_outlined,
      DocumentKind.paged => Icons.description_outlined,
    };
    final tabBorderSide = active
        ? BorderSide(
            color: MeowoSurface.dividerColor(scheme),
            width: 0.85,
          )
        : (secondary
              ? BorderSide(
                  color: scheme.secondary.withValues(alpha: 0.35),
                  width: 0.9,
                )
              : BorderSide.none);
    final tabRadius = BorderRadius.circular(12);
    return Material(
      key: active ? _activeTabKey : null,
      color: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: tabRadius),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        button: true,
        enabled: !importing,
        selected: active || secondary,
        label: tab.meta.title,
        child: InkWell(
          onTap: importing ? null : () => widget.onActivate(tab),
          child: AnimatedContainer(
            duration: MeowoMotion.reduce(context)
                ? Duration.zero
                : MeowoMotion.exitFast,
            curve: MeowoMotion.standard,
            constraints: BoxConstraints(
              maxWidth: maxWidth,
              minHeight: height,
              maxHeight: height,
            ),
            padding: const EdgeInsetsDirectional.only(start: 10, end: 3),
            decoration: BoxDecoration(
              color: active
                  ? MeowoSurface.cardColor(scheme)
                  : (secondary
                        ? scheme.secondaryContainer.withValues(alpha: 0.55)
                        : scheme.onSurface.withValues(alpha: 0.04)),
              borderRadius: tabRadius,
              border: tabBorderSide == BorderSide.none
                  ? null
                  : Border.fromBorderSide(tabBorderSide),
              boxShadow: active
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: scheme.brightness == Brightness.light
                              ? 0.045
                              : 0.20,
                        ),
                        blurRadius: 6,
                        offset: const Offset(0, 1),
                      ),
                    ]
                  : const [],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  kindIcon,
                  size: MeowoIconSize.xs,
                  color: active ? scheme.primary : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: ExcludeSemantics(
                    child: Text(
                      tab.meta.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeowoType.labelStyle(
                        active ? scheme.onSurface : scheme.onSurfaceVariant,
                        weight: active ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: l10n.closeTab,
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  iconSize: MeowoIconSize.xs,
                  onPressed: importing ? null : () => widget.onClose(tab),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TabEntrance extends StatefulWidget {
  const _TabEntrance({
    super.key,
    required this.animateIn,
    required this.child,
  });

  final bool animateIn;
  final Widget child;

  @override
  State<_TabEntrance> createState() => _TabEntranceState();
}

class _TabEntranceState extends State<_TabEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _curved;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.animateIn ? MeowoMotion.enterFast : Duration.zero,
      value: widget.animateIn ? 0.0 : 1.0,
    );
    _curved = CurvedAnimation(
      parent: _controller,
      curve: MeowoMotion.standard,
    );
    if (widget.animateIn) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.animateIn && _controller.isCompleted) return widget.child;
    return SizeTransition(
      sizeFactor: _curved,
      axis: Axis.horizontal,
      alignment: AlignmentDirectional.centerStart,
      child: FadeTransition(opacity: _curved, child: widget.child),
    );
  }
}

class _ClosingTabPhantom extends StatefulWidget {
  const _ClosingTabPhantom({
    super.key,
    required this.snapshot,
    required this.maxWidth,
    required this.height,
    required this.onDone,
  });

  final _TabSnapshot snapshot;
  final double maxWidth;
  final double height;
  final VoidCallback onDone;

  @override
  State<_ClosingTabPhantom> createState() => _ClosingTabPhantomState();
}

class _ClosingTabPhantomState extends State<_ClosingTabPhantom>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _curved;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: MeowoMotion.exitFast,
      value: 1.0,
    )..addStatusListener((status) {
        if (status == AnimationStatus.dismissed) {
          widget.onDone();
        }
      });
    _curved = CurvedAnimation(
      parent: _controller,
      curve: MeowoMotion.standard,
      reverseCurve: MeowoMotion.exit,
    );
    _controller.reverse();
  }

  @override
  void dispose() {
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final kindIcon = switch (widget.snapshot.kind) {
      DocumentKind.book => Icons.menu_book_outlined,
      DocumentKind.infinite => Icons.open_with,
      DocumentKind.outline => Icons.account_tree_outlined,
      DocumentKind.paged => Icons.description_outlined,
    };
    return IgnorePointer(
      child: ExcludeSemantics(
        child: SizeTransition(
          sizeFactor: _curved,
          axis: Axis.horizontal,
          alignment: AlignmentDirectional.centerStart,
          child: FadeTransition(
            opacity: _curved,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: 4),
              child: Container(
                constraints: BoxConstraints(
                  maxWidth: widget.maxWidth,
                  minHeight: widget.height,
                  maxHeight: widget.height,
                ),
                padding: const EdgeInsetsDirectional.only(
                  start: 10,
                  end: 12,
                ),
                decoration: BoxDecoration(
                  color: MeowoSurface.cardColor(scheme),
                  borderRadius: BorderRadius.circular(12),
                  border: MeowoSurface.hairlineBorder(context),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      kindIcon,
                      size: 15,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        widget.snapshot.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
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
    );
  }
}

class _LeadingStripClipper extends CustomClipper<Rect> {
  const _LeadingStripClipper(this.fraction);
  final double fraction;

  @override
  Rect getClip(Size size) => Rect.fromLTWH(
    0,
    0,
    (size.width * fraction + 2.0).clamp(0.0, size.width),
    size.height,
  );

  @override
  bool shouldReclip(covariant _LeadingStripClipper oldClipper) =>
      (oldClipper.fraction - fraction).abs() > 0.001;
}

