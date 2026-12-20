import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';

import '../core/models.dart';
import '../features/editor/editor_controller.dart';
import '../features/editor/editor_screen.dart';
import '../features/library/library_screen.dart';
import '../l10n/error_text.dart';
import '../l10n/l10n.dart';
import '../platform/open_temp_cleanup.dart';
import '../ui/theme.dart';
import 'workspace_controller.dart';

class MeowoApp extends StatelessWidget {
  const MeowoApp({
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

  /// Test-only override for the default cleanup callback. Production leaves
  /// this null and runs `sweepOpenTemp`; widget harnesses set a no-op so
  /// existing widget tests never mutate the host temp directory.
  static Future<void> Function()? debugDefaultOpenTempSweep;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: workspace.themeLocaleListenable,
      builder: (context, _) => MaterialApp(
        onGenerateTitle: (context) => context.l10n.appTitle,
        debugShowCheckedModeBanner: false,
        locale: workspace.locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        theme: MeowoTheme.light(),
        darkTheme: MeowoTheme.dark(),
        themeMode: workspace.themeMode,
        home: MeowoShell(
          workspace: workspace,
          openTempSweep: openTempSweep,
          openTempClock: openTempClock,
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
            final tab = workspace.activeTab;
            if (tab != null) unawaited(tab.flush());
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
        Widget buildShell(BuildContext context, EditorController? currentTab) {
          final importing = workspace.importing;
          final hideTabs = currentTab != null && currentTab.readerMode;
          return PopScope(
            canPop: currentTab == null && !importing,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop || importing) return;
              if (currentTab != null) {
                if (_editorKey.currentState?.handleBack() ?? false) return;
                unawaited(_guard(workspace.showLibrary));
              }
            },
            child: Scaffold(
              body: SafeArea(
                child: Column(
                  children: [
                    if (workspace.tabs.isNotEmpty && !hideTabs)
                      _TabsBar(
                        key: const ValueKey('meowo-tabs-bar'),
                        workspace: workspace,
                        onShowLibrary: () => _guard(workspace.showLibrary),
                        onActivate: (tab) => _guard(() => workspace.activateTab(tab)),
                        onClose: (tab) => _guard(() => workspace.closeTab(tab)),
                      ),
                    Expanded(
                      child: currentTab == null
                          ? LibraryScreen(workspace: workspace)
                          : EditorScreen(
                              key: _editorKey,
                              controller: currentTab,
                              workspace: workspace,
                            ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        if (activeTab == null) {
          return buildShell(context, null);
        }
        return ListenableBuilder(
          listenable: activeTab,
          builder: (context, _) => buildShell(context, workspace.activeTab),
        );
      },
    );
  }
}

class _TabsBar extends StatefulWidget {
  const _TabsBar({
    super.key,
    required this.workspace,
    required this.onShowLibrary,
    required this.onActivate,
    required this.onClose,
  });

  final WorkspaceController workspace;
  final VoidCallback onShowLibrary;
  final ValueChanged<EditorController> onActivate;
  final ValueChanged<EditorController> onClose;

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
    return Material(
      color: scheme.surfaceContainerLow,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          children: [
            Tooltip(
              message: l10n.libraryTab,
              excludeFromSemantics: true,
              child: Semantics(
                button: true,
                enabled: !importing,
                selected: workspace.activeTab == null,
                label: l10n.libraryTab,
                child: InkWell(
                  onTap: importing ? null : widget.onShowLibrary,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                    padding: EdgeInsets.symmetric(horizontal: narrow ? 10 : 12),
                    color: workspace.activeTab == null
                        ? scheme.secondaryContainer
                        : Colors.transparent,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.auto_stories_outlined, size: 18),
                        if (!narrow) ...[
                          const SizedBox(width: 6),
                          ExcludeSemantics(
                            child: Text(l10n.libraryTab, style: const TextStyle(fontSize: 12)),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 28, child: VerticalDivider(width: 1)),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // On narrow/portrait viewports (including 200% font scale),
                  // fit up to 2 tabs without clipping the trailing close button.
                  final count = workspace.tabs.length;
                  final double tabMaxWidth;
                  if (narrow && count > 0 && count <= 2 && constraints.maxWidth.isFinite) {
                    tabMaxWidth = (constraints.maxWidth / count).clamp(112.0, 210.0);
                  } else {
                    tabMaxWidth = narrow ? 168.0 : 210.0;
                  }
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final tab in workspace.tabs)
                          _buildTab(
                            context,
                            tab,
                            scheme,
                            active: tab == workspace.activeTab,
                            importing: importing,
                            l10n: l10n,
                            maxWidth: tabMaxWidth,
                          ),
                      ],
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

  Widget _buildTab(
    BuildContext context,
    EditorController tab,
    ColorScheme scheme, {
    required bool active,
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
      color: active ? scheme.surface : Colors.transparent,
      child: Semantics(
        button: true,
        enabled: !importing,
        selected: active,
        label: tab.meta.title,
        child: InkWell(
          onTap: importing ? null : () => widget.onActivate(tab),
          child: Container(
            constraints: BoxConstraints(maxWidth: maxWidth, minHeight: 44),
            padding: const EdgeInsets.only(left: 10, right: 2),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: active ? scheme.primary : Colors.transparent,
                  width: 2,
                ),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(kindIcon, size: 15, color: scheme.onSurfaceVariant),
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
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: l10n.closeTab,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 40, minHeight: 44),
                  iconSize: 16,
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
