import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../features/editor/asset_cache.dart';
import '../features/editor/editor_controller.dart';
import '../features/editor/editor_screen.dart';
import '../features/library/library_screen.dart';
import '../l10n/error_text.dart';
import '../l10n/l10n.dart';
import '../platform/dynamic_color.dart';
import '../platform/open_temp_cleanup.dart';
import '../ui/motion.dart';
import '../ui/surfaces.dart';
import '../ui/theme.dart';
import '../ui/tokens.dart';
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
    return ListenableBuilder(
      listenable: widget.workspace.themeLocaleListenable,
      builder: (context, _) => MaterialApp(
        onGenerateTitle: (context) => context.l10n.appTitle,
        debugShowCheckedModeBanner: false,
        locale: widget.workspace.locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        theme: MeowoTheme.light(dynamicPalette: palette),
        darkTheme: MeowoTheme.dark(dynamicPalette: palette),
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

class _MeowoShellState extends State<MeowoShell> {
  static final Listenable _idleTabListenable = ChangeNotifier();
  late final AppLifecycleListener _lifecycle;
  final GlobalKey<EditorScreenState> _editorKey = GlobalKey<EditorScreenState>();
  String _lastShellKey = 'shell-library';
  String? _lastActiveDocId;
  _ShellTransitionKind _shellTransition = _ShellTransitionKind.enterDocument;
  bool _pendingCloseToLibrary = false;
  bool _legacyNoticeScheduled = false;
  Timer? _openTempCleanupTimer;
  bool _openTempCleanupInFlight = false;
  DateTime? _lastOpenTempCleanupStartedAt;
  bool _flushedForBackground = false;

  WorkspaceController get workspace => widget.workspace;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
          if (!_flushedForBackground) {
            _flushedForBackground = true;
            unawaited(workspace.flushAllTabs());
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
        return saved ? AppExitResponse.exit : AppExitResponse.cancel;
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
  void dispose() {
    _openTempCleanupTimer?.cancel();
    _openTempCleanupTimer = null;
    _lifecycle.dispose();
    super.dispose();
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
    return ListenableBuilder(
      listenable: workspace,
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
              companionTab != null &&
              !identical(currentTab, companionTab);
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
              viewportWidth >= 900;
          final l10n = context.l10n;
          Widget buildTabsBar({
            required bool inline,
            bool showLibraryTab = true,
          }) => _TabsBar(
            key: const ValueKey('meowo-tabs-bar'),
            workspace: workspace,
            inline: inline,
            showLibraryTab: showLibraryTab,
            onShowLibrary: () => _guard(workspace.showLibrary),
            onActivate: (tab) => _guard(() async {
              final current = workspace.activeTab;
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
                if (workspace.activeTab?.documentId == _lastActiveDocId) {
                  _editorKey.currentState?.clearOutgoingTabSnapshot();
                }
              }
            }),
            onClose: (tab) => _guard(() async {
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
              }
              try {
                await workspace.closeTab(tab);
              } finally {
                if (workspace.activeTab != null) {
                  _pendingCloseToLibrary = false;
                }
                if (workspace.activeTab == null ||
                    workspace.activeTab?.documentId == _lastActiveDocId) {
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
          Widget body;
          if (currentTab == null) {
            body = LibraryScreen(
              workspace: workspace,
              topTabsBar: tabsInsideLibrary
                  ? buildTabsBar(inline: false, showLibraryTab: false)
                  : null,
            );
          } else if (splitActive) {
            final leftFlex = (workspace.splitRatio * 1000).round().clamp(250, 750);
            final rightFlex = 1000 - leftFlex;
            body = LayoutBuilder(
              key: const ValueKey('meowo-split-view'),
              builder: (context, constraints) {
                final totalWidth = constraints.maxWidth > 0
                    ? constraints.maxWidth
                    : viewportWidth;
                return Row(
                  children: [
                    Expanded(
                      flex: leftFlex,
                      child: EditorScreen(
                        key: _editorKey,
                        controller: currentTab,
                        workspace: workspace,
                      ),
                    ),
                    MouseRegion(
                      cursor: SystemMouseCursors.resizeColumn,
                      child: GestureDetector(
                        key: const ValueKey('split-screen-divider'),
                        behavior: HitTestBehavior.opaque,
                        onHorizontalDragUpdate: (details) {
                          if (totalWidth <= 0) return;
                          workspace.setSplitRatio(
                            workspace.splitRatio + details.delta.dx / totalWidth,
                          );
                        },
                        child: Container(
                          width: 10,
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest,
                          child: Center(
                            child: Container(
                              width: 3,
                              height: 36,
                              decoration: BoxDecoration(
                                color: Theme.of(context)
                                    .colorScheme
                                    .outline
                                    .withValues(alpha: 0.6),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      flex: rightFlex,
                      child: EditorScreen(
                        key: ValueKey('meowo-split-secondary-${companionTab.documentId}'),
                        controller: companionTab,
                        workspace: workspace,
                      ),
                    ),
                  ],
                );
              },
            );
          } else {
            body = EditorScreen(
              key: _editorKey,
              controller: currentTab,
              workspace: workspace,
              leadingTabsSlot: inlineTabsInEditor
                  ? buildTabsBar(inline: true)
                  : null,
            );
          }
          final hideRedundantSinglePhoneTab =
              MediaQuery.sizeOf(context).width < 600 &&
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
          if (shellViewKey != _lastShellKey) {
            if (shellViewKey == 'shell-workspace') {
              _shellTransition = _ShellTransitionKind.enterDocument;
              _pendingCloseToLibrary = false;
            } else {
              _shellTransition = _pendingCloseToLibrary
                  ? _ShellTransitionKind.closeDocument
                  : _ShellTransitionKind.returnToLibrary;
              _pendingCloseToLibrary = false;
            }
            _lastShellKey = shellViewKey;
          }
          return PopScope(
            canPop: currentTab == null && !importing,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop || importing) return;
              if (currentTab != null) {
                if (_editorKey.currentState?.handleBack() ?? false) {
                  return;
                }
                unawaited(_guard(workspace.showLibrary));
              }
            },
            child: Scaffold(
              body: SafeArea(
                child: Column(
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
                      child: Builder(
                        builder: (context) {
                          final reduced = MeowoMotion.reduce(context);
                          final transition = _shellTransition;
                          final outgoingOnTop =
                              transition != _ShellTransitionKind.enterDocument;
                          final duration = reduced
                              ? MeowoMotion.exitFast
                              : switch (transition) {
                                  _ShellTransitionKind.enterDocument =>
                                    const Duration(milliseconds: 320),
                                  _ShellTransitionKind.returnToLibrary =>
                                    const Duration(milliseconds: 260),
                                  _ShellTransitionKind.closeDocument =>
                                    const Duration(milliseconds: 250),
                                };
                          return AnimatedSwitcher(
                            duration: duration,
                            reverseDuration: duration,
                            switchInCurve: MeowoMotion.standard,
                            switchOutCurve: MeowoMotion.standard,
                            layoutBuilder: (currentChild, previousChildren) {
                              return Stack(
                                fit: StackFit.expand,
                                children: outgoingOnTop
                                    ? [?currentChild, ...previousChildren]
                                    : [...previousChildren, ?currentChild],
                              );
                            },
                            transitionBuilder: (child, animation) {
                              final isIncoming =
                                  child.key == ValueKey(shellViewKey);
                              if (reduced) {
                                return IgnorePointer(
                                  ignoring: !isIncoming,
                                  child: FadeTransition(
                                    opacity: animation,
                                    child: child,
                                  ),
                                );
                              }
                              return IgnorePointer(
                                ignoring: !isIncoming,
                                child: AnimatedBuilder(
                                  animation: animation,
                                  child: child,
                                  builder: (context, content) {
                                    final t = animation.value.clamp(0.0, 1.0);
                                    if (transition ==
                                        _ShellTransitionKind.enterDocument) {
                                      if (isIncoming) {
                                        // Document lifts forward & expands out
                                        // of a soft rounded frame into full view.
                                        final scale = 0.91 + 0.09 * t;
                                        final dy = (1.0 - t) * 32.0;
                                        final opacity = (t / 0.50).clamp(
                                          0.0,
                                          1.0,
                                        );
                                        final radius = (1.0 - t) * 26.0;
                                        return Opacity(
                                          opacity: opacity,
                                          child: Transform.translate(
                                            offset: Offset(0, dy),
                                            child: Transform.scale(
                                              scale: scale,
                                              child: radius > 0.5
                                                  ? ClipRSuperellipse(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            radius,
                                                          ),
                                                      child: content,
                                                    )
                                                  : content,
                                            ),
                                          ),
                                        );
                                      }
                                      // Library gently recedes behind.
                                      final scale = 0.955 + 0.045 * t;
                                      return Opacity(
                                        opacity: (t / 0.65).clamp(0.0, 1.0),
                                        child: Transform.scale(
                                          scale: scale,
                                          child: content,
                                        ),
                                      );
                                    }

                                    // Returning to Library OR Closing the last
                                    // document tab: outgoing document stays on
                                    // top and visibly tucks/contracts away.
                                    final isClose =
                                        transition ==
                                        _ShellTransitionKind.closeDocument;
                                    if (!isIncoming) {
                                      // `t` goes 1.0 -> 0.0 for outgoing child.
                                      final progress = 1.0 - t;
                                      final minScale = isClose ? 0.85 : 0.90;
                                      final maxDrop = isClose ? 48.0 : 28.0;
                                      final scale =
                                          1.0 - (1.0 - minScale) * progress;
                                      final dy = maxDrop * progress;
                                      final radius =
                                          (isClose ? 30.0 : 24.0) * progress;
                                      final opacity =
                                          (1.0 -
                                                  (progress /
                                                          (isClose
                                                              ? 0.65
                                                              : 0.72))
                                                      .clamp(0.0, 1.0))
                                              .clamp(0.0, 1.0);
                                      return Opacity(
                                        opacity: opacity,
                                        child: Transform.translate(
                                          offset: Offset(0, dy),
                                          child: Transform.scale(
                                            scale: scale,
                                            child: radius > 0.5
                                                ? ClipRSuperellipse(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          radius,
                                                        ),
                                                    child: content,
                                                  )
                                                : content,
                                          ),
                                        ),
                                      );
                                    }
                                    // Library rises forward from behind.
                                    final scale = 0.955 + 0.045 * t;
                                    final opacity = (0.25 + 0.75 * t).clamp(
                                      0.0,
                                      1.0,
                                    );
                                    return Opacity(
                                      opacity: opacity,
                                      child: Transform.scale(
                                        scale: scale,
                                        child: content,
                                      ),
                                    );
                                  },
                                ),
                              );
                            },
                            child: KeyedSubtree(
                              key: ValueKey(shellViewKey),
                              child: body,
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        final Listenable listenable;
        if (activeTab == null) {
          listenable = _idleTabListenable;
        } else if (secondaryTab != null &&
            !identical(activeTab, secondaryTab)) {
          listenable = Listenable.merge([activeTab, secondaryTab]);
        } else {
          listenable = activeTab;
        }
        return ListenableBuilder(
          listenable: listenable,
          builder: (context, _) =>
              buildShell(context, workspace.activeTab, workspace.secondaryTab),
        );
      },
    );
  }
}

class _TabsBar extends StatefulWidget {
  const _TabsBar({
    super.key,
    required this.workspace,
    this.inline = false,
    this.showLibraryTab = true,
    required this.onShowLibrary,
    required this.onActivate,
    required this.onClose,
    required this.onToggleSplit,
    required this.onSwapSplit,
  });

  final WorkspaceController workspace;
  final bool inline;
  final bool showLibraryTab;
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
    widget.workspace.addListener(_onWorkspaceChanged);
  }

  @override
  void didUpdateWidget(covariant _TabsBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspace != widget.workspace) {
      oldWidget.workspace.removeListener(_onWorkspaceChanged);
      widget.workspace.addListener(_onWorkspaceChanged);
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
    widget.workspace.removeListener(_onWorkspaceChanged);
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
          child: LayoutBuilder(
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
                    : (widget.inline && count == 1 ? 340.0 : 220.0);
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
          ),
        ),
        if (MediaQuery.sizeOf(context).width >= 680 &&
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
        ],
      ],
    );
    if (widget.inline) {
      return row;
    }
    return Material(
      color: widget.showLibraryTab
          ? scheme.surface
          : scheme.surfaceContainerLow.withValues(alpha: 0.65),
      child: Container(
        constraints: const BoxConstraints(minHeight: MeowoControl.topBarHeight),
        padding: EdgeInsetsDirectional.fromSTEB(
          widget.showLibraryTab ? 6 : 24,
          4,
          widget.showLibraryTab ? 6 : 24,
          4,
        ),
        decoration: widget.showLibraryTab
            ? null
            : BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: MeowoSurface.dividerColor(scheme),
                    width: 0.8,
                  ),
                ),
              ),
        child: row,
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
    final tabShape = MeowoSurface.superellipse(
      12,
      side: active
          ? BorderSide(
              color: MeowoSurface.dividerColor(scheme),
              width: 0.85,
            )
          : (secondary
                ? BorderSide(
                    color: scheme.secondary.withValues(alpha: 0.35),
                    width: 0.9,
                  )
                : BorderSide.none),
    );
    return Material(
      key: active ? _activeTabKey : null,
      color: Colors.transparent,
      shape: tabShape,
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
            decoration: ShapeDecoration(
              color: active
                  ? MeowoSurface.cardColor(scheme)
                  : (secondary
                        ? scheme.secondaryContainer.withValues(alpha: 0.55)
                        : scheme.onSurface.withValues(alpha: 0.04)),
              shape: tabShape,
              shadows: active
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

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.animateIn ? MeowoMotion.enterFast : Duration.zero,
      value: widget.animateIn ? 0.0 : 1.0,
    );
    if (widget.animateIn) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.animateIn && _controller.isCompleted) return widget.child;
    final curved = CurvedAnimation(
      parent: _controller,
      curve: MeowoMotion.standard,
    );
    return SizeTransition(
      sizeFactor: curved,
      axis: Axis.horizontal,
      alignment: AlignmentDirectional.centerStart,
      child: FadeTransition(opacity: curved, child: widget.child),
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
    _controller.reverse();
  }

  @override
  void dispose() {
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
    final curved = CurvedAnimation(
      parent: _controller,
      curve: MeowoMotion.standard,
      reverseCurve: MeowoMotion.exit,
    );
    return IgnorePointer(
      child: ExcludeSemantics(
        child: SizeTransition(
          sizeFactor: curved,
          axis: Axis.horizontal,
          alignment: AlignmentDirectional.centerStart,
          child: FadeTransition(
            opacity: curved,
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
                  color: scheme.surfaceContainerLowest,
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
