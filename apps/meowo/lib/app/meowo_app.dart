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
import '../l10n/error_text.dart';
import '../l10n/l10n.dart';
import '../platform/dynamic_color.dart';
import '../platform/open_temp_cleanup.dart';
import '../ui/anchored_menu.dart';
import '../ui/controls.dart';
import '../ui/home_chrome.dart';
import '../ui/home_unified_sidebar.dart';
import '../ui/motion.dart';
import '../ui/surfaces.dart';
import '../ui/theme.dart';
import '../ui/tokens.dart';
import '../ui/workspace_search_view.dart';
import 'workspace_controller.dart';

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
        builder: (context, child) {
          final brightness = Theme.of(context).brightness;
          final overlay = brightness == Brightness.dark
              ? SystemUiOverlayStyle.light.copyWith(
                  statusBarColor: Colors.transparent,
                  systemNavigationBarColor: Colors.transparent,
                  systemNavigationBarDividerColor: Colors.transparent,
                )
              : SystemUiOverlayStyle.dark.copyWith(
                  statusBarColor: Colors.transparent,
                  systemNavigationBarColor: Colors.transparent,
                  systemNavigationBarDividerColor: Colors.transparent,
                );
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: overlay,
            child: child ?? const SizedBox.shrink(),
          );
        },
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
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(content: Text(errorCodeText(l10n, 'save_failed'))),
            );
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
      final l10n = context.l10n;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(describeError(l10n, error))));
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
          final viewportWidth = MediaQuery.sizeOf(context).width;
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
                _editorKey.currentState?.captureOutgoingTabSnapshot(kind: kind);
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
                _editorKey.currentState?.captureOutgoingTabSnapshot(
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
          if ((viewportWidth - _lastTabsViewportWidth).abs() > 1.0) {
            _lastTabsViewportWidth = viewportWidth;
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
              const railWidth = 73.0;
              const libLeft = railWidth + 14.0;
              const libPadRight = 14.0;
              final libFallback = Rect.fromLTWH(
                libLeft,
                5.0,
                (viewportWidth - libLeft - libPadRight).clamp(
                  180.0,
                  viewportWidth,
                ),
                38.0,
              );
              final editorFallback = Rect.fromLTWH(
                refIsInfinite ? 40.0 : 76.0,
                5.0,
                (viewportWidth - (refIsInfinite ? 324.0 : 360.0)).clamp(
                  180.0,
                  viewportWidth - 76.0,
                ),
                38.0,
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
                                          doc.kind == DocumentKind.book
                                              ? Icons.menu_book_outlined
                                              : (doc.kind ==
                                                      DocumentKind.infinite
                                                  ? Icons.open_with
                                                  : Icons.description_outlined),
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
                                    duration: const Duration(milliseconds: 160),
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
                              onHorizontalDragEnd: (_) =>
                                  unawaited(workspace.finishSplitDrag()),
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
                                              workspace.closeSplitScreenAsync(),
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
                                    duration: const Duration(milliseconds: 160),
                                    height: 2,
                                    color: rightFocused
                                        ? scheme.primary
                                        : Colors.transparent,
                                  ),
                                  Expanded(
                                    child: hasCompanionDoc
                                        ? EditorScreen(
                                            key: ValueKey(
                                              'meowo-split-secondary-${displayCompanion.documentId}',
                                            ),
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
                                              workspace.closeSplitScreenAsync(),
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
          final viewportHeight = MediaQuery.sizeOf(context).height;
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
                    final double scale;
                    if (atRestLib || !showLib) {
                      scale = 1.0;
                    } else if (entering) {
                      final e = Curves.easeInCubic.transform(
                        (t / 0.30).clamp(0.0, 1.0),
                      );
                      scale = 1.0 - 0.014 * e;
                    } else {
                      final inP = (((1.0 - t) - 0.30) / 0.70).clamp(0.0, 1.0);
                      final e = Curves.easeOutCubic.transform(inP);
                      scale = 0.986 + 0.014 * e;
                    }
                    return _PaintGate(
                      visible: showLib,
                      child: Transform(
                        transform: scale == 1.0
                            ? Matrix4.identity()
                            : Matrix4.diagonal3Values(scale, scale, 1.0),
                        alignment: Alignment.center,
                        child: child,
                      ),
                    );
                  },
                )
              : libraryContent;

          return PopScope(
            canPop:
                currentTab == null &&
                !importing &&
                workspace.homeSection == HomeSection.library,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop || importing) return;
              if (currentTab != null) {
                if (_editorKey.currentState?.handleBack() ?? false) {
                  return;
                }
                unawaited(_guard(workspace.showLibrary));
                return;
              }
              if (workspace.homeSection != HomeSection.library) {
                if (_homeHostKey.currentState?.handleBack() ?? false) {
                  return;
                }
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
                                              final s = 0.976 + 0.024 * e;
                                              final dy = (1.0 - e) * 12.0;
                                              matrix =
                                                  Matrix4.translationValues(
                                                    0.0,
                                                    dy,
                                                    0.0,
                                                  )..multiply(
                                                    Matrix4.diagonal3Values(
                                                      s,
                                                      s,
                                                      1.0,
                                                    ),
                                                  );
                                            } else {
                                              final outP =
                                                  ((1.0 - t) / 0.30).clamp(
                                                    0.0,
                                                    1.0,
                                                  );
                                              final e = Curves.easeInCubic
                                                  .transform(outP);
                                              final s = 1.0 - 0.020 * e;
                                              final dy = e * 10.0;
                                              matrix =
                                                  Matrix4.translationValues(
                                                    0.0,
                                                    dy,
                                                    0.0,
                                                  )..multiply(
                                                    Matrix4.diagonal3Values(
                                                      s,
                                                      s,
                                                      1.0,
                                                    ),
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
                              height: MeowoControl.topBarHeight,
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

class _TabsBar extends StatefulWidget {
  const _TabsBar({
    super.key,
    required this.workspace,
    this.inline = false,
    this.showLibraryTab = true,
    this.showSplitActions = true,
    this.tabsStripKey,
    this.tabsVisibility,
    required this.onShowLibrary,
    required this.onActivate,
    required this.onClose,
    required this.onToggleSplit,
    required this.onSwapSplit,
  });

  final WorkspaceController workspace;
  final bool inline;
  final bool showLibraryTab;
  final bool showSplitActions;
  final GlobalKey? tabsStripKey;
  final Animation<double>? tabsVisibility;
  final VoidCallback onShowLibrary;
  final ValueChanged<EditorController> onActivate;
  final ValueChanged<EditorController> onClose;
  final VoidCallback onToggleSplit;
  final VoidCallback onSwapSplit;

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

  @override
  void initState() {
    super.initState();
    _syncTabsFromWorkspace(initial: true);
    widget.workspace.shellListenable.addListener(_onWorkspaceChanged);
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
    final row = Row(
      children: [
        if (!widget.inline && widget.showLibraryTab) ...[
          Tooltip(
            message: l10n.libraryTab,
            excludeFromSemantics: true,
            child: Semantics(
              button: true,
              enabled: !importing,
              selected: workspace.activeTab == null,
              label: l10n.libraryTab,
              child: MeowoPressScale(
                enabled: !importing,
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: importing ? null : widget.onShowLibrary,
                    child: AnimatedContainer(
                      duration: reduced ? Duration.zero : MeowoMotion.exitFast,
                      curve: MeowoMotion.standard,
                      constraints: const BoxConstraints(
                        minWidth: 44,
                        minHeight: 38,
                      ),
                      padding: narrow
                          ? const EdgeInsets.symmetric(horizontal: 10)
                          : const EdgeInsetsDirectional.fromSTEB(10, 0, 12, 0),
                      decoration: BoxDecoration(
                        color: workspace.activeTab == null
                            ? scheme.primaryContainer
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.auto_stories_outlined,
                            size: MeowoIconSize.sm,
                            color: workspace.activeTab == null
                                ? scheme.onPrimaryContainer
                                : scheme.onSurfaceVariant,
                          ),
                          if (!narrow) ...[
                            const SizedBox(width: 6),
                            ExcludeSemantics(
                              child: Text(
                                l10n.libraryTab,
                                style: MeowoType.labelStyle(
                                  workspace.activeTab == null
                                      ? scheme.onPrimaryContainer
                                      : scheme.onSurface,
                                  weight: workspace.activeTab == null
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ],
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
                      tabMaxWidth = (constraints.maxWidth / count).clamp(112.0, 220.0);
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
                            ),
                          ),
                        ),
                      );
                      appendClosingAfter(tab.documentId);
                    }
                    return SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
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
        if (widget.inline && workspace.activeTab != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 4),
            child: EditorSaveIndicator(
              controller: workspace.activeTab!,
              compact: MediaQuery.sizeOf(context).width < 920,
            ),
          ),
        if (widget.showSplitActions &&
            MediaQuery.sizeOf(context).width >= 680 &&
            workspace.activeTab != null &&
            (!workspace.readOnly || workspace.tabs.length >= 2)) ...[
          const SizedBox(height: 20, child: VerticalDivider(width: 1)),
          MeowoReveal(
            visible: workspace.isSplitScreen,
            axis: Axis.horizontal,
            slideOffset: const Offset(0.15, 0),
            alignment: AlignmentDirectional.centerEnd,
            child: IconButton(
              key: const ValueKey('tabs-split-swap'),
              tooltip: l10n.splitScreenSwap,
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: MeowoControl.toolbarIconConstraints,
              iconSize: MeowoIconSize.md,
              onPressed: importing ? null : widget.onSwapSplit,
              icon: const Icon(Icons.swap_horiz),
            ),
          ),
          IconButton(
            key: const ValueKey('tabs-split-toggle'),
            tooltip: workspace.isSplitScreen
                ? l10n.splitScreenClose
                : l10n.splitScreenOpen,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: MeowoControl.toolbarIconConstraints,
            iconSize: MeowoIconSize.md,
            isSelected: workspace.isSplitScreen,
            onPressed: importing ? null : widget.onToggleSplit,
            icon: MeowoIconSwap(
              child: Icon(
                workspace.isSplitScreen
                    ? Icons.view_sidebar
                    : Icons.vertical_split_outlined,
                key: ValueKey(workspace.isSplitScreen),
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
  }) {
    final kindIcon = switch (tab.kind) {
      DocumentKind.book => Icons.menu_book_outlined,
      DocumentKind.infinite => Icons.open_with,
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
              minHeight: MeowoControl.tabHeight,
              maxHeight: MeowoControl.tabHeight,
            ),
            padding: const EdgeInsetsDirectional.only(start: 10, end: 2),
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
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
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
    required this.onDone,
  });

  final _TabSnapshot snapshot;
  final double maxWidth;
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
                  minHeight: 36,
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

/// Hosts the three primary top-level home destinations (Library, To Do, Memos)
/// with lazy mounting + persistent state so switching tabs never drops scroll
/// positions or decoded cover/memo thumbnails.
class _HomeWorkspaceHost extends StatefulWidget {
  const _HomeWorkspaceHost({
    super.key,
    required this.workspace,
    required this.wide,
    required this.keyboardOpen,
    this.topTabsBar,
  });

  final WorkspaceController workspace;
  final bool wide;
  final bool keyboardOpen;
  final Widget? topTabsBar;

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

  bool handleBack() {
    if (_globalSearchScope) {
      setState(() {
        _globalSearchScope = false;
        _globalQuery = '';
      });
      return true;
    }
    return switch (widget.workspace.homeSection) {
      HomeSection.library => _libraryKey.currentState?.handleBack() ?? false,
      HomeSection.todo => _todoKey.currentState?.handleBack() ?? false,
      HomeSection.memo => _memoKey.currentState?.handleBack() ?? false,
    };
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
    }
  }
  String _globalQuery = '';
  late HomeSection _lastSection;
  int _switchDir = 1;
  final TextEditingController _sharedSearch = TextEditingController();
  final FocusNode _sharedSearchFocus = FocusNode();
  Timer? _searchDebounce;
  final ValueNotifier<int> _libraryLocationsSignal = ValueNotifier<int>(0);
  final ValueNotifier<int> _todoListsSignal = ValueNotifier<int>(0);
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
    if (notification is ScrollMetricsNotification) {
      if (notification.metrics.axis != Axis.vertical ||
          _isFromEditableText(notification.context)) {
        return false;
      }
      if (_searchCollapsePx.value > 0.5 &&
          (notification.metrics.pixels <= 0.5 ||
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
      _activeUserScrollDir = notification.direction;
      if (notification.direction != ScrollDirection.idle) {
        _lastUserScrollDir = notification.direction;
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
      final delta = notification.scrollDelta ?? 0.0;
      if (delta == 0.0) return false;
      final pixels = notification.metrics.pixels;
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
      final pixels = notification.metrics.pixels;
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
    _lastSection = widget.workspace.homeSection;
    if (_lastSection == HomeSection.todo) _visitedTodo = true;
    if (_lastSection == HomeSection.memo) _visitedMemo = true;
    _syncSharedSearchFromSection(_lastSection);
  }

  @override
  void didUpdateWidget(covariant _HomeWorkspaceHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspace != widget.workspace) {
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
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchSnapCtrl.removeListener(_onSearchSnapTick);
    _sharedSearch.removeListener(_onSharedSearchControllerChanged);
    _sharedSearchFocus.removeListener(_onSharedSearchFocusChanged);
    _sharedSearch.dispose();
    _sharedSearchFocus.dispose();
    _libraryLocationsSignal.dispose();
    _todoListsSignal.dispose();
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

  void _syncSharedSearchFromSection(HomeSection section) {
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
    final reduced = MeowoMotion.reduce(context);
    final section = widget.workspace.homeSection;
    if (section == HomeSection.todo) _visitedTodo = true;
    if (section == HomeSection.memo) _visitedMemo = true;
    if (section != _lastSection) {
      _switchDir = section.index >= _lastSection.index ? 1 : -1;
      _lastSection = section;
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
    }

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
              openLocationsSignal: _libraryLocationsSignal,
              topContentInset: portraitTopInset,
              topHeaderCollapseOffset: sharedPortraitChrome
                  ? _searchCollapsePx
                  : null,
              bottomContentInset: portraitBottomClearance,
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
                openListsSignal: _todoListsSignal,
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
            child: SafeArea(
              left: isRtl,
              right: !isRtl,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MeowoReveal(
                    visible: widget.topTabsBar != null,
                    slideOffset: const Offset(0, -0.25),
                    alignment: Alignment.topCenter,
                    enterDuration: Duration.zero,
                    child: widget.topTabsBar ?? const SizedBox.shrink(),
                  ),
                  Expanded(child: body),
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

    return PopScope(
      canPop: !_globalSearchScope,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _globalSearchScope) {
          setState(() {
            _globalSearchScope = false;
            _globalQuery = '';
          });
        }
      },
      child: ColoredBox(
      color: MeowoSurface.pageColor(scheme),
      child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
          MeowoReveal(
            visible: widget.topTabsBar != null,
            slideOffset: const Offset(0, -0.25),
            alignment: Alignment.topCenter,
            enterDuration: Duration.zero,
            child: widget.topTabsBar ?? const SizedBox.shrink(),
          ),
          if (widget.workspace.readOnly) const MeowoReadOnlyBanner(),
          // Shared persistent top bar + search pill: stay rock-steady across
          // Library / To Do / Memos transitions while only the page content
          // below glides smoothly.
          MeowoHomeTopBar(
            key: const ValueKey('home-shared-top-bar'),
            workspace: widget.workspace,
            trailingActions: [
              MeowoIconSwap(
                child: switch (section) {
                  HomeSection.library => IconButton(
                    key: const ValueKey('library-locations-sheet-btn'),
                    tooltip: l10n.folders,
                    visualDensity: VisualDensity.compact,
                    constraints: MeowoControl.toolbarIconConstraints,
                    padding: EdgeInsets.zero,
                    onPressed: () {
                      _snapSearchTo(0.0);
                      _libraryLocationsSignal.value++;
                    },
                    icon: const Icon(
                      Icons.folder_outlined,
                      size: MeowoIconSize.md,
                    ),
                  ),
                  HomeSection.todo => IconButton(
                    key: const ValueKey('todo-lists-sheet-btn'),
                    tooltip: l10n.todoLists,
                    visualDensity: VisualDensity.compact,
                    constraints: MeowoControl.toolbarIconConstraints,
                    padding: EdgeInsets.zero,
                    onPressed: () {
                      _snapSearchTo(0.0);
                      _todoListsSignal.value++;
                    },
                    icon: const Icon(
                      Icons.format_list_bulleted_rounded,
                      size: MeowoIconSize.md,
                    ),
                  ),
                  HomeSection.memo => const SizedBox(
                    key: ValueKey('memo-top-action-empty'),
                    width: 0,
                    height: 36,
                  ),
                },
              ),
            ],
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
                                    clearTooltip: l10n.clearSelection,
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
                      height: bottomSafeInset + 36.0,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                pageColor.withValues(alpha: 0.0),
                                pageColor.withValues(alpha: 0.62),
                                pageColor.withValues(alpha: 0.90),
                              ],
                              stops: const [0.0, 0.55, 1.0],
                            ),
                          ),
                        ),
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
    );
  }
}

/// Embedded Library picker displayed inside an empty split-screen slot when
/// the user enters Split View with only a single open document tab — never
/// auto-creating unwanted notes behind the user's back!
class _SplitLibraryPickerPane extends StatefulWidget {
  const _SplitLibraryPickerPane({
    super.key,
    required this.workspace,
    required this.primaryTab,
    required this.onOpenDocument,
    required this.onCreateNote,
    required this.onCloseSplit,
  });

  final WorkspaceController workspace;
  final EditorController primaryTab;
  final Future<void> Function(String docId) onOpenDocument;
  final Future<void> Function(
    String title,
    DocumentKind kind,
    PageBackground background,
  ) onCreateNote;
  final VoidCallback onCloseSplit;

  @override
  State<_SplitLibraryPickerPane> createState() =>
      _SplitLibraryPickerPaneState();
}

class _SplitLibraryPickerPaneState extends State<_SplitLibraryPickerPane> {
  final TextEditingController _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.workspace.catalogListenable,
      builder: (context, _) => _buildPicker(context),
    );
  }

  Widget _buildPicker(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final ws = widget.workspace;
    final q = _query.trim().toLowerCase();

    final docs = [
      for (final doc in ws.allActiveDocuments)
        if (!doc.isDeleted &&
            doc.id != widget.primaryTab.documentId &&
            (q.isEmpty ||
                doc.title.toLowerCase().contains(q) ||
                (doc.author?.toLowerCase().contains(q) ?? false)))
          doc,
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

    final primaryTitle = widget.primaryTab.meta.title.trim().isEmpty
        ? l10n.untitled
        : widget.primaryTab.meta.title.trim();

    return ColoredBox(
      color: MeowoSurface.pageColor(scheme),
      child: SafeArea(
        left: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 10, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.splitEmptyPickerTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('split-empty-close-btn'),
                    tooltip: l10n.splitScreenClose,
                    visualDensity: VisualDensity.compact,
                    onPressed: widget.onCloseSplit,
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: MeowoPillSearchField(
                controller: _search,
                hintText: l10n.searchHint,
                clearTooltip: l10n.clearSelection,
                onChanged: (v) => setState(() => _query = v),
                onClear: () {
                  _search.clear();
                  setState(() => _query = '');
                },
              ),
            ),
            if (!ws.readOnly)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      key: const ValueKey('split-create-companion-btn'),
                      onPressed: () => unawaited(
                        widget.onCreateNote(
                          '$primaryTitle — ${l10n.splitNotesSuffix}',
                          DocumentKind.paged,
                          PageBackground.cornell,
                        ),
                      ),
                      icon: const Icon(Icons.note_add_outlined, size: 17),
                      label: Text(l10n.splitCreateCompanionNote),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('split-create-paged-btn'),
                      onPressed: () => unawaited(
                        widget.onCreateNote(
                          l10n.untitled,
                          DocumentKind.paged,
                          PageBackground.blank,
                        ),
                      ),
                      icon: const Icon(Icons.description_outlined, size: 17),
                      label: Text(l10n.newPaged),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('split-create-infinite-btn'),
                      onPressed: () => unawaited(
                        widget.onCreateNote(
                          l10n.untitled,
                          DocumentKind.infinite,
                          PageBackground.dotted,
                        ),
                      ),
                      icon: const Icon(Icons.open_with, size: 17),
                      label: Text(l10n.newInfinite),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: docs.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          l10n.noDocuments,
                          textAlign: TextAlign.center,
                          style: MeowoType.captionStyle(
                            scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 2, 16, 24),
                      itemCount: docs.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (context, idx) {
                        final doc = docs[idx];
                        final title = doc.title.trim().isEmpty
                            ? l10n.untitled
                            : doc.title.trim();
                        return Material(
                          key: ValueKey('split-picker-doc-${doc.id}'),
                          color: MeowoSurface.cardColor(scheme),
                          shape: MeowoSurface.superellipse(MeowoRadius.md),
                          child: InkWell(
                            customBorder: MeowoSurface.superellipse(
                              MeowoRadius.md,
                            ),
                            onTap: () =>
                                unawaited(widget.onOpenDocument(doc.id)),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 11,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    doc.kind == DocumentKind.book
                                        ? Icons.menu_book_outlined
                                        : (doc.kind == DocumentKind.infinite
                                              ? Icons.open_with
                                              : Icons.description_outlined),
                                    size: 20,
                                    color: scheme.primary,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodyMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${doc.pageCount}p',
                                          style: MeowoType.captionStyle(
                                            scheme.onSurfaceVariant,
                                            tabularFigures: true,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (doc.favorite)
                                    Icon(
                                      Icons.star_rounded,
                                      size: 16,
                                      color: scheme.primary,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
