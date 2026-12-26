import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../app/workspace_controller.dart';
import '../../core/models.dart';
import '../../data/export_models.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../platform/export_target.dart';
import 'canvas_view.dart';
import 'audio_notes.dart';
import 'audio_notes_bar.dart';
import 'book_raster.dart';
import 'book_region_snapshot.dart';
import 'document_nav_sheet.dart';
import 'document_text_search.dart';
import 'editor_bars.dart';
import 'editor_controller.dart';
import 'editor_panels.dart';
import 'epub_reflow_view.dart';
import 'excerpt_capture_sheet.dart';
import 'image_edit_dialog.dart';
import 'ink_geometry.dart';
import 'margin_dialog.dart';
import 'markdown_dialog.dart';
import '../outline/outline_screen.dart';
import 'page_render.dart';
import 'pdf_export_job.dart';
import 'pdf_export_scope.dart';
import 'pressure_curve_dialog.dart';
import 'reader_scroll_view.dart';
import 'reader_sheets.dart';
import 'reader_spread_view.dart';
import 'reader_ui.dart';
import 'study_dialogs.dart';
import '../../ui/controls.dart';
import '../../ui/confirm_dialog.dart';
import '../../ui/error_feedback.dart';
import '../../ui/input_dialog.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/text_limits.dart';
import '../../ui/theme.dart';
import '../../ui/tokens.dart';
import 'brush_presets.dart';
import 'text_style_dialog.dart';
import 'wiki_link_helper.dart';
import 'zoom_window.dart';

part 'editor_screen_chrome.dart';
part 'editor_screen_reader.dart';
part 'editor_screen_actions.dart';

/// Visual transition style used when swapping or closing tabs inside the
/// anchored [EditorScreen] viewport.
enum TabViewportTransitionKind { switchNext, switchPrev, closeActive }

class EditorScreen extends StatefulWidget {
  const EditorScreen({
    super.key,
    required this.controller,
    required this.workspace,
    this.leadingTabsSlot,
    this.hideTitleInTopBar = false,
  });

  final EditorController controller;
  final WorkspaceController workspace;
  final Widget? leadingTabsSlot;
  final bool hideTitleInTopBar;

  @override
  State<EditorScreen> createState() => EditorScreenState();
}

class EditorScreenState extends State<EditorScreen>
    with SingleTickerProviderStateMixin {
  void _setState(VoidCallback fn) => setState(fn);

  final _canvasKey = GlobalKey<CanvasViewState>();
  final _outlineKey = GlobalKey<OutlineScreenState>();
  final _canvasFocusNode = FocusNode(debugLabel: 'meowo-canvas-focus');
  final _readerScrollKey = GlobalKey<ReaderScrollViewState>();
  final _readerSpreadKey = GlobalKey<ReaderSpreadViewState>();
  final _readerScrollFocusNode = FocusNode(
    debugLabel: 'meowo-reader-scroll-focus',
  );
  final _tabSnapshotKey = GlobalKey();
  late final AnimationController _tabTransitionController;
  late final CurvedAnimation _tabCurve;
  late final CurvedAnimation _tabOutFadeClose;
  late final CurvedAnimation _tabOutFadeSwitch;
  String? _lastTransitionDocId;
  ui.Image? _outgoingSnapshot;
  final List<ui.Image> _retiredSnapshots = [];
  TabViewportTransitionKind _tabTransitionKind =
      TabViewportTransitionKind.switchNext;

  void _retireOutgoingSnapshot(ui.Image? snapshot) {
    if (snapshot == null) return;
    _retiredSnapshots.add(snapshot);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_retiredSnapshots.remove(snapshot)) {
        snapshot.dispose();
      }
    });
  }

  int _outgoingSnapshotGeneration = 0;

  Future<void> captureOutgoingTabSnapshot({
    TabViewportTransitionKind kind = TabViewportTransitionKind.switchNext,
  }) async {
    if (!mounted || MeowoMotion.reduce(context)) return;
    final generation = ++_outgoingSnapshotGeneration;
    _tabTransitionKind = kind;
    final renderObject = _tabSnapshotKey.currentContext?.findRenderObject();
    if (renderObject is! RenderRepaintBoundary ||
        !renderObject.hasSize ||
        renderObject.size.isEmpty) {
      return;
    }
    try {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final ratio = dpr >= 2.5 ? 0.75 : 1.0;
      final image = await renderObject.toImage(pixelRatio: ratio);
      if (!mounted || generation != _outgoingSnapshotGeneration) {
        image.dispose();
        return;
      }
      final previous = _outgoingSnapshot;
      _outgoingSnapshot = image;
      if (previous != null) {
        _retireOutgoingSnapshot(previous);
        if (mounted) setState(() {});
      }
    } catch (_) {
      // Safe fallback in headless tests or uncomposited frames.
    }
  }

  void clearOutgoingTabSnapshot() {
    _outgoingSnapshotGeneration++;
    final previous = _outgoingSnapshot;
    if (previous == null) return;
    _outgoingSnapshot = null;
    _retireOutgoingSnapshot(previous);
    if (mounted) setState(() {});
  }

  static const String _navTabSettingKey = 'editor.navPanelTab';
  static final Expando<DocumentNavTab> _sessionNavTabByRepo =
      Expando<DocumentNavTab>('editorNavTab');

  CanvasViewState? get _canvasState => _canvasKey.currentState;
  final _zoomNotifier = ValueNotifier<double>(1.0);
  final _readerBottomStackKey = GlobalKey();
  bool _layersPanelOpen = false;
  bool _navPanelOpen = false;
  bool _navPanelUserToggled = false;
  late DocumentNavTab _navPanelTab = _loadRememberedNavTab();

  DocumentNavTab _loadRememberedNavTab() {
    try {
      final raw = widget.controller.repository
          .getSetting(_navTabSettingKey)
          ?.trim()
          .toLowerCase();
      if (raw != null && raw.isNotEmpty) {
        for (final value in DocumentNavTab.values) {
          if (value.name == raw) {
            _sessionNavTabByRepo[widget.controller.repository] = value;
            return value;
          }
        }
      }
    } catch (_) {}
    return _sessionNavTabByRepo[widget.controller.repository] ??
        DocumentNavTab.pages;
  }

  void _rememberNavTab(DocumentNavTab tab) {
    _sessionNavTabByRepo[controller.repository] = tab;
    if (_navPanelTab != tab && mounted) {
      setState(() => _navPanelTab = tab);
    } else {
      _navPanelTab = tab;
    }
    if (!controller.readOnly) {
      try {
        controller.repository.setSetting(_navTabSettingKey, tab.name);
      } catch (_) {}
    }
  }

  bool _effectiveNavPanelOpen({double? availableWidth}) {
    if (_navPanelUserToggled) return _navPanelOpen;
    final width = availableWidth ??
        (_lastLayoutWidth > 0 ? _lastLayoutWidth : 0.0);
    return width >= 1040 && !controller.readerMode;
  }
  bool _exportBusy = false;
  bool _readerChromeVisible = true;
  bool _searchSheetOpen = false;
  bool _epubReflowActive = false;
  bool _focusMode = false;
  bool _hasToggledReaderMode = false;
  bool _noteSearchOpen = false;
  final _noteSearchController = TextEditingController();
  final _noteSearchFocus = FocusNode();
  List<DocumentTextHit> _noteSearchHits = const [];
  int _noteSearchIndex = 0;
  int _noteSearchGen = 0;
  Timer? _noteSearchDebounce;
  bool _minimapVisible = false;
  AudioNoteController? _audioNotes;
  bool _audioBarOpen = false;
  bool _textFieldFocusActive = false;
  String? _activeNoticeCode;
  String? _activeNoticeLayerId;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>?
      _activeNoticeSnack;
  EditorController get controller => widget.controller;

  bool get _readerSearchBarVisible =>
      controller.readerMode &&
      controller.meta.isBook &&
      !_searchSheetOpen &&
      (controller.bookSearchStatus != BookSearchStatus.idle ||
          controller.bookSearchQuery.isNotEmpty);

  @override
  void initState() {
    super.initState();
    _textFieldFocusActive = _isTextInputFocused;
    FocusManager.instance.addListener(_onGlobalFocusChanged);
    _lastTransitionDocId = widget.controller.documentId;
    _tabTransitionController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      value: 1.0,
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && _outgoingSnapshot != null) {
          final previous = _outgoingSnapshot;
          _outgoingSnapshot = null;
          _retireOutgoingSnapshot(previous);
          if (mounted) setState(() {});
        }
      });
    _tabCurve = CurvedAnimation(
      parent: _tabTransitionController,
      curve: MeowoMotion.standard,
    );
    _tabOutFadeClose = CurvedAnimation(
      parent: _tabTransitionController,
      curve: const Interval(0.0, 0.72),
    );
    _tabOutFadeSwitch = CurvedAnimation(
      parent: _tabTransitionController,
      curve: const Interval(0.0, 0.65),
    );
    controller.ensureForegroundResources();
    controller.notice.addListener(_onNotice);
    _attachAudioController(controller);
  }

  VoidCallback? _audioPageListener;
  int? _lastObservedPageIndex;
  String? _lastObservedPageId;
  bool _hadTextSelection = false;

  void _syncAudioObservedPage(EditorController target) {
    final audio = _audioNotes;
    if (audio == null || target.isDisposed) return;
    final nextIdx = target.pageIndex;
    final nextId = target.page?.id;
    if (nextIdx == _lastObservedPageIndex && nextId == _lastObservedPageId) {
      return;
    }
    _lastObservedPageIndex = nextIdx;
    _lastObservedPageId = nextId;
    audio.setObservedPageIndex(nextIdx, pageId: nextId);
  }

  void _attachAudioController(EditorController target) {
    final oldAudio = _audioNotes;
    if (oldAudio != null) {
      if (oldAudio.isRecording) {
        // Never silently lose an active lecture recording on tab switch!
        final l10n = mounted ? context.l10n : null;
        unawaited(
          oldAudio
              .stopAndSaveRecording(
                defaultTitleBuilder: (n) =>
                    l10n?.audioDefaultTitle(n) ?? 'Voice Note $n',
                allowWhenDisposing: true,
              )
              .whenComplete(oldAudio.dispose),
        );
      } else {
        oldAudio.dispose();
      }
    }
    final audio = AudioNoteController(
      repository: target.repository,
      documentId: target.documentId,
      readOnly: target.readOnly,
      onDimmedElementsChanged: (dimmed) {
        if (!target.isDisposed) target.setAudioDimmedElementIds(dimmed);
      },
    );
    _lastObservedPageIndex = target.pageIndex;
    _lastObservedPageId = target.page?.id;
    audio.setObservedPageIndex(target.pageIndex, pageId: target.page?.id);
    target.onElementCommitted = (pageIdx, elementId) {
      audio.recordElementCue(
        pageIndex: pageIdx,
        elementId: elementId,
        pageId: target.page?.id,
      );
    };
    void onPageChange() => _syncAudioObservedPage(target);
    _audioPageListener = onPageChange;
    target.addListener(onPageChange);
    _audioNotes = audio;
  }

  void _detachAudioListener(EditorController target) {
    final listener = _audioPageListener;
    if (listener != null) {
      target.removeListener(listener);
      _audioPageListener = null;
    }
  }

  @override
  void didUpdateWidget(covariant EditorScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.notice.removeListener(_onNotice);
      _detachAudioListener(oldWidget.controller);
      oldWidget.controller.onElementCommitted = null;
      oldWidget.controller.setAudioDimmedElementIds(const {}, notify: false);
      widget.controller.ensureForegroundResources();
      widget.controller.notice.addListener(_onNotice);
      _audioBarOpen = false;
      _attachAudioController(widget.controller);
      _readerChromeVisible = true;
      _searchSheetOpen = false;
      _noteSearchOpen = false;
      _noteSearchHits = const [];
      _noteSearchIndex = 0;
      _noteSearchGen++;
      _noteSearchDebounce?.cancel();
      _noteSearchController.clear();
      _minimapVisible = false;
      _epubReflowActive = false;
      _focusMode = false;
      _hasToggledReaderMode = false;
      _activeNoticeSnack = null;
      _activeNoticeCode = null;
      _activeNoticeLayerId = null;
      _layersPanelOpen = false;
      _navPanelOpen = false;
      _navPanelUserToggled = false;
      _navPanelTab = _loadRememberedNavTab();
      _zoomNotifier.value = 1.0;
      if (oldWidget.controller.documentId != widget.controller.documentId &&
          _lastTransitionDocId != widget.controller.documentId) {
        _lastTransitionDocId = widget.controller.documentId;
        if (MeowoMotion.reduce(context)) {
          final previous = _outgoingSnapshot;
          _outgoingSnapshot = null;
          _retireOutgoingSnapshot(previous);
          _tabTransitionController.value = 1.0;
        } else {
          _tabTransitionController.duration =
              _tabTransitionKind == TabViewportTransitionKind.closeActive
              ? const Duration(milliseconds: 250)
              : const Duration(milliseconds: 280);
          _tabTransitionController.forward(from: 0.0);
        }
      } else {
        _lastTransitionDocId = widget.controller.documentId;
      }
    }
  }

  void _onGlobalFocusChanged() {
    if (!mounted) return;
    final next = _isTextInputFocused;
    if (next == _textFieldFocusActive) return;
    setState(() => _textFieldFocusActive = next);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onGlobalFocusChanged);
    _outgoingSnapshot?.dispose();
    _outgoingSnapshot = null;
    for (final snapshot in _retiredSnapshots) {
      snapshot.dispose();
    }
    _retiredSnapshots.clear();
    _tabOutFadeSwitch.dispose();
    _tabOutFadeClose.dispose();
    _tabCurve.dispose();
    _tabTransitionController.dispose();
    controller.notice.removeListener(_onNotice);
    _canvasFocusNode.dispose();
    _readerScrollFocusNode.dispose();
    _noteSearchDebounce?.cancel();
    _noteSearchController.dispose();
    _noteSearchFocus.dispose();
    _detachAudioListener(controller);
    controller.onElementCommitted = null;
    if (!controller.isDisposed) {
      controller.setAudioDimmedElementIds(const {}, notify: false);
    }
    final audio = _audioNotes;
    _audioNotes = null;
    if (audio != null) {
      if (audio.isRecording) {
        unawaited(
          audio
              .stopAndSaveRecording(
                defaultTitleBuilder: (n) => 'Voice Note $n',
                allowWhenDisposing: true,
              )
              .whenComplete(audio.dispose),
        );
      } else {
        audio.dispose();
      }
    }
    _zoomNotifier.dispose();
    super.dispose();
  }

  bool get _readerScrollActive =>
      controller.readerMode &&
      controller.meta.kind == DocumentKind.book &&
      controller.readerLayout == ReaderLayout.scroll;

  /// Handles the Android/system back gesture. Returns true when the editor
  /// consumed the event (clearing a text selection or search, revealing
  /// hidden reader chrome, or coordinating the async scroll-anchor commit
  /// before leaving) so the shell should not leave the document.
  bool handleBack() {
    if (controller.kind == DocumentKind.outline) {
      return _outlineKey.currentState?.handleBack() ?? false;
    }
    final audio = _audioNotes;
    if (audio != null && audio.isRecording) {
      unawaited(_stopAudioAndLeaveIfNeeded(leaveAfter: false));
      return true;
    }
    if (_epubReflowActive) {
      setState(() => _epubReflowActive = false);
      return true;
    }
    if (_focusMode) {
      setState(() => _focusMode = false);
      return true;
    }
    if (_noteSearchOpen) {
      _closeNoteSearch();
      return true;
    }
    if (_layersPanelOpen) {
      setState(() => _layersPanelOpen = false);
      return true;
    }
    if (controller.brushState.zoomWindowOpen) {
      controller.brushState.setZoomWindowOpen(false);
      return true;
    }
    if (controller.selectedIds.isNotEmpty) {
      controller.clearSelection();
      return true;
    }
    if (_effectiveNavPanelOpen()) {
      setState(() {
        _navPanelUserToggled = true;
        _navPanelOpen = false;
      });
      return true;
    }
    if (controller.hasTextSelection) {
      controller.clearTextSelection();
      return true;
    }
    if (controller.bookSearchStatus != BookSearchStatus.idle ||
        controller.bookSearchQuery.isNotEmpty) {
      controller.clearBookSearch();
      return true;
    }
    if (controller.readerMode && !_readerChromeVisible) {
      setState(() => _readerChromeVisible = true);
      return true;
    }
    if (_audioBarOpen && (_audioNotes == null || !_audioNotes!.isRecording)) {
      setState(() => _audioBarOpen = false);
      return true;
    }
    if (_readerScrollActive) {
      unawaited(_handleScrollBack());
      return true;
    }
    return false;
  }

  Future<void> _handleScrollBack() async {
    final activeController = controller;
    final committed = await _commitReaderScrollAnchor();
    if (!mounted || activeController.isDisposed) return;
    if (!committed) {
      if (activeController.saveStatus == SaveStatus.failed) {
        _notifySaveFailure();
      } else {
        _showErrorSnackText(context.l10n.errorPageLoadFailed);
      }
      return;
    }
    await _runGuarded(() => widget.workspace.showLibrary());
  }

  bool get _isTextInputFocused {
    if (_noteSearchFocus.hasFocus || controller.isInlineEditing) return true;
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText ||
        ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  @override
  Widget build(BuildContext context) {
    final outline = controller.outlineController;
    if (controller.kind == DocumentKind.outline && outline != null) {
      return OutlineScreen(
        key: _outlineKey,
        editorController: controller,
        controller: outline,
        workspace: widget.workspace,
        leadingTabsSlot: widget.leadingTabsSlot,
        hideTitleInTopBar: widget.hideTitleInTopBar,
        viewportWrapper: _wrapTabViewportTransition,
      );
    }
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: controller.chromeNotifier,
      builder: (context, _) {
        final page = controller.page;
        if (controller.loading && page == null) {
          final actions = _actions();
          return ColoredBox(
            color: MeowoSurface.pageColor(Theme.of(context).colorScheme),
            child: Column(
              children: [
                if (controller.readerMode)
                  ReaderTopChrome(
                    controller: controller,
                    actions: actions,
                    onExitReadingMode: () {},
                    leadingTabsSlot: widget.leadingTabsSlot,
                    hideTitle: widget.hideTitleInTopBar,
                  )
                else
                  EditorTopBar(
                    controller: controller,
                    actions: actions,
                    layersPanelOpen: false,
                    leadingTabsSlot: widget.leadingTabsSlot,
                    hideTitle: widget.hideTitleInTopBar,
                    onToggleNavPanel: () {},
                  ),
                const Expanded(
                  child: Center(child: CircularProgressIndicator()),
                ),
              ],
            ),
          );
        }
        if (page == null) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.error_outline, size: 44, color: Theme.of(context).colorScheme.error),
                  const SizedBox(height: 12),
                  Text(l10n.errorGeneric, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 6),
                  Text(
                    l10n.errorPageLoadFailed,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => controller.initialize(),
                    child: Text(l10n.retry),
                  ),
                ],
              ),
            ),
          );
        }
        final actions = _actions();
        final canEditShortcuts =
            !controller.readOnly &&
            !controller.readerMode &&
            !_readerScrollActive;
        // Never bind bare single-letter / Backspace / Delete / clipboard
        // shortcuts in CallbackShortcuts while a TextField overlay
        // (NoteSearchBar, inline card editor, docked nav filter) is active,
        // because CallbackShortcuts always swallows matching keys even when
        // the callback returns early!
        final allowCanvasKeyShortcuts =
            !_textFieldFocusActive &&
            !_isTextInputFocused &&
            !_noteSearchOpen &&
            !controller.isInlineEditing &&
            !(_effectiveNavPanelOpen() &&
                _navPanelTab == DocumentNavTab.outline);
        final shortcuts = <ShortcutActivator, VoidCallback>{
          if (allowCanvasKeyShortcuts) ...{
            const SingleActivator(LogicalKeyboardKey.keyZ, control: true): () {
              if (canEditShortcuts && !_isTextInputFocused) controller.undo();
            },
            const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): () {
              if (canEditShortcuts && !_isTextInputFocused) controller.undo();
            },
            const SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true): () {
              if (canEditShortcuts && !_isTextInputFocused) controller.redo();
            },
            const SingleActivator(LogicalKeyboardKey.keyZ, meta: true, shift: true): () {
              if (canEditShortcuts && !_isTextInputFocused) controller.redo();
            },
            const SingleActivator(LogicalKeyboardKey.keyY, control: true): () {
              if (canEditShortcuts && !_isTextInputFocused) controller.redo();
            },
            const SingleActivator(LogicalKeyboardKey.keyC, control: true):
                _handleCopyShortcut,
            const SingleActivator(LogicalKeyboardKey.keyC, meta: true):
                _handleCopyShortcut,
            const SingleActivator(LogicalKeyboardKey.keyV, control: true): () {
              if (canEditShortcuts && !_isTextInputFocused) {
                unawaited(
                  controller.pasteClipboardSmart(center: _insertionCenter),
                );
              }
            },
            const SingleActivator(LogicalKeyboardKey.keyV, meta: true): () {
              if (canEditShortcuts && !_isTextInputFocused) {
                unawaited(
                  controller.pasteClipboardSmart(center: _insertionCenter),
                );
              }
            },
            const SingleActivator(LogicalKeyboardKey.delete): () {
              if (_isTextInputFocused) return;
              if (canEditShortcuts && controller.hasSelection) {
                controller.deleteSelection();
              }
            },
            const SingleActivator(LogicalKeyboardKey.backspace): () {
              if (_isTextInputFocused) return;
              if (canEditShortcuts && controller.hasSelection) {
                controller.deleteSelection();
              }
            },
            const SingleActivator(LogicalKeyboardKey.keyP): () {
              if (_isTextInputFocused) return;
              if (canEditShortcuts) controller.setTool(EditorTool.pen);
            },
            const SingleActivator(LogicalKeyboardKey.keyE): () {
              if (_isTextInputFocused) return;
              if (canEditShortcuts) controller.setTool(EditorTool.eraser);
            },
            const SingleActivator(LogicalKeyboardKey.keyV): () {
              if (_isTextInputFocused) return;
              if (!controller.readerMode) controller.setTool(EditorTool.select);
            },
            const SingleActivator(LogicalKeyboardKey.keyT): () {
              if (_isTextInputFocused) return;
              if (controller.meta.isBook) unawaited(_selectReaderText());
            },
            const SingleActivator(LogicalKeyboardKey.keyH): () {
              if (_isTextInputFocused) return;
              controller.setTool(EditorTool.hand);
            },
            const SingleActivator(LogicalKeyboardKey.keyM): () {
              if (_isTextInputFocused) return;
              if (canEditShortcuts) controller.setTool(EditorTool.highlighter);
            },
            const SingleActivator(LogicalKeyboardKey.keyS): () {
              if (_isTextInputFocused) return;
              if (canEditShortcuts) controller.setTool(EditorTool.shape);
            },
            const SingleActivator(LogicalKeyboardKey.keyL): () {
              if (_isTextInputFocused) return;
              if (!controller.readerMode) controller.setTool(EditorTool.laser);
            },
            const SingleActivator(LogicalKeyboardKey.keyZ): () {
              if (_isTextInputFocused) return;
              if (canEditShortcuts && controller.kind != DocumentKind.infinite) {
                final page = controller.page;
                controller.brushState.toggleZoomWindow(
                  pageSize: page == null ? null : Size(page.width, page.height),
                );
              }
            },
            const SingleActivator(LogicalKeyboardKey.keyR): () {
              if (_isTextInputFocused) return;
              if (canEditShortcuts) {
                controller.brushState.toggleRuler(center: _insertionCenter);
              }
            },
            const SingleActivator(LogicalKeyboardKey.equal): () {
              if (_isTextInputFocused) return;
              if (_readerScrollActive) {
                _readerScrollKey.currentState?.zoomBy(1.25);
              } else if (_readerSpreadKey.currentState != null) {
                _readerSpreadKey.currentState!.zoomBy(1.25);
              } else {
                _canvasState?.zoomBy(1.25);
              }
            },
            const SingleActivator(LogicalKeyboardKey.equal, shift: true): () {
              if (_isTextInputFocused) return;
              if (_readerScrollActive) {
                _readerScrollKey.currentState?.zoomBy(1.25);
              } else if (_readerSpreadKey.currentState != null) {
                _readerSpreadKey.currentState!.zoomBy(1.25);
              } else {
                _canvasState?.zoomBy(1.25);
              }
            },
            const SingleActivator(LogicalKeyboardKey.add): () {
              if (_isTextInputFocused) return;
              if (_readerScrollActive) {
                _readerScrollKey.currentState?.zoomBy(1.25);
              } else if (_readerSpreadKey.currentState != null) {
                _readerSpreadKey.currentState!.zoomBy(1.25);
              } else {
                _canvasState?.zoomBy(1.25);
              }
            },
            const SingleActivator(LogicalKeyboardKey.numpadAdd): () {
              if (_isTextInputFocused) return;
              if (_readerScrollActive) {
                _readerScrollKey.currentState?.zoomBy(1.25);
              } else if (_readerSpreadKey.currentState != null) {
                _readerSpreadKey.currentState!.zoomBy(1.25);
              } else {
                _canvasState?.zoomBy(1.25);
              }
            },
            const SingleActivator(LogicalKeyboardKey.minus): () {
              if (_isTextInputFocused) return;
              if (_readerScrollActive) {
                _readerScrollKey.currentState?.zoomBy(0.8);
              } else if (_readerSpreadKey.currentState != null) {
                _readerSpreadKey.currentState!.zoomBy(0.8);
              } else {
                _canvasState?.zoomBy(0.8);
              }
            },
            const SingleActivator(LogicalKeyboardKey.numpadSubtract): () {
              if (_isTextInputFocused) return;
              if (_readerScrollActive) {
                _readerScrollKey.currentState?.zoomBy(0.8);
              } else if (_readerSpreadKey.currentState != null) {
                _readerSpreadKey.currentState!.zoomBy(0.8);
              } else {
                _canvasState?.zoomBy(0.8);
              }
            },
            const SingleActivator(LogicalKeyboardKey.digit0): () {
              if (_isTextInputFocused) return;
              if (_readerScrollActive) {
                _readerScrollKey.currentState?.resetZoom();
              } else if (_readerSpreadKey.currentState != null) {
                _readerSpreadKey.currentState!.resetZoom();
              } else {
                _canvasState?.resetToFit();
              }
            },
            const SingleActivator(LogicalKeyboardKey.numpad0): () {
              if (_isTextInputFocused) return;
              if (_readerScrollActive) {
                _readerScrollKey.currentState?.resetZoom();
              } else if (_readerSpreadKey.currentState != null) {
                _readerSpreadKey.currentState!.resetZoom();
              } else {
                _canvasState?.resetToFit();
              }
            },
          },
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {
            unawaited(controller.flush());
          },
          const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () {
            unawaited(controller.flush());
          },
          const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false):
              _handleEscape,
          const SingleActivator(
            LogicalKeyboardKey.keyF,
            control: true,
            includeRepeats: false,
          ): () {
            if (controller.meta.isBook) {
              unawaited(_openSearch());
            } else {
              _openNoteSearch();
            }
          },
          const SingleActivator(
            LogicalKeyboardKey.keyF,
            meta: true,
            includeRepeats: false,
          ): () {
            if (controller.meta.isBook) {
              unawaited(_openSearch());
            } else {
              _openNoteSearch();
            }
          },
        };
        final modeContent = _buildDocumentWorkspace(context, actions, l10n);
        return CallbackShortcuts(
          bindings: shortcuts,
          child: modeContent,
        );
      },
    );
  }

  double _lastLayoutWidth = 0;

  bool _clippingRegion = false;

  // ---------------------------------------------------------------------------
  // Navigation / metadata
  // ---------------------------------------------------------------------------

  // ---------------------------------------------------------------------------
  // Editing actions
  // ---------------------------------------------------------------------------

  Offset get _insertionCenter =>
      _canvasState?.visibleWorldCenter ?? Offset.zero;

  // ---------------------------------------------------------------------------
  // Pages and layers
  // ---------------------------------------------------------------------------

  // ---------------------------------------------------------------------------
  // Export
  // ---------------------------------------------------------------------------

}

class _PdfProgressDialog extends StatelessWidget {
  const _PdfProgressDialog({required this.job});
  final PdfExportJob job;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return PopScope(
      canPop: false,
      child: AlertDialog(
      title: Text(l10n.exportPdfProgressTitle),
      content: ValueListenableBuilder<PdfExportProgress>(
        valueListenable: job.progress,
        builder: (context, value, _) {
          final phase = switch (value.phase) {
            'preparing' => l10n.exportPdfPhasePreparing,
            'exporting' => l10n.exportPdfPhaseExporting,
            'saving' => l10n.exportPdfPhaseSaving,
            'done' => l10n.exportPdfPhaseDone,
            'cancelling' || 'cancelled' => l10n.exportPdfPhaseCancelling,
            _ => l10n.exportPdfPhaseExporting,
          };
          return SizedBox(
            width: 300,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(phase),
                const SizedBox(height: 12),
                LinearProgressIndicator(value: value.fraction),
                const SizedBox(height: 8),
                Text(l10n.exportPagesProgress(value.completed, value.total)),
              ],
            ),
          );
        },
      ),
      actions: [
        ValueListenableBuilder<PdfExportProgress>(
          valueListenable: job.progress,
          builder: (context, progress, _) {
            final cancelling = progress.phase == 'cancelling';
            final locked = cancelling ||
                progress.phase == 'saving' ||
                progress.phase == 'done';
            return TextButton(
              onPressed: locked ? null : () => job.requestCancel(),
              child: Text(cancelling ? l10n.exportCancelling : l10n.exportCancel),
            );
          },
        ),
      ],
      ),
    );
  }
}
