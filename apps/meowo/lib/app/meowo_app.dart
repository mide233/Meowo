import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../features/editor/asset_cache.dart';
import '../features/editor/editor_bars.dart';
import '../features/editor/editor_controller.dart';
import '../features/editor/editor_screen.dart';
import '../features/library/library_screen.dart';
import '../features/memo/memo_screen.dart';
import '../features/todo/todo_screen.dart';
import '../l10n/count_text.dart';
import '../l10n/error_text.dart';
import '../l10n/l10n.dart';
import '../ui/text_limits.dart';
import '../platform/dynamic_color.dart';
import '../platform/open_temp_cleanup.dart';
import '../ui/anchored_menu.dart';
import '../ui/controls.dart';
import '../ui/error_feedback.dart';
import '../ui/home_chrome.dart';
import '../ui/home_unified_sidebar.dart';
import '../ui/motion.dart';
import '../ui/surfaces.dart';
import '../ui/theme.dart';
import '../ui/tokens.dart';
import '../ui/workspace_search_view.dart';
import 'workspace_controller.dart';

part 'meowo_tabs_bar.dart';
part 'home_workspace_host.dart';
part 'split_library_picker_pane.dart';

class MeowoApp extends StatefulWidget {
  const MeowoApp({
    super.key,
    required this.workspace,
    this.openTempSweep,
    this.openTempClock,
    this.dynamicPaletteOverride,
  });

  final WorkspaceController workspace;

  /// Optional test seam for the bounded `meowo-open` temp cleanup pass.
  final Future<void> Function()? openTempSweep;

  /// Optional test clock for resume sweep throttling.
  final DateTime Function()? openTempClock;

  /// Optional override for Material You dynamic palette (for tests / preview).
  final DynamicPalette? dynamicPaletteOverride;

  /// Test-only override for the default cleanup callback. Production leaves
  /// this null and runs `sweepOpenTemp`; widget harnesses set a no-op so
  /// existing widget tests never mutate the host temp directory.
  static Future<void> Function()? debugDefaultOpenTempSweep;

  @override
  State<MeowoApp> createState() => _MeowoAppState();
}

class _MeowoAppState extends State<MeowoApp> {
  DynamicPalette? _dynamicPalette;
  late final AppLifecycleListener _paletteLifecycle;
  bool _hasCachedThemes = false;
  DynamicPalette? _cachedThemePalette;
  ThemeData? _cachedLightTheme;
  ThemeData? _cachedDarkTheme;

  @override
  void initState() {
    super.initState();
    _dynamicPalette = widget.dynamicPaletteOverride;
    if (widget.dynamicPaletteOverride == null) {
      unawaited(_refreshDynamicPalette());
    }
    _paletteLifecycle = AppLifecycleListener(
      onResume: () {
        if (widget.dynamicPaletteOverride == null) {
          unawaited(_refreshDynamicPalette());
        }
      },
    );
  }

  @override
  void didUpdateWidget(covariant MeowoApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dynamicPaletteOverride != widget.dynamicPaletteOverride) {
      _dynamicPalette = widget.dynamicPaletteOverride;
    }
  }

  @override
  void dispose() {
    _paletteLifecycle.dispose();
    super.dispose();
  }

  Future<void> _refreshDynamicPalette() async {
    final palette = await fetchSystemDynamicPalette();
    if (!mounted || palette == _dynamicPalette) return;
    setState(() => _dynamicPalette = palette);
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.dynamicPaletteOverride ?? _dynamicPalette;
    if (!_hasCachedThemes || palette != _cachedThemePalette) {
      _cachedThemePalette = palette;
      _cachedLightTheme = MeowoTheme.light(dynamicPalette: palette);
      _cachedDarkTheme = MeowoTheme.dark(dynamicPalette: palette);
      _hasCachedThemes = true;
    }
    return ListenableBuilder(
      listenable: widget.workspace.themeLocaleListenable,
      builder: (context, _) => MaterialApp(
        onGenerateTitle: (context) => context.l10n.appTitle,
        debugShowCheckedModeBanner: false,
        locale: widget.workspace.locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        theme: _cachedLightTheme,
        darkTheme: _cachedDarkTheme,
        themeMode: widget.workspace.themeMode,
        themeAnimationDuration: Duration.zero,
        builder: buildSystemUiRegion,
        home: MeowoShell(
          workspace: widget.workspace,
          openTempSweep: widget.openTempSweep,
          openTempClock: widget.openTempClock,
        ),
      ),
    );
  }
}

class MeowoShell extends StatefulWidget {
  const MeowoShell({
    super.key,
    required this.workspace,
    this.openTempSweep,
    this.openTempClock,
  });

  final WorkspaceController workspace;

  /// Optional test seam for the bounded `meowo-open` temp cleanup pass.
  final Future<void> Function()? openTempSweep;

  /// Optional test clock for resume sweep throttling.
  final DateTime Function()? openTempClock;

  @override
  State<MeowoShell> createState() => _MeowoShellState();
}

enum _ShellTransitionKind { enterDocument, returnToLibrary, closeDocument }

/// Drives [FadeTransition] directly at the RenderObject layer so even a frozen
/// outgoing child inside [AnimatedSwitcher] hides synchronously on Frame 0 of
/// the shared tab-bar flight without triggering `markNeedsBuild` during build.
class _BinaryVisibilityAnimation extends Animation<double>
    with
        AnimationEagerListenerMixin,
        AnimationLocalListenersMixin,
        AnimationLocalStatusListenersMixin {
  bool _visible = true;

  bool get visible => _visible;
  set visible(bool next) {
    if (_visible == next) return;
    _visible = next;
    notifyListeners();
  }

  @override
  AnimationStatus get status =>
      _visible ? AnimationStatus.completed : AnimationStatus.dismissed;

  @override
  double get value => _visible ? 1.0 : 0.0;
}

class _MeowoShellState extends State<MeowoShell>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AppLifecycleListener _lifecycle;
  final GlobalKey<EditorScreenState> _editorKey = GlobalKey<EditorScreenState>();
  final GlobalKey<EditorScreenState> _secondaryEditorKey =
      GlobalKey<EditorScreenState>();
  final GlobalKey<_HomeWorkspaceHostState> _homeHostKey =
      GlobalKey<_HomeWorkspaceHostState>();
  final GlobalKey _libraryRootKey = GlobalKey();
  final GlobalKey _editorRootKey = GlobalKey();
  final GlobalKey _editorRepaintKey = GlobalKey();
  final GlobalKey _libraryTabsSlotKey = GlobalKey();
  final GlobalKey _editorTabsSlotKey = GlobalKey();
  late final AnimationController _shellTransitionController;
  late final CurvedAnimation _shellCurve;
  late final CurvedAnimation _editorFadeEnter;
  late final CurvedAnimation _editorFadeClose;
  final _BinaryVisibilityAnimation _tabsSlotVisibility =
      _BinaryVisibilityAnimation();
  EditorController? _observedReaderModeTab;
  bool? _lastObservedReaderMode;
  double _lastTabsViewportWidth = -1;
  double _lastTabsViewportHeight = -1;
  double _lastTabsTopPadding = -1;
  Rect? _lastLibraryTabsRect;
  HomeSection _lastTabsHomeSection = HomeSection.library;
  Rect? _lastEditorTabsRect;
  Rect? _lastInfiniteEditorTabsRect;
  /// Always the Library-side tab-strip rect (position at controller value 0.0).
  Rect? _tabsFlightLibraryRect;
  /// Always the Editor-side tab-strip rect (position at controller value 1.0).
  Rect? _tabsFlightEditorRect;
  bool _tabsFlightActive = false;
  bool _hadTabsInPreviousBuild = false;
  EditorController? _renderedEditorTab;
  EditorController? _renderedSecondaryTab;
  ui.Image? _closingEditorSnapshot;
  final List<ui.Image> _retiredClosingSnapshots = [];

  void _retireClosingEditorSnapshot([ui.Image? snapshot]) {
    final target = snapshot ?? _closingEditorSnapshot;
    if (snapshot == null) {
      _closingEditorSnapshot = null;
    }
    if (target == null) return;
    _retiredClosingSnapshots.add(target);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_retiredClosingSnapshots.remove(target)) {
        target.dispose();
      }
    });
  }
  String _lastShellKey = 'shell-library';
  String? _lastActiveDocId;
  _ShellTransitionKind _shellTransition = _ShellTransitionKind.enterDocument;
  bool _pendingCloseToLibrary = false;
  bool _pendingEnterForward = false;
  bool _pendingReturnReverse = false;
  bool _legacyNoticeScheduled = false;
  Timer? _openTempCleanupTimer;
  bool _openTempCleanupInFlight = false;
  DateTime? _lastOpenTempCleanupStartedAt;
  bool _flushedForBackground = false;

  WorkspaceController get workspace => widget.workspace;

  void _syncObservedReaderModeTab(EditorController? activeTab) {
    if (identical(_observedReaderModeTab, activeTab)) return;
    _observedReaderModeTab?.removeListener(_onActiveTabChanged);
    _observedReaderModeTab = activeTab;
    _lastObservedReaderMode = activeTab?.readerMode;
    activeTab?.addListener(_onActiveTabChanged);
  }

  void _onActiveTabChanged() {
    if (!mounted) return;
    final tab = _observedReaderModeTab;
    if (tab == null || tab.isDisposed) return;
    final nextMode = tab.readerMode;
    if (nextMode == _lastObservedReaderMode) return;
    _lastObservedReaderMode = nextMode;
    // Only narrow (< 760dp) layouts hide the outer tab bar in reader mode;
    // tablets (>= 760dp) never need to rebuild the entire shell on editor ticks.
    if (MediaQuery.sizeOf(context).width < 760) {
      setState(() {});
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final startsInDoc = workspace.activeTab != null;
    _lastShellKey = startsInDoc ? 'shell-workspace' : 'shell-library';
    _renderedEditorTab = workspace.activeTab;
    _renderedSecondaryTab = workspace.secondaryTab;
    _hadTabsInPreviousBuild = workspace.tabs.isNotEmpty;
    _syncObservedReaderModeTab(workspace.activeTab);
    _shellTransitionController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
      reverseDuration: const Duration(milliseconds: 180),
      value: startsInDoc ? 1.0 : 0.0,
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed ||
            status == AnimationStatus.dismissed) {
          final wasFlying = _tabsFlightActive;
          if (wasFlying) {
            _tabsSlotVisibility.visible = true;
          }
          if (mounted) {
            setState(() {
              _tabsFlightActive = false;
              if (status == AnimationStatus.dismissed &&
                  workspace.activeTab == null) {
                _renderedEditorTab = null;
                _renderedSecondaryTab = null;
                _retireClosingEditorSnapshot();
              }
            });
            if (status == AnimationStatus.dismissed &&
                workspace.activeTab == null) {
              workspace.releaseBackgroundTabResources();
            }
            _recordActiveTabsRect(
              inLibrary: workspace.activeTab == null,
              isInfinite: workspace.activeTab?.meta.isInfinite ?? false,
            );
          }
        }
      });
    _shellCurve = CurvedAnimation(
      parent: _shellTransitionController,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _editorFadeEnter = CurvedAnimation(
      parent: _shellTransitionController,
      curve: const Interval(0.0, 0.38, curve: Curves.easeOut),
      reverseCurve: const Interval(0.25, 1.0, curve: Curves.easeIn),
    );
    _editorFadeClose = CurvedAnimation(
      parent: _shellTransitionController,
      curve: const Interval(0.0, 0.38, curve: Curves.easeOut),
      reverseCurve: const Interval(0.30, 1.0, curve: Curves.easeIn),
    );
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
          if (!_flushedForBackground) {
            _flushedForBackground = true;
            workspace.flushAllTabsSync();
          }
        } else if (state == AppLifecycleState.resumed) {
          _flushedForBackground = false;
          _maybeRunOpenTempCleanupOnResume();
        }
      },
      onExitRequested: () async {
        final saved = await workspace.flushAllTabs();
        if (!saved && mounted) {
          final l10n = context.l10n;
          showPlainSnackBar(context, errorCodeText(l10n, 'save_failed'));
        }
        return saved ? ui.AppExitResponse.exit : ui.AppExitResponse.cancel;
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _runOpenTempCleanup();
    });
    _openTempCleanupTimer = Timer.periodic(openTempSweepInterval, (_) {
      if (!mounted) return;
      _runOpenTempCleanup();
    });
    if (workspace.legacyBackupPath != null && !_legacyNoticeScheduled) {
      _legacyNoticeScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final path = workspace.legacyBackupPath;
        if (path == null) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.l10n.legacyBackupNotice(path)),
            duration: const Duration(seconds: 8),
          ),
        );
      });
    }
  }

  @override
  void didHaveMemoryPressure() {
    super.didHaveMemoryPressure();
    workspace.releaseBackgroundTabResources();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _observedReaderModeTab?.removeListener(_onActiveTabChanged);
    _observedReaderModeTab = null;
    _closingEditorSnapshot?.dispose();
    _closingEditorSnapshot = null;
    for (final snapshot in _retiredClosingSnapshots) {
      snapshot.dispose();
    }
    _retiredClosingSnapshots.clear();
    _editorFadeClose.dispose();
    _editorFadeEnter.dispose();
    _shellCurve.dispose();
    _shellTransitionController.dispose();
    _openTempCleanupTimer?.cancel();
    _openTempCleanupTimer = null;
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _captureClosingEditorSnapshot() async {
    if (!mounted || MeowoMotion.reduce(context)) return;
    final renderObject = _editorRepaintKey.currentContext?.findRenderObject();
    if (renderObject is! RenderRepaintBoundary ||
        !renderObject.hasSize ||
        renderObject.size.isEmpty) {
      return;
    }
    try {
      // Async downsampled raster capture avoids a synchronous multi-megabyte
      // GPU readback stall on high-DPI tablet screens (e.g. 2560x1600).
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final ratio = (dpr >= 2.0 ? 0.4 : 0.6).clamp(0.35, 0.75);
      final image = await renderObject.toImage(pixelRatio: ratio);
      if (!mounted) {
        image.dispose();
        return;
      }
      final previous = _closingEditorSnapshot;
      _closingEditorSnapshot = image;
      _retireClosingEditorSnapshot(previous);
    } catch (_) {
      // Safe fallback in headless tests.
    }
  }

  /// Measures [slotKey] relative to its enclosing screen root [rootKey].
  /// Because [rootKey] lives *inside* the `AnimatedSwitcher` transform and
  /// fills the exact resting shell bounds, this coordinate is mathematically
  /// immune to scale/slide transitions even on Frame 0!
  Rect? _measureRectInRoot(GlobalKey slotKey, GlobalKey rootKey) {
    final rootBox = rootKey.currentContext?.findRenderObject() as RenderBox?;
    final targetBox = slotKey.currentContext?.findRenderObject() as RenderBox?;
    if (rootBox == null ||
        targetBox == null ||
        !rootBox.hasSize ||
        !targetBox.hasSize ||
        targetBox.size.isEmpty) {
      return null;
    }
    final offset = targetBox.localToGlobal(Offset.zero, ancestor: rootBox);
    return offset & targetBox.size;
  }

  void _recordActiveTabsRect({
    required bool inLibrary,
    bool isInfinite = false,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final measured = _measureRectInRoot(
        inLibrary ? _libraryTabsSlotKey : _editorTabsSlotKey,
        inLibrary ? _libraryRootKey : _editorRootKey,
      );
      if (measured == null || measured.isEmpty) return;
      if (inLibrary) {
        _lastLibraryTabsRect = measured;
        if (_tabsFlightActive) {
          // Update directly without setState: the flying AnimatedBuilder reads
          // this field on the next 144Hz tick with zero shell rebuilds.
          _tabsFlightLibraryRect = measured;
        }
      } else {
        if (isInfinite) {
          _lastInfiniteEditorTabsRect = measured;
        } else {
          _lastEditorTabsRect = measured;
        }
        if (_tabsFlightActive) {
          _tabsFlightEditorRect = measured;
        }
      }
    });
  }

  DateTime _openTempNow() => (widget.openTempClock ?? DateTime.now)();

  void _maybeRunOpenTempCleanupOnResume() {
    if (!mounted) return;
    final last = _lastOpenTempCleanupStartedAt;
    if (last != null &&
        _openTempNow().difference(last) < openTempResumeInterval) {
      return;
    }
    _runOpenTempCleanup();
  }

  void _runOpenTempCleanup() {
    if (!mounted || _openTempCleanupInFlight) return;
    _openTempCleanupInFlight = true;
    _lastOpenTempCleanupStartedAt = _openTempNow();
    final sweep =
        widget.openTempSweep ??
        MeowoApp.debugDefaultOpenTempSweep ??
        _defaultOpenTempSweep;
    unawaited(() async {
      try {
        await sweep();
      } catch (_) {
        // Best-effort OS temp cleanup; never surface errors or block UI.
      } finally {
        _openTempCleanupInFlight = false;
      }
    }());
  }

  Future<void> _defaultOpenTempSweep() async {
    await sweepOpenTemp();
    await sweepOrphanWorkDirs();
    await cleanupStaleAssetTempDirs(
      activeDocumentIds: {
        for (final tab in widget.workspace.tabs) tab.documentId,
      },
    );
  }

  Future<void> _guard(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      if (!mounted) return;
      showPlainErrorSnackBar(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    Future<void> switchSection(HomeSection section) async {
      final messenger = ScaffoldMessenger.maybeOf(context);
      final l10n = context.l10n;
      try {
        if (workspace.activeTab != null) await workspace.showLibrary();
        workspace.setHomeSection(section);
      } catch (e) {
        if (!mounted) return;
        messenger
          ?..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(describeError(l10n, e))),
          );
      }
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.digit1, control: true): () =>
            unawaited(switchSection(HomeSection.library)),
        const SingleActivator(LogicalKeyboardKey.digit2, control: true): () =>
            unawaited(switchSection(HomeSection.todo)),
        const SingleActivator(LogicalKeyboardKey.digit3, control: true): () =>
            unawaited(switchSection(HomeSection.memo)),
      },
      child: ListenableBuilder(
      listenable: workspace.shellListenable,
      builder: (context, _) {
        final activeTab = workspace.activeTab;
        final secondaryTab = workspace.secondaryTab;
        Widget buildShell(
          BuildContext context,
          EditorController? currentTab,
          EditorController? companionTab,
        ) {
          final importing = workspace.importing;
          final mediaSize = MediaQuery.sizeOf(context);
          final viewportWidth = mediaSize.width;
          final viewportHeight = mediaSize.height;
          final topPadding = MediaQuery.paddingOf(context).top;
          final splitActive =
              viewportWidth >= 680 &&
              currentTab != null &&
              workspace.isSplitScreen;
          // Keep live tab control available in Reader mode too: inline inside
          // the unified top bar on wide viewports (>= 760dp), and only hiding
          // redundant single-tab chrome on narrow phones (< 760dp).
          final inlineTabsInEditor =
              currentTab != null && !splitActive && viewportWidth >= 760;
          final hideOuterTabsInNarrowReader =
              !splitActive &&
              currentTab != null &&
              currentTab.readerMode &&
              viewportWidth < 760 &&
              workspace.tabs.length <= 1;
          final tabsInsideLibrary =
              currentTab == null &&
              workspace.tabs.isNotEmpty &&
              viewportWidth >= 760;
          final l10n = context.l10n;
          Widget buildTabsBar({
            required bool inline,
            bool showLibraryTab = true,
            bool showSplitActions = true,
            GlobalKey? tabsStripKey,
            Animation<double>? tabsVisibility,
          }) => _TabsBar(
            key: const ValueKey('meowo-tabs-bar'),
            workspace: workspace,
            inline: inline,
            showLibraryTab: showLibraryTab,
            showSplitActions: showSplitActions,
            tabsStripKey: tabsStripKey,
            tabsVisibility: tabsVisibility,
            onShowLibrary: () => _guard(() async {
              await workspace.showLibrary();
            }),
            onActivate: (tab) => _guard(() async {
              final current = workspace.activeTab;
              final previousDocId = current?.documentId;
              final willSwitch =
                  current != null &&
                  tab != current &&
                  !identical(tab, workspace.secondaryTab);
              if (willSwitch) {
                final oldIdx = workspace.tabs.indexOf(current);
                final newIdx = workspace.tabs.indexOf(tab);
                final kind = newIdx < oldIdx
                    ? TabViewportTransitionKind.switchPrev
                    : TabViewportTransitionKind.switchNext;
                await _editorKey.currentState?.captureOutgoingTabSnapshot(
                  kind: kind,
                );
              }
              try {
                await workspace.activateTab(tab);
              } finally {
                if (workspace.activeTab?.documentId == previousDocId) {
                  _editorKey.currentState?.clearOutgoingTabSnapshot();
                }
              }
            }),
            onClose: (tab) => _guard(() async {
              final previousDocId = workspace.activeTab?.documentId;
              final isClosingActive = identical(tab, workspace.activeTab);
              final closingActiveWithRemaining =
                  isClosingActive && workspace.tabs.length > 1;
              final closingLastActive =
                  isClosingActive && workspace.tabs.length == 1;
              if (closingActiveWithRemaining) {
                await _editorKey.currentState?.captureOutgoingTabSnapshot(
                  kind: TabViewportTransitionKind.closeActive,
                );
              } else if (closingLastActive) {
                _pendingCloseToLibrary = true;
                await _captureClosingEditorSnapshot();
              }
              try {
                await workspace.closeTab(tab);
              } finally {
                if (workspace.activeTab != null) {
                  _pendingCloseToLibrary = false;
                  _retireClosingEditorSnapshot();
                }
                if (workspace.activeTab == null ||
                    workspace.activeTab?.documentId == previousDocId) {
                  _editorKey.currentState?.clearOutgoingTabSnapshot();
                }
              }
            }),
            onToggleSplit: () => _guard(
              () => workspace.toggleSplitScreen(
                notesSuffix: l10n.splitNotesSuffix,
              ),
            ),
            onSwapSplit: workspace.swapSplitPanes,
          );
          if (currentTab != null && currentTab.documentId != _lastActiveDocId) {
            _lastActiveDocId = currentTab.documentId;
          } else if (currentTab == null) {
            _lastActiveDocId = null;
          }
          if ((viewportWidth - _lastTabsViewportWidth).abs() > 1.0 ||
              (viewportHeight - _lastTabsViewportHeight).abs() > 1.0 ||
              (topPadding - _lastTabsTopPadding).abs() > 0.5) {
            _lastTabsViewportWidth = viewportWidth;
            _lastTabsViewportHeight = viewportHeight;
            _lastTabsTopPadding = topPadding;
            _lastLibraryTabsRect = null;
            _lastEditorTabsRect = null;
            _lastInfiniteEditorTabsRect = null;
          }
          // Keep live editor controller synced while active; clear safely if
          // disposed (e.g. closing the last tab).
          if (currentTab != null) {
            _renderedEditorTab = currentTab;
            _renderedSecondaryTab = companionTab;
            if (_closingEditorSnapshot != null) {
              _retireClosingEditorSnapshot();
            }
          } else {
            if (_renderedEditorTab != null && _renderedEditorTab!.isDisposed) {
              _renderedEditorTab = null;
            }
            if (_renderedSecondaryTab != null &&
                _renderedSecondaryTab!.isDisposed) {
              _renderedSecondaryTab = null;
            }
          }

          final outgoingWasSplit =
              currentTab == null &&
              _renderedEditorTab != null &&
              _renderedSecondaryTab != null &&
              !identical(_renderedEditorTab, _renderedSecondaryTab) &&
              viewportWidth >= 680;
          final hideRedundantSinglePhoneTab =
              viewportWidth < 600 &&
              currentTab != null &&
              workspace.tabs.length == 1 &&
              !workspace.isSplitScreen;
          final showOuterTabsBar =
              workspace.tabs.isNotEmpty &&
              !hideOuterTabsInNarrowReader &&
              !hideRedundantSinglePhoneTab &&
              !inlineTabsInEditor &&
              !tabsInsideLibrary;
          final shellViewKey = currentTab == null
              ? 'shell-library'
              : 'shell-workspace';
          final reducedNow = MeowoMotion.reduce(context);
          if (_tabsFlightActive &&
              (viewportWidth < 760 || splitActive || workspace.tabs.isEmpty)) {
            _tabsFlightActive = false;
            _tabsSlotVisibility.visible = true;
          }
          if (shellViewKey != _lastShellKey) {
            final enteringDoc = shellViewKey == 'shell-workspace';
            if (enteringDoc) {
              _shellTransition = _ShellTransitionKind.enterDocument;
              _pendingCloseToLibrary = false;
            } else {
              _shellTransition = _pendingCloseToLibrary
                  ? _ShellTransitionKind.closeDocument
                  : _ShellTransitionKind.returnToLibrary;
              _pendingCloseToLibrary = false;
            }
            _lastShellKey = shellViewKey;
            if (_lastTabsHomeSection != workspace.homeSection) {
              _lastTabsHomeSection = workspace.homeSection;
              _lastLibraryTabsRect = null;
            }

            final connectTabs =
                !reducedNow &&
                !splitActive &&
                !outgoingWasSplit &&
                viewportWidth >= 760 &&
                workspace.tabs.isNotEmpty &&
                _hadTabsInPreviousBuild &&
                _shellTransition != _ShellTransitionKind.closeDocument;
            if (connectTabs) {
              final refTab = currentTab ?? _renderedEditorTab;
              final refIsInfinite = refTab?.meta.isInfinite ?? false;
              final topInset = topPadding;
              final isRtl = Directionality.of(context) == TextDirection.rtl;
              final startInset = isRtl
                  ? MediaQuery.paddingOf(context).right
                  : MediaQuery.paddingOf(context).left;
              final isWideHome =
                  viewportWidth >= 760 && viewportWidth > viewportHeight;
              final sidebarWidth = isWideHome
                  ? HomeUnifiedSidebar.expandedWidth + startInset
                  : 0.0;
              final libHPad = viewportWidth >= 900 ? 24.0 : 14.0;
              final libLeft = sidebarWidth + libHPad;
              final fallbackTop =
                  topInset +
                  (MeowoControl.topBarHeight - MeowoControl.tabHeight) / 2.0;
              final fallbackHeight = MeowoControl.tabHeight + 6.0;
              final libFallback = Rect.fromLTWH(
                libLeft,
                fallbackTop,
                (viewportWidth - libLeft - libHPad).clamp(
                  180.0,
                  viewportWidth,
                ),
                fallbackHeight,
              );
              final editorFallback = Rect.fromLTWH(
                refIsInfinite ? 40.0 : 76.0,
                fallbackTop,
                (viewportWidth - (refIsInfinite ? 324.0 : 360.0)).clamp(
                  180.0,
                  viewportWidth - 76.0,
                ),
                fallbackHeight,
              );
              final measuredFrom = _tabsFlightActive
                  ? null
                  : _measureRectInRoot(
                      enteringDoc ? _libraryTabsSlotKey : _editorTabsSlotKey,
                      enteringDoc ? _libraryRootKey : _editorRootKey,
                    );
              if (measuredFrom != null && !measuredFrom.isEmpty) {
                if (enteringDoc) {
                  _lastLibraryTabsRect = measuredFrom;
                } else if (refIsInfinite) {
                  _lastInfiniteEditorTabsRect = measuredFrom;
                } else {
                  _lastEditorTabsRect = measuredFrom;
                }
              }
              final cachedEditor = refIsInfinite
                  ? _lastInfiniteEditorTabsRect
                  : _lastEditorTabsRect;
              _tabsFlightLibraryRect = _lastLibraryTabsRect ?? libFallback;
              _tabsFlightEditorRect = cachedEditor ?? editorFallback;
              _tabsFlightActive = true;
              _tabsSlotVisibility.visible = false;
            } else if (_tabsFlightActive) {
              _tabsFlightActive = false;
              _tabsSlotVisibility.visible = true;
            }

            if (reducedNow) {
              _pendingEnterForward = false;
              _pendingReturnReverse = false;
              _shellTransitionController.value = enteringDoc ? 1.0 : 0.0;
              if (!enteringDoc) {
                _renderedEditorTab = null;
                _renderedSecondaryTab = null;
                _retireClosingEditorSnapshot();
                workspace.releaseBackgroundTabResources();
              }
            } else if (enteringDoc) {
              _pendingReturnReverse = false;
              _shellTransitionController.duration = Duration(
                milliseconds: viewportWidth < 760 ? 220 : 210,
              );
              if (_shellTransitionController.isDismissed) {
                // Let Frame 0 mount, lay out, and paint EditorScreen offscreen
                // so its initial widget build never eats the animation clock,
                // then kick the GPU transition cleanly on the next vsync.
                _pendingEnterForward = true;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted || !_pendingEnterForward) return;
                  _pendingEnterForward = false;
                  if (workspace.activeTab != null &&
                      !MeowoMotion.reduce(context)) {
                    _shellTransitionController.forward();
                  }
                });
              } else {
                _pendingEnterForward = false;
                _shellTransitionController.forward();
              }
            } else {
              _pendingEnterForward = false;
              if (_shellTransitionController.isDismissed) {
                _pendingReturnReverse = false;
                _tabsFlightActive = false;
                _tabsSlotVisibility.visible = true;
                _renderedEditorTab = null;
                _renderedSecondaryTab = null;
                _retireClosingEditorSnapshot();
                workspace.releaseBackgroundTabResources();
              } else {
                _shellTransitionController.reverseDuration = Duration(
                  milliseconds:
                      _shellTransition == _ShellTransitionKind.closeDocument
                          ? 175
                          : (viewportWidth < 760 ? 200 : 190),
                );
                if (_shellTransitionController.isCompleted) {
                  // Let Frame 0 wake Offstage LibraryScreen invisibly behind
                  // EditorScreen so its relayout finishes BEFORE reverse() ticks.
                  _pendingReturnReverse = true;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted || !_pendingReturnReverse) return;
                    _pendingReturnReverse = false;
                    if (workspace.activeTab == null &&
                        !MeowoMotion.reduce(context)) {
                      _shellTransitionController.reverse();
                    }
                  });
                } else {
                  _pendingReturnReverse = false;
                  _shellTransitionController.reverse();
                }
              }
            }
          }
          _hadTabsInPreviousBuild = workspace.tabs.isNotEmpty;
          if (tabsInsideLibrary) {
            _recordActiveTabsRect(inLibrary: true);
          } else if (inlineTabsInEditor) {
            _recordActiveTabsRect(
              inLibrary: false,
              isInfinite: currentTab.meta.isInfinite,
            );
          }

          // Library stays persistently mounted (Offstage when resting in
          // Editor) so returning to Library never re-mounts the grid, never
          // evicts decoded cover textures, and preserves scroll position.
          final showLibraryLayer =
              currentTab == null || !_shellTransitionController.isCompleted;
          final showLibraryTabs =
              workspace.tabs.isNotEmpty &&
              viewportWidth >= 760 &&
              (currentTab == null || _tabsFlightActive);
          final Widget? libTabs = showLibraryTabs
              ? buildTabsBar(
                  inline: false,
                  showLibraryTab: false,
                  tabsStripKey: _libraryTabsSlotKey,
                  tabsVisibility: _tabsSlotVisibility,
                )
              : null;

          final isCloseTransition =
              _shellTransition == _ShellTransitionKind.closeDocument;
          final displayTab = currentTab ?? _renderedEditorTab;
          final displayCompanion = currentTab != null
              ? companionTab
              : _renderedSecondaryTab;
          final hasCompanionDoc =
              displayCompanion != null &&
              !displayCompanion.isDisposed &&
              !identical(displayTab, displayCompanion);
          final displaySplitActive =
              viewportWidth >= 680 &&
              displayTab != null &&
              (workspace.isSplitScreen || hasCompanionDoc);
          final displayInlineTabs =
              displayTab != null && !displaySplitActive && viewportWidth >= 760;

          final useExitSnapshot =
              currentTab == null &&
              _closingEditorSnapshot != null &&
              !_shellTransitionController.isDismissed;
          Widget? editorSurface;
          if (useExitSnapshot) {
            if (viewportWidth >= 760) {
              // On tablet, the unified zero-FBO surface veil handles fade-through.
              editorSurface = RawImage(
                image: _closingEditorSnapshot,
                fit: BoxFit.cover,
                alignment: Alignment.topCenter,
                filterQuality: FilterQuality.low,
              );
            } else {
              // Zero-FBO GPU snapshot dismiss on phone: modulates alpha directly
              // in the RawImage shader without allocating an offscreen FBO.
              editorSurface = AnimatedBuilder(
                animation: isCloseTransition ? _editorFadeClose : _editorFadeEnter,
                builder: (context, _) {
                  final alpha = (isCloseTransition
                          ? _editorFadeClose.value
                          : _editorFadeEnter.value)
                      .clamp(0.0, 1.0);
                  return RawImage(
                    image: _closingEditorSnapshot,
                    fit: BoxFit.cover,
                    alignment: Alignment.topCenter,
                    filterQuality: FilterQuality.low,
                    color: Colors.white.withValues(alpha: alpha),
                    colorBlendMode: BlendMode.modulate,
                  );
                },
              );
            }
          } else if (displayTab != null && !displayTab.isDisposed) {
            if (displaySplitActive) {
              final scheme = Theme.of(context).colorScheme;
              final rightFocused = workspace.splitFocusSecondary;
              editorSurface = LayoutBuilder(
                key: const ValueKey('meowo-split-view'),
                builder: (context, constraints) {
                  final totalWidth = constraints.maxWidth > 0
                      ? constraints.maxWidth
                      : viewportWidth;

                  Future<void> pickSecondaryDocument() async {
                    final candidates = [
                      for (final doc in workspace.allActiveDocuments)
                        if (doc.id != displayTab.documentId) doc,
                    ];
                    final pickedId = await showModalBottomSheet<String>(
                      context: context,
                      useSafeArea: true,
                      showDragHandle: true,
                      builder: (sheetCtx) => SafeArea(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 420),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                                child: Text(
                                  l10n.splitScreenOpen,
                                  style: Theme.of(sheetCtx)
                                      .textTheme
                                      .titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                              ),
                              if (candidates.isEmpty)
                                Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Text(
                                    l10n.noDocuments,
                                    textAlign: TextAlign.center,
                                    style: MeowoType.captionStyle(
                                      Theme.of(sheetCtx)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                                  ),
                                )
                              else
                                Flexible(
                                  child: ListView.builder(
                                    shrinkWrap: true,
                                    itemCount: candidates.length,
                                    itemBuilder: (ctx, idx) {
                                      final doc = candidates[idx];
                                      final isCurrent =
                                          hasCompanionDoc &&
                                          doc.id == displayCompanion.documentId;
                                      return ListTile(
                                        leading: Icon(
                                          switch (doc.kind) {
                                            DocumentKind.book =>
                                              Icons.menu_book_outlined,
                                            DocumentKind.infinite =>
                                              Icons.open_with,
                                            DocumentKind.outline =>
                                              Icons.account_tree_outlined,
                                            DocumentKind.paged =>
                                              Icons.description_outlined,
                                          },
                                        ),
                                        title: Text(
                                          doc.title.trim().isEmpty
                                              ? l10n.untitled
                                              : doc.title.trim(),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        trailing: isCurrent
                                            ? Icon(
                                                Icons.check_rounded,
                                                color: Theme.of(ctx)
                                                    .colorScheme
                                                    .primary,
                                              )
                                            : null,
                                        onTap: () =>
                                            Navigator.of(sheetCtx).pop(doc.id),
                                      );
                                    },
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                    if (pickedId != null && mounted) {
                      await _guard(
                        () => workspace.openDocumentInSecondaryPane(pickedId),
                      );
                    }
                  }

                  return ValueListenableBuilder<double>(
                    valueListenable: workspace.splitRatioNotifier,
                    builder: (context, splitRatio, _) {
                      final leftFlex = (splitRatio * 1000).round().clamp(
                        100,
                        900,
                      );
                      final rightFlex = 1000 - leftFlex;
                      return Row(
                        children: [
                          Expanded(
                            flex: leftFlex,
                            child: Listener(
                              behavior: HitTestBehavior.translucent,
                              onPointerDown: (_) =>
                                  workspace.setSplitFocusSecondary(false),
                              child: Column(
                                children: [
                                  AnimatedContainer(
                                    duration: MeowoMotion.reduce(context)
                                        ? Duration.zero
                                        : MeowoMotion.enterFast,
                                    height: 2,
                                    color: !rightFocused
                                        ? scheme.primary
                                        : Colors.transparent,
                                  ),
                                  Expanded(
                                    child: EditorScreen(
                                      key: _editorKey,
                                      controller: displayTab,
                                      workspace: workspace,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          MouseRegion(
                            cursor: SystemMouseCursors.resizeColumn,
                            child: GestureDetector(
                              key: const ValueKey('split-screen-divider'),
                              behavior: HitTestBehavior.opaque,
                              onDoubleTap: () {
                                unawaited(HapticFeedback.selectionClick());
                                workspace.setSplitRatio(0.5);
                              },
                              onHorizontalDragUpdate: (details) {
                                if (totalWidth <= 0) return;
                                workspace.setSplitRatio(
                                  workspace.splitRatio +
                                      details.delta.dx / totalWidth,
                                  allowEdgeZone: true,
                                );
                              },
                              onHorizontalDragEnd: (_) => unawaited(
                                _guard(workspace.finishSplitDrag),
                              ),
                              onHorizontalDragCancel: () =>
                                  workspace.setSplitRatio(workspace.splitRatio),
                              child: Container(
                                width: 14,
                                color: scheme.surfaceContainerHighest
                                    .withValues(alpha: 0.72),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Container(
                                      width: 3,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        color: scheme.outline.withValues(
                                          alpha: 0.55,
                                        ),
                                        borderRadius: BorderRadius.circular(2),
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    MeowoAnchoredMenuButton<String>(
                                      key: const ValueKey('split-divider-menu'),
                                      tooltip: l10n.splitScreenOpen,
                                      onSelected: (action) {
                                        switch (action) {
                                          case 'pick':
                                            unawaited(pickSecondaryDocument());
                                          case 'swap':
                                            workspace.swapSplitPanes();
                                          case 'reset':
                                            workspace.setSplitRatio(0.5);
                                          case 'close':
                                            unawaited(
                                              _guard(
                                                workspace
                                                    .closeSplitScreenAsync,
                                              ),
                                            );
                                        }
                                      },
                                      itemBuilder: (_) => [
                                        PopupMenuItem(
                                          value: 'pick',
                                          child: MeowoMenuRow(
                                            icon: Icons.folder_open_outlined,
                                            label: l10n.open,
                                          ),
                                        ),
                                        if (hasCompanionDoc)
                                          PopupMenuItem(
                                            value: 'swap',
                                            child: MeowoMenuRow(
                                              icon: Icons.swap_horiz_rounded,
                                              label: l10n.splitScreenSwap,
                                            ),
                                          ),
                                        PopupMenuItem(
                                          value: 'reset',
                                          child: const MeowoMenuRow(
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
                                      child: SizedBox(
                                        width: 14,
                                        height: 28,
                                        child: Center(
                                          child: Icon(
                                            Icons.more_horiz,
                                            size: 14,
                                            color: scheme.onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            flex: rightFlex,
                            child: Listener(
                              behavior: HitTestBehavior.translucent,
                              onPointerDown: (_) =>
                                  workspace.setSplitFocusSecondary(true),
                              child: Column(
                                children: [
                                  AnimatedContainer(
                                    duration: MeowoMotion.reduce(context)
                                        ? Duration.zero
                                        : MeowoMotion.enterFast,
                                    height: 2,
                                    color: rightFocused
                                        ? scheme.primary
                                        : Colors.transparent,
                                  ),
                                  Expanded(
                                    child: hasCompanionDoc
                                        ? EditorScreen(
                                            key: _secondaryEditorKey,
                                            controller: displayCompanion,
                                            workspace: workspace,
                                          )
                                        : _SplitLibraryPickerPane(
                                            key: const ValueKey(
                                              'split-library-picker-pane',
                                            ),
                                            workspace: workspace,
                                            primaryTab: displayTab,
                                            onOpenDocument: (docId) => _guard(
                                              () => workspace
                                                  .openDocumentInSecondaryPane(
                                                    docId,
                                                  ),
                                            ),
                                            onCreateNote: (title, kind, bg) =>
                                                _guard(
                                                  () => workspace
                                                      .createDocumentInSecondaryPane(
                                                        title: title,
                                                        kind: kind,
                                                        background: bg,
                                                      ),
                                                ),
                                            onCloseSplit: () => unawaited(
                                              _guard(
                                                workspace
                                                    .closeSplitScreenAsync,
                                              ),
                                            ),
                                          ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  );
                },
              );
            } else {
              final Widget? editorTabs = displayInlineTabs
                  ? buildTabsBar(
                      inline: true,
                      tabsStripKey: _editorTabsSlotKey,
                      tabsVisibility: _tabsSlotVisibility,
                    )
                  : null;
              editorSurface = KeyedSubtree(
                key: _editorRootKey,
                child: EditorScreen(
                  key: _editorKey,
                  controller: displayTab,
                  workspace: workspace,
                  leadingTabsSlot: editorTabs,
                ),
              );
            }
          }

          final showEditorLayer =
              editorSurface != null &&
              (currentTab != null || !_shellTransitionController.isDismissed);

          // Narrow phones (< 760dp) use classic zero-FBO horizontal parallax
          // push/pop. Wide tablets (>= 760dp) use zero-FBO Material 3
          // Fade-Through + gentle spatial zoom (never draws Library & Editor
          // on the same frame and never allocates a full-screen OpacityLayer
          // FBO, while keeping the shared tab bar rock-solid above the veil).
          final usePhoneParallaxSlide =
              viewportWidth < 760 && !isCloseTransition && !useExitSnapshot;
          final useTabletFadeThrough = viewportWidth >= 760;
          final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
          final pageColor = MeowoSurface.pageColor(Theme.of(context).colorScheme);
          final libraryContent = RepaintBoundary(
            child: KeyedSubtree(
              key: _libraryRootKey,
              child: _HomeWorkspaceHost(
                key: _homeHostKey,
                workspace: workspace,
                topTabsBar: libTabs,
                wide: viewportWidth >= 760 && viewportWidth > viewportHeight,
                keyboardOpen: keyboardOpen,
                onBackTargetChanged: () {
                  if (mounted) setState(() {});
                },
              ),
            ),
          );
          final Widget animatedLibrary = usePhoneParallaxSlide
              ? AnimatedBuilder(
                  animation: _shellCurve,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: Offset.zero,
                      end: const Offset(-0.18, 0),
                    ).animate(_shellCurve),
                    child: libraryContent,
                  ),
                  builder: (context, child) {
                    final exposedFraction =
                        (1.0 - _shellCurve.value).clamp(0.0, 1.0);
                    return ClipRect(
                      clipBehavior: exposedFraction >= 0.999
                          ? Clip.none
                          : Clip.hardEdge,
                      clipper: _LeadingStripClipper(exposedFraction),
                      child: child,
                    );
                  },
                )
              : useTabletFadeThrough
              ? AnimatedBuilder(
                  animation: _shellTransitionController,
                  child: libraryContent,
                  builder: (context, child) {
                    // Keep constant widget tree topology (_PaintGate ->
                    // Transform -> RepaintBoundary) across every single frame
                    // so LibraryScreen is NEVER reparented or relaid out mid-
                    // transition.
                    final t = _shellTransitionController.value;
                    final atRestLib = _shellTransitionController.isDismissed;
                    final entering =
                        _shellTransition == _ShellTransitionKind.enterDocument;
                    final showLib =
                        atRestLib || (entering ? (t < 0.30) : (t < 0.70));
                    final double dy;
                    if (atRestLib || !showLib) {
                      dy = 0.0;
                    } else if (entering) {
                      final e = Curves.easeInCubic.transform(
                        (t / 0.30).clamp(0.0, 1.0),
                      );
                      dy = -6.0 * e;
                    } else {
                      final inP = (((1.0 - t) - 0.30) / 0.70).clamp(0.0, 1.0);
                      final e = Curves.easeOutCubic.transform(inP);
                      dy = -6.0 * (1.0 - e);
                    }
                    return _PaintGate(
                      visible: showLib,
                      child: Transform(
                        transform: dy == 0.0
                            ? Matrix4.identity()
                            : Matrix4.translationValues(0.0, dy, 0.0),
                        alignment: Alignment.center,
                        child: child,
                      ),
                    );
                  },
                )
              : libraryContent;

          final homeHasBackTarget =
              _homeHostKey.currentState?.hasBackTarget ?? false;
          return PopScope(
            canPop:
                currentTab == null &&
                !importing &&
                workspace.homeSection == HomeSection.library &&
                !homeHasBackTarget,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop || importing) return;
              if (currentTab != null) {
                final firstKey = workspace.splitFocusSecondary
                    ? _secondaryEditorKey
                    : _editorKey;
                final secondKey = workspace.splitFocusSecondary
                    ? _editorKey
                    : _secondaryEditorKey;
                if ((firstKey.currentState?.handleBack() ?? false) ||
                    (secondKey.currentState?.handleBack() ?? false)) {
                  return;
                }
                unawaited(_guard(workspace.showLibrary));
                return;
              }
              if (_homeHostKey.currentState?.handleBack() ?? false) {
                return;
              }
              if (workspace.homeSection != HomeSection.library) {
                workspace.setHomeSection(HomeSection.library);
              }
            },
            child: Scaffold(
              body: Column(
                children: [
                  MeowoReveal(
                    visible: showOuterTabsBar,
                    slideOffset: const Offset(0, -0.35),
                    alignment: Alignment.topCenter,
                    child: showOuterTabsBar
                        ? buildTabsBar(inline: false)
                        : const SizedBox.shrink(),
                  ),
                  Expanded(
                    child: MediaQuery.removePadding(
                      context: context,
                      removeTop: showOuterTabsBar,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          TickerMode(
                            enabled: showLibraryLayer,
                            child: ExcludeFocus(
                              excluding: currentTab != null,
                              child: ExcludeSemantics(
                                excluding: currentTab != null,
                                child: Offstage(
                                  offstage: !showLibraryLayer,
                                  child: IgnorePointer(
                                    ignoring: currentTab != null,
                                    child: animatedLibrary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (showEditorLayer)
                            ExcludeFocus(
                              excluding: currentTab == null,
                              child: ExcludeSemantics(
                                excluding: currentTab == null,
                                child: IgnorePointer(
                                  ignoring: currentTab == null,
                                  child: useTabletFadeThrough
                                      ? AnimatedBuilder(
                                          animation: _shellTransitionController,
                                          child: useExitSnapshot
                                              ? editorSurface
                                              : RepaintBoundary(
                                                  key: _editorRepaintKey,
                                                  child: editorSurface,
                                                ),
                                          builder: (context, child) {
                                            // Keep constant widget tree
                                            // topology (_PaintGate -> Transform
                                            // -> RepaintBoundary) across every
                                            // frame so EditorScreen is NEVER
                                            // reparented or relaid out mid-
                                            // animation.
                                            final t =
                                                _shellTransitionController.value;
                                            final atRestEd =
                                                _shellTransitionController
                                                    .isCompleted;
                                            final entering =
                                                _shellTransition ==
                                                    _ShellTransitionKind
                                                        .enterDocument;
                                            final warmFrame0 =
                                                _pendingEnterForward &&
                                                t <= 0.0001;
                                            final showEd =
                                                atRestEd ||
                                                warmFrame0 ||
                                                (entering
                                                    ? (t >= 0.30)
                                                    : (t >= 0.70));
                                            final Matrix4 matrix;
                                            if (atRestEd) {
                                              matrix = Matrix4.identity();
                                            } else if (warmFrame0) {
                                              matrix =
                                                  Matrix4.translationValues(
                                                    viewportWidth + 64.0,
                                                    0.0,
                                                    0.0,
                                                  );
                                            } else if (!showEd) {
                                              matrix = Matrix4.identity();
                                            } else if (entering) {
                                              final inP =
                                                  ((t - 0.30) / 0.70).clamp(
                                                    0.0,
                                                    1.0,
                                                  );
                                              final e = Curves.easeOutCubic
                                                  .transform(inP);
                                              final dy = (1.0 - e) * 12.0;
                                              matrix =
                                                  Matrix4.translationValues(
                                                    0.0,
                                                    dy,
                                                    0.0,
                                                  );
                                            } else {
                                              final outP =
                                                  ((1.0 - t) / 0.30).clamp(
                                                    0.0,
                                                    1.0,
                                                  );
                                              final e = Curves.easeInCubic
                                                  .transform(outP);
                                              final dy = e * 10.0;
                                              matrix =
                                                  Matrix4.translationValues(
                                                    0.0,
                                                    dy,
                                                    0.0,
                                                  );
                                            }
                                            return _PaintGate(
                                              visible: showEd,
                                              child: Transform(
                                                transform: matrix,
                                                alignment: Alignment.center,
                                                child: child,
                                              ),
                                            );
                                          },
                                        )
                                      : useExitSnapshot
                                      ? SlideTransition(
                                          position: Tween<Offset>(
                                            begin: Offset(
                                              0,
                                              isCloseTransition ? 0.045 : 0.024,
                                            ),
                                            end: Offset.zero,
                                          ).animate(_shellCurve),
                                          child: ScaleTransition(
                                            scale: Tween<double>(
                                              begin: isCloseTransition
                                                  ? 0.93
                                                  : 0.968,
                                              end: 1.0,
                                            ).animate(_shellCurve),
                                            child: editorSurface,
                                          ),
                                        )
                                      : SlideTransition(
                                          position: Tween<Offset>(
                                            begin: const Offset(1.0, 0),
                                            end: Offset.zero,
                                          ).animate(_shellCurve),
                                          child: RepaintBoundary(
                                            key: _editorRepaintKey,
                                            child: editorSurface,
                                          ),
                                        ),
                                ),
                              ),
                            ),
                          if (useTabletFadeThrough)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: AnimatedBuilder(
                                  animation: _shellTransitionController,
                                  builder: (context, _) {
                                    if (_shellTransitionController.isDismissed ||
                                        _shellTransitionController.isCompleted) {
                                      return const SizedBox.shrink();
                                    }
                                    final t = _shellTransitionController.value;
                                    final entering =
                                        _shellTransition ==
                                            _ShellTransitionKind.enterDocument;
                                    final double veilAlpha;
                                    if (entering) {
                                      if (t < 0.30) {
                                        veilAlpha = Curves.easeInCubic.transform(
                                          (t / 0.30).clamp(0.0, 1.0),
                                        );
                                      } else {
                                        veilAlpha =
                                            1.0 -
                                            Curves.easeOutCubic.transform(
                                              ((t - 0.30) / 0.70).clamp(
                                                0.0,
                                                1.0,
                                              ),
                                            );
                                      }
                                    } else {
                                      final p = 1.0 - t;
                                      if (p < 0.30) {
                                        veilAlpha = Curves.easeInCubic.transform(
                                          (p / 0.30).clamp(0.0, 1.0),
                                        );
                                      } else {
                                        veilAlpha =
                                            1.0 -
                                            Curves.easeOutCubic.transform(
                                              ((p - 0.30) / 0.70).clamp(
                                                0.0,
                                                1.0,
                                              ),
                                            );
                                      }
                                    }
                                    final clamped = veilAlpha.clamp(0.0, 1.0);
                                    if (clamped <= 0.002) {
                                      return const SizedBox.shrink();
                                    }
                                    return ColoredBox(
                                      color: pageColor.withValues(
                                        alpha: clamped,
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                          if (_tabsFlightActive &&
                              _tabsFlightLibraryRect != null &&
                              _tabsFlightEditorRect != null &&
                              workspace.tabs.isNotEmpty)
                            Positioned(
                              left: 0,
                              top: 0,
                              right: 0,
                              height:
                                  topPadding +
                                  MeowoControl.topBarHeight +
                                  8.0,
                              child: IgnorePointer(
                                child: AnimatedBuilder(
                                  animation: _shellCurve,
                                  builder: (context, child) {
                                    final libRect = _tabsFlightLibraryRect!;
                                    final edRect = _tabsFlightEditorRect!;
                                    final t = _shellCurve.value.clamp(0.0, 1.0);
                                    final x =
                                        libRect.left +
                                        (edRect.left - libRect.left) * t;
                                    final y =
                                        libRect.top +
                                        (edRect.top - libRect.top) * t;
                                    return Align(
                                      alignment: Alignment.topLeft,
                                      child: Transform.translate(
                                        offset: Offset(x, y),
                                        child: child,
                                      ),
                                    );
                                  },
                                  child: SizedBox(
                                    width: _shellTransition ==
                                            _ShellTransitionKind.enterDocument
                                        ? _tabsFlightEditorRect!.width
                                        : _tabsFlightLibraryRect!.width,
                                    height: _tabsFlightEditorRect!.height,
                                    child: RepaintBoundary(
                                      child: Material(
                                        color: Colors.transparent,
                                        child: buildTabsBar(
                                          inline: true,
                                          showLibraryTab: false,
                                          showSplitActions: false,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        _syncObservedReaderModeTab(activeTab);
        return buildShell(context, activeTab, secondaryTab);
      },
      ),
    );
  }
}

/// Zero-layout, zero-FBO visibility gate for shell transitions.
///
/// Unlike [Offstage], flipping [visible] never triggers relayout or reparents
/// the child [RepaintBoundary]; unlike [Opacity], it never allocates an
/// offscreen saveLayer FBO.
class _PaintGate extends SingleChildRenderObjectWidget {
  const _PaintGate({
    required this.visible,
    super.child,
  });

  final bool visible;

  @override
  _RenderPaintGate createRenderObject(BuildContext context) =>
      _RenderPaintGate(visible);

  @override
  void updateRenderObject(BuildContext context, _RenderPaintGate renderObject) {
    renderObject.visible = visible;
  }
}

class _RenderPaintGate extends RenderProxyBox {
  _RenderPaintGate(this._visible);

  bool _visible;

  bool get visible => _visible;
  set visible(bool value) {
    if (_visible == value) return;
    _visible = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_visible) return;
    super.paint(context, offset);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!_visible) return false;
    return super.hitTest(result, position: position);
  }
}
