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

class _MeowoShellState extends State<MeowoShell> {
  late final AppLifecycleListener _lifecycle;
  final GlobalKey<EditorScreenState> _editorKey = GlobalKey<EditorScreenState>();
  String _lastShellKey = 'shell-library';
  String? _lastActiveDocId;
  int _lastTabIndex = -1;
  int _tabSwitchDirection = 1;
  bool _returningToLibrary = false;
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
          final hideTabs =
              !splitActive && currentTab != null && currentTab.readerMode;
          final inlineTabsInEditor =
              currentTab != null &&
              !hideTabs &&
              !splitActive &&
              viewportWidth >= 760;
          final l10n = context.l10n;
          Widget buildTabsBar({required bool inline}) => _TabsBar(
            key: const ValueKey('meowo-tabs-bar'),
            workspace: workspace,
            inline: inline,
            onShowLibrary: () => _guard(workspace.showLibrary),
            onActivate: (tab) => _guard(() async {
              final willSwitch =
                  tab != workspace.activeTab &&
                  !identical(tab, workspace.secondaryTab);
              if (willSwitch) {
                _editorKey.currentState?.captureOutgoingTabSnapshot();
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
              final closingActiveWithRemaining =
                  identical(tab, workspace.activeTab) &&
                  workspace.tabs.length > 1;
              if (closingActiveWithRemaining) {
                _editorKey.currentState?.captureOutgoingTabSnapshot();
              }
              try {
                await workspace.closeTab(tab);
              } finally {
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
          final currentTabIndex = currentTab == null
              ? -1
              : workspace.tabs.indexOf(currentTab);
          if (currentTab != null && currentTab.documentId != _lastActiveDocId) {
            if (_lastActiveDocId != null &&
                currentTabIndex >= 0 &&
                _lastTabIndex >= 0) {
              _tabSwitchDirection = currentTabIndex >= _lastTabIndex ? 1 : -1;
            }
            _lastActiveDocId = currentTab.documentId;
            _lastTabIndex = currentTabIndex;
          } else if (currentTab == null) {
            _lastActiveDocId = null;
            _lastTabIndex = -1;
          }
          Widget body;
          if (currentTab == null) {
            body = LibraryScreen(workspace: workspace);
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
                        tabSwitchDirection: _tabSwitchDirection,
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
              tabSwitchDirection: _tabSwitchDirection,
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
              !hideTabs &&
              !hideRedundantSinglePhoneTab &&
              !inlineTabsInEditor;
          final shellViewKey = currentTab == null
              ? 'shell-library'
              : 'shell-workspace';
          if (shellViewKey != _lastShellKey) {
            _returningToLibrary = shellViewKey == 'shell-library';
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
                          final returning = _returningToLibrary;
                          return AnimatedSwitcher(
                            duration: reduced
                                ? MeowoMotion.exitFast
                                : MeowoMotion.enterMedium,
                            reverseDuration: MeowoMotion.exitFast,
                            switchInCurve: MeowoMotion.standard,
                            switchOutCurve: MeowoMotion.exit,
                            transitionBuilder: (child, animation) {
                              if (reduced) {
                                return FadeTransition(
                                  opacity: animation,
                                  child: child,
                                );
                              }
                              final isIncoming =
                                  child.key == ValueKey(shellViewKey);
                              final beginScale = returning
                                  ? (isIncoming ? 1.02 : 0.97)
                                  : (isIncoming ? 0.965 : 1.015);
                              final beginDy = returning
                                  ? (isIncoming ? -0.015 : 0.02)
                                  : (isIncoming ? 0.025 : -0.01);
                              return FadeTransition(
                                opacity: animation,
                                child: SlideTransition(
                                  position: Tween<Offset>(
                                    begin: Offset(0, beginDy),
                                    end: Offset.zero,
                                  ).animate(animation),
                                  child: ScaleTransition(
                                    scale: Tween<double>(
                                      begin: beginScale,
                                      end: 1.0,
                                    ).animate(animation),
                                    child: child,
                                  ),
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

        if (activeTab == null) {
          return buildShell(context, null, null);
        }
        final listenable = secondaryTab != null && !identical(activeTab, secondaryTab)
            ? Listenable.merge([activeTab, secondaryTab])
            : activeTab;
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
    required this.onShowLibrary,
    required this.onActivate,
    required this.onClose,
    required this.onToggleSplit,
    required this.onSwapSplit,
  });

  final WorkspaceController workspace;
  final bool inline;
  final VoidCallback onShowLibrary;
  final ValueChanged<EditorController> onActivate;
  final ValueChanged<EditorController> onClose;
  final VoidCallback onToggleSplit;
  final VoidCallback onSwapSplit;

  @override
  State<_TabsBar> createState() => _TabsBarState();
}

class _TabsBarState extends State<_TabsBar> {
  final GlobalKey _activeTabKey = GlobalKey();
  EditorController? _lastActive;
  int _lastCount = -1;

  void _scheduleEnsureActiveVisible() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _activeTabKey.currentContext;
      if (target == null) return;
      unawaited(
        Scrollable.ensureVisible(
          target,
          alignment: 0.5,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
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
    if (_lastActive != workspace.activeTab || _lastCount != workspace.tabs.length) {
      _lastActive = workspace.activeTab;
      _lastCount = workspace.tabs.length;
      _scheduleEnsureActiveVisible();
    }
    final row = Row(
      children: [
        if (!widget.inline) ...[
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
                      duration: MeowoMotion.exitFast,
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
                            size: 18,
                            color: workspace.activeTab == null
                                ? scheme.onPrimaryContainer
                                : scheme.onSurfaceVariant,
                          ),
                          if (!narrow) ...[
                            const SizedBox(width: 6),
                            ExcludeSemantics(
                              child: Text(
                                l10n.libraryTab,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: workspace.activeTab == null
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                  color: workspace.activeTab == null
                                      ? scheme.onPrimaryContainer
                                      : scheme.onSurface,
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
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final tab in workspace.tabs)
                      Padding(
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
                  ],
                ),
              );
            },
          ),
        ),
        if (MediaQuery.sizeOf(context).width >= 680 &&
            workspace.activeTab != null &&
            (!workspace.readOnly || workspace.tabs.length >= 2)) ...[
          const SizedBox(height: 20, child: VerticalDivider(width: 1)),
          if (workspace.isSplitScreen)
            IconButton(
              key: const ValueKey('tabs-split-swap'),
              tooltip: l10n.splitScreenSwap,
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              onPressed: importing ? null : widget.onSwapSplit,
              icon: const Icon(Icons.swap_horiz),
            ),
          IconButton(
            key: const ValueKey('tabs-split-toggle'),
            tooltip: workspace.isSplitScreen
                ? l10n.splitScreenClose
                : l10n.splitScreenOpen,
            visualDensity: VisualDensity.compact,
            iconSize: 18,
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
      color: scheme.surface,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsetsDirectional.fromSTEB(6, 3, 6, 2),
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
    return Material(
      key: active ? _activeTabKey : null,
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        button: true,
        enabled: !importing,
        selected: active || secondary,
        label: tab.meta.title,
        child: InkWell(
          onTap: importing ? null : () => widget.onActivate(tab),
          child: AnimatedContainer(
            duration: MeowoMotion.exitFast,
            curve: MeowoMotion.standard,
            constraints: BoxConstraints(maxWidth: maxWidth, minHeight: 36),
            padding: const EdgeInsetsDirectional.only(start: 10, end: 2),
            decoration: BoxDecoration(
              color: active
                  ? scheme.surfaceContainerLowest
                  : (secondary
                        ? scheme.secondaryContainer.withValues(alpha: 0.55)
                        : Colors.transparent),
              borderRadius: BorderRadius.circular(12),
              border: active
                  ? MeowoSurface.hairlineBorder(context)
                  : (secondary
                        ? Border.all(
                            color: scheme.secondary.withValues(alpha: 0.35),
                            width: 0.9,
                          )
                        : Border.all(color: Colors.transparent, width: 0.9)),
              boxShadow: active
                  ? MeowoSurface.elevatedShadows(context)
                  : const [],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  kindIcon,
                  size: 15,
                  color: active ? scheme.primary : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: ExcludeSemantics(
                    child: Text(
                      tab.meta.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                        color: active ? scheme.onSurface : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: l10n.closeTab,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 38),
                  iconSize: 15,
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
