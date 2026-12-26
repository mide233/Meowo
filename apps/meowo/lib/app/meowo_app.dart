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

/// Drives [FadeTransition] directly at the RenderObject layer so resting tab
/// strips hide synchronously on Frame 0 of the shared tab-bar flight without
/// triggering `markNeedsBuild` during build.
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
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AppLifecycleListener _lifecycle;
  final GlobalKey<EditorScreenState> _editorKey = GlobalKey<EditorScreenState>();
  final GlobalKey<EditorScreenState> _secondaryEditorKey =
      GlobalKey<EditorScreenState>();
  final GlobalKey<_HomeWorkspaceHostState> _homeHostKey =
      GlobalKey<_HomeWorkspaceHostState>();
  final GlobalKey _shellRootKey = GlobalKey();
  final GlobalKey _libraryRootKey = GlobalKey();
  final GlobalKey _editorRootKey = GlobalKey();
  final GlobalKey _editorRepaintKey = GlobalKey();
  final GlobalKey _libraryTabsSlotKey = GlobalKey();
  final GlobalKey _editorTabsSlotKey = GlobalKey();
  final GlobalKey _splitOuterTabsSlotKey = GlobalKey();
  late final AnimationController _shellTransitionController;
  late final AnimationController _splitResetController;
  late final AnimationController _splitVeilController;
  double _splitResetFrom = 0.5;
  bool _lastSplitActive = false;
  bool _lastSplitHadDoc = false;
  bool _splitViewShowing = false;
  bool _splitTargetActive = false;
  bool _splitSwappedAtPeak = false;
  bool _splitFlightActive = false;
  Rect? _lastSplitOuterTabsRect;
  Rect? _splitFlightFromRect;
  Rect? _splitFlightToRect;
  EditorController? _closingSplitCompanion;
  late final CurvedAnimation _shellCurve;
  late final CurvedAnimation _editorFadeEnter;
  late final CurvedAnimation _editorFadeClose;
  final _BinaryVisibilityAnimation _tabsSlotVisibility =
      _BinaryVisibilityAnimation();
  final ValueNotifier<double> _tabsScrollOffset = ValueNotifier<double>(0.0);
  EditorController? _observedReaderModeTab;
  bool? _lastObservedReaderMode;
  double _lastTabsViewportWidth = -1;
  double _lastTabsViewportHeight = -1;
  double _lastTabsTopPadding = -1;
  Rect? _lastLibraryTabsRect;
  HomeSection _lastTabsHomeSection = HomeSection.library;
  final Map<String, Rect> _cachedEditorTabsRects = <String, Rect>{};
  /// Always the Library-side tab-strip rect (position at controller value 0.0).
  Rect? _tabsFlightLibraryRect;
  /// Always the Editor-side tab-strip rect (position at controller value 1.0).
  Rect? _tabsFlightEditorRect;
  bool _tabsFlightActive = false;
  bool _hadTabsInPreviousBuild = false;
  EditorController? _renderedEditorTab;
  EditorController? _renderedSecondaryTab;
  bool _renderedSplitActive = false;
  bool _renderedSplitFocusSecondary = false;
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

  static String _editorTabsCacheKey(EditorController? tab) =>
      tab == null ? 'paged:false' : '${tab.kind.name}:${tab.readerMode}';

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
    // Narrow phones (< 600dp) hide the outer tab bar in single-tab reader mode;
    // tablets (>= 600dp) keep inline tabs in both Annotate and Reader modes.
    if (MediaQuery.sizeOf(context).width < 600) {
      setState(() {});
    } else {
      _recordActiveTabsRect(inLibrary: false, tab: tab);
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
    _renderedSplitActive = workspace.isSplitScreen;
    _renderedSplitFocusSecondary = workspace.splitFocusSecondary;
    _hadTabsInPreviousBuild = workspace.tabs.isNotEmpty;
    _syncObservedReaderModeTab(workspace.activeTab);
    _splitResetController = AnimationController(
      vsync: this,
      duration: MeowoMotion.enterMedium,
    )..addListener(() {
        final t = MeowoMotion.standard.transform(_splitResetController.value);
        final next = ui.lerpDouble(_splitResetFrom, 0.5, t) ?? 0.5;
        workspace.setSplitRatio(next);
      });
    _lastSplitActive = workspace.isSplitScreen;
    _lastSplitHadDoc = workspace.activeTab != null;
    _splitViewShowing = workspace.isSplitScreen;
    _splitTargetActive = workspace.isSplitScreen;
    _splitVeilController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )
      ..addListener(() {
        if (!_splitSwappedAtPeak && _splitVeilController.value >= 0.35) {
          _splitSwappedAtPeak = true;
          if (!mounted) return;
          setState(() {
            _splitViewShowing = _splitTargetActive;
            if (!_splitViewShowing) _closingSplitCompanion = null;
          });
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !_splitFlightActive) return;
            final measuredTo = _measureRectInRoot(
              _splitViewShowing ? _splitOuterTabsSlotKey : _editorTabsSlotKey,
              _shellRootKey,
            );
            if (measuredTo != null &&
                !measuredTo.isEmpty &&
                measuredTo.top >= -2.0) {
              if (_splitViewShowing) {
                _lastSplitOuterTabsRect = measuredTo;
              } else if (workspace.activeTab != null) {
                _cachedEditorTabsRects[_editorTabsCacheKey(
                  workspace.activeTab,
                )] = measuredTo;
              }
              _splitFlightToRect = measuredTo;
            }
          });
        }
      })
      ..addStatusListener((status) {
        if (status != AnimationStatus.completed || !mounted) return;
        setState(() {
          _splitViewShowing = _splitTargetActive;
          _closingSplitCompanion = null;
          _splitFlightActive = false;
          _splitSwappedAtPeak = false;
          if (!_tabsFlightActive) {
            _tabsSlotVisibility.visible = true;
          }
        });
        _recordSplitOuterTabsRect();
      });
    _shellTransitionController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      reverseDuration: const Duration(milliseconds: 210),
      value: startsInDoc ? 1.0 : 0.0,
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed ||
            status == AnimationStatus.dismissed) {
          if (mounted) {
            setState(() {
              if (_tabsFlightActive) {
                _tabsFlightActive = false;
                _tabsSlotVisibility.visible = true;
              }
              if (status == AnimationStatus.dismissed &&
                  workspace.activeTab == null) {
                _renderedEditorTab = null;
                _renderedSecondaryTab = null;
                _renderedSplitActive = false;
                _renderedSplitFocusSecondary = false;
                _retireClosingEditorSnapshot();
              }
            });
            if (status == AnimationStatus.dismissed &&
                workspace.activeTab == null) {
              workspace.releaseBackgroundTabResources();
            }
            _recordActiveTabsRect(
              inLibrary: workspace.activeTab == null,
              tab: workspace.activeTab,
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
    _tabsScrollOffset.dispose();
    _splitVeilController.dispose();
    _splitResetController.dispose();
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
  /// Because [rootKey] lives inside the transition transform and fills the
  /// exact resting shell bounds, this coordinate is mathematically immune to
  /// offscreen Frame-0 warm-up or slide/fade transforms.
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
    EditorController? tab,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final measured = _measureRectInRoot(
        inLibrary ? _libraryTabsSlotKey : _editorTabsSlotKey,
        inLibrary ? _libraryRootKey : _editorRootKey,
      );
      if (measured == null || measured.isEmpty || measured.top < -2.0) return;
      if (inLibrary) {
        _lastLibraryTabsRect = measured;
      } else if (tab != null) {
        _cachedEditorTabsRects[_editorTabsCacheKey(tab)] = measured;
      }
    });
  }

  void _recordSplitOuterTabsRect() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final measured = _measureRectInRoot(
        _splitOuterTabsSlotKey,
        _shellRootKey,
      );
      if (measured != null && !measured.isEmpty && measured.top >= -2.0) {
        _lastSplitOuterTabsRect = measured;
      }
    });
  }

  void _animateSplitReset() {
    unawaited(HapticFeedback.selectionClick());
    if (MeowoMotion.reduce(context) || (workspace.splitRatio - 0.5).abs() < 0.005) {
      _splitResetController.stop();
      workspace.setSplitRatio(0.5);
      return;
    }
    _splitResetFrom = workspace.splitRatio;
    _splitResetController.forward(from: 0.0);
  }

  Future<void> _pickSecondaryDocument(
    BuildContext context,
    EditorController primaryTab,
    EditorController? secondaryTab,
  ) async {
    final l10n = context.l10n;
    final hasCompanionDoc =
        secondaryTab != null &&
        !secondaryTab.isDisposed &&
        !identical(primaryTab, secondaryTab);
    final candidates = [
      for (final doc in workspace.allActiveDocuments)
        if (doc.id != primaryTab.documentId) doc,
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
                      Theme.of(sheetCtx).colorScheme.onSurfaceVariant,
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
                          hasCompanionDoc && doc.id == secondaryTab.documentId;
                      return ListTile(
                        leading: Icon(
                          switch (doc.kind) {
                            DocumentKind.book => Icons.menu_book_outlined,
                            DocumentKind.infinite => Icons.open_with,
                            DocumentKind.outline => Icons.account_tree_outlined,
                            DocumentKind.paged => Icons.description_outlined,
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
                                color: Theme.of(ctx).colorScheme.primary,
                              )
                            : null,
                        onTap: () => Navigator.of(sheetCtx).pop(doc.id),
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
      await _guard(() => workspace.openDocumentInSecondaryPane(pickedId));
    }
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
          final useTabletShell = viewportWidth >= 600;
          final splitActive =
              viewportWidth >= 680 &&
              currentTab != null &&
              workspace.isSplitScreen;
          final reducedNow = MeowoMotion.reduce(context);
          // Capture previous secondary tab BEFORE updating _renderedSecondaryTab
          // so exiting Split Screen keeps the real outgoing right pane visible
          // during the fade-out phase (never flashing to the empty picker).
          final prevRenderedSecondary = _renderedSecondaryTab;
          if ((viewportWidth - _lastTabsViewportWidth).abs() > 1.0 ||
              (viewportHeight - _lastTabsViewportHeight).abs() > 1.0 ||
              (topPadding - _lastTabsTopPadding).abs() > 0.5) {
            _lastTabsViewportWidth = viewportWidth;
            _lastTabsViewportHeight = viewportHeight;
            _lastTabsTopPadding = topPadding;
            _lastLibraryTabsRect = null;
            _lastSplitOuterTabsRect = null;
            _cachedEditorTabsRects.clear();
          }
          // Drive the cohesive Zero-FBO Fade-Through Veil + Flying Tab Strip
          // transition when toggling Split Screen while inside a document.
          final nowInDoc = currentTab != null;
          if (splitActive != _lastSplitActive || nowInDoc != _lastSplitHadDoc) {
            final toggledInWorkspace =
                _lastSplitHadDoc && nowInDoc && (splitActive != _lastSplitActive);
            final wasSplit = _lastSplitActive;
            _lastSplitActive = splitActive;
            _lastSplitHadDoc = nowInDoc;
            _splitTargetActive = splitActive;
            if (reducedNow || !toggledInWorkspace || !useTabletShell) {
              _splitVeilController.stop();
              _splitVeilController.value = 0.0;
              _splitViewShowing = splitActive;
              _splitSwappedAtPeak = false;
              _closingSplitCompanion = null;
              if (_splitFlightActive) {
                _splitFlightActive = false;
                if (!_tabsFlightActive) _tabsSlotVisibility.visible = true;
              }
            } else {
              // Entering or exiting Split Screen on tablet: keep the outgoing
              // view intact for 0.0..0.35 while the surface veil fades to 1.0,
              // swap layout invisibly behind the opaque veil at t == 0.35, and
              // glide the tab strip smoothly horizontally at y == topPadding+5!
              final measuredFrom = _measureRectInRoot(
                wasSplit ? _splitOuterTabsSlotKey : _editorTabsSlotKey,
                _shellRootKey,
              );
              final fallbackTop =
                  topPadding +
                  (MeowoControl.topBarHeight - MeowoControl.tabHeight) / 2.0;
              final fallbackH = MeowoControl.tabHeight + 6.0;
              final splitFallback = Rect.fromLTWH(
                58.0,
                fallbackTop,
                (viewportWidth - 220.0).clamp(180.0, viewportWidth - 58.0),
                fallbackH,
              );
              final editorFallback = Rect.fromLTWH(
                84.0,
                fallbackTop,
                (viewportWidth - 360.0).clamp(180.0, viewportWidth - 84.0),
                fallbackH,
              );
              if (measuredFrom != null &&
                  !measuredFrom.isEmpty &&
                  measuredFrom.top >= -2.0) {
                if (wasSplit) {
                  _lastSplitOuterTabsRect = measuredFrom;
                } else {
                  _cachedEditorTabsRects[_editorTabsCacheKey(currentTab)] =
                      measuredFrom;
                }
              }
              _closingSplitCompanion = !splitActive &&
                      prevRenderedSecondary != null &&
                      !prevRenderedSecondary.isDisposed
                  ? prevRenderedSecondary
                  : null;
              _splitSwappedAtPeak = false;
              _splitFlightFromRect =
                  measuredFrom ?? (wasSplit ? splitFallback : editorFallback);
              _splitFlightToRect = splitActive
                  ? (_lastSplitOuterTabsRect ?? splitFallback)
                  : (_cachedEditorTabsRects[_editorTabsCacheKey(currentTab)] ??
                        editorFallback);
              _splitFlightActive =
                  workspace.tabs.isNotEmpty &&
                  _splitFlightFromRect != null &&
                  _splitFlightToRect != null &&
                  _splitFlightFromRect!.top >= -2.0;
              if (_splitFlightActive) {
                _tabsSlotVisibility.visible = false;
              }
              _splitVeilController.duration = Duration(
                milliseconds: splitActive ? 220 : 210,
              );
              _splitVeilController.forward(from: 0.0);
            }
          }
          final effectiveSplitActive =
              useTabletShell && currentTab != null
                  ? _splitViewShowing
                  : splitActive;
          // On tablets (>= 600dp, both portrait and landscape), merge open tabs
          // directly into the single 48dp document top bar (zero wasted vertical
          // space, unified portrait/landscape UX). Narrow phones (< 600dp) show
          // a single title bar for 1 tab and a compact outer tab bar for 2+.
          final inlineTabsInEditor =
              currentTab != null && !effectiveSplitActive && useTabletShell;
          final hideOuterTabsInNarrowReader =
              !effectiveSplitActive &&
              currentTab != null &&
              currentTab.readerMode &&
              !useTabletShell &&
              workspace.tabs.length <= 1;
          final tabsInsideLibrary =
              currentTab == null &&
              workspace.tabs.isNotEmpty &&
              useTabletShell;
          final l10n = context.l10n;
          Widget buildTabsBar({
            Key? barKey,
            required bool inline,
            bool showLibraryTab = true,
            bool showSplitActions = true,
            bool showSaveIndicator = true,
            bool includeTopSafeArea = true,
            bool forceSplitChrome = false,
            GlobalKey? tabsStripKey,
            Animation<double>? tabsVisibility,
          }) => _TabsBar(
            key: barKey ?? const ValueKey('meowo-tabs-bar'),
            workspace: workspace,
            inline: inline,
            showLibraryTab: showLibraryTab,
            showSplitActions: showSplitActions,
            showSaveIndicator: showSaveIndicator,
            includeTopSafeArea: includeTopSafeArea,
            forceSplitChrome: forceSplitChrome,
            tabsStripKey: tabsStripKey,
            tabsVisibility: tabsVisibility,
            scrollOffsetNotifier: _tabsScrollOffset,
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
            onResetSplit: _animateSplitReset,
            onPickSplitDocument: currentTab != null
                ? () => unawaited(
                    _pickSecondaryDocument(context, currentTab, companionTab),
                  )
                : null,
          );
          if (currentTab != null && currentTab.documentId != _lastActiveDocId) {
            _lastActiveDocId = currentTab.documentId;
          } else if (currentTab == null) {
            _lastActiveDocId = null;
          }
          // Keep live editor controller synced while active; clear safely if
          // disposed (e.g. closing the last tab). Also snapshot split state so
          // exiting Split Screen to Home keeps the full split layout (including
          // a Split Library Picker pane) intact during the fade-out phase.
          if (currentTab != null) {
            _renderedEditorTab = currentTab;
            _renderedSecondaryTab = companionTab;
            _renderedSplitActive = effectiveSplitActive;
            _renderedSplitFocusSecondary = workspace.splitFocusSecondary;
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
              _renderedSplitActive &&
              viewportWidth >= 680;
          final hideRedundantSinglePhoneTab =
              !useTabletShell &&
              currentTab != null &&
              workspace.tabs.length == 1 &&
              !workspace.isSplitScreen;
          // On tablet (>= 600dp), Home, Single-Pane Editor, and Split Screen
          // each host their own 48dp top tab bar inside their full-screen layer
          // so Split <-> Home and Editor <-> Home transitions never jump by the
          // outer tab bar height or shift MediaQuery top padding on Frame 0.
          final showOuterTabsBar =
              !useTabletShell &&
              workspace.tabs.isNotEmpty &&
              !hideOuterTabsInNarrowReader &&
              !hideRedundantSinglePhoneTab;
          final shellViewKey = currentTab == null
              ? 'shell-library'
              : 'shell-workspace';
          if (_tabsFlightActive &&
              (!useTabletShell || effectiveSplitActive || workspace.tabs.isEmpty)) {
            _tabsFlightActive = false;
            if (!_splitFlightActive) _tabsSlotVisibility.visible = true;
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

            final refTab = currentTab ?? _renderedEditorTab;
            final refCacheKey = _editorTabsCacheKey(refTab);
            var connectTabs =
                !reducedNow &&
                !splitActive &&
                useTabletShell &&
                workspace.tabs.isNotEmpty &&
                _hadTabsInPreviousBuild &&
                _shellTransition != _ShellTransitionKind.closeDocument;
            Rect? measuredFrom;
            if (connectTabs && !_tabsFlightActive) {
              measuredFrom = _measureRectInRoot(
                enteringDoc
                    ? _libraryTabsSlotKey
                    : (outgoingWasSplit
                          ? _splitOuterTabsSlotKey
                          : _editorTabsSlotKey),
                enteringDoc ? _libraryRootKey : _editorRootKey,
              );
              // When leaving Book Reader with immersive chrome hidden, skip
              // flight so tabs never swoop in from above the viewport.
              if (!enteringDoc &&
                  (measuredFrom == null ||
                      measuredFrom.isEmpty ||
                      measuredFrom.top < -2.0)) {
                connectTabs = false;
              }
            }
            if (connectTabs) {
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
                  topPadding +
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
              final splitFallback = Rect.fromLTWH(
                58.0,
                fallbackTop,
                (viewportWidth - 220.0).clamp(180.0, viewportWidth - 58.0),
                fallbackHeight,
              );
              final editorFallback = Rect.fromLTWH(
                84.0,
                fallbackTop,
                (viewportWidth - 360.0).clamp(180.0, viewportWidth - 84.0),
                fallbackHeight,
              );
              if (measuredFrom != null &&
                  !measuredFrom.isEmpty &&
                  measuredFrom.top >= -2.0) {
                if (enteringDoc) {
                  _lastLibraryTabsRect = measuredFrom;
                } else if (outgoingWasSplit) {
                  _lastSplitOuterTabsRect = measuredFrom;
                } else {
                  _cachedEditorTabsRects[refCacheKey] = measuredFrom;
                }
              }
              _tabsFlightLibraryRect = _lastLibraryTabsRect ?? libFallback;
              _tabsFlightEditorRect = outgoingWasSplit
                  ? (_lastSplitOuterTabsRect ?? splitFallback)
                  : (_cachedEditorTabsRects[refCacheKey] ?? editorFallback);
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
                _renderedSplitActive = false;
                _renderedSplitFocusSecondary = false;
                _retireClosingEditorSnapshot();
                workspace.releaseBackgroundTabResources();
              }
            } else if (enteringDoc) {
              _pendingReturnReverse = false;
              _shellTransitionController.duration = Duration(
                milliseconds: useTabletShell ? 240 : 220,
              );
              if (_shellTransitionController.isDismissed) {
                _pendingEnterForward = true;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted || !_pendingEnterForward) return;
                  _pendingEnterForward = false;
                  if (workspace.activeTab != null &&
                      !MeowoMotion.reduce(context)) {
                    // Measure the exact newly laid-out destination rect on
                    // Frame 0 BEFORE starting the flight animation so there
                    // is zero mid-air or landing snap across any doc type.
                    if (_tabsFlightActive) {
                      final measuredEd = _measureRectInRoot(
                        _editorTabsSlotKey,
                        _editorRootKey,
                      );
                      if (measuredEd != null &&
                          !measuredEd.isEmpty &&
                          measuredEd.top >= -2.0) {
                        _cachedEditorTabsRects[_editorTabsCacheKey(
                          workspace.activeTab,
                        )] = measuredEd;
                        _tabsFlightEditorRect = measuredEd;
                      }
                    }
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
                _renderedSplitActive = false;
                _renderedSplitFocusSecondary = false;
                _retireClosingEditorSnapshot();
                workspace.releaseBackgroundTabResources();
              } else {
                _shellTransitionController.reverseDuration = Duration(
                  milliseconds:
                      _shellTransition == _ShellTransitionKind.closeDocument
                          ? 180
                          : (useTabletShell ? 215 : 200),
                );
                if (_shellTransitionController.isCompleted) {
                  _pendingReturnReverse = true;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!mounted || !_pendingReturnReverse) return;
                    _pendingReturnReverse = false;
                    if (workspace.activeTab == null &&
                        !MeowoMotion.reduce(context)) {
                      // Measure the exact woken Library tab-strip rect BEFORE
                      // starting reverse() so landing is subpixel-accurate.
                      if (_tabsFlightActive) {
                        final measuredLib = _measureRectInRoot(
                          _libraryTabsSlotKey,
                          _libraryRootKey,
                        );
                        if (measuredLib != null &&
                            !measuredLib.isEmpty &&
                            measuredLib.top >= -2.0) {
                          _lastLibraryTabsRect = measuredLib;
                          _tabsFlightLibraryRect = measuredLib;
                        }
                      }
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
            _recordActiveTabsRect(inLibrary: false, tab: currentTab);
          } else if (useTabletShell && effectiveSplitActive) {
            _recordSplitOuterTabsRect();
          }

          // Library stays persistently mounted (Offstage when resting in
          // Editor) so returning to Library never re-mounts the grid, never
          // evicts decoded cover textures, and preserves scroll position.
          final showLibraryLayer =
              currentTab == null || !_shellTransitionController.isCompleted;
          final showLibraryTabs =
              workspace.tabs.isNotEmpty &&
              useTabletShell &&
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
          final rawCompanion = currentTab != null
              ? (companionTab ??
                    (effectiveSplitActive && !splitActive
                        ? _closingSplitCompanion
                        : null))
              : _renderedSecondaryTab;
          final displayCompanion =
              rawCompanion != null && !rawCompanion.isDisposed
                  ? rawCompanion
                  : null;
          final hasCompanionDoc =
              displayCompanion != null &&
              !identical(displayTab, displayCompanion);
          final displaySplitActive =
              viewportWidth >= 680 &&
              displayTab != null &&
              (currentTab != null ? effectiveSplitActive : _renderedSplitActive);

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
              final rightFocused = currentTab != null
                  ? workspace.splitFocusSecondary
                  : _renderedSplitFocusSecondary;
              final splitPanes = LayoutBuilder(
                key: const ValueKey('meowo-split-view'),
                builder: (context, constraints) {
                  final totalWidth = constraints.maxWidth > 0
                      ? constraints.maxWidth
                      : viewportWidth;

                  return ValueListenableBuilder<double>(
                    valueListenable: workspace.splitRatioNotifier,
                    builder: (context, splitRatio, _) {
                      const dividerW = 14.0;
                      final usableW = math.max(0.0, totalWidth - dividerW);
                      final targetRightW =
                          (usableW * (1.0 - splitRatio))
                              .clamp(math.min(180.0, usableW), usableW)
                              .toDouble();
                      final leftPane = Listener(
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
                      );
                      final dividerWidget = MouseRegion(
                        cursor: SystemMouseCursors.resizeColumn,
                        child: GestureDetector(
                          key: const ValueKey('split-screen-divider'),
                          behavior: HitTestBehavior.opaque,
                          onDoubleTap: _animateSplitReset,
                          onHorizontalDragStart: (_) {
                            _splitResetController.stop();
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
                            width: dividerW,
                            color: scheme.surfaceContainerHighest.withValues(
                              alpha: 0.72,
                            ),
                            child: Center(
                              child: Container(
                                width: 3,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: scheme.outline.withValues(alpha: 0.55),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                      final rightPane = Listener(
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
                                            .openDocumentInSecondaryPane(docId),
                                      ),
                                      onCreateNote: (title, kind, bg) => _guard(
                                        () => workspace
                                            .createDocumentInSecondaryPane(
                                              title: title,
                                              kind: kind,
                                              background: bg,
                                            ),
                                      ),
                                      onCloseSplit: () => unawaited(
                                        _guard(workspace.closeSplitScreenAsync),
                                      ),
                                    ),
                            ),
                          ],
                        ),
                      );
                      return Row(
                        children: [
                          Expanded(child: leftPane),
                          dividerWidget,
                          SizedBox(width: targetRightW, child: rightPane),
                        ],
                      );
                    },
                  );
                },
              );
              editorSurface = KeyedSubtree(
                key: _editorRootKey,
                child: Column(
                  children: [
                    buildTabsBar(
                      inline: false,
                      forceSplitChrome: currentTab == null || !splitActive,
                      tabsStripKey: _splitOuterTabsSlotKey,
                      tabsVisibility: _tabsSlotVisibility,
                    ),
                    Expanded(
                      child: MediaQuery.removePadding(
                        context: context,
                        removeTop: true,
                        child: splitPanes,
                      ),
                    ),
                  ],
                ),
              );
            } else {
              final displayInlineTabs =
                  useTabletShell &&
                  !displaySplitActive &&
                  workspace.tabs.isNotEmpty;
              final Widget? editorTabs = displayInlineTabs
                  ? buildTabsBar(
                      inline: true,
                      showLibraryTab: false,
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
                  hideTitleInTopBar: showOuterTabsBar,
                  leadingTabsSlot: editorTabs,
                ),
              );
            }
          }

          final showEditorLayer =
              editorSurface != null &&
              (currentTab != null || !_shellTransitionController.isDismissed);

          // Narrow phones (< 600dp) use classic zero-FBO horizontal parallax
          // push/pop. Tablets (>= 600dp, both portrait and landscape) use
          // zero-FBO Material 3 Fade-Through + exact subpixel flying tabs.
          final usePhoneParallaxSlide =
              !useTabletShell && !isCloseTransition && !useExitSnapshot;
          final useTabletFadeThrough = useTabletShell;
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
              body: Stack(
                key: _shellRootKey,
                fit: StackFit.expand,
                children: [
                  Column(
                    children: [
                      MeowoReveal(
                        visible: showOuterTabsBar,
                        enterDuration: useTabletShell
                            ? Duration.zero
                            : MeowoMotion.enterFast,
                        exitDuration: useTabletShell
                            ? Duration.zero
                            : MeowoMotion.exitFast,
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
                            Positioned.fill(
                              child: IgnorePointer(
                                child: AnimatedBuilder(
                                  animation: _shellCurve,
                                  child: RepaintBoundary(
                                    child: Material(
                                      color: Colors.transparent,
                                      child: buildTabsBar(
                                        barKey: const ValueKey(
                                          'meowo-tabs-flight',
                                        ),
                                        inline: true,
                                        showLibraryTab: false,
                                        showSplitActions: false,
                                        showSaveIndicator: false,
                                      ),
                                    ),
                                  ),
                                  builder: (context, child) {
                                    final libRect = _tabsFlightLibraryRect!;
                                    final edRect = _tabsFlightEditorRect!;
                                    final t = _shellCurve.value.clamp(0.0, 1.0);
                                    final rect = Rect.lerp(libRect, edRect, t)!;
                                    return Stack(
                                      children: [
                                        Positioned(
                                          left: rect.left,
                                          top: rect.top,
                                          width: rect.width,
                                          height: rect.height,
                                          child: child!,
                                        ),
                                      ],
                                    );
                                  },
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
                  // Zero-FBO Material 3 Fade-Through veil for Split Screen
                  // enter & exit: hides responsive breakpoint switches (760dp
                  // floating dock / 1040dp Nav Panel / outer<->inline chrome)
                  // seamlessly behind an opaque peak while tabs glide above!
                  Positioned.fill(
                    child: IgnorePointer(
                      child: AnimatedBuilder(
                        animation: _splitVeilController,
                        builder: (context, _) {
                          if (!_splitVeilController.isAnimating) {
                            return const SizedBox.shrink();
                          }
                          final t = _splitVeilController.value;
                          final double alpha;
                          if (t < 0.35) {
                            alpha = Curves.easeInCubic.transform(
                              (t / 0.35).clamp(0.0, 1.0),
                            );
                          } else {
                            alpha =
                                1.0 -
                                Curves.easeOutCubic.transform(
                                  ((t - 0.35) / 0.65).clamp(0.0, 1.0),
                                );
                          }
                          final clamped = alpha.clamp(0.0, 1.0);
                          if (clamped <= 0.002) return const SizedBox.shrink();
                          return ColoredBox(
                            color: pageColor.withValues(alpha: clamped),
                          );
                        },
                      ),
                    ),
                  ),
                  if (_splitFlightActive &&
                      _splitFlightFromRect != null &&
                      _splitFlightToRect != null &&
                      workspace.tabs.isNotEmpty)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: AnimatedBuilder(
                          animation: _splitVeilController,
                          child: RepaintBoundary(
                            child: Material(
                              color: Colors.transparent,
                              child: buildTabsBar(
                                barKey: const ValueKey('meowo-split-tabs-flight'),
                                inline: true,
                                showLibraryTab: false,
                                showSplitActions: false,
                                showSaveIndicator: false,
                              ),
                            ),
                          ),
                          builder: (context, child) {
                            final fromRect = _splitFlightFromRect!;
                            final toRect = _splitFlightToRect!;
                            final t = Curves.easeOutCubic.transform(
                              _splitVeilController.value.clamp(0.0, 1.0),
                            );
                            final rect = Rect.lerp(fromRect, toRect, t)!;
                            return Stack(
                              children: [
                                Positioned(
                                  left: rect.left,
                                  top: rect.top,
                                  width: rect.width,
                                  height: rect.height,
                                  child: child!,
                                ),
                              ],
                            );
                          },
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
