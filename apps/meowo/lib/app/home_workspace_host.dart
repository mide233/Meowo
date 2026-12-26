part of 'meowo_app.dart';

/// Hosts the three primary top-level home destinations (Library, To Do, Memos)
/// with lazy mounting + persistent state so switching tabs never drops scroll
/// positions or decoded cover/memo thumbnails.
class _HomeWorkspaceHost extends StatefulWidget {
  const _HomeWorkspaceHost({
    super.key,
    required this.workspace,
    this.topTabsBar,
    required this.wide,
    required this.keyboardOpen,
    this.onBackTargetChanged,
  });

  final WorkspaceController workspace;
  final Widget? topTabsBar;
  final bool wide;
  final bool keyboardOpen;
  final VoidCallback? onBackTargetChanged;

  @override
  State<_HomeWorkspaceHost> createState() => _HomeWorkspaceHostState();
}

class _HomeWorkspaceHostState extends State<_HomeWorkspaceHost>
    with TickerProviderStateMixin {
  final GlobalKey<LibraryScreenState> _libraryKey =
      GlobalKey<LibraryScreenState>();
  final GlobalKey<TodoScreenState> _todoKey = GlobalKey<TodoScreenState>();
  final GlobalKey<MemoScreenState> _memoKey = GlobalKey<MemoScreenState>();
  bool _visitedTodo = false;
  bool _visitedMemo = false;
  bool _globalSearchScope = false;
  bool _librarySelecting = false;
  ChangeNotifier? _listenedTodo;
  ChangeNotifier? _listenedMemo;

  bool get hasBackTarget {
    if (_globalSearchScope) return true;
    return switch (widget.workspace.homeSection) {
      HomeSection.library => _librarySelecting,
      HomeSection.todo => true,
      HomeSection.memo => true,
    };
  }

  void _notifyBackTarget() => widget.onBackTargetChanged?.call();

  bool handleBack() {
    if (_globalSearchScope) {
      _exitGlobalSearch();
      return true;
    }
    return switch (widget.workspace.homeSection) {
      HomeSection.library => _libraryKey.currentState?.handleBack() ?? false,
      HomeSection.todo => _todoKey.currentState?.handleBack() ?? false,
      HomeSection.memo => _memoKey.currentState?.handleBack() ?? false,
    };
  }

  void _exitGlobalSearch() {
    final section = widget.workspace.homeSection;
    _dismissGlobalSearchPreservingQuery(_sharedSearch.text.trim());
    _onSharedSearchChanged(section, _sharedSearch.text);
  }

  void _dismissGlobalSearchPreservingQuery(String query) {
    _searchDebounce?.cancel();
    _hasSearchText = query.trim().isNotEmpty;
    if (_sharedSearch.text != query) {
      _sharedSearch.value = TextEditingValue(
        text: query,
        selection: TextSelection.collapsed(offset: query.length),
      );
    }
    if (_globalSearchScope) {
      setState(() {
        _globalSearchScope = false;
        _globalQuery = '';
      });
      _notifyBackTarget();
    }
  }
  String _globalQuery = '';
  late HomeSection _lastSection;
  int _switchDir = 1;
  final TextEditingController _sharedSearch = TextEditingController();
  final FocusNode _sharedSearchFocus = FocusNode();
  Timer? _searchDebounce;
  late final AnimationController _switchCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 150),
    value: 1.0,
  );
  late final Animation<double> _switchCurve = CurvedAnimation(
    parent: _switchCtrl,
    curve: MeowoMotion.standard,
  );
  late final AnimationController _searchSnapCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 170),
  );
  final ValueNotifier<double> _searchCollapsePx = ValueNotifier<double>(0.0);
  double _searchBarHeight = 50.0;
  double _searchTotalHeaderHeight = 50.0;
  double _snapFrom = 0.0;
  double _snapTo = 0.0;
  ScrollDirection _activeUserScrollDir = ScrollDirection.idle;
  ScrollDirection _lastUserScrollDir = ScrollDirection.idle;
  bool _isUserDrag = false;
  double _upwardDeadzoneAccum = 0.0;
  bool _ignoreActiveScroll = false;
  bool _hasSearchText = false;

  bool get _keepSearchExpanded =>
      _hasSearchText || _globalSearchScope || _sharedSearchFocus.hasFocus;

  void _onSearchSnapTick() {
    final eased = Curves.easeOutCubic.transform(_searchSnapCtrl.value);
    _searchCollapsePx.value = ui
        .lerpDouble(_snapFrom, _snapTo, eased)!
        .clamp(0.0, _searchBarHeight);
  }

  void _snapSearchTo(double target, {bool animate = true}) {
    var clamped = target.clamp(0.0, _searchBarHeight);
    if (clamped > 0 && _keepSearchExpanded) {
      clamped = 0.0;
    }
    if (!animate ||
        MeowoMotion.reduce(context) ||
        (_searchCollapsePx.value - clamped).abs() < 0.5) {
      _searchSnapCtrl.stop();
      _searchCollapsePx.value = clamped;
      return;
    }
    _snapFrom = _searchCollapsePx.value;
    _snapTo = clamped;
    _searchSnapCtrl.forward(from: 0.0);
  }

  void _onSharedSearchFocusChanged() {
    if (_sharedSearchFocus.hasFocus && _searchCollapsePx.value > 0.5) {
      _snapSearchTo(0.0);
    }
  }

  bool _isFromEditableText(BuildContext? ctx) =>
      ctx != null && ctx.findAncestorWidgetOfExactType<EditableText>() != null;

  bool _handleTabNotification(
    HomeSection ownerSection,
    Notification notification,
  ) {
    // Strictly ignore offstage IndexedStack tabs so viewport changes on hidden
    // tabs never bounce or flicker the visible search bar.
    if (ownerSection != widget.workspace.homeSection) return false;
    bool isReversed(ScrollMetrics m) => m.axisDirection == AxisDirection.up;
    double distanceFromTop(ScrollMetrics m) =>
        isReversed(m) ? math.max(0.0, m.maxScrollExtent - m.pixels) : m.pixels;
    ScrollDirection normalizedDir(ScrollMetrics m, ScrollDirection d) {
      if (!isReversed(m)) return d;
      return switch (d) {
        ScrollDirection.forward => ScrollDirection.reverse,
        ScrollDirection.reverse => ScrollDirection.forward,
        ScrollDirection.idle => ScrollDirection.idle,
      };
    }

    if (notification is ScrollMetricsNotification) {
      if (notification.metrics.axis != Axis.vertical ||
          _isFromEditableText(notification.context)) {
        return false;
      }
      if (_searchCollapsePx.value > 0.5 &&
          (distanceFromTop(notification.metrics) <= 0.5 ||
              notification.metrics.maxScrollExtent < _searchBarHeight * 1.4)) {
        _snapSearchTo(0.0);
      }
    } else if (notification is ScrollStartNotification) {
      if (notification.metrics.axis != Axis.vertical) return false;
      _ignoreActiveScroll = _isFromEditableText(notification.context);
      if (_ignoreActiveScroll) return false;
      _searchSnapCtrl.stop();
      _isUserDrag = notification.dragDetails != null;
      _upwardDeadzoneAccum = 0.0;
    } else if (notification is UserScrollNotification) {
      if (notification.metrics.axis != Axis.vertical ||
          _isFromEditableText(notification.context)) {
        return false;
      }
      final dir = normalizedDir(notification.metrics, notification.direction);
      _activeUserScrollDir = dir;
      if (dir != ScrollDirection.idle) {
        _lastUserScrollDir = dir;
      }
    } else if (notification is ScrollUpdateNotification) {
      if (notification.metrics.axis != Axis.vertical || _ignoreActiveScroll) {
        return false;
      }
      if (_keepSearchExpanded) {
        if (_searchCollapsePx.value > 0) {
          _snapSearchTo(0.0, animate: false);
        }
        return false;
      }
      if ((_activeUserScrollDir == ScrollDirection.idle && !_isUserDrag) ||
          notification.metrics.outOfRange) {
        return false;
      }
      if (notification.metrics.maxScrollExtent < _searchBarHeight * 1.4) {
        return false;
      }
      final rawDelta = notification.scrollDelta ?? 0.0;
      if (rawDelta == 0.0) return false;
      final delta = isReversed(notification.metrics) ? -rawDelta : rawDelta;
      final pixels = distanceFromTop(notification.metrics);
      final maxAllowed = math.min(_searchBarHeight, math.max(0.0, pixels));
      if (delta > 0) {
        // Scrolling down (finger dragging up): tuck search bar away 1:1.
        _upwardDeadzoneAccum = 0.0;
        _searchCollapsePx.value = (_searchCollapsePx.value + delta).clamp(
          0.0,
          maxAllowed,
        );
      } else {
        // Scrolling up (finger dragging down).
        if (pixels <= _searchBarHeight) {
          _upwardDeadzoneAccum = 0.0;
          _searchCollapsePx.value = (_searchCollapsePx.value + delta).clamp(
            0.0,
            maxAllowed,
          );
        } else if (_searchCollapsePx.value >= _searchBarHeight - 0.5) {
          // Deliberate 24dp upward deadzone prevents thumb-jitter bounces.
          _upwardDeadzoneAccum += -delta;
          if (_upwardDeadzoneAccum > 24.0) {
            final excess = _upwardDeadzoneAccum - 24.0;
            _upwardDeadzoneAccum = 24.0;
            _searchCollapsePx.value = (_searchCollapsePx.value - excess).clamp(
              0.0,
              maxAllowed,
            );
          }
        } else {
          _searchCollapsePx.value = (_searchCollapsePx.value + delta).clamp(
            0.0,
            maxAllowed,
          );
        }
      }
    } else if (notification is ScrollEndNotification) {
      if (notification.metrics.axis != Axis.vertical) return false;
      if (_ignoreActiveScroll) {
        _ignoreActiveScroll = false;
        return false;
      }
      final pixels = distanceFromTop(notification.metrics);
      final cur = _searchCollapsePx.value;
      _isUserDrag = false;
      _activeUserScrollDir = ScrollDirection.idle;
      _upwardDeadzoneAccum = 0.0;
      if (cur <= 0.5 ||
          (cur >= _searchBarHeight - 0.5 &&
              pixels >= _searchBarHeight - 1.0)) {
        _lastUserScrollDir = ScrollDirection.idle;
        return false;
      }
      if (pixels < _searchBarHeight - 1.0) {
        _snapSearchTo(0.0);
      } else {
        final double target;
        if (_lastUserScrollDir == ScrollDirection.reverse) {
          target = cur >= _searchBarHeight * 0.35 ? _searchBarHeight : 0.0;
        } else if (_lastUserScrollDir == ScrollDirection.forward) {
          target = cur <= _searchBarHeight * 0.70 ? 0.0 : _searchBarHeight;
        } else {
          target = cur >= _searchBarHeight * 0.5 ? _searchBarHeight : 0.0;
        }
        _snapSearchTo(target);
      }
      _lastUserScrollDir = ScrollDirection.idle;
    }
    return false;
  }

  void _onSharedSearchControllerChanged() {
    final hasText = _sharedSearch.text.trim().isNotEmpty;
    if (hasText != _hasSearchText && mounted) {
      setState(() => _hasSearchText = hasText);
    }
  }

  @override
  void initState() {
    super.initState();
    _searchSnapCtrl.addListener(_onSearchSnapTick);
    _sharedSearch.addListener(_onSharedSearchControllerChanged);
    _sharedSearchFocus.addListener(_onSharedSearchFocusChanged);
    widget.workspace.addListener(_onSectionQueryChanged);
    _listenedTodo = widget.workspace.todoController
      ..addListener(_onSectionQueryChanged);
    _listenedMemo = widget.workspace.memoController
      ..addListener(_onSectionQueryChanged);
    _lastSection = widget.workspace.homeSection;
    if (_lastSection == HomeSection.todo) _visitedTodo = true;
    if (_lastSection == HomeSection.memo) _visitedMemo = true;
    _syncSharedSearchFromSection(_lastSection);
  }

  @override
  void didUpdateWidget(covariant _HomeWorkspaceHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspace != widget.workspace) {
      oldWidget.workspace.removeListener(_onSectionQueryChanged);
      _listenedTodo?.removeListener(_onSectionQueryChanged);
      _listenedMemo?.removeListener(_onSectionQueryChanged);
      widget.workspace.addListener(_onSectionQueryChanged);
      _listenedTodo = widget.workspace.todoController
        ..addListener(_onSectionQueryChanged);
      _listenedMemo = widget.workspace.memoController
        ..addListener(_onSectionQueryChanged);
      _searchDebounce?.cancel();
      _syncSharedSearchFromSection(widget.workspace.homeSection);
    }
    if (widget.wide && !oldWidget.wide) {
      _searchSnapCtrl.stop();
      _searchCollapsePx.value = 0.0;
      _activeUserScrollDir = ScrollDirection.idle;
      _lastUserScrollDir = ScrollDirection.idle;
      _isUserDrag = false;
      _upwardDeadzoneAccum = 0.0;
      _ignoreActiveScroll = false;
    } else if (!widget.wide && oldWidget.wide) {
      _syncSharedSearchFromSection(widget.workspace.homeSection);
    }
  }

  @override
  void dispose() {
    widget.workspace.removeListener(_onSectionQueryChanged);
    _listenedTodo?.removeListener(_onSectionQueryChanged);
    _listenedMemo?.removeListener(_onSectionQueryChanged);
    _listenedTodo = null;
    _listenedMemo = null;
    _searchDebounce?.cancel();
    _searchSnapCtrl.removeListener(_onSearchSnapTick);
    _sharedSearch.removeListener(_onSharedSearchControllerChanged);
    _sharedSearchFocus.removeListener(_onSharedSearchFocusChanged);
    _sharedSearch.dispose();
    _sharedSearchFocus.dispose();
    _searchCollapsePx.dispose();
    _searchSnapCtrl.dispose();
    _switchCtrl.dispose();
    super.dispose();
  }

  String _queryForSection(HomeSection section) => switch (section) {
    HomeSection.library => widget.workspace.query,
    HomeSection.todo => widget.workspace.todoController.query,
    HomeSection.memo => widget.workspace.memoController.query,
  };

  void _onSectionQueryChanged() {
    if (!mounted) return;
    final section = widget.workspace.homeSection;
    if (section != _lastSection) {
      final reduced = MeowoMotion.reduce(context);
      _switchDir = section.index >= _lastSection.index ? 1 : -1;
      _lastSection = section;
      if (section == HomeSection.todo) _visitedTodo = true;
      if (section == HomeSection.memo) _visitedMemo = true;
      _searchDebounce?.cancel();
      _syncSharedSearchFromSection(section);
      _activeUserScrollDir = ScrollDirection.idle;
      _lastUserScrollDir = ScrollDirection.idle;
      _isUserDrag = false;
      _upwardDeadzoneAccum = 0.0;
      _ignoreActiveScroll = false;
      if (_searchCollapsePx.value > 0.5) {
        if (reduced) {
          _searchSnapCtrl.stop();
          _searchCollapsePx.value = 0.0;
        } else {
          _snapFrom = _searchCollapsePx.value;
          _snapTo = 0.0;
          _searchSnapCtrl.forward(from: 0.0);
        }
      }
      if (reduced) {
        _switchCtrl.value = 1.0;
      } else {
        _switchCtrl.forward(from: 0.0);
      }
      _notifyBackTarget();
      setState(() {});
      return;
    }
    if (_globalSearchScope) return;
    if (_queryForSection(section) == _sharedSearch.text) return;
    if (_sharedSearchFocus.hasFocus || (_searchDebounce?.isActive ?? false)) {
      return;
    }
    final hadText = _hasSearchText;
    _syncSharedSearchFromSection(section);
    if (mounted && _hasSearchText != hadText) {
      setState(() {});
    }
  }

  void _syncSharedSearchFromSection(HomeSection section) {
    _searchDebounce?.cancel();
    if (_globalSearchScope || _globalQuery.isNotEmpty) {
      _globalSearchScope = false;
      _globalQuery = '';
    }
    final target = _queryForSection(section);
    _hasSearchText = target.trim().isNotEmpty;
    if (_sharedSearch.text != target) {
      _sharedSearch.value = TextEditingValue(
        text: target,
        selection: TextSelection.collapsed(offset: target.length),
      );
    }
  }

  void _onSharedSearchChanged(HomeSection section, String value) {
    final trimmed = value.trim();
    final hasText = trimmed.isNotEmpty;
    if (!hasText && _globalSearchScope) {
      _hasSearchText = false;
      setState(() {
        _globalSearchScope = false;
        _globalQuery = '';
      });
      _notifyBackTarget();
    } else if (hasText != _hasSearchText) {
      setState(() => _hasSearchText = hasText);
    }
    if (hasText && _searchCollapsePx.value > 0.5) {
      _snapSearchTo(0.0);
    }
    _searchDebounce?.cancel();
    _searchDebounce = Timer(
      Duration(milliseconds: section == HomeSection.library ? 260 : 180),
      () {
        if (!mounted) return;
        if (_globalSearchScope) {
          setState(() => _globalQuery = value.trim());
          return;
        }
        switch (section) {
          case HomeSection.library:
            unawaited(widget.workspace.setQuery(value));
          case HomeSection.todo:
            unawaited(widget.workspace.todoController.setQueryAsync(value));
          case HomeSection.memo:
            unawaited(widget.workspace.memoController.setQueryAsync(value));
        }
      },
    );
  }

  void _onSharedSearchClear(HomeSection section) {
    _searchDebounce?.cancel();
    _sharedSearch.clear();
    if (_globalSearchScope || _hasSearchText) {
      setState(() {
        _hasSearchText = false;
        _globalSearchScope = false;
        _globalQuery = '';
      });
      _notifyBackTarget();
    } else {
      setState(() {});
    }
    if (_searchCollapsePx.value > 0.5) {
      _snapSearchTo(0.0);
    }
    switch (section) {
      case HomeSection.library:
        unawaited(widget.workspace.setQuery(''));
      case HomeSection.todo:
        unawaited(widget.workspace.todoController.setQueryAsync(''));
      case HomeSection.memo:
        unawaited(widget.workspace.memoController.setQueryAsync(''));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final section = widget.workspace.homeSection;
    if (section == HomeSection.todo) _visitedTodo = true;
    if (section == HomeSection.memo) _visitedMemo = true;

    final sharedPortraitChrome = !widget.wide;
    final portraitTopInset = sharedPortraitChrome
        ? _searchTotalHeaderHeight
        : 0.0;
    final bottomSafeInset = MediaQuery.paddingOf(context).bottom;
    final navTotalHeight = MeowoFloatingNavBar.totalHeightFor(context);
    final portraitBottomClearance = sharedPortraitChrome
        ? (widget.keyboardOpen ? bottomSafeInset : navTotalHeight)
        : 0.0;
    final stacked = IndexedStack(
      index: section.index,
      children: [
        TickerMode(
          enabled: section == HomeSection.library,
          child: NotificationListener<Notification>(
            onNotification: (n) =>
                _handleTabNotification(HomeSection.library, n),
            child: LibraryScreen(
              key: _libraryKey,
              workspace: widget.workspace,
              showPortraitChrome: !sharedPortraitChrome,
              showWideSidebar: !widget.wide,
              topContentInset: portraitTopInset,
              topHeaderCollapseOffset: sharedPortraitChrome
                  ? _searchCollapsePx
                  : null,
              bottomContentInset: portraitBottomClearance,
              ownPopScope: false,
              onSelectingChanged: (selecting) {
                if (_librarySelecting != selecting) {
                  _librarySelecting = selecting;
                  _notifyBackTarget();
                }
              },
            ),
          ),
        ),
        if (_visitedTodo)
          TickerMode(
            enabled: section == HomeSection.todo,
            child: NotificationListener<Notification>(
              onNotification: (n) =>
                  _handleTabNotification(HomeSection.todo, n),
              child: TodoScreen(
                key: _todoKey,
                workspace: widget.workspace,
                showPortraitChrome: !sharedPortraitChrome,
                showWideSidebar: !widget.wide,
                topContentInset: portraitTopInset,
                topHeaderCollapseOffset: sharedPortraitChrome
                    ? _searchCollapsePx
                    : null,
                bottomContentInset: portraitBottomClearance,
              ),
            ),
          )
        else
          const SizedBox.shrink(),
        if (_visitedMemo)
          TickerMode(
            enabled: section == HomeSection.memo,
            child: NotificationListener<Notification>(
              onNotification: (n) =>
                  _handleTabNotification(HomeSection.memo, n),
              child: MemoScreen(
                key: _memoKey,
                workspace: widget.workspace,
                showPortraitChrome: !sharedPortraitChrome,
                showWideSidebar: !widget.wide,
                topContentInset: portraitTopInset,
                topHeaderCollapseOffset: sharedPortraitChrome
                    ? _searchCollapsePx
                    : null,
                bottomContentInset: portraitBottomClearance,
              ),
            ),
          )
        else
          const SizedBox.shrink(),
      ],
    );

    // Zero-FBO Home section switch: slides IndexedStack with a lightweight
    // surface veil instead of wrapping the entire viewport in a full-screen
    // FadeTransition (OpacityLayer FBO). Constant tree topology preserves
    // DocumentCoverCache and scroll positions across section switches.
    final pageColor = MeowoSurface.pageColor(scheme);
    final Widget body = Stack(
      fit: StackFit.expand,
      children: [
        AnimatedBuilder(
          animation: _switchCurve,
          child: stacked,
          builder: (context, child) {
            final dx = (1.0 - _switchCurve.value) * 10.0 * _switchDir;
            return Transform.translate(offset: Offset(dx, 0), child: child);
          },
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _switchCurve,
              builder: (context, _) {
                final alpha = ((1.0 - _switchCurve.value) * 0.36).clamp(
                  0.0,
                  0.36,
                );
                if (alpha <= 0.002) return const SizedBox.shrink();
                return ColoredBox(color: pageColor.withValues(alpha: alpha));
              },
            ),
          ),
        ),
      ],
    );

    if (widget.wide) {
      final isRtl = Directionality.of(context) == TextDirection.rtl;
      final wideSearchHint = switch (section) {
        HomeSection.library => l10n.searchHint,
        HomeSection.todo => l10n.todoSearchHint,
        HomeSection.memo => l10n.memoSearchHint,
      };
      final showWideScopeBar = _hasSearchText || _globalSearchScope;
      final wideScopeToggle = SizedBox(
        width: MediaQuery.textScalerOf(context)
            .scale(184.0)
            .clamp(184.0, 280.0),
        child: MeowoSegmentedControl<bool>(
          height: 30,
          value: _globalSearchScope,
          onChanged: (all) {
            setState(() {
              _globalSearchScope = all;
              _globalQuery = _sharedSearch.text.trim();
            });
            _notifyBackTarget();
            if (!all) {
              _onSharedSearchChanged(section, _sharedSearch.text);
            }
          },
          segments: [
            MeowoSegment(
              key: const ValueKey('search-scope-tab'),
              value: false,
              label: l10n.searchScopeThisTab,
            ),
            MeowoSegment(
              key: const ValueKey('search-scope-all'),
              value: true,
              label: l10n.searchScopeAll,
            ),
          ],
        ),
      );
      return Row(
        children: [
          HomeUnifiedSidebar(
            workspace: widget.workspace,
            section: section,
            onSelectSection: (next) {
              widget.workspace.setHomeSection(next);
            },
          ),
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              removeLeft: !isRtl,
              removeRight: isRtl,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MeowoTopTabsReveal(topTabsBar: widget.topTabsBar),
                  Expanded(
                    child: SafeArea(
                      top: widget.topTabsBar == null,
                      left: isRtl,
                      right: !isRtl,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          MeowoReveal(
                            visible: showWideScopeBar,
                            slideOffset: const Offset(0, -0.18),
                            alignment: Alignment.topCenter,
                            child: showWideScopeBar
                                ? Container(
                                    color: pageColor,
                                    padding: EdgeInsets.fromLTRB(
                                      paneHorizontalPadding(
                                        context,
                                        wide: true,
                                      ),
                                      8,
                                      paneHorizontalPadding(
                                        context,
                                        wide: true,
                                      ),
                                      6,
                                    ),
                                    child: Row(
                                      children: [
                                        wideScopeToggle,
                                        if (_globalSearchScope) ...[
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: ConstrainedBox(
                                              constraints: const BoxConstraints(
                                                maxWidth: 360,
                                              ),
                                              child: MeowoPillSearchField(
                                                key: const ValueKey(
                                                  'home-wide-global-search-bar',
                                                ),
                                                focusNode: _sharedSearchFocus,
                                                controller: _sharedSearch,
                                                hintText: wideSearchHint,
                                                clearTooltip: l10n.searchClear,
                                                clearButtonKey: const ValueKey(
                                                  'search-clear-btn',
                                                ),
                                                onChanged: (value) =>
                                                    _onSharedSearchChanged(
                                                      section,
                                                      value,
                                                    ),
                                                onClear: () =>
                                                    _onSharedSearchClear(
                                                      section,
                                                    ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                          Expanded(
                            child: _globalSearchScope && _hasSearchText
                                ? WorkspaceGlobalSearchView(
                                    workspace: widget.workspace,
                                    query: _globalQuery.isNotEmpty
                                        ? _globalQuery
                                        : _sharedSearch.text.trim(),
                                    onDismissSearch: () =>
                                        _onSharedSearchClear(section),
                                    onDismissPreservingQuery:
                                        _dismissGlobalSearchPreservingQuery,
                                  )
                                : body,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    final searchHint = switch (section) {
      HomeSection.library => l10n.searchHint,
      HomeSection.todo => l10n.todoSearchHint,
      HomeSection.memo => l10n.memoSearchHint,
    };

    return ColoredBox(
      color: MeowoSurface.pageColor(scheme),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MeowoTopTabsReveal(topTabsBar: widget.topTabsBar),
          Expanded(
            child: SafeArea(
              top: widget.topTabsBar == null,
              bottom: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.workspace.readOnly) const MeowoReadOnlyBanner(),
          // Shared persistent top bar + search pill: stay rock-steady across
          // Library / To Do / Memos transitions while only the page content
          // below glides smoothly.
          MeowoHomeTopBar(
            key: const ValueKey('home-shared-top-bar'),
            workspace: widget.workspace,
          ),
          Expanded(
            child: ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _globalSearchScope && _hasSearchText
                      ? WorkspaceGlobalSearchView(
                          workspace: widget.workspace,
                          query: _globalQuery.isNotEmpty
                              ? _globalQuery
                              : _sharedSearch.text.trim(),
                          topContentInset: portraitTopInset,
                          bottomContentInset: portraitBottomClearance,
                          onDismissSearch: () => _onSharedSearchClear(section),
                          onDismissPreservingQuery:
                              _dismissGlobalSearchPreservingQuery,
                        )
                      : body,
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: ValueListenableBuilder<double>(
                      valueListenable: _searchCollapsePx,
                      child: MeowoHeightReporter(
                        onHeightChanged: (h) {
                          if (!mounted ||
                              (h - _searchTotalHeaderHeight).abs() <= 0.5) {
                            return;
                          }
                          setState(() => _searchTotalHeaderHeight = h);
                        },
                        child: ColoredBox(
                          color: pageColor,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              MeowoHeightReporter(
                                onHeightChanged: (h) {
                                  if (!mounted || h <= 0) return;
                                  final prev = _searchBarHeight;
                                  _searchBarHeight = h;
                                  if (_searchCollapsePx.value > prev - 0.5) {
                                    _searchCollapsePx.value = h;
                                  } else if (_searchCollapsePx.value > h) {
                                    _searchCollapsePx.value = h;
                                  }
                                },
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    14,
                                    2,
                                    14,
                                    4,
                                  ),
                                  child: MeowoPillSearchField(
                                    key: const ValueKey(
                                      'home-shared-search-bar',
                                    ),
                                    focusNode: _sharedSearchFocus,
                                    controller: _sharedSearch,
                                    hintText: searchHint,
                                    clearTooltip: l10n.searchClear,
                                    clearButtonKey: const ValueKey(
                                      'search-clear-btn',
                                    ),
                                    onChanged: (value) =>
                                        _onSharedSearchChanged(section, value),
                                    onClear: () =>
                                        _onSharedSearchClear(section),
                                  ),
                                ),
                              ),
                              MeowoReveal(
                                visible: _hasSearchText,
                                slideOffset: const Offset(0, -0.2),
                                alignment: Alignment.topCenter,
                                child: _hasSearchText
                                    ? Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          14,
                                          2,
                                          14,
                                          4,
                                        ),
                                        child: Row(
                                          children: [
                                            SizedBox(
                                              width: math.min(
                                                math.max(
                                                  120.0,
                                                  MediaQuery.sizeOf(
                                                        context,
                                                      ).width -
                                                      28,
                                                ),
                                                MediaQuery.textScalerOf(context)
                                                    .scale(184.0)
                                                    .clamp(184.0, 280.0),
                                              ),
                                              child:
                                                  MeowoSegmentedControl<bool>(
                                                    height: 30,
                                                    value: _globalSearchScope,
                                                    onChanged: (all) {
                                                      setState(() {
                                                        _globalSearchScope =
                                                            all;
                                                        _globalQuery =
                                                            _sharedSearch.text
                                                                .trim();
                                                      });
                                                      _notifyBackTarget();
                                                      if (!all) {
                                                        _onSharedSearchChanged(
                                                          section,
                                                          _sharedSearch.text,
                                                        );
                                                      }
                                                    },
                                                    segments: [
                                                      MeowoSegment(
                                                        key: const ValueKey(
                                                          'search-scope-tab',
                                                        ),
                                                        value: false,
                                                        label: l10n
                                                            .searchScopeThisTab,
                                                      ),
                                                      MeowoSegment(
                                                        key: const ValueKey(
                                                          'search-scope-all',
                                                        ),
                                                        value: true,
                                                        label: l10n
                                                            .searchScopeAll,
                                                      ),
                                                    ],
                                                  ),
                                            ),
                                          ],
                                        ),
                                      )
                                    : const SizedBox.shrink(),
                              ),
                            ],
                          ),
                        ),
                      ),
                      builder: (context, collapsePx, child) {
                        final isHidden = collapsePx >= _searchBarHeight - 0.5;
                        return ExcludeFocus(
                          excluding: isHidden,
                          child: ExcludeSemantics(
                            excluding: isHidden,
                            child: IgnorePointer(
                              ignoring: isHidden,
                              child: Transform.translate(
                                offset: Offset(0, -collapsePx),
                                child: child,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  if (!widget.keyboardOpen)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: MeowoBottomScrim(
                        color: pageColor,
                        height: bottomSafeInset + 36.0,
                        midAlpha: 0.62,
                      ),
                    ),
                  if (!widget.keyboardOpen)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: MeowoFloatingNavBar(
                        key: const ValueKey('home-nav-bar'),
                        selectedIndex: section.index,
                        onSelected: (idx) {
                          FocusManager.instance.primaryFocus?.unfocus();
                          widget.workspace.setHomeSection(
                            HomeSection.values[idx],
                          );
                        },
                        items: [
                          MeowoNavItem(
                            icon: Icons.auto_stories_outlined,
                            selectedIcon: Icons.auto_stories,
                            label: l10n.navLibrary,
                          ),
                          MeowoNavItem(
                            icon: Icons.check_circle_outline,
                            selectedIcon: Icons.check_circle,
                            label: l10n.navTodo,
                          ),
                          MeowoNavItem(
                            icon: Icons.chat_bubble_outline_rounded,
                            selectedIcon: Icons.chat_bubble_rounded,
                            label: l10n.navMemo,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
          ),
        ],
      ),
    );
  }
}

