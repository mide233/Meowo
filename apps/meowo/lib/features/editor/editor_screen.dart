import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../app/workspace_controller.dart';
import '../../core/models.dart';
import '../../data/export_models.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../platform/export_target.dart';
import 'canvas_view.dart';
import '../study/study_activity_ledger.dart';
import 'audio_notes.dart';
import 'audio_notes_bar.dart';
import 'book_mindmap_synthesizer.dart';
import 'book_region_snapshot.dart';
import 'companion_peek_sheet.dart';
import 'document_nav_sheet.dart';
import 'document_text_search.dart';
import 'editor_bars.dart';
import 'editor_controller.dart';
import 'editor_panels.dart';
import 'epub_reflow_view.dart';
import 'image_edit_dialog.dart';
import 'ink_geometry.dart';
import 'margin_dialog.dart';
import 'markdown_dialog.dart';
import 'mindmap_presentation.dart';
import 'mindmap_presentation_overlay.dart';
import 'page_render.dart';
import 'pdf_export_job.dart';
import 'pdf_export_scope.dart';
import 'pressure_curve_dialog.dart';
import 'reader_scroll_view.dart';
import 'reader_sheets.dart';
import 'reader_spread_view.dart';
import 'reader_ui.dart';
import 'study_board_logic.dart';
import 'study_dialogs.dart';
import '../study/image_occlusion_card.dart';
import '../study/knowledge_graph_screen.dart';
import '../study/study_review_screen.dart';
import '../../ui/controls.dart';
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

/// Visual transition style used when swapping or closing tabs inside the
/// anchored [EditorScreen] viewport.
enum TabViewportTransitionKind { switchNext, switchPrev, closeActive }

class EditorScreen extends StatefulWidget {
  const EditorScreen({
    super.key,
    required this.controller,
    required this.workspace,
    this.leadingTabsSlot,
  });

  final EditorController controller;
  final WorkspaceController workspace;
  final Widget? leadingTabsSlot;

  @override
  State<EditorScreen> createState() => EditorScreenState();
}

class EditorScreenState extends State<EditorScreen>
    with SingleTickerProviderStateMixin {
  final _canvasKey = GlobalKey<CanvasViewState>();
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

  void captureOutgoingTabSnapshot({
    TabViewportTransitionKind kind = TabViewportTransitionKind.switchNext,
  }) {
    if (!mounted || MeowoMotion.reduce(context)) return;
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
      final image = renderObject.toImageSync(pixelRatio: ratio);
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
    return width >= 1040 &&
        !controller.readerMode &&
        !controller.meta.isInfinite;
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
  MindmapPresentationController? _mindmapPresentation;
  String? _presentationPageId;
  bool _quizBusy = false;
  AudioNoteController? _audioNotes;
  bool _audioBarOpen = false;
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

  void _syncAudioObservedPage(EditorController target) {
    final audio = _audioNotes;
    if (audio == null || target.isDisposed) return;
    final nextIdx = target.pageIndex;
    final nextId = target.page?.id;
    if (nextIdx == _lastObservedPageIndex && nextId == _lastObservedPageId) {
      return;
    }
    final prevIdx = _lastObservedPageIndex;
    _lastObservedPageIndex = nextIdx;
    _lastObservedPageId = nextId;
    audio.setObservedPageIndex(nextIdx, pageId: nextId);
    if (prevIdx != null &&
        nextIdx != prevIdx &&
        target.meta.isBook &&
        !target.readOnly) {
      StudyActivityLedger.recordPageRead(
        target.repository,
        target.documentId,
        nextIdx,
        readOnly: target.readOnly,
      );
    }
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
      oldWidget.controller.setAudioDimmedElementIds(const {});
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
      _mindmapPresentation?.dispose();
      _mindmapPresentation = null;
      _presentationPageId = null;
      _quizBusy = false;
      _epubReflowActive = false;
      _focusMode = false;
      _hasToggledReaderMode = false;
      _layersPanelOpen = false;
      _navPanelOpen = false;
      _navPanelUserToggled = false;
      _navPanelTab = _loadRememberedNavTab();
      _zoomNotifier.value = 1.0;
      if (oldWidget.controller.documentId != widget.controller.documentId &&
          _lastTransitionDocId != widget.controller.documentId) {
        _lastTransitionDocId = widget.controller.documentId;
        if (MeowoMotion.reduce(context)) {
          _outgoingSnapshot?.dispose();
          _outgoingSnapshot = null;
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

  @override
  void dispose() {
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
    _mindmapPresentation?.dispose();
    _mindmapPresentation = null;
    _detachAudioListener(controller);
    controller.onElementCommitted = null;
    if (!controller.isDisposed) controller.setAudioDimmedElementIds(const {});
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
    final audio = _audioNotes;
    if (audio != null && audio.isRecording) {
      unawaited(_stopAudioAndLeaveIfNeeded(leaveAfter: false));
      return true;
    }
    if (_epubReflowActive) {
      setState(() => _epubReflowActive = false);
      return true;
    }
    if (_mindmapPresentation != null) {
      _exitMindmapPresentation();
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

  void _requestReaderSurfaceFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || controller.isDisposed) return;
      if (_readerScrollActive) {
        _readerScrollFocusNode.requestFocus();
      } else {
        _canvasFocusNode.requestFocus();
      }
    });
  }

  bool get _isTextInputFocused {
    if (_noteSearchFocus.hasFocus || controller.isInlineEditing) return true;
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText ||
        ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  void _onNotice() {
    final code = controller.notice.value;
    if (code == null) return;
    controller.notice.value = null;
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (code == 'save_failed') {
        _notifySaveFailure();
        return;
      }
      final l10n = context.l10n;
      if (code == 'layer_locked' && !controller.readOnly) {
        final activeId = controller.activeLayerId;
        if (activeId != null) {
          final accessible = MediaQuery.accessibleNavigationOf(context);
          _showSnack(
            _noticeText(l10n, code),
            duration: accessible
                ? const Duration(minutes: 1)
                : const Duration(seconds: 10),
            action: SnackBarAction(
              key: const ValueKey('notice-unlock-layer'),
              label: l10n.layerUnlock,
              onPressed: () {
                if (!controller.isDisposed) {
                  controller.setLayerLocked(activeId, false);
                }
              },
            ),
          );
          return;
        }
      }
      _showSnack(_noticeText(l10n, code), duration: const Duration(seconds: 3));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  String _noticeText(AppLocalizations l10n, String code) {
    return switch (code) {
      'layer_locked' => l10n.activeLayerLocked,
      'layer_hidden' => l10n.activeLayerHidden,
      'layer_limit' => l10n.layerLimit,
      'layer_minimum' => l10n.layerMinimum,
      'page_limit' => l10n.pageLimit,
      'page_minimum' => l10n.pageMinimum,
      'book_source_immutable' => l10n.bookSourceImmutable,
      'body_no_book_source' => l10n.bodyNoBookSource,
      'save_failed' => l10n.saveFailedBody,
      _ => errorCodeText(l10n, code),
    };
  }

  void _showErrorSnack(Object error) {
    if (!mounted) return;
    final l10n = context.l10n;
    _showErrorSnackText(describeError(l10n, error));
  }

  void _showErrorSnackText(String message) {
    if (!mounted) return;
    showErrorSnackBar(context, message);
  }

  Future<void> _runGuarded(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      _showErrorSnack(error);
    }
  }

  EditorScreenActions _actions() {
    return EditorScreenActions(
      onBack: () => _runGuarded(_back),
      onRename: _rename,
      onExportMeowo: _exportMeowo,
      onExportPng: _exportPng,
      onExportPdf: _exportPdf,
      onExportMarkdown: _exportMarkdown,
      onCopyPageLink: () => unawaited(_copyPageLink()),
      onClipRegionToStudyBoard: () => unawaited(_clipRegionToStudyBoard()),
      onPeekCompanionNote: controller.meta.isBook
          ? () {
              final liveIndex = _readerScrollActive
                  ? (_readerScrollKey.currentState?.currentAnchorIndex ??
                        controller.scrollAnchorIndex)
                  : controller.pageIndex;
              unawaited(
                showMobileCompanionPeekSheet(
                  context,
                  workspace: widget.workspace,
                  bookController: controller,
                  pageIndexOverride: liveIndex,
                ),
              );
            }
          : null,
      onToggleAudioNotes: () {
        setState(() => _audioBarOpen = !_audioBarOpen);
      },
      onOpenAttachments: _openAttachments,
      onPickColor: _pickColor,
      onPickWidth: _pickWidth,
      onPickPressureCurve: _pickPressureCurve,
      onInsertText: _insertText,
      onInsertImage: _insertImage,
      onInsertAttachment: () {
        unawaited(_insertAttachment());
      },
      onInsertBody: _insertBody,
      onOpenStamps: () => unawaited(
        showVectorStampTray(
          context,
          controller,
          insertCenter: _insertionCenter,
        ),
      ),
      onToggleRuler: () =>
          controller.brushState.toggleRuler(center: _insertionCenter),
      onPickPageBackground: _pickPageBackground,
      onPickPageMargins: _pickPageMargins,
      onOpenPagePicker: _openPagePicker,
      onAddPage: _addPage,
      onDuplicatePage: _duplicatePage,
      onDeletePage: _deletePage,
      onResetInfiniteOrigin: _resetInfiniteOrigin,
      onFitInfiniteContent: _fitInfiniteContent,
      onRelayoutMindmap: _relayoutMindmapTree,
      onStartMindmapPresentation: _startMindmapPresentation,
      onToggleMinimap: () => _canvasState?.toggleMinimap(),
      minimapVisible: _minimapVisible,
      onFitPage: () => _canvasState?.animateResetToFit(),
      onToggleLayers: _toggleLayers,
      onEditSelection: _editSelection,
      onFitTextSelection: _fitSelectionTextToContent,
      onOpenSelectionAttachment: _openSelectionAttachment,
      onToggleLassoRectangle: _toggleLasso,
      onOpenSearch: () {
        if (controller.meta.isBook) {
          unawaited(_openSearch());
        } else {
          _openNoteSearch();
        }
      },
      onOpenOutline: () => unawaited(_openOutline()),
      onOpenPageText: () => unawaited(_openPageText()),
      onToggleBookmark: () {
        unawaited(_toggleBookmark());
      },
      onOpenBookmarks: () => unawaited(_openBookmarks()),
      onEnterReadingMode: _enterReaderMode,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final page = controller.page;
        if (controller.loading && page == null) {
          return const Center(child: CircularProgressIndicator());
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
        if (_mindmapPresentation != null &&
            (page.id != _presentationPageId || !controller.meta.isInfinite)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _mindmapPresentation != null) {
              _exitMindmapPresentation();
            }
          });
        }
        final actions = _actions();
        final presenting = _mindmapPresentation != null;
        final canEditShortcuts =
            !presenting &&
            !controller.readOnly &&
            !controller.readerMode &&
            !_readerScrollActive;
        // Never bind bare single-letter / Backspace / Delete / clipboard
        // shortcuts in CallbackShortcuts while a TextField overlay
        // (NoteSearchBar, inline card editor, docked nav filter) or Mindmap
        // Presentation Mode is active, because CallbackShortcuts always
        // swallows matching keys even when the callback returns early!
        final allowCanvasKeyShortcuts =
            !presenting &&
            !_noteSearchOpen &&
            !controller.isInlineEditing &&
            !(_effectiveNavPanelOpen() &&
                _navPanelTab == DocumentNavTab.outline);
        final shortcuts = <ShortcutActivator, VoidCallback>{
          if (presenting) ...{
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () {
              if (!_isTextInputFocused) _presentationPrev();
            },
            const SingleActivator(LogicalKeyboardKey.arrowRight): () {
              if (!_isTextInputFocused) _presentationRevealOrNext();
            },
            const SingleActivator(LogicalKeyboardKey.space, includeRepeats: false): () {
              if (!_isTextInputFocused) _presentationRevealOrNext();
            },
          },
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
              } else {
                _canvasState?.zoomBy(1.25);
              }
            },
            const SingleActivator(LogicalKeyboardKey.equal, shift: true): () {
              if (_isTextInputFocused) return;
              if (_readerScrollActive) {
                _readerScrollKey.currentState?.zoomBy(1.25);
              } else {
                _canvasState?.zoomBy(1.25);
              }
            },
            const SingleActivator(LogicalKeyboardKey.add): () {
              if (_isTextInputFocused) return;
              if (_readerScrollActive) {
                _readerScrollKey.currentState?.zoomBy(1.25);
              } else {
                _canvasState?.zoomBy(1.25);
              }
            },
            const SingleActivator(LogicalKeyboardKey.numpadAdd): () {
              if (_isTextInputFocused) return;
              if (_readerScrollActive) {
                _readerScrollKey.currentState?.zoomBy(1.25);
              } else {
                _canvasState?.zoomBy(1.25);
              }
            },
            const SingleActivator(LogicalKeyboardKey.minus): () {
              if (_isTextInputFocused) return;
              if (_readerScrollActive) {
                _readerScrollKey.currentState?.zoomBy(0.8);
              } else {
                _canvasState?.zoomBy(0.8);
              }
            },
            const SingleActivator(LogicalKeyboardKey.numpadSubtract): () {
              if (_isTextInputFocused) return;
              if (_readerScrollActive) {
                _readerScrollKey.currentState?.zoomBy(0.8);
              } else {
                _canvasState?.zoomBy(0.8);
              }
            },
            const SingleActivator(LogicalKeyboardKey.digit0): () {
              if (_isTextInputFocused) return;
              if (_readerScrollActive) {
                _readerScrollKey.currentState?.resetZoom();
              } else {
                _canvasState?.resetToFit();
              }
            },
            const SingleActivator(LogicalKeyboardKey.numpad0): () {
              if (_isTextInputFocused) return;
              if (_readerScrollActive) {
                _readerScrollKey.currentState?.resetZoom();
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
            LogicalKeyboardKey.keyL,
            control: true,
            shift: true,
            includeRepeats: false,
          ): () {
            if (_isTextInputFocused) return;
            if (canEditShortcuts && controller.meta.isInfinite) {
              _relayoutMindmapTree();
            }
          },
          const SingleActivator(
            LogicalKeyboardKey.keyL,
            meta: true,
            shift: true,
            includeRepeats: false,
          ): () {
            if (_isTextInputFocused) return;
            if (canEditShortcuts && controller.meta.isInfinite) {
              _relayoutMindmapTree();
            }
          },
          const SingleActivator(
            LogicalKeyboardKey.keyF,
            control: true,
            includeRepeats: false,
          ): () {
            if (presenting) return;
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
            if (presenting) return;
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

  /// Applies directional spatial slide (for tab switching) or downward dismiss
  /// contraction (for closing an active tab) strictly inside the document
  /// viewport so the top 48dp tab bar stays 100% anchored and steady.
  Widget _wrapTabViewportTransition(Widget child) {
    final isClose = _tabTransitionKind == TabViewportTransitionKind.closeActive;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final dirSign =
        (_tabTransitionKind == TabViewportTransitionKind.switchPrev ? -1.0 : 1.0) *
        (isRtl ? -1.0 : 1.0);

    // Zero-FBO tab transition: incoming document glides in opaque (no
    // full-screen OpacityLayer offscreen FBO on Impeller OpenGLES), while the
    // outgoing snapshot fades directly via RawImage BlendMode.modulate.
    final Widget incomingLayer = RepaintBoundary(
      key: _tabSnapshotKey,
      child: isClose
          ? ScaleTransition(
              scale: Tween<double>(begin: 0.965, end: 1.0).animate(_tabCurve),
              child: child,
            )
          : SlideTransition(
              position: Tween<Offset>(
                begin: Offset(0.055 * dirSign, 0),
                end: Offset.zero,
              ).animate(_tabCurve),
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.985, end: 1.0).animate(_tabCurve),
                child: child,
              ),
            ),
    );

    final Widget? outgoingLayer = _outgoingSnapshot == null
        ? null
        : Positioned.fill(
            child: IgnorePointer(
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: Offset.zero,
                  end: isClose
                      ? const Offset(0, 0.045)
                      : Offset(-0.04 * dirSign, 0),
                ).animate(_tabCurve),
                child: ScaleTransition(
                  scale: Tween<double>(
                    begin: 1.0,
                    end: isClose ? 0.90 : 0.975,
                  ).animate(_tabCurve),
                  child: AnimatedBuilder(
                    animation: isClose ? _tabOutFadeClose : _tabOutFadeSwitch,
                    builder: (context, _) {
                      final fade = isClose
                          ? _tabOutFadeClose.value
                          : _tabOutFadeSwitch.value;
                      final alpha = (1.0 - fade).clamp(0.0, 1.0);
                      return RawImage(
                        image: _outgoingSnapshot,
                        fit: BoxFit.cover,
                        alignment: Alignment.topCenter,
                        filterQuality: FilterQuality.low,
                        color: Colors.white.withValues(alpha: alpha),
                        colorBlendMode: BlendMode.modulate,
                      );
                    },
                  ),
                ),
              ),
            ),
          );

    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [incomingLayer, ?outgoingLayer],
      ),
    );
  }

  double _lastLayoutWidth = 0;

  bool _canDockNavPanel(BuildContext context, {double? availableWidth}) {
    final width = availableWidth ??
        (_lastLayoutWidth > 0
            ? _lastLayoutWidth
            : MediaQuery.sizeOf(context).width);
    return width >= 760 && controller.kind != DocumentKind.infinite;
  }

  Future<void> _openBacklinkDocument(
    String docId, {
    bool popModal = false,
  }) => _runGuarded(() async {
    await widget.workspace.openDocument(docId);
    if (popModal && mounted) {
      Navigator.of(context, rootNavigator: true).maybePop();
    }
  });

  Future<void> _copyPageLink() async {
    final liveIndex = _readerScrollActive
        ? (_readerScrollKey.currentState?.currentAnchorIndex ??
              controller.pageIndex)
        : controller.pageIndex;
    final link = formatPageWikiLink(
      controller.meta.title,
      liveIndex,
      isInfinite: controller.meta.isInfinite,
    );
    if (link.isEmpty) return;
    final bottomMargin = controller.readerMode
        ? _readerSearchNoticeBottomMargin(
            searchBarWillBeVisible: _readerSearchBarVisible,
          )
        : null;
    try {
      await Clipboard.setData(ClipboardData(text: link));
      if (!mounted) return;
      if (bottomMargin != null) {
        showReaderSnack(
          context,
          context.l10n.pageLinkCopied,
          bottomMargin: bottomMargin,
        );
      } else {
        _showSnack(context.l10n.pageLinkCopied);
      }
    } catch (_) {
      if (!mounted) return;
      if (bottomMargin != null) {
        showReaderSnack(
          context,
          context.l10n.copyFailed,
          bottomMargin: bottomMargin,
        );
      } else {
        _showSnack(context.l10n.copyFailed);
      }
    }
  }

  Future<void> _openCanvasWikiLink(String target) => _runGuarded(() async {
    if (!mounted) return;
    await showWikiLinkPeekSheet(
      context,
      widget.workspace,
      target,
      currentDocumentId: controller.documentId,
      beforeNavigate: _ensureSaved,
    );
  });

  Widget _buildDockedNavPanel(
    BuildContext context, {
    required bool allowShow,
    required double availableWidth,
  }) {
    if (!_canDockNavPanel(context, availableWidth: availableWidth)) {
      return const SizedBox.shrink();
    }
    final open =
        _effectiveNavPanelOpen(availableWidth: availableWidth) && allowShow;
    final panelWidth = availableWidth >= 1040 ? 312.0 : 288.0;
    return MeowoReveal(
      visible: open,
      axis: Axis.horizontal,
      slideOffset: const Offset(-0.12, 0),
      alignment: AlignmentDirectional.centerEnd,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: panelWidth,
            child: DocumentNavPanel(
              controller: controller,
              tab: _navPanelTab,
              docked: true,
              onTabChanged: _rememberNavTab,
              onSelectPage: (index) => unawaited(_navigateToPage(index)),
              onOpenMemo: (memoId) => unawaited(
                widget.workspace.openSourceRef(SourceRef(memoId: memoId)),
              ),
              onOpenDocument: (docId) => unawaited(_openBacklinkDocument(docId)),
              onOpenLocalGraph: () => unawaited(
                Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => KnowledgeGraphScreen(
                      workspace: widget.workspace,
                      initialFocusNodeId: 'doc:${controller.documentId}',
                      initialLocalOnly: true,
                    ),
                  ),
                ),
              ),
              onReviewFlashcards: () => unawaited(
                Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => StudyReviewScreen(workspace: widget.workspace),
                  ),
                ),
              ),
              onSynthesizeMindmap:
                  ({
                    required List<MindmapExcerptInput> excerpts,
                    required bool populatedChaptersOnly,
                  }) => _synthesizeBookMindmap(
                    excerpts: excerpts,
                    populatedChaptersOnly: populatedChaptersOnly,
                  ),
              onClose: () => setState(() {
                _navPanelUserToggled = true;
                _navPanelOpen = false;
              }),
            ),
          ),
          const VerticalDivider(width: 1),
        ],
      ),
    );
  }

  /// Unified document workspace shared seamlessly across Reader and Annotate
  /// modes. Keeping [CanvasView], [DocumentNavPanel], and the 48dp top bar
  /// shell continuously mounted prevents full-tree remount flashes while
  /// choreographing all mode-specific chrome (tool dock, scrubber, floating
  /// pills, layers sidebar, surface tone, and scroll/canvas swap).
  Widget _buildDocumentWorkspace(
    BuildContext context,
    EditorScreenActions actions,
    AppLocalizations l10n,
  ) {
    final isReader = controller.readerMode;
    final reduced = MeowoMotion.reduce(context);
    final showEpubReflow =
        isReader &&
        _epubReflowActive &&
        controller.meta.book?.format == 'epub';

    final Widget workspaceBody;
    if (showEpubReflow) {
      workspaceBody = KeyedSubtree(
        key: const ValueKey('mode-epub-reflow'),
        child: EpubReflowView(
          controller: controller,
          onExitReflow: () => setState(() => _epubReflowActive = false),
          onChromeToggle: _toggleReaderChrome,
        ),
      );
    } else {
      final readerVisible = _readerChromeVisible;
      final useScroll = _readerScrollActive;
      final presenting = _mindmapPresentation != null;
      final hideEditorChrome = _focusMode || presenting;
      final topBarVisible = isReader ? readerVisible : !hideEditorChrome;
      final topChromeHeight =
          kMeowoWorkspaceTopBarHeight + MediaQuery.paddingOf(context).top;
      final safeBottom = MediaQuery.paddingOf(context).bottom;
      final hasJumpBack =
          controller.jumpBackPageIndex != null &&
          controller.jumpBackPageIndex != controller.pageIndex;
      final double scrollOverlayBottom;
      if (!readerVisible) {
        scrollOverlayBottom = safeBottom + 20;
      } else {
        final searchExtra = _readerSearchBarVisible ? 56.0 : 0.0;
        final jumpBackExtra = hasJumpBack ? 40.0 : 0.0;
        scrollOverlayBottom = safeBottom + 104.0 + searchExtra + jumpBackExtra;
      }

      final scheme = Theme.of(context).colorScheme;
      final bookTheme = controller.meta.isBook
          ? controller.readingTheme
          : ReadingTheme.paper;
      final surfaceColor = switch (bookTheme) {
        ReadingTheme.dark => const Color(0xFF111215),
        ReadingTheme.sepia => const Color(0xFFEBE2CE),
        ReadingTheme.mint => const Color(0xFFDCEBE0),
        ReadingTheme.paper =>
          isReader
              ? scheme.surface
              : (controller.kind == DocumentKind.infinite
                    ? scheme.surfaceContainerLowest
                    : scheme.surfaceContainerLow),
      };

      final screenWidth = MediaQuery.sizeOf(context).width;
      final useSpread =
          isReader &&
          controller.meta.isBook &&
          controller.readerLayout == ReaderLayout.spread &&
          screenWidth >= kReaderSpreadMinWidth;

      final Widget activeSurfaceWidget = useScroll
          ? Focus(
              key: const ValueKey('surface-reader-scroll'),
              autofocus: true,
              focusNode: _readerScrollFocusNode,
              onKeyEvent: _handleCanvasKeyEvent,
              child: ReaderScrollView(
                key: _readerScrollKey,
                controller: controller,
                keyboardFocusNode: _readerScrollFocusNode,
                zoomNotifier: _zoomNotifier,
                bottomOverlayInset: scrollOverlayBottom,
                readerChromeVisible: readerVisible,
                onReaderChromeToggle: _toggleReaderChrome,
                onExternalLinkTap: _openExternalLink,
                onOpenWikiLink: (target) => unawaited(_openCanvasWikiLink(target)),
                onSaveFailure: _notifySaveFailure,
              ),
            )
          : useSpread
          ? Focus(
              key: const ValueKey('surface-reader-spread'),
              autofocus: true,
              focusNode: _canvasFocusNode,
              onKeyEvent: _handleCanvasKeyEvent,
              child: ReaderSpreadView(
                key: _readerSpreadKey,
                controller: controller,
                onReaderChromeToggle: _toggleReaderChrome,
                onSaveFailure: _notifySaveFailure,
              ),
            )
          : Focus(
              key: const ValueKey('surface-canvas'),
              autofocus: true,
              focusNode: _canvasFocusNode,
              onKeyEvent: _handleCanvasKeyEvent,
              child: CanvasView(
                key: _canvasKey,
                controller: controller,
                zoomNotifier: _zoomNotifier,
                onReaderChromeToggle: isReader ? _toggleReaderChrome : null,
                onExternalLinkTap: _openExternalLink,
                onOpenWikiLink: (target) => unawaited(_openCanvasWikiLink(target)),
                onCopySelectionOutline: () =>
                    unawaited(_copySelectedCardsOutline()),
                onCreateFlashcardsFromSelection: controller.readOnly
                    ? null
                    : () => unawaited(_createFlashcardsFromSelectedCards()),
                onSaveFailure: _notifySaveFailure,
                minimapBottomInset:
                    MediaQuery.sizeOf(context).width >= 760 ? 84.0 : 12.0,
                onMinimapVisibilityChanged: (visible) {
                  if (mounted && _minimapVisible != visible) {
                    setState(() => _minimapVisible = visible);
                  }
                },
                presentation: _mindmapPresentation,
                onAudioSeekElementTap: (elementId) {
                  final audio = _audioNotes;
                  if (audio == null || audio.isRecording) return false;
                  if (!_audioBarOpen && audio.activeSession == null) {
                    return false;
                  }
                  final cue = audio.findCueForElement(elementId);
                  if (cue == null) return false;
                  if (!_audioBarOpen) setState(() => _audioBarOpen = true);
                  unawaited(
                    audio.playSession(cue.session, startAtMs: cue.offsetMs),
                  );
                  return true;
                },
              ),
            );

      // Single-instance surface swap avoids duplicate GlobalKeys/FocusNodes
      // during rapid Paged <-> Scroll <-> Spread toggling while giving each
      // newly mounted surface a smooth GPU fade entrance.
      final documentSurface = AnimatedContainer(
        duration: reduced ? Duration.zero : const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        color: surfaceColor,
        child: MeowoEntranceFadeSlide(
          key: ValueKey(
            useScroll
                ? 'surface-wrap-scroll'
                : (useSpread ? 'surface-wrap-spread' : 'surface-wrap-canvas'),
          ),
          enabled: _hasToggledReaderMode,
          offset: Offset.zero,
          duration: const Duration(milliseconds: 180),
          child: activeSurfaceWidget,
        ),
      );

      final textSelectionReveal = MeowoReveal(
        visible: controller.hasTextSelection,
        enterDuration: MeowoMotion.enterFast,
        slideOffset: const Offset(0, 0.14),
        alignment: Alignment.bottomCenter,
        animateSize: false,
        child: TextSelectionBar(
          controller: controller,
          onCopy: () => unawaited(_copySelectedText()),
          onClear: controller.clearTextSelection,
          onHighlight: controller.readOnly ? null : _highlightSelectedText,
          onHighlightColor: controller.readOnly
              ? null
              : _highlightSelectedTextWithColor,
          onQuote: controller.readOnly ? null : _quoteSelectedText,
          onSaveToMemo: controller.readOnly
              ? null
              : () => unawaited(_saveSelectedTextToMemo()),
          onAddToTodo: controller.readOnly
              ? null
              : () => unawaited(_addSelectedTextToTodo()),
          onMakeFlashcard: controller.readOnly
              ? null
              : () => unawaited(_makeFlashcardFromSelection()),
          onPinToStudyBoard: controller.readOnly
              ? null
              : () => unawaited(_pinSelectedTextToStudyBoard()),
        ),
      );

      final readOnlyBanner = Material(
        color: scheme.tertiaryContainer,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.lock_outline,
                size: 15,
                color: scheme.onTertiaryContainer,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  l10n.readOnlyBanner,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onTertiaryContainer,
                  ),
                ),
              ),
            ],
          ),
        ),
      );

      final topBarChrome = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isReader)
            ReaderTopChrome(
              controller: controller,
              actions: actions,
              navPanelOpen: _effectiveNavPanelOpen(),
              onToggleNavPanel: controller.meta.isInfinite
                  ? null
                  : () => unawaited(_toggleNavPanel()),
              leadingTabsSlot: widget.leadingTabsSlot,
              animateTrailing: _hasToggledReaderMode,
              onExitReadingMode: () {
                unawaited(_exitReaderMode());
              },
              onSelectText: () {
                unawaited(_selectReaderText());
              },
              onToggleReaderLayout: () {
                unawaited(_toggleReaderLayout());
              },
              onSelectSpreadLayout: () {
                unawaited(_selectSpreadLayout());
              },
              onToggleEpubReflow: () {
                if (controller.meta.book?.format == 'epub') {
                  setState(() => _epubReflowActive = true);
                }
              },
              onSmartCrop: () {
                unawaited(_smartCropReaderPage());
              },
              onScrollAnnotate: () {
                if (!controller.readOnly && _readerScrollActive) {
                  controller.setTool(EditorTool.pen);
                }
              },
              onPickPageMargins: _pickPageMargins,
            )
          else
            EditorTopBar(
              controller: controller,
              actions: actions,
              leadingTabsSlot: widget.leadingTabsSlot,
              animateTrailing: _hasToggledReaderMode,
              focusMode: _focusMode,
              onToggleFocus: () => setState(() => _focusMode = !_focusMode),
              navPanelOpen: _effectiveNavPanelOpen(),
              layersPanelOpen: _layersPanelOpen,
              onToggleNavPanel: controller.meta.isInfinite
                  ? null
                  : () => unawaited(_toggleNavPanel()),
            ),
          MeowoReveal(
            visible: !isReader && controller.readOnly && !hideEditorChrome,
            slideOffset: const Offset(0, -0.15),
            alignment: Alignment.topCenter,
            child: readOnlyBanner,
          ),
        ],
      );

      final double annotateContentTopInset = (!isReader && !hideEditorChrome)
          ? (topChromeHeight + (controller.readOnly ? 30.0 : 0.0))
          : 0.0;

      workspaceBody = KeyedSubtree(
        key: const ValueKey('mode-workspace-main'),
        child: Stack(
          children: [
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  _lastLayoutWidth = constraints.maxWidth;
                  final wide = constraints.maxWidth >= 1040;
                  final floatingChrome = constraints.maxWidth >= 760;

                  final annotateBottomWidgets = Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      textSelectionReveal,
                      MeowoReveal(
                        visible:
                            !controller.hasTextSelection &&
                            controller.hasSelection,
                        enterDuration: MeowoMotion.enterFast,
                        slideOffset: const Offset(0, 0.14),
                        alignment: Alignment.bottomCenter,
                        child: SelectionBar(
                          controller: controller,
                          actions: actions,
                        ),
                      ),
                      if (!controller.meta.isInfinite && !controller.readOnly)
                        ListenableBuilder(
                          listenable: controller.brushState,
                          builder: (context, _) => MeowoReveal(
                            visible: controller.brushState.zoomWindowOpen,
                            slideOffset: const Offset(0, 0.12),
                            alignment: Alignment.bottomCenter,
                            child: ZoomWindowPanel(controller: controller),
                          ),
                        ),
                      if (_audioNotes != null && !presenting)
                        ListenableBuilder(
                          listenable: _audioNotes!,
                          builder: (context, _) {
                            final audio = _audioNotes!;
                            final showBar =
                                _audioBarOpen ||
                                audio.isRecording ||
                                audio.activeSession != null;
                            if (!showBar) return const SizedBox.shrink();
                            return Padding(
                              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 560,
                                ),
                                child: AudioNotesBar(
                                  audio: audio,
                                  onClose: () =>
                                      setState(() => _audioBarOpen = false),
                                ),
                              ),
                            );
                          },
                        ),
                      EditorBottomBar(
                        controller: controller,
                        actions: actions,
                        zoomNotifier: _zoomNotifier,
                        floatingOverlay: floatingChrome,
                      ),
                    ],
                  );

                  final readerBottomWidgets = Column(
                    key: _readerBottomStackKey,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_audioNotes != null)
                        ListenableBuilder(
                          listenable: _audioNotes!,
                          builder: (context, _) {
                            final audio = _audioNotes!;
                            final showBar =
                                audio.isRecording ||
                                audio.activeSession != null;
                            if (!showBar) return const SizedBox.shrink();
                            return Padding(
                              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 560,
                                ),
                                child: AudioNotesBar(
                                  audio: audio,
                                  onClose: () =>
                                      setState(() => _audioBarOpen = false),
                                ),
                              ),
                            );
                          },
                        ),
                      MeowoReveal(
                        visible: _readerSearchBarVisible,
                        enterDuration: MeowoMotion.enterFast,
                        slideOffset: const Offset(0, 0.14),
                        alignment: Alignment.bottomCenter,
                        child: ReaderSearchMatchBar(
                          controller: controller,
                          onPrevious: () => unawaited(
                            _stepReaderSearchMatch(forward: false),
                          ),
                          onNext: () => unawaited(
                            _stepReaderSearchMatch(forward: true),
                          ),
                          onClear: _clearReaderSearch,
                        ),
                      ),
                      ReaderBottomChrome(
                        controller: controller,
                        onOpenPages: () => unawaited(_openPagePicker()),
                        onAnnotate: () {
                          unawaited(_exitReaderMode());
                        },
                        onPrevious: useSpread
                            ? () => _readerSpreadKey.currentState?.stepPrev()
                            : () => unawaited(_turnPageWithFeedback(-1)),
                        onNext: useSpread
                            ? () => _readerSpreadKey.currentState?.stepNext()
                            : () => unawaited(_turnPageWithFeedback(1)),
                        onJumpToPage: (index) =>
                            unawaited(_navigateToPage(index, recordJump: true)),
                        onJumpBack: () => unawaited(_jumpBackWithFeedback()),
                      ),
                    ],
                  );

                  final Widget viewportStack = Stack(
                    children: [
                      Positioned.fill(
                        child: _wrapTabViewportTransition(documentSurface),
                      ),
                      if (isReader && !useScroll && !useSpread)
                        AnimatedPositionedDirectional(
                          duration: reduced
                              ? Duration.zero
                              : MeowoMotion.exitFast,
                          curve: MeowoMotion.standard,
                          end: 14,
                          bottom: scrollOverlayBottom,
                          child: ValueListenableBuilder<double>(
                            valueListenable: _zoomNotifier,
                            builder: (context, zoom, _) {
                              final showZoomPill =
                                  readerVisible || (zoom - 1.0).abs() > 0.015;
                              final zoomPercentLabel =
                                  '${(zoom * 100).round()}%';
                              return AnimatedSwitcher(
                                duration: reduced
                                    ? MeowoMotion.exitFast
                                    : MeowoMotion.enterFast,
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
                                  return FadeTransition(
                                    opacity: animation,
                                    child: ScaleTransition(
                                      scale: Tween<double>(
                                        begin: 0.96,
                                        end: 1.0,
                                      ).animate(animation),
                                      alignment: AlignmentDirectional.bottomEnd
                                          .resolve(Directionality.of(context)),
                                      child: child,
                                    ),
                                  );
                                },
                                child: showZoomPill
                                    ? Container(
                                        key: const ValueKey(
                                          'reader-paged-zoom-bar',
                                        ),
                                        decoration:
                                            MeowoSurface.floatingGlassDecoration(
                                              context,
                                              radius: 24,
                                              lightAlpha: 0.96,
                                            ),
                                        child: Material(
                                          type: MaterialType.transparency,
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                IconButton(
                                                  key: const ValueKey(
                                                    'reader-zoom-out',
                                                  ),
                                                  tooltip: '${l10n.zoom} -',
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  icon: const Icon(
                                                    Icons.remove,
                                                    size: 18,
                                                  ),
                                                  onPressed:
                                                      zoom >
                                                          kPagedMinZoom + 0.01
                                                      ? () => _canvasKey
                                                            .currentState
                                                            ?.animateZoomTo(
                                                              zoom - 0.25,
                                                            )
                                                      : null,
                                                ),
                                                TextButton(
                                                  key: const ValueKey(
                                                    'reader-zoom-reset',
                                                  ),
                                                  style: TextButton.styleFrom(
                                                    minimumSize: const Size(
                                                      48,
                                                      32,
                                                    ),
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 6,
                                                        ),
                                                    visualDensity:
                                                        VisualDensity.compact,
                                                    foregroundColor:
                                                        scheme.onSurface,
                                                  ),
                                                  onPressed:
                                                      (zoom - 1.0).abs() > 0.015
                                                      ? () {
                                                          unawaited(
                                                            HapticFeedback.selectionClick(),
                                                          );
                                                          _canvasKey
                                                              .currentState
                                                              ?.animateResetToFit();
                                                        }
                                                      : null,
                                                  child: Text(
                                                    zoomPercentLabel,
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      fontFeatures: [
                                                        FontFeature.tabularFigures(),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                                IconButton(
                                                  key: const ValueKey(
                                                    'reader-zoom-in',
                                                  ),
                                                  tooltip: '${l10n.zoom} +',
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  icon: const Icon(
                                                    Icons.add,
                                                    size: 18,
                                                  ),
                                                  onPressed:
                                                      zoom <
                                                          kPagedMaxZoom - 0.01
                                                      ? () => _canvasKey
                                                            .currentState
                                                            ?.animateZoomTo(
                                                              zoom + 0.25,
                                                            )
                                                      : null,
                                                ),
                                                IconButton(
                                                  key: const ValueKey(
                                                    'reader-zoom-doc-details-button',
                                                  ),
                                                  tooltip: l10n.documentDetails,
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  icon: const Icon(
                                                    Icons.info_outline,
                                                    size: 18,
                                                  ),
                                                  onPressed: () =>
                                                      showDocumentDetailsDialog(
                                                        context,
                                                        controller,
                                                      ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      )
                                    : const SizedBox.shrink(),
                              );
                            },
                          ),
                        ),
                      if (floatingChrome) ...[
                        Positioned(
                          top: 10,
                          left: 14,
                          right: 14,
                          child: MeowoReveal(
                            visible: !isReader && !hideEditorChrome,
                            animateSize: false,
                            slideOffset: const Offset(0, -0.75),
                            alignment: Alignment.topCenter,
                            enterDuration: const Duration(milliseconds: 220),
                            exitDuration: const Duration(milliseconds: 150),
                            child: EditorFloatingCornerPills(
                              controller: controller,
                              actions: actions,
                              zoomNotifier: _zoomNotifier,
                            ),
                          ),
                        ),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: MeowoReveal(
                            visible: !isReader && !hideEditorChrome,
                            animateSize: false,
                            slideOffset: const Offset(0, 0.55),
                            alignment: Alignment.bottomCenter,
                            enterDuration: const Duration(milliseconds: 220),
                            exitDuration: const Duration(milliseconds: 150),
                            child: annotateBottomWidgets,
                          ),
                        ),
                      ],
                      PositionedDirectional(
                        top: 12,
                        end: 14,
                        child: ExcludeFocus(
                          excluding: isReader || !_focusMode || presenting,
                          child: ExcludeSemantics(
                            excluding: isReader || !_focusMode || presenting,
                            child: IgnorePointer(
                              ignoring: isReader || !_focusMode || presenting,
                              child: AnimatedOpacity(
                                duration: reduced
                                    ? Duration.zero
                                    : ((!isReader && _focusMode && !presenting)
                                          ? MeowoMotion.enterFast
                                          : MeowoMotion.exitFast),
                                opacity:
                                    (!isReader && _focusMode && !presenting)
                                    ? 1.0
                                    : 0.0,
                                child: AnimatedScale(
                                  duration: reduced
                                      ? Duration.zero
                                      : ((!isReader &&
                                                _focusMode &&
                                                !presenting)
                                            ? MeowoMotion.enterFast
                                            : MeowoMotion.exitFast),
                                  curve:
                                      (!isReader && _focusMode && !presenting)
                                      ? MeowoMotion.standard
                                      : MeowoMotion.exit,
                                  alignment: AlignmentDirectional.topEnd
                                      .resolve(Directionality.of(context)),
                                  scale:
                                      ((!isReader &&
                                              _focusMode &&
                                              !presenting) ||
                                          reduced)
                                      ? 1.0
                                      : 0.94,
                                  child: SafeArea(
                                    bottom: false,
                                    child: Tooltip(
                                      message: l10n.exitFocusMode,
                                      excludeFromSemantics: true,
                                      child: Semantics(
                                        button: true,
                                        label: l10n.exitFocusMode,
                                        child:
                                            (!isReader &&
                                                _focusMode &&
                                                !presenting)
                                            ? Container(
                                                key: const ValueKey(
                                                  'editor-focus-exit',
                                                ),
                                                decoration:
                                                    MeowoSurface.floatingGlassDecoration(
                                                      context,
                                                      radius: 999,
                                                    ),
                                                child: Material(
                                                  type: MaterialType
                                                      .transparency,
                                                  shape: const StadiumBorder(),
                                                  clipBehavior: Clip.antiAlias,
                                                  child: InkWell(
                                                    customBorder:
                                                        const StadiumBorder(),
                                                    onTap: () => setState(
                                                      () => _focusMode = false,
                                                    ),
                                                    child: Padding(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 12,
                                                            vertical: 8,
                                                          ),
                                                      child: Icon(
                                                        Icons.fullscreen_exit,
                                                        size: MeowoIconSize.md,
                                                        color: scheme.onSurface,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              )
                                            : const SizedBox.shrink(),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isReader) textSelectionReveal,
                            MeowoReveal(
                              visible: isReader,
                              animateSize: false,
                              slideOffset: const Offset(0, 0.45),
                              alignment: Alignment.bottomCenter,
                              enterDuration: const Duration(milliseconds: 220),
                              exitDuration: const Duration(milliseconds: 150),
                              child: _chromeVisibility(
                                visible: readerVisible,
                                hiddenOffset: const Offset(0, 0.35),
                                child: readerBottomWidgets,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_mindmapPresentation != null)
                        Positioned.fill(
                          child: ListenableBuilder(
                            listenable: _mindmapPresentation!,
                            builder: (context, _) => MindmapPresentationHud(
                              presentation: _mindmapPresentation!,
                              readOnly: controller.readOnly,
                              quizBusy: _quizBusy,
                              onPrev: _presentationPrev,
                              onRevealOrNext: _presentationRevealOrNext,
                              onToggleVeil: () {
                                _mindmapPresentation?.toggleRecallVeil();
                                _canvasFocusNode.requestFocus();
                              },
                              onGenerateQuiz: () =>
                                  unawaited(_generateMindmapQuiz()),
                              onExit: _exitMindmapPresentation,
                            ),
                          ),
                        ),
                      if (_noteSearchOpen &&
                          !controller.meta.isBook &&
                          _mindmapPresentation == null)
                        Positioned(
                          top: annotateContentTopInset + 10,
                          left: 12,
                          right: 12,
                          child: Align(
                            alignment: Alignment.topCenter,
                            child: NoteSearchBar(
                              controller: _noteSearchController,
                              focusNode: _noteSearchFocus,
                              hitCount: _noteSearchHits.length,
                              activeIndex: _noteSearchIndex,
                              searching: false,
                              onQueryChanged: _runNoteSearch,
                              onPrev: () => _stepNoteSearch(-1),
                              onNext: () => _stepNoteSearch(1),
                              onClose: _closeNoteSearch,
                            ),
                          ),
                        ),
                    ],
                  );

                  final Widget workspacePane = floatingChrome
                      ? viewportStack
                      : Column(
                          children: [
                            Expanded(child: viewportStack),
                            MeowoReveal(
                              visible: !isReader && !hideEditorChrome,
                              slideOffset: const Offset(0, 0.35),
                              alignment: Alignment.bottomCenter,
                              enterDuration: const Duration(milliseconds: 220),
                              exitDuration: const Duration(milliseconds: 150),
                              child: annotateBottomWidgets,
                            ),
                          ],
                        );

                  final panelTopPad = topBarVisible
                      ? (topChromeHeight +
                            (!isReader && controller.readOnly ? 30.0 : 0.0))
                      : 0.0;

                  return Row(
                    children: [
                      AnimatedPadding(
                        duration: reduced
                            ? Duration.zero
                            : const Duration(milliseconds: 210),
                        curve: Curves.easeOutCubic,
                        padding: EdgeInsets.only(top: panelTopPad),
                        child: _buildDockedNavPanel(
                          context,
                          allowShow: isReader || !hideEditorChrome,
                          availableWidth: constraints.maxWidth,
                        ),
                      ),
                      Expanded(
                        child: AnimatedPadding(
                          duration: (reduced || useScroll)
                              ? Duration.zero
                              : const Duration(milliseconds: 210),
                          curve: Curves.easeOutCubic,
                          padding: EdgeInsets.only(top: annotateContentTopInset),
                          child: workspacePane,
                        ),
                      ),
                      if (wide)
                        AnimatedPadding(
                          duration: reduced
                              ? Duration.zero
                              : const Duration(milliseconds: 210),
                          curve: Curves.easeOutCubic,
                          padding: EdgeInsets.only(top: panelTopPad),
                          child: MeowoReveal(
                            visible:
                                !isReader &&
                                _layersPanelOpen &&
                                !hideEditorChrome,
                            axis: Axis.horizontal,
                            slideOffset: const Offset(0.14, 0),
                            alignment: AlignmentDirectional.centerStart,
                            enterDuration: const Duration(milliseconds: 220),
                            exitDuration: const Duration(milliseconds: 150),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const VerticalDivider(width: 1),
                                SizedBox(
                                  width: 248,
                                  child: LayersPanel(
                                    controller: controller,
                                    onClose: () =>
                                        setState(() => _layersPanelOpen = false),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: _chromeVisibility(
                visible: topBarVisible,
                hiddenOffset: const Offset(0, -0.35),
                child: topBarChrome,
              ),
            ),
          ],
        ),
      );
    }

    return AnimatedSwitcher(
      duration: reduced ? Duration.zero : const Duration(milliseconds: 200),
      reverseDuration:
          reduced ? Duration.zero : const Duration(milliseconds: 150),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: workspaceBody,
    );
  }

  Widget _chromeVisibility({
    required bool visible,
    required Widget child,
    Offset hiddenOffset = Offset.zero,
  }) {
    final reduced = MeowoMotion.reduce(context);
    final duration = visible ? MeowoMotion.enterMedium : MeowoMotion.exitFast;
    final curve = visible ? MeowoMotion.standard : MeowoMotion.exit;
    return ExcludeFocus(
      excluding: !visible,
      child: ExcludeSemantics(
        excluding: !visible,
        child: IgnorePointer(
          ignoring: !visible,
          child: AnimatedSlide(
            offset: (visible || reduced) ? Offset.zero : hiddenOffset,
            duration: reduced ? Duration.zero : duration,
            curve: curve,
            child: AnimatedOpacity(
              opacity: visible ? 1 : 0,
              duration: reduced ? Duration.zero : duration,
              curve: curve,
              child: child,
            ),
          ),
        ),
      ),
    );
  }

  void _toggleReaderChrome() {
    if (!mounted) return;
    setState(() => _readerChromeVisible = !_readerChromeVisible);
  }

  Future<bool> _commitReaderScrollAnchor() async {
    if (!_readerScrollActive) return true;
    final state = _readerScrollKey.currentState;
    if (state == null) return true;
    return state.commitCurrentPage();
  }

  Future<void> _toggleReaderLayout() async {
    if (controller.isDisposed || !controller.meta.isBook) return;
    if (controller.readerLayout != ReaderLayout.scroll) {
      final saved = await controller.flush();
      if (!mounted || controller.isDisposed) return;
      if (!saved) {
        _notifySaveFailure();
        return;
      }
      if (controller.hasUnsavedChanges) {
        _notifySaveFailure();
        return;
      }
      controller.setReaderLayout(ReaderLayout.scroll);
    } else {
      final committed = await _commitReaderScrollAnchor();
      if (!mounted || controller.isDisposed) return;
      if (!committed && controller.saveStatus == SaveStatus.failed) {
        _notifySaveFailure();
        return;
      }
      controller.setReaderLayout(ReaderLayout.paged);
    }
    _requestReaderSurfaceFocus();
  }

  Future<void> _selectSpreadLayout() async {
    if (controller.isDisposed || !controller.meta.isBook) return;
    if (controller.readerLayout == ReaderLayout.spread) {
      controller.setReaderLayout(ReaderLayout.paged);
      _requestReaderSurfaceFocus();
      return;
    }
    if (_readerScrollActive) {
      final committed = await _commitReaderScrollAnchor();
      if (!mounted || controller.isDisposed) return;
      if (!committed && controller.saveStatus == SaveStatus.failed) {
        _notifySaveFailure();
        return;
      }
    }
    controller.setReaderLayout(ReaderLayout.spread);
    _requestReaderSurfaceFocus();
  }

  Future<void> _selectReaderText() async {
    if (controller.isDisposed) return;
    if (controller.tool == EditorTool.textSelect) {
      _requestReaderSurfaceFocus();
      return;
    }
    if (_readerScrollActive) {
      await _commitReaderScrollAnchor();
      if (!mounted || controller.isDisposed) return;
    }
    if (controller.meta.isBook) controller.setTool(EditorTool.textSelect);
    _requestReaderSurfaceFocus();
  }

  void _handleEscape() {
    if (_mindmapPresentation != null) {
      _exitMindmapPresentation();
      return;
    }
    if (_focusMode) {
      setState(() => _focusMode = false);
      return;
    }
    if (controller.hasTextSelection) {
      controller.clearTextSelection();
      return;
    }
    if (controller.hasSelection) {
      controller.clearSelection();
      return;
    }
    if (controller.bookSearchStatus != BookSearchStatus.idle ||
        controller.bookSearchQuery.isNotEmpty) {
      controller.clearBookSearch();
      return;
    }
    if (_audioBarOpen && (_audioNotes == null || !_audioNotes!.isRecording)) {
      setState(() => _audioBarOpen = false);
      return;
    }
    if (controller.readerMode && !_readerChromeVisible) {
      setState(() => _readerChromeVisible = true);
    }
  }

  void _handleCopyShortcut() {
    if (controller.hasTextSelection) {
      unawaited(_copySelectedText());
      return;
    }
    controller.copySelection();
  }

  Future<void> _copySelectedText() async {
    final text = controller.selectedText;
    if (text.isEmpty) return;
    final ok = await copyTextToClipboard(text);
    if (!mounted) return;
    final l10n = context.l10n;
    _showSnack(ok ? l10n.copied : l10n.copyFailed);
  }

  void _highlightSelectedText() {
    _highlightSelectedTextWithColor(null);
  }

  void _highlightSelectedTextWithColor(Color? color) {
    if (controller.isDisposed || controller.readOnly) return;
    final ok = controller.highlightSelectedText(color: color);
    if (!mounted || !ok) return;
    _showSnack(
      context.l10n.readerHighlightedNotice,
      bottomMargin: controller.readerMode ? 118.0 : null,
    );
  }

  void _quoteSelectedText() {
    if (controller.isDisposed) return;
    final companion = widget.workspace.companionTabFor(controller);
    if (companion != null && !companion.isDisposed && !companion.readOnly) {
      final raw = controller.selectedText;
      final sourceLabel =
          '${controller.meta.title} · p.${controller.pageLabelOrNumber(controller.pageIndex)}';
      final ok = companion.appendQuotedText(raw, sourceLabel: sourceLabel);
      if (ok) {
        controller.clearTextSelection();
        if (!mounted) return;
        _showSnack(
          context.l10n.splitScreenQuotedNotice(companion.meta.title),
          bottomMargin: controller.readerMode ? 118.0 : null,
        );
        return;
      }
    }
    if (controller.readOnly) return;
    final ok = controller.quoteSelectedTextToNote();
    if (!mounted || !ok) return;
    _showSnack(
      context.l10n.readerQuotedNotice,
      bottomMargin: controller.readerMode ? 118.0 : null,
    );
  }

  SourceRef _currentSelectionSourceRef(String excerpt) {
    final cleanExcerpt = excerpt.replaceAll(RegExp(r'\s+'), ' ').trim();
    final rawTitle = controller.meta.title.trim().isNotEmpty
        ? controller.meta.title.trim()
        : context.l10n.untitled;
    return SourceRef(
      documentId: controller.documentId,
      documentTitle: truncateUtf8Bytes(rawTitle, 240),
      pageIndex: controller.pageIndex,
      pageLabel: truncateUtf8Bytes(
        controller.pageLabelOrNumber(controller.pageIndex),
        60,
      ),
      excerpt: truncateUtf8Bytes(cleanExcerpt, 480),
    );
  }

  Future<void> _saveSelectedTextToMemo() async {
    if (controller.isDisposed || controller.readOnly) return;
    final raw = controller.selectedText.trim();
    if (raw.isEmpty) return;
    final ref = _currentSelectionSourceRef(raw);
    final sanitizedTag = truncateUtf8Bytes(
      controller.meta.title
          .trim()
          .replaceAll(RegExp(r'[\s#,.:;!?()\[\]{}<>"`*~|\\]+'), '_')
          .replaceAll(RegExp(r'^_+|_+$'), ''),
      56,
      suffix: '',
    );
    final tagLine = sanitizedTag.isNotEmpty ? '\n\n#$sanitizedTag' : '';
    final quoted = raw.split('\n').map((l) => '> $l').join('\n');
    try {
      await widget.workspace.memoController.sendMemo(
        basicMarkdown: '$quoted$tagLine',
        sourceRef: ref,
      );
      controller.clearTextSelection();
      if (!mounted) return;
      _showSnack(
        context.l10n.savedToMemoNotice,
        bottomMargin: controller.readerMode ? 118.0 : null,
      );
    } catch (error) {
      if (!mounted) return;
      _showSnack(describeError(context.l10n, error));
    }
  }

  Future<void> _addSelectedTextToTodo() async {
    if (controller.isDisposed || controller.readOnly) return;
    final raw = controller.selectedText.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (raw.isEmpty) return;
    final ref = _currentSelectionSourceRef(raw);
    final title = truncateUtf8Bytes(raw, 420);
    final note = truncateUtf8Bytes('${ref.displayLabel()}\n\n> $raw', 60000);
    try {
      final todoCtrl = widget.workspace.todoController;
      todoCtrl.addTask(
        title: title,
        myDayDate: todoCtrl.today,
        note: note,
        sourceRef: ref,
      );
      controller.clearTextSelection();
      if (!mounted) return;
      _showSnack(
        context.l10n.addedToTodoNotice,
        bottomMargin: controller.readerMode ? 118.0 : null,
      );
    } catch (error) {
      if (!mounted) return;
      _showSnack(describeError(context.l10n, error));
    }
  }

  Future<void> _makeFlashcardFromSelection() async {
    if (controller.isDisposed || controller.readOnly) return;
    final raw = controller.selectedText.trim();
    if (raw.isEmpty) return;
    final ref = _currentSelectionSourceRef(raw);
    final deck = truncateUtf8Bytes(controller.meta.title.trim(), 56, suffix: '');
    final created = await showCreateFlashcardDialog(
      context,
      workspace: widget.workspace,
      initialFront: '',
      initialBack: raw,
      initialDeck: deck,
      sourceRef: ref,
    );
    if (created == null || !mounted || controller.isDisposed) return;
    controller.clearTextSelection();
    _showSnack(
      context.l10n.studyFlashcardAdded,
      bottomMargin: controller.readerMode ? 118.0 : null,
    );
  }

  bool _clippingRegion = false;

  Future<void> _clipRegionToStudyBoard() async {
    final activeController = controller;
    if (_clippingRegion ||
        activeController.isDisposed ||
        activeController.readOnly ||
        !activeController.meta.isBook ||
        (activeController.meta.book?.encrypted ?? false) ||
        !widget.workspace.repository.supportsNativeRgbaRender) {
      return;
    }
    final liveIndex = _readerScrollActive
        ? (_readerScrollKey.currentState?.currentAnchorIndex ??
              activeController.pageIndex)
        : activeController.pageIndex;
    if (liveIndex < 0 || liveIndex >= activeController.pages.length) return;
    final summary = activeController.pages[liveIndex];
    final bookSourceIndex = summary.sourceIndex;
    if (summary.isNotePage || bookSourceIndex == null || bookSourceIndex < 0) {
      return;
    }

    final sourceDocId = activeController.documentId;
    final sourceTitle = activeController.meta.title;
    final pageLabel = activeController.pageLabelOrNumber(liveIndex);
    final l10n = context.l10n;
    final viewportWidth = MediaQuery.sizeOf(context).width;
    // Cap preview long edge <= 1600px so oversized A0/poster PDFs never breach
    // native MuPDF kMaxTileDimension (4096px).
    final maxDim = math.max(1.0, math.max(summary.width, summary.height));
    final previewScale = (1600.0 / maxDim).clamp(0.1, 1.8).toDouble();

    _clippingRegion = true;
    ui.Image? ownedPreview;
    try {
      final rendered = await widget.workspace.repository.renderBookPageRgba(
        sourceDocId,
        bookSourceIndex,
        scale: previewScale,
      );
      if (rendered == null || rendered.width <= 0 || rendered.height <= 0) {
        if (mounted) _showSnack(l10n.errorGeneric);
        return;
      }
      final completer = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        rendered.pixels,
        rendered.width,
        rendered.height,
        ui.PixelFormat.rgba8888,
        completer.complete,
      );
      ownedPreview = await completer.future;
      if (!mounted ||
          activeController.isDisposed ||
          !identical(controller, activeController)) {
        return;
      }

      // Use exact MuPDF-rendered page dimensions (immune to CropBox/rotation drift).
      final exactPageWidth = rendered.width / previewScale;
      final exactPageHeight = rendered.height / previewScale;

      final crop = await showBookRegionSnapshotDialog(
        context,
        pageImage: ownedPreview,
        pageLabel: pageLabel,
      );
      if (crop == null ||
          !mounted ||
          activeController.isDisposed ||
          !identical(controller, activeController)) {
        return;
      }

      final pinned = await widget.workspace.pinBookRegionToStudyBoard(
        sourceDocId: sourceDocId,
        sourceTitle: sourceTitle,
        sourceDocumentPageIndex: liveIndex,
        bookSourceIndex: bookSourceIndex,
        normalizedCrop: crop,
        pageWidth: exactPageWidth,
        pageHeight: exactPageHeight,
        viewportWidth: viewportWidth,
        boardSuffix: l10n.studyBoardSuffix,
      );
      if (pinned == null ||
          !mounted ||
          activeController.isDisposed ||
          !identical(controller, activeController)) {
        return;
      }
      final bottomMargin = activeController.readerMode
          ? _readerSearchNoticeBottomMargin(
              searchBarWillBeVisible: _readerSearchBarVisible,
            )
          : null;
      final action = pinned.openedInSplit
          ? null
          : SnackBarAction(
              label: l10n.knowledgeGraphOpenNode,
              onPressed: () {
                unawaited(
                  _runGuarded(() async {
                    await widget.workspace.openDocument(pinned.board.documentId);
                  }),
                );
              },
            );
      _showSnack(
        l10n.pinnedToStudyBoard,
        action: action,
        duration: const Duration(seconds: 3),
        bottomMargin: bottomMargin,
      );
    } catch (error) {
      if (!mounted) return;
      _showSnack(describeError(l10n, error));
    } finally {
      ownedPreview?.dispose();
      _clippingRegion = false;
    }
  }

  Future<void> _pinSelectedTextToStudyBoard() async {
    if (controller.isDisposed || controller.readOnly) return;
    final raw = controller.selectedText.trim();
    if (raw.isEmpty) return;
    // Use controller.pageIndex (authoritative page of controller.selectedText,
    // matching _currentSelectionSourceRef) so slight scrolling never stamps
    // the wrong #pN anchor.
    final sourcePageIndex = controller.pageIndex;
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final l10n = context.l10n;
    try {
      final pinned = await widget.workspace.pinExcerptToStudyBoard(
        sourceDocId: controller.documentId,
        sourceTitle: controller.meta.title,
        sourcePageIndex: sourcePageIndex,
        excerpt: raw,
        viewportWidth: viewportWidth,
        isInfiniteSource: controller.meta.isInfinite,
        boardSuffix: l10n.studyBoardSuffix,
      );
      if (pinned == null || !mounted || controller.isDisposed) return;
      controller.clearTextSelection();
      final bottomMargin = controller.readerMode
          ? _readerSearchNoticeBottomMargin(
              searchBarWillBeVisible: _readerSearchBarVisible,
            )
          : null;
      final action = pinned.openedInSplit
          ? null
          : SnackBarAction(
              label: l10n.knowledgeGraphOpenNode,
              onPressed: () {
                unawaited(
                  _runGuarded(() async {
                    await widget.workspace.openDocument(pinned.board.documentId);
                  }),
                );
              },
            );
      _showSnack(
        l10n.pinnedToStudyBoard,
        action: action,
        duration: const Duration(seconds: 3),
        bottomMargin: bottomMargin,
      );
    } catch (error) {
      if (!mounted) return;
      _showSnack(describeError(l10n, error));
    }
  }

  Future<void> _copySelectedCardsOutline() async {
    if (controller.isDisposed) return;
    final outline = controller.buildSelectedCardsOutline().trim();
    if (outline.isEmpty) return;
    final l10n = context.l10n;
    try {
      await Clipboard.setData(ClipboardData(text: outline));
      if (!mounted) return;
      _showSnack(l10n.selectionOutlineCopied);
    } catch (_) {
      if (!mounted) return;
      _showSnack(l10n.copyFailed);
    }
  }

  bool _creatingFlashcards = false;

  Future<void> _createFlashcardsFromSelectedCards() async {
    if (_creatingFlashcards || controller.isDisposed || controller.readOnly) {
      return;
    }
    final page = controller.page;
    if (page == null) return;
    final occlusionImages = controller.selectedOcclusionImages;
    final cards = sortCardsInReadingOrder(controller.selectedTextElements)
        .whereType<TextElement>()
        .toList();
    if (cards.isEmpty && occlusionImages.isEmpty) return;
    _creatingFlashcards = true;
    try {
      final l10n = context.l10n;
      final deck = truncateUtf8Bytes(
        controller.meta.title.replaceAll('\u0000', '').trim(),
        56,
        suffix: '',
      );
      final ref = SourceRef(
        documentId: controller.documentId,
        documentTitle: truncateUtf8Bytes(
          controller.meta.title.replaceAll('\u0000', '').trim(),
          240,
        ),
        pageIndex: controller.pageIndex,
        pageLabel: truncateUtf8Bytes(
          controller.pageLabelOrNumber(controller.pageIndex),
          60,
        ),
      );
      var created = 0;
      Object? lastError;

      // 1. Generate Image-Occlusion SM-2 flashcards for any selected diagrams
      //    covered with Study Tape strokes (1 card per tape mask!).
      //    Caption is bounded BEFORE JSON fence encoding so JSON is never sliced.
      var consumedCaptions = const <String>{};
      if (occlusionImages.isNotEmpty) {
        final extracted = extractImageOcclusionCards(
          documentId: controller.documentId,
          page: page,
          images: occlusionImages,
        );
        consumedCaptions = extracted.consumedCaptionIds;
        for (final occ in extracted.cards) {
          final front = occ.front.replaceAll('\u0000', '').trim();
          final back = occ.back.replaceAll('\u0000', '').trim();
          if (front.isEmpty || back.isEmpty) continue;
          try {
            widget.workspace.repository.createFlashcard(
              frontMarkdown: front,
              backMarkdown: back,
              deck: deck,
              sourceRef: ref,
            );
            created++;
          } catch (error) {
            lastError = error;
          }
        }
      }

      // 2. Generate standard text/excerpt flashcards for remaining text cards.
      for (final card in cards) {
        if (consumedCaptions.contains(card.id)) continue;
        final pair = extractFlashcardPairFromTextCard(card);
        if (pair == null) continue;
        final front = truncateUtf8Bytes(
          pair.front.replaceAll('\u0000', '').trim(),
          4000,
        );
        final back = truncateUtf8Bytes(
          pair.back.replaceAll('\u0000', '').trim(),
          8000,
        );
        if (front.isEmpty || back.isEmpty) continue;
        try {
          widget.workspace.repository.createFlashcard(
            frontMarkdown: front,
            backMarkdown: back,
            deck: deck,
            sourceRef: ref,
          );
          created++;
        } catch (error) {
          lastError = error;
        }
      }
      if (!mounted) return;
      if (created > 0) {
        _showSnack(l10n.flashcardsCreatedFromCards(created));
      } else if (lastError != null) {
        _showSnack(describeError(l10n, lastError));
      }
    } finally {
      _creatingFlashcards = false;
    }
  }

  Future<void> _smartCropReaderPage() async {
    if (controller.isDisposed || !controller.meta.isBook) return;
    if (controller.currentTextLines.isEmpty) {
      await controller.loadCurrentPageReaderData();
      if (!mounted || controller.isDisposed) return;
    }
    final ok = _canvasState?.smartCropToTextBounds() ?? false;
    if (!ok && mounted) {
      _showSnack(
        context.l10n.readerSmartCropUnavailable,
        bottomMargin: controller.readerMode ? 118.0 : null,
      );
    }
  }

  void _showSnack(
    String message, {
    SnackBarAction? action,
    Duration duration = const Duration(seconds: 2),
    double? bottomMargin,
  }) {
    if (!mounted) return;
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final horizontalMargin = viewportWidth > 680
        ? ((viewportWidth - 520) / 2).clamp(16.0, 480.0)
        : 16.0;
    final effectiveBottomMargin =
        bottomMargin ??
        (controller.readerMode
            ? 72.0 +
                  (controller.hasTextSelection ? 44.0 : 0.0) +
                  (_readerSearchBarVisible ? 56.0 : 0.0)
            : (controller.hasTextSelection ? 158.0 : 120.0));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: action,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          margin: EdgeInsets.fromLTRB(
            horizontalMargin,
            0,
            horizontalMargin,
            effectiveBottomMargin,
          ),
          duration: duration,
        ),
      );
  }

  Future<void> _toggleBookmark() async {
    if (!controller.meta.isBook || controller.page == null) return;
    if (_readerScrollActive) {
      final committed = await _commitReaderScrollAnchor();
      if (!mounted || controller.isDisposed) return;
      if (!committed && controller.saveStatus == SaveStatus.failed) {
        _notifySaveFailure();
        return;
      }
    }
    final page = controller.page;
    if (page == null) return;
    final code = controller.toggleBookmark(page.id);
    if (!mounted) return;
    final l10n = context.l10n;
    if (code != null) {
      _showSnack(errorCodeText(l10n, code));
      return;
    }
    _showSnack(
      controller.isCurrentPageBookmarked
          ? l10n.readerBookmarkAdded
          : l10n.readerBookmarkRemoved,
    );
  }

  Future<void> _enterReaderMode() async {
    if (!controller.meta.isBook) return;
    if (controller.readerLayout == ReaderLayout.scroll) {
      final saved = await controller.flush();
      if (!mounted || controller.isDisposed) return;
      if (!saved) {
        _notifySaveFailure();
        return;
      }
    }
    controller.setReaderMode(true);
    controller.setTool(EditorTool.hand);
    if (!mounted) return;
    setState(() {
      _hasToggledReaderMode = true;
      _readerChromeVisible = true;
    });
    _requestReaderSurfaceFocus();
  }

  Future<void> _exitReaderMode() async {
    if (!controller.readerMode) return;
    if (_readerScrollActive) {
      final committed = await _commitReaderScrollAnchor();
      if (!mounted || controller.isDisposed) return;
      if (!committed && controller.saveStatus == SaveStatus.failed) {
        _notifySaveFailure();
        return;
      }
    }
    controller.setReaderMode(false);
    controller.restoreAnnotateTool();
    if (!mounted) return;
    setState(() {
      _hasToggledReaderMode = true;
      _readerChromeVisible = true;
      if (_lastLayoutWidth >= 1040 && !controller.meta.isInfinite) {
        _navPanelUserToggled = true;
        _navPanelOpen = true;
      }
    });
    _requestReaderSurfaceFocus();
  }

  void _openExternalLink(BookLink link) {
    if (!mounted) return;
    unawaited(showExternalLinkDialog(context, link.uri));
  }

  double _estimatedReaderSearchBarHeight() {
    final textScaler = MediaQuery.textScalerOf(context);
    final estimated = textScaler.scale(12) * 1.5 * 2 + 8;
    return estimated < 48.0 ? 48.0 : estimated;
  }

  double _readerSearchNoticeBottomMargin({
    required bool searchBarWillBeVisible,
  }) {
    var stackHeight = 0.0;
    final renderObject = _readerBottomStackKey.currentContext
        ?.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize) {
      stackHeight = renderObject.size.height;
    }
    if (stackHeight <= 0) {
      stackHeight =
          54.0 +
          MediaQuery.paddingOf(context).bottom +
          (searchBarWillBeVisible ? _estimatedReaderSearchBarHeight() : 0);
    } else if (searchBarWillBeVisible && !_readerSearchBarVisible) {
      // The search sheet hides the persistent bar while open; reserve the
      // height it will occupy once the sheet closes.
      stackHeight += _estimatedReaderSearchBarHeight();
    }
    final required = stackHeight + 16.0;
    return required > kReaderSnackBottomMargin
        ? required
        : kReaderSnackBottomMargin;
  }

  Future<void> _stepReaderSearchMatch({required bool forward}) async {
    if (controller.isDisposed) return;
    final activeController = controller;
    final result = activeController.bookSearchResult;
    final hadMatches =
        activeController.bookSearchStatus == BookSearchStatus.ready &&
        result != null &&
        result.matches.isNotEmpty;
    final textOnly = result?.textOnly ?? false;
    final navigated = await activeController.nextSearchMatch(forward: forward);
    if (!mounted ||
        activeController.isDisposed ||
        !identical(controller, activeController)) {
      return;
    }
    if (!navigated) {
      if (hadMatches) {
        if (activeController.saveStatus == SaveStatus.failed) {
          _notifySaveFailure();
        } else {
          _showSnack(context.l10n.errorGeneric);
        }
      }
      return;
    }
    if (textOnly) {
      showReaderSnack(
        context,
        context.l10n.searchTextOnlyNotice,
        bottomMargin: _readerSearchNoticeBottomMargin(
          searchBarWillBeVisible: _readerSearchBarVisible,
        ),
      );
    }
  }

  void _clearReaderSearch() {
    if (controller.isDisposed) return;
    controller.clearBookSearch();
    _requestReaderSurfaceFocus();
  }

  Future<void> _openSearch() async {
    if (!controller.meta.isBook) return;
    if (_searchSheetOpen) return;
    setState(() => _searchSheetOpen = true);
    try {
      await _commitReaderScrollAnchor();
      if (!mounted || controller.isDisposed) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (sheetContext) => BookSearchSheet(
          controller: controller,
          storedTextSnackBottomMargin: () {
            return _readerSearchNoticeBottomMargin(
              searchBarWillBeVisible:
                  controller.readerMode && controller.meta.isBook,
            );
          },
        ),
      );
    } finally {
      _searchSheetOpen = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _toggleNavPanel() async {
    if (controller.kind == DocumentKind.infinite) return;
    await _commitReaderScrollAnchor();
    if (!mounted || controller.isDisposed) return;
    if (_canDockNavPanel(context)) {
      final currentlyOpen = _effectiveNavPanelOpen();
      setState(() {
        _navPanelUserToggled = true;
        _navPanelOpen = !currentlyOpen;
      });
      return;
    }
    final selected = await showDocumentNavigationSideSheet(
      context,
      controller: controller,
      initialTab: _navPanelTab,
      onTabChanged: _rememberNavTab,
      onOpenMemo: (memoId) {
        Navigator.of(context, rootNavigator: true).maybePop();
        unawaited(widget.workspace.openSourceRef(SourceRef(memoId: memoId)));
      },
      onOpenDocument: (docId) =>
          unawaited(_openBacklinkDocument(docId, popModal: true)),
      onOpenLocalGraph: () {
        Navigator.of(context, rootNavigator: true).maybePop();
        unawaited(
          Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => KnowledgeGraphScreen(
                workspace: widget.workspace,
                initialFocusNodeId: 'doc:${controller.documentId}',
                initialLocalOnly: true,
              ),
            ),
          ),
        );
      },
      onReviewFlashcards: () {
        Navigator.of(context, rootNavigator: true).maybePop();
        unawaited(
          Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => StudyReviewScreen(workspace: widget.workspace),
            ),
          ),
        );
      },
      onSynthesizeMindmap:
          ({
            required List<MindmapExcerptInput> excerpts,
            required bool populatedChaptersOnly,
          }) => _synthesizeBookMindmap(
            excerpts: excerpts,
            populatedChaptersOnly: populatedChaptersOnly,
            popModal: true,
          ),
    );
    if (selected == null || !mounted) return;
    await _navigateToPage(selected);
  }

  Future<void> _openOutline() async {
    if (!controller.meta.isBook) return;
    await _commitReaderScrollAnchor();
    if (!mounted || controller.isDisposed) return;
    if (_canDockNavPanel(context)) {
      final currentlyOpen = _effectiveNavPanelOpen();
      if (currentlyOpen && _navPanelTab == DocumentNavTab.outline) {
        setState(() {
          _navPanelUserToggled = true;
          _navPanelOpen = false;
        });
      } else {
        _rememberNavTab(DocumentNavTab.outline);
        setState(() {
          _navPanelUserToggled = true;
          _navPanelOpen = true;
        });
      }
      return;
    }
    _rememberNavTab(DocumentNavTab.outline);
    final selected = await showDocumentNavigationSideSheet(
      context,
      controller: controller,
      initialTab: DocumentNavTab.outline,
      onTabChanged: _rememberNavTab,
      onOpenMemo: (memoId) {
        Navigator.of(context, rootNavigator: true).maybePop();
        unawaited(widget.workspace.openSourceRef(SourceRef(memoId: memoId)));
      },
      onOpenDocument: (docId) =>
          unawaited(_openBacklinkDocument(docId, popModal: true)),
      onOpenLocalGraph: () {
        Navigator.of(context, rootNavigator: true).maybePop();
        unawaited(
          Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => KnowledgeGraphScreen(
                workspace: widget.workspace,
                initialFocusNodeId: 'doc:${controller.documentId}',
                initialLocalOnly: true,
              ),
            ),
          ),
        );
      },
      onReviewFlashcards: () {
        Navigator.of(context, rootNavigator: true).maybePop();
        unawaited(
          Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => StudyReviewScreen(workspace: widget.workspace),
            ),
          ),
        );
      },
      onSynthesizeMindmap:
          ({
            required List<MindmapExcerptInput> excerpts,
            required bool populatedChaptersOnly,
          }) => _synthesizeBookMindmap(
            excerpts: excerpts,
            populatedChaptersOnly: populatedChaptersOnly,
            popModal: true,
          ),
    );
    if (selected == null || !mounted) return;
    await _navigateToPage(selected);
  }

  bool _synthesizingMindmap = false;

  Future<void> _synthesizeBookMindmap({
    required List<MindmapExcerptInput> excerpts,
    required bool populatedChaptersOnly,
    bool popModal = false,
  }) async {
    final activeController = controller;
    if (_synthesizingMindmap ||
        activeController.isDisposed ||
        activeController.readOnly ||
        !activeController.meta.isBook) {
      return;
    }
    _synthesizingMindmap = true;
    try {
      if (popModal) {
        Navigator.of(context, rootNavigator: true).maybePop();
      }
      final l10n = context.l10n;
      final viewportWidth = MediaQuery.sizeOf(context).width;
      final res = await widget.workspace.synthesizeBookMindmap(
        bookController: activeController,
        excerpts: excerpts,
        populatedChaptersOnly: populatedChaptersOnly,
        viewportWidth: viewportWidth,
        boardSuffix: l10n.studyBoardSuffix,
        untitledFallback: l10n.untitled,
        pageGroupLabel: l10n.synthesizeMindmapPagesGroup,
      );
      if (res == null || !mounted) return;
      if (res.openedInSplit && _effectiveNavPanelOpen()) {
        setState(() {
          _navPanelUserToggled = true;
          _navPanelOpen = false;
        });
      }
      _showSnack(
        res.cardsAdded > 0
            ? l10n.synthesizeMindmapAdded(res.cardsAdded)
            : l10n.synthesizeMindmapUpToDate,
      );
    } catch (e) {
      if (!mounted) return;
      _showSnack(describeError(context.l10n, e));
    } finally {
      _synthesizingMindmap = false;
    }
  }

  Future<void> _openPageText() async {
    if (!controller.meta.isBook) return;
    await _commitReaderScrollAnchor();
    if (!mounted || controller.isDisposed) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => PageTextSheet(controller: controller),
    );
  }

  Future<void> _openBookmarks() async {
    if (!controller.meta.isBook) return;
    await _commitReaderScrollAnchor();
    if (!mounted || controller.isDisposed) return;
    final index = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => BookmarksSheet(controller: controller),
    );
    if (index == null || !mounted) return;
    await _navigateToPage(index, recordJump: true);
  }

  Future<bool> _navigateToPage(int index, {bool recordJump = false}) async {
    if (controller.isDisposed) return false;
    if (_readerScrollActive) {
      await _commitReaderScrollAnchor();
      if (!mounted || controller.isDisposed) return false;
    }
    var ok = false;
    await _runGuarded(() async {
      ok = recordJump
          ? await controller.jumpToPage(index)
          : await controller.goToPage(index);
    });
    if (!ok && mounted && controller.saveStatus == SaveStatus.failed) {
      _notifySaveFailure();
    }
    return ok;
  }

  Future<void> _jumpBackWithFeedback() async {
    if (controller.isDisposed) return;
    if (_readerScrollActive) {
      await _commitReaderScrollAnchor();
      if (!mounted || controller.isDisposed) return;
    }
    final ok = await controller.jumpBack();
    if (!ok && mounted && controller.saveStatus == SaveStatus.failed) {
      _notifySaveFailure();
    }
  }

  Future<void> _turnPageWithFeedback(int direction) async {
    if (controller.isDisposed) return;
    if (_readerScrollActive) {
      await _commitReaderScrollAnchor();
      if (!mounted || controller.isDisposed) return;
    }
    final ok = await controller.turnPage(direction);
    if (!ok && mounted && controller.saveStatus == SaveStatus.failed) {
      _notifySaveFailure();
    }
  }

  void _notifySaveFailure() {
    if (!mounted) return;
    final l10n = context.l10n;
    _showSnack(
      l10n.saveFailedBody,
      duration: const Duration(seconds: 5),
      action: SnackBarAction(
        label: l10n.retry,
        onPressed: controller.retrySave,
      ),
    );
  }

  KeyEventResult _handleCanvasKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final scrollView = _readerScrollActive ? _readerScrollKey.currentState : null;
    final spreadView = _readerSpreadKey.currentState;
    final canvas = (scrollView == null && spreadView == null)
        ? _canvasState
        : null;
    if (scrollView == null && spreadView == null && canvas == null) {
      return KeyEventResult.ignored;
    }
    const panStep = 40.0;
    const scrollStep = 120.0;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowLeft:
        if (_mindmapPresentation != null) {
          if (event is KeyDownEvent) _presentationPrev();
          return KeyEventResult.handled;
        }
        if (spreadView != null) {
          if (event is KeyDownEvent) spreadView.stepPrev();
          return KeyEventResult.handled;
        }
        if (scrollView != null) return KeyEventResult.handled;
        canvas!.panByScreen(const Offset(panStep, 0));
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowRight:
        if (_mindmapPresentation != null) {
          if (event is KeyDownEvent) _presentationRevealOrNext();
          return KeyEventResult.handled;
        }
        if (spreadView != null) {
          if (event is KeyDownEvent) spreadView.stepNext();
          return KeyEventResult.handled;
        }
        if (scrollView != null) return KeyEventResult.handled;
        canvas!.panByScreen(const Offset(-panStep, 0));
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowUp:
        if (spreadView != null) return KeyEventResult.handled;
        if (scrollView != null) {
          scrollView.scrollBy(-scrollStep);
          return KeyEventResult.handled;
        }
        canvas!.panByScreen(const Offset(0, panStep));
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowDown:
        if (spreadView != null) return KeyEventResult.handled;
        if (scrollView != null) {
          scrollView.scrollBy(scrollStep);
          return KeyEventResult.handled;
        }
        canvas!.panByScreen(const Offset(0, -panStep));
        return KeyEventResult.handled;
      case LogicalKeyboardKey.pageDown:
        if (event is! KeyDownEvent) return KeyEventResult.handled;
        if (spreadView != null) {
          spreadView.stepNext();
          return KeyEventResult.handled;
        }
        if (controller.kind != DocumentKind.infinite) {
          unawaited(_turnPageWithFeedback(1));
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      case LogicalKeyboardKey.pageUp:
        if (event is! KeyDownEvent) return KeyEventResult.handled;
        if (spreadView != null) {
          spreadView.stepPrev();
          return KeyEventResult.handled;
        }
        if (controller.kind != DocumentKind.infinite) {
          unawaited(_turnPageWithFeedback(-1));
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      case LogicalKeyboardKey.tab:
        if (event is KeyDownEvent &&
            node.hasPrimaryFocus &&
            !_isTextInputFocused &&
            !controller.readOnly &&
            !controller.readerMode &&
            !controller.isInlineEditing &&
            controller.meta.isInfinite &&
            controller.singleSelectedElement != null &&
            !HardwareKeyboard.instance.isShiftPressed &&
            !HardwareKeyboard.instance.isControlPressed &&
            !HardwareKeyboard.instance.isMetaPressed &&
            !HardwareKeyboard.instance.isAltPressed) {
          if (controller.addMindmapChildCard() != null) {
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      case LogicalKeyboardKey.enter:
      case LogicalKeyboardKey.numpadEnter:
        if (event is KeyDownEvent &&
            node.hasPrimaryFocus &&
            !_isTextInputFocused &&
            !controller.readOnly &&
            !controller.readerMode &&
            !controller.isInlineEditing &&
            controller.meta.isInfinite &&
            controller.singleSelectedElement != null &&
            !HardwareKeyboard.instance.isShiftPressed &&
            !HardwareKeyboard.instance.isControlPressed &&
            !HardwareKeyboard.instance.isMetaPressed &&
            !HardwareKeyboard.instance.isAltPressed) {
          if (controller.addMindmapSiblingCard() != null) {
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      case LogicalKeyboardKey.space:
        if (_mindmapPresentation != null) {
          if (event is KeyDownEvent) _presentationRevealOrNext();
          return KeyEventResult.handled;
        }
        if (!controller.readerMode || controller.kind == DocumentKind.infinite) {
          return KeyEventResult.ignored;
        }
        if (event is! KeyDownEvent) return KeyEventResult.handled;
        final backward = HardwareKeyboard.instance.isShiftPressed;
        if (spreadView != null) {
          backward ? spreadView.stepPrev() : spreadView.stepNext();
          return KeyEventResult.handled;
        }
        unawaited(_turnPageWithFeedback(backward ? -1 : 1));
        return KeyEventResult.handled;
      case LogicalKeyboardKey.equal ||
            LogicalKeyboardKey.add ||
            LogicalKeyboardKey.numpadAdd:
        if (spreadView != null) {
          spreadView.zoomBy(1.25);
          return KeyEventResult.handled;
        }
        if (scrollView != null) {
          scrollView.zoomBy(1.25);
          return KeyEventResult.handled;
        }
        canvas!.zoomBy(1.25);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.minus || LogicalKeyboardKey.numpadSubtract:
        if (spreadView != null) {
          spreadView.zoomBy(0.8);
          return KeyEventResult.handled;
        }
        if (scrollView != null) {
          scrollView.zoomBy(0.8);
          return KeyEventResult.handled;
        }
        canvas!.zoomBy(0.8);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.digit0 || LogicalKeyboardKey.numpad0:
        if (spreadView != null) {
          spreadView.resetZoom();
          return KeyEventResult.handled;
        }
        if (scrollView != null) {
          scrollView.resetZoom();
          return KeyEventResult.handled;
        }
        canvas!.resetToFit();
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
  }

  // ---------------------------------------------------------------------------
  // Navigation / metadata
  // ---------------------------------------------------------------------------

  Future<void> _stopAudioAndLeaveIfNeeded({required bool leaveAfter}) async {
    final audio = _audioNotes;
    if (audio != null && audio.isRecording) {
      final l10n = context.l10n;
      await audio.stopAndSaveRecording(
        defaultTitleBuilder: (n) => l10n.audioDefaultTitle(n),
      );
      if (!mounted) return;
      _showSnack(l10n.audioNotesTitle);
    }
    if (leaveAfter && mounted) {
      await widget.workspace.showLibrary();
    }
  }

  Future<void> _back() async {
    if (_audioNotes?.isRecording == true) {
      await _stopAudioAndLeaveIfNeeded(leaveAfter: true);
      return;
    }
    if (_readerScrollActive) {
      final committed = await _commitReaderScrollAnchor();
      if (!mounted || controller.isDisposed) return;
      if (!committed && controller.saveStatus == SaveStatus.failed) {
        _notifySaveFailure();
        return;
      }
    }
    await widget.workspace.showLibrary();
  }

  Future<void> _rename() async {
    final l10n = context.l10n;
    final result = await showTextInputDialog(
      context,
      title: l10n.renameDocument,
      initialValue: controller.meta.title,
      labelText: l10n.titleLabel,
      maxLength: 200,
      maxUtf8Bytes: 500,
      emptyErrorText: l10n.titleRequired,
      selectAllOnFocus: true,
    );
    if (result == null || !mounted) return;
    await _runGuarded(() async {
      await widget.workspace.renameDocument(
        controller.documentId,
        result.trim(),
      );
    });
  }

  // ---------------------------------------------------------------------------
  // Editing actions
  // ---------------------------------------------------------------------------

  String _brushPresetName(AppLocalizations l10n, BrushPreset preset) {
    return switch (preset) {
      BrushPreset.fine => l10n.brushPresetFine,
      BrushPreset.standard => l10n.brushPresetStandard,
      BrushPreset.bold => l10n.brushPresetBold,
      BrushPreset.highlighter => l10n.brushPresetHighlighter,
    };
  }

  Widget _brushPresetButton(
    BuildContext dialogContext,
    AppLocalizations l10n,
    BrushPreset preset,
  ) {
    final label = _brushPresetName(l10n, preset);
    final scheme = Theme.of(dialogContext).colorScheme;
    void select() => Navigator.pop(dialogContext, preset);
    return Semantics(
      button: true,
      label: label,
      value: '${preset.width.toStringAsFixed(1)} pt',
      onTap: select,
      child: ExcludeSemantics(
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: InkWell(
            key: ValueKey('brush-preset-${preset.name}'),
            borderRadius: BorderRadius.circular(12),
            onTap: select,
            child: Container(
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color: preset.color,
                      shape: BoxShape.circle,
                      border: Border.all(color: scheme.outline, width: 1),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(dialogContext).textTheme.labelLarge,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _colorSwatchButton(
    BuildContext dialogContext,
    AppLocalizations l10n, {
    required Color color,
    required Color current,
    required String keyName,
  }) {
    final selected = color.toARGB32() == current.toARGB32();
    final scheme = Theme.of(dialogContext).colorScheme;
    void select() => Navigator.pop(dialogContext, color);
    return Semantics(
      button: true,
      selected: selected,
      label: localizedColorName(l10n, color),
      onTap: select,
      child: ExcludeSemantics(
        child: InkWell(
          key: ValueKey(keyName),
          customBorder: const CircleBorder(),
          onTap: select,
          child: Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? scheme.primary : scheme.outlineVariant,
                width: selected ? 3 : 1,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _pickColor() async {
    final activeController = controller;
    if (activeController.readOnly) return;
    final highlighter = activeController.tool == EditorTool.highlighter;
    final palette = highlighter
        ? AppColors.highlighterPalette
        : AppColors.penPalette;
    final presets = highlighter ? highlighterBrushPresets : penBrushPresets;
    final current = activeController.activeColor;
    final recentColors = activeController.recentColors;
    final result = await showDialog<Object>(
      context: context,
      builder: (dialogContext) {
        final dialogL10n = dialogContext.l10n;
        final theme = Theme.of(dialogContext);
        return AlertDialog(
          scrollable: true,
          title: Text(dialogL10n.penColor),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  dialogL10n.brushPresets,
                  style: theme.textTheme.labelLarge,
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final preset in presets)
                      _brushPresetButton(dialogContext, dialogL10n, preset),
                  ],
                ),
                if (recentColors.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    dialogL10n.recentColors,
                    style: theme.textTheme.labelLarge,
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final color in recentColors)
                        _colorSwatchButton(
                          dialogContext,
                          dialogL10n,
                          color: color,
                          current: current,
                          keyName: 'recent-color-${colorToHex(color)}',
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final color in palette)
                      _colorSwatchButton(
                        dialogContext,
                        dialogL10n,
                        color: color,
                        current: current,
                        keyName: 'color-swatch-${colorToHex(color)}',
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(dialogL10n.cancel),
            ),
          ],
        );
      },
    );
    if (result == null || !mounted || activeController.isDisposed) return;
    if (result is BrushPreset) {
      activeController.applyBrushPreset(result);
    } else if (result is Color) {
      activeController.setActiveColor(result);
    }
  }

  Future<void> _pickWidth() async {
    final l10n = context.l10n;
    final activeController = controller;
    var value = activeController.activeWidth.clamp(0.5, 32.0).toDouble();
    final result = await showMeowoDialog<double>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          final scheme = Theme.of(dialogContext).colorScheme;
          return AlertDialog(
            title: MeowoDialogHeader(
              icon: Icons.line_weight,
              title: l10n.strokeWidth,
            ),
            content: SizedBox(
              width: 340,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: ShapeDecoration(
                      color: MeowoSurface.blockColor(scheme),
                      shape: MeowoSurface.superellipse(14),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${value.toStringAsFixed(1)} pt',
                          style: MeowoType.labelStyle(
                            scheme.primary,
                            weight: FontWeight.w600,
                            tabularFigures: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        MeowoExpressiveSlider(
                          value: value,
                          min: 0.5,
                          max: 32,
                          divisions: 63,
                          semanticLabel:
                              '${l10n.strokeWidth} ${value.toStringAsFixed(1)} pt',
                          onChanged: (next) =>
                              setDialogState(() => value = next),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  if (ModalRoute.of(dialogContext)?.isCurrent ?? false) {
                    Navigator.pop(dialogContext);
                  }
                },
                child: Text(l10n.cancel),
              ),
              FilledButton(
                onPressed: () {
                  if (ModalRoute.of(dialogContext)?.isCurrent ?? false) {
                    Navigator.pop(dialogContext, value);
                  }
                },
                child: Text(l10n.apply),
              ),
            ],
          );
        },
      ),
    );
    if (result != null && mounted && !activeController.isDisposed) {
      activeController.setActiveWidth(result);
    }
  }

  Future<void> _pickPressureCurve() async {
    final l10n = context.l10n;
    final highlighter = controller.tool == EditorTool.highlighter;
    final result = await showPressureCurveDialog(
      context,
      curve: controller.meta.brushes.curveFor(highlighter),
      color: controller.activeColor,
      title: highlighter ? l10n.pressureCurveTitleHighlighter : l10n.pressureCurveTitlePen,
    );
    if (result == null || !mounted || controller.isDisposed) return;
    await _runGuarded(() => controller.setPressureCurve(highlighter, result));
  }

  Offset get _insertionCenter =>
      _canvasState?.visibleWorldCenter ?? Offset.zero;

  Future<void> _insertText() async {
    final l10n = context.l10n;
    final markdown = await showMarkdownEditor(
      context,
      initial: '',
      title: l10n.textEditorAddTitle,
      linkableDocuments: widget.workspace.allActiveDocuments,
    );
    if (markdown == null || markdown.trim().isEmpty || !mounted || controller.isDisposed) return;
    controller.addTextBox(
      markdown,
      center: _insertionCenter,
      infinite: controller.kind == DocumentKind.infinite,
    );
  }

  Future<void> _insertBody() async {
    final l10n = context.l10n;
    final existing = controller.page?.body;
    final markdown = await showMarkdownEditor(
      context,
      initial: existing?.markdown ?? '',
      title: existing == null ? l10n.bodyEditorAddTitle : l10n.bodyEditorEditTitle,
      linkableDocuments: widget.workspace.allActiveDocuments,
    );
    if (markdown == null || !mounted || controller.isDisposed) return;
    controller.addBodyText(markdown);
  }

  Future<void> _insertImage() async {
    PickedFile? picked;
    try {
      picked = await pickFileForImport(
        mimeTypes: const ['image/png', 'image/jpeg', 'image/webp'],
        extensions: const ['png', 'jpg', 'jpeg', 'webp'],
      );
      if (picked == null || !mounted) return;
      final file = picked;
      await _runGuarded(() async {
        final asset = await controller.addAssetFromFile(
          file.path,
          kind: 'image',
          name: file.name,
          mime: file.mime,
        );
        if (asset == null || !mounted || controller.isDisposed) return;
        final image = await controller.assetCache.load(asset.id);
        if (!mounted || controller.isDisposed) return;
        if (image == null) {
          _showErrorSnackText(context.l10n.imageUnavailable);
          return;
        }
        controller.addImageElement(
          assetId: asset.id,
          aspectRatio: image.width / image.height,
          center: _insertionCenter,
          infinite: controller.kind == DocumentKind.infinite,
        );
      });
    } catch (error) {
      _showErrorSnack(error);
    } finally {
      final file = picked;
      if (file != null) await discardPickedFile(file);
    }
  }

  Future<void> _insertAttachment({bool propagateErrors = false}) async {
    Future<void> run() async {
      final picked = await pickFileForImport();
      if (picked == null || !mounted) return;
      try {
        final asset = await controller.addAssetFromFile(
          picked.path,
          kind: 'attachment',
          name: picked.name,
          mime: picked.mime,
        );
        if (asset == null || !mounted || controller.isDisposed) return;
        controller.addAttachmentElement(
          asset: asset,
          center: _insertionCenter,
          infinite: controller.kind == DocumentKind.infinite,
        );
      } finally {
        await discardPickedFile(picked);
      }
    }

    if (propagateErrors) {
      await run();
    } else {
      await _runGuarded(run);
    }
  }

  Future<void> _openAttachments() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => AttachmentsSheet(
        controller: controller,
        onAdd: () => _insertAttachment(propagateErrors: true),
      ),
    );
  }

  Future<void> _editSelection() async {
    final element = controller.singleSelectedElement;
    if (element == null || !mounted) return;
    if (element is TextElement) {
      final l10n = context.l10n;
      final markdown = await showMarkdownEditor(
        context,
        initial: element.markdown,
        title: l10n.textEditorEditTitle,
        linkableDocuments: widget.workspace.allActiveDocuments,
      );
      if (markdown == null || !mounted || controller.isDisposed) return;
      controller.editTextElement(element.id, markdown);
      return;
    }
    if (element is ImageElement) {
      final image = await controller.assetCache.load(element.assetId);
      if (!mounted || controller.isDisposed) return;
      if (image == null) {
        _showErrorSnackText(context.l10n.imageUnavailable);
        return;
      }
      final result = await showImageEditorDialog(context, image: image, element: element);
      if (result == null || !mounted || controller.isDisposed) return;
      controller.updateImageElement(
        element.id,
        cropLeft: result.crop.left,
        cropTop: result.crop.top,
        cropRight: result.crop.right,
        cropBottom: result.crop.bottom,
        rotation: result.rotation,
        flipH: result.flipH,
        flipV: result.flipV,
      );
    }
  }

  void _fitSelectionTextToContent() {
    if (!mounted || controller.isDisposed || controller.readOnly) return;
    final page = controller.page;
    final element = controller.singleSelectedElement;
    if (page == null || element is! TextElement) return;
    if (page.elementById(element.id) is! TextElement) return;
    controller.fitTextElementToContent(element.id);
  }

  Future<void> _openSelectionAttachment() async {
    final element = controller.singleSelectedElement;
    if (element is! AttachmentElement) return;
    await _runGuarded(() => controller.openAttachment(element));
  }

  void _toggleLasso() => controller.setLassoRectangle(!controller.lassoRectangle);

  Future<void> _pickPageBackground() async {
    if (!controller.canChangePageBackground) return;
    final page = controller.page;
    if (page == null) return;
    final pageId = page.id;
    final result = await showPageBackgroundDialog(
      context,
      initial: page.background,
      initialTone: controller.paperTone,
      onToneChanged: controller.setPaperTone,
    );
    if (result == null ||
        !mounted ||
        controller.isDisposed ||
        controller.page?.id != pageId ||
        !controller.canChangePageBackground) {
      return;
    }
    controller.setPageBackground(result);
  }

  // ---------------------------------------------------------------------------
  // Pages and layers
  // ---------------------------------------------------------------------------

  Future<void> _openPagePicker() async {
    if (controller.kind == DocumentKind.infinite) return;
    await _commitReaderScrollAnchor();
    if (!mounted || controller.isDisposed) return;
    if (_canDockNavPanel(context)) {
      final currentlyOpen = _effectiveNavPanelOpen();
      if (currentlyOpen && _navPanelTab == DocumentNavTab.pages) {
        setState(() {
          _navPanelUserToggled = true;
          _navPanelOpen = false;
        });
      } else {
        _rememberNavTab(DocumentNavTab.pages);
        setState(() {
          _navPanelUserToggled = true;
          _navPanelOpen = true;
        });
      }
      return;
    }
    _rememberNavTab(DocumentNavTab.pages);
    final selected = await showDocumentNavigationSideSheet(
      context,
      controller: controller,
      initialTab: DocumentNavTab.pages,
      onTabChanged: _rememberNavTab,
      onOpenMemo: (memoId) {
        Navigator.of(context, rootNavigator: true).maybePop();
        unawaited(widget.workspace.openSourceRef(SourceRef(memoId: memoId)));
      },
      onOpenDocument: (docId) =>
          unawaited(_openBacklinkDocument(docId, popModal: true)),
      onOpenLocalGraph: () {
        Navigator.of(context, rootNavigator: true).maybePop();
        unawaited(
          Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => KnowledgeGraphScreen(
                workspace: widget.workspace,
                initialFocusNodeId: 'doc:${controller.documentId}',
                initialLocalOnly: true,
              ),
            ),
          ),
        );
      },
      onReviewFlashcards: () {
        Navigator.of(context, rootNavigator: true).maybePop();
        unawaited(
          Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => StudyReviewScreen(workspace: widget.workspace),
            ),
          ),
        );
      },
      onSynthesizeMindmap:
          ({
            required List<MindmapExcerptInput> excerpts,
            required bool populatedChaptersOnly,
          }) => _synthesizeBookMindmap(
            excerpts: excerpts,
            populatedChaptersOnly: populatedChaptersOnly,
            popModal: true,
          ),
    );
    if (selected == null || !mounted) return;
    await _navigateToPage(selected);
  }

  Future<void> _addPage() async {
    if (controller.addPageAfterCurrent()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _canvasState?.resetToFit();
      });
    }
  }

  void _duplicatePage() {
    controller.duplicateCurrentPage();
  }

  Future<void> _deletePage() async {
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.deletePage),
        content: Text(l10n.deletePageBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(l10n.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || controller.isDisposed) return;
    controller.deleteCurrentPage();
  }

  void _resetInfiniteOrigin() => _canvasState?.resetInfiniteOrigin();

  void _relayoutMindmapTree() {
    if (controller.readOnly || !controller.meta.isInfinite) return;
    final count = controller.relayoutMindmapTree();
    if (count > 0 && mounted) {
      _showSnack(context.l10n.mindmapRelayoutDone(count));
    }
  }

  void _startMindmapPresentation() {
    if (!mounted || controller.isDisposed || !controller.meta.isInfinite) return;
    controller.commitActiveInlineEdit();
    final page = controller.page;
    if (page == null) return;
    final startRootId = controller.singleSelectedElement?.id;
    final steps = buildMindmapTour(
      page,
      startRootId: startRootId,
      hiddenIds: controller.hiddenMindmapElementIds,
    );
    if (steps.isEmpty) return;
    controller.clearSelection();
    _closeNoteSearch();
    _mindmapPresentation?.dispose();
    final pres = MindmapPresentationController(
      steps: steps,
      recallVeilEnabled: true,
    );
    setState(() {
      _mindmapPresentation = pres;
      _presentationPageId = page.id;
    });
    _canvasFocusNode.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _mindmapPresentation == pres) {
        _canvasState?.focusWorldRect(pres.currentCameraTarget);
      }
    });
  }

  void _exitMindmapPresentation() {
    final pres = _mindmapPresentation;
    if (pres == null) return;
    setState(() {
      _mindmapPresentation = null;
      _presentationPageId = null;
    });
    pres.dispose();
  }

  void _presentationPrev() {
    final pres = _mindmapPresentation;
    if (pres == null) return;
    if (pres.previous()) {
      unawaited(HapticFeedback.selectionClick());
      _canvasState?.focusWorldRect(pres.currentCameraTarget);
    }
    _canvasFocusNode.requestFocus();
  }

  void _presentationRevealOrNext() {
    final pres = _mindmapPresentation;
    if (pres == null) return;
    final hadVeil = pres.hasUnrevealedChildren;
    final advanced = pres.revealOrAdvance();
    unawaited(HapticFeedback.selectionClick());
    if (advanced || hadVeil) {
      _canvasState?.focusWorldRect(pres.currentCameraTarget);
    }
    _canvasFocusNode.requestFocus();
  }

  Future<void> _generateMindmapQuiz() async {
    if (!mounted || controller.isDisposed || controller.readOnly || _quizBusy) {
      return;
    }
    final page = controller.page;
    if (page == null) return;
    final l10n = context.l10n;
    final deck = truncateUtf8(
      controller.meta.title.trim().isEmpty
          ? l10n.untitled
          : controller.meta.title.trim(),
      64,
    );
    setState(() => _quizBusy = true);
    try {
      final existing = controller.repository.listFlashcards(
        deck: deck,
        limit: 5000,
      );
      final existingFronts = <String>[
        for (final c in existing.flashcards) c.frontMarkdown,
      ];

      final startRootId = _mindmapPresentation?.steps.first.nodeId;
      final drafts = synthesizeMindmapQuizDrafts(
        page,
        documentId: controller.documentId,
        documentTitle: controller.meta.title,
        startRootId: startRootId,
        hiddenIds: controller.hiddenMindmapElementIds,
        existingFronts: existingFronts,
      );
      if (drafts.isEmpty) {
        _showPresentationSnack(l10n.mindmapQuizUpToDate);
        return;
      }
      var created = 0;
      for (final d in drafts) {
        controller.repository.createFlashcard(
          frontMarkdown: truncateUtf8(d.frontMarkdown, 32000),
          backMarkdown: truncateUtf8(d.backMarkdown, 64000),
          deck: deck,
          sourceRef: d.sourceRef,
        );
        created++;
      }
      if (!mounted) return;
      _showPresentationSnack(
        l10n.mindmapQuizCreated(created),
        action: SnackBarAction(
          label: l10n.mindmapQuizStudyNow,
          onPressed: () {
            if (!mounted) return;
            _exitMindmapPresentation();
            unawaited(
              Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      StudyReviewScreen(workspace: widget.workspace),
                ),
              ),
            );
          },
        ),
      );
    } catch (error) {
      if (mounted) _showErrorSnack(error);
    } finally {
      if (mounted) {
        setState(() => _quizBusy = false);
        _canvasFocusNode.requestFocus();
      }
    }
  }

  void _showPresentationSnack(String message, {SnackBarAction? action}) {
    if (!mounted) return;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          margin: EdgeInsets.fromLTRB(16, 0, 16, safeBottom + 78),
          content: Text(message),
          action: action,
        ),
      );
  }

  void _openNoteSearch() {
    if (!mounted || controller.isDisposed || controller.meta.isBook) return;
    setState(() => _noteSearchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _noteSearchOpen) {
        _noteSearchFocus.requestFocus();
      }
    });
  }

  void _closeNoteSearch() {
    if (!_noteSearchOpen) return;
    _noteSearchGen++;
    _noteSearchDebounce?.cancel();
    setState(() {
      _noteSearchOpen = false;
      _noteSearchHits = const [];
      _noteSearchIndex = 0;
      _noteSearchController.clear();
    });
    _canvasFocusNode.requestFocus();
  }

  void _runNoteSearch(String query) {
    if (!mounted || controller.isDisposed) return;
    _noteSearchDebounce?.cancel();
    final gen = ++_noteSearchGen;
    void execute() {
      if (!mounted || controller.isDisposed || gen != _noteSearchGen) return;
      final hits = controller.searchDocumentText(query);
      setState(() {
        _noteSearchHits = hits;
        _noteSearchIndex = 0;
      });
      if (hits.isNotEmpty) {
        unawaited(_jumpToNoteSearchHit(hits.first, expectedGen: gen));
      }
    }

    if (controller.pages.length <= 1 || query.trim().isEmpty) {
      execute();
    } else {
      _noteSearchDebounce = Timer(const Duration(milliseconds: 90), execute);
    }
  }

  void _stepNoteSearch(int delta) {
    if (_noteSearchHits.isEmpty) return;
    final next = (_noteSearchIndex + delta) % _noteSearchHits.length;
    final wrapped = next < 0 ? next + _noteSearchHits.length : next;
    final gen = ++_noteSearchGen;
    setState(() => _noteSearchIndex = wrapped);
    unawaited(_jumpToNoteSearchHit(_noteSearchHits[wrapped], expectedGen: gen));
  }

  Future<void> _jumpToNoteSearchHit(
    DocumentTextHit hit, {
    required int expectedGen,
  }) async {
    if (!mounted || controller.isDisposed || expectedGen != _noteSearchGen) {
      return;
    }
    if (hit.pageIndex < 0 || hit.pageIndex >= controller.pages.length) return;
    if (controller.pageIndex != hit.pageIndex) {
      final ok = await controller.goToPage(hit.pageIndex);
      if (!ok ||
          !mounted ||
          controller.isDisposed ||
          expectedGen != _noteSearchGen) {
        return;
      }
    }
    if (hit.elementId != null) {
      controller.expandAncestorsOf(hit.elementId!);
      final el = controller.page?.elementById(hit.elementId!);
      if (el != null) {
        controller.requestFocusWorldPoint(
          el.visualBounds.center,
          minZoom: controller.meta.isInfinite ? 0.9 : 1.4,
        );
        return;
      }
    }
    controller.requestFocusWorldPoint(
      hit.worldCenter,
      minZoom: controller.meta.isInfinite ? 0.9 : 1.4,
    );
  }

  void _fitInfiniteContent() {
    final fitted = _canvasState?.fitInfiniteContent() ?? false;
    if (!fitted && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(context.l10n.emptyCanvasNotice)));
    }
  }

  Future<void> _toggleLayers() async {
    final renderBox = context.findRenderObject() as RenderBox?;
    final paneWidth = renderBox?.hasSize == true
        ? renderBox!.size.width
        : MediaQuery.sizeOf(context).width;
    final wide = paneWidth >= 1040;
    if (wide) {
      setState(() => _layersPanelOpen = !_layersPanelOpen);
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * 0.62,
        child: LayersPanel(
          controller: controller,
          onClose: () => Navigator.pop(sheetContext),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Export
  // ---------------------------------------------------------------------------

  Future<bool> _ensureSaved() async {
    final saved = await controller.flush();
    if (!saved && mounted) {
      _showErrorSnackText(context.l10n.saveFailedBody);
    }
    return saved;
  }

  Future<ExportDestination?> _chooseExportDestination({
    required String suggestedName,
    required String mime,
  }) async {
    try {
      return await chooseExportDestination(suggestedName: suggestedName, mime: mime);
    } catch (error) {
      _showErrorSnack(error);
      return null;
    }
  }

  Future<void> _writePngDestination(ExportDestination destination, List<int> bytes) async {
    if (destination.usesSaf) {
      await File(destination.filePath).writeAsBytes(bytes, flush: true);
      return;
    }
    final temp = File(
      '${destination.filePath}.meowo-tmp-${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(destination.filePath);
    } catch (_) {
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {
        // Best-effort cleanup of the temporary export file.
      }
      rethrow;
    }
  }

  Future<bool> _confirmOverwriteIfNeeded(String path, {required bool exists}) async {
    if (!exists) return true;
    final l10n = context.l10n;
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.exportOverwriteTitle),
        content: SelectableText(l10n.exportOverwriteBody(path)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(l10n.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.replace),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _runExport(Future<void> Function() action) async {
    if (_exportBusy || controller.isDisposed) return;
    _exportBusy = true;
    try {
      await action();
    } finally {
      _exportBusy = false;
    }
  }

  Future<void> _exportMeowo() => _runExport(_exportMeowoImpl);

  Future<void> _exportMeowoImpl() async {
    if (!await _ensureSaved()) return;
    if (!mounted) return;
    final l10n = context.l10n;
    final title = truncateUtf8(
      sanitizeFileTitle(controller.meta.title, fallback: l10n.untitled),
      200,
    );
    final destination = await _chooseExportDestination(
      suggestedName: '$title.meowo',
      mime: 'application/octet-stream',
    );
    if (destination == null) return;
    var committed = false;
    try {
      if (!mounted) return;
      if (destination.exists &&
          !await _confirmOverwriteIfNeeded(destination.filePath, exists: true)) {
        return;
      }
      await _runGuarded(() async {
        await widget.workspace.exportDocument(
          controller.documentId,
          destination.filePath,
          overwrite: destination.exists,
        );
        await commitExportDestination(destination);
        committed = true;
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.exportMeowoSuccess(destination.userVisiblePath))),
        );
      });
    } finally {
      if (!committed) await discardExportDestination(destination);
    }
  }

  Future<void> _exportMarkdown() => _runExport(_exportMarkdownImpl);

  Future<void> _exportMarkdownImpl() async {
    if (!await _ensureSaved()) return;
    if (!mounted) return;
    final l10n = context.l10n;
    final title = truncateUtf8(
      sanitizeFileTitle(controller.meta.title, fallback: l10n.untitled),
      200,
    );
    final destination = await _chooseExportDestination(
      suggestedName: notesMarkdownFileName(title, fallback: l10n.untitled),
      mime: 'text/markdown',
    );
    if (destination == null) return;
    var committed = false;
    try {
      if (!mounted) return;
      if (destination.exists &&
          !await _confirmOverwriteIfNeeded(destination.filePath, exists: true)) {
        return;
      }
      await _runGuarded(() async {
        await widget.workspace.exportMarkdown(
          controller.documentId,
          destination.filePath,
          overwrite: destination.exists,
        );
        await commitExportDestination(destination);
        committed = true;
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.exportMeowoSuccess(destination.userVisiblePath))),
        );
      });
    } finally {
      if (!committed) await discardExportDestination(destination);
    }
  }

  Future<void> _exportPng() => _runExport(_exportPngImpl);

  Future<void> _exportPngImpl() async {
    if (!await _ensureSaved()) return;
    if (!mounted) return;
    final l10n = context.l10n;
    final page = controller.page;
    if (page == null) return;
    final meta = controller.meta;
    final vector = controller.currentVector;
    final infinite = controller.kind == DocumentKind.infinite;
    final title = truncateUtf8(
      sanitizeFileTitle(controller.meta.title, fallback: l10n.untitled),
      200,
    );
    final destination = await _chooseExportDestination(
      suggestedName: infinite ? '$title-canvas.png' : '$title-page-${controller.pageIndex + 1}.png',
      mime: 'image/png',
    );
    if (destination == null) return;
    var committed = false;
    try {
      if (!mounted) return;
      if (destination.exists &&
          !await _confirmOverwriteIfNeeded(destination.filePath, exists: true)) {
        return;
      }
      await _runGuarded(() async {
        final lease = await controller.loadImagesLeaseForPage(page);
        try {
          final bytes = infinite
              ? await renderInfiniteRegionPng(
                  document: meta,
                  page: page,
                  images: lease.images,
                  region: infiniteContentBounds(page),
                  pixelRatio: 2,
                )
              : await renderPagedPagePng(
                  document: meta,
                  page: page,
                  images: lease.images,
                  vector: vector,
                  pixelRatio: 2,
                );
          await _writePngDestination(destination, bytes);
          await commitExportDestination(destination);
          committed = true;
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(infinite ? l10n.exportPngInfinite : l10n.exportPngPage)),
          );
        } finally {
          lease.release();
        }
      });
    } finally {
      if (!committed) await discardExportDestination(destination);
    }
  }

  Future<void> _pickPageMargins() async {
    final activeController = controller;
    if (activeController.readOnly || activeController.meta.isInfinite) return;
    if (_readerScrollActive) {
      final committed = await _commitReaderScrollAnchor();
      if (!mounted || activeController.isDisposed) return;
      if (!committed && activeController.saveStatus == SaveStatus.failed) {
        _notifySaveFailure();
        return;
      }
    }
    final page = activeController.page;
    if (page == null) return;
    final pageId = page.id;
    final next = await showPageMarginsDialog(
      context,
      initial: page.margins,
    );
    if (next == null ||
        !mounted ||
        activeController.isDisposed ||
        activeController.page?.id != pageId) {
      return;
    }
    activeController.setPageMargins(next);
  }

  Future<void> _exportPdf() => _runExport(_exportPdfImpl);

  Future<void> _exportPdfImpl() async {
    if (!await _ensureSaved()) return;
    if (!mounted) return;
    final l10n = context.l10n;
    final pages = List<PageSummary>.unmodifiable(controller.pages);
    if (pages.isEmpty) {
      _showErrorSnackText(l10n.exportRangeNoExportPages);
      return;
    }
    final isPdfBook =
        controller.meta.isBook && (controller.meta.book?.isPdf ?? false);
    final hasStudyTape = controller.documentMayHaveStudyTape;
    final showScopeSelector =
        controller.kind != DocumentKind.infinite && pages.length > 1;
    var preserveTextLayer = isPdfBook;
    var studyTapeMode = StudyTapeExportMode.covered;
    List<int>? indexes;
    if (!showScopeSelector && !hasStudyTape) {
      indexes = const [0];
    } else {
      final pageSnapshots = List<PdfExportPageSnapshot>.unmodifiable(
        pages.map(PdfExportPageSnapshot.fromPage),
      );
      final bookmarkedPageIds = Set<String>.unmodifiable({
        for (final bookmark in controller.bookmarks) bookmark.pageId,
      });
      final options = await showPdfExportOptionsDialog(
        context,
        pages: pageSnapshots,
        bookmarkedPageIds: bookmarkedPageIds,
        currentIndex: controller.pageIndex,
        showScopeSelector: showScopeSelector,
        showPreserveTextOption: isPdfBook,
        initialPreserveTextLayer: isPdfBook,
        showStudyTapeOption: hasStudyTape,
        initialStudyTapeMode: controller.allPageTapeRevealed
            ? StudyTapeExportMode.revealed
            : StudyTapeExportMode.covered,
      );
      if (options == null || !mounted) return;
      indexes = showScopeSelector ? options.pageIndexes : const [0];
      preserveTextLayer = options.preserveTextLayer;
      studyTapeMode = options.studyTapeMode;
    }
    final stem = truncateUtf8(
      sanitizeFileTitle(controller.meta.title, fallback: l10n.untitled),
      200,
    );
    final destination = await _chooseExportDestination(
      suggestedName: annotatedPdfFileName(
        stem,
        DateTime.now(),
        fallback: l10n.untitled,
      ),
      mime: 'application/pdf',
    );
    if (destination == null) return;
    var committed = false;
    try {
      if (!mounted) return;
      if (destination.exists &&
          !await _confirmOverwriteIfNeeded(destination.filePath, exists: true)) {
        return;
      }
      if (!mounted) return;
      final exists = destination.exists;

      var sourceBytes = 0;
      final book = controller.meta.book;
      if (book != null) {
        try {
          sourceBytes = controller.repository.assetInfo(controller.documentId, book.assetId).size;
        } catch (_) {
          sourceBytes = 0;
        }
      }
      final estimate = estimatePdfExport(
        document: controller.meta,
        pages: pages,
        pageIndexes: indexes,
        sourceBytes: sourceBytes,
      );
      if (estimate.warns) {
        final proceed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(l10n.pdfExportEstimateTitle),
            content: Text(
              l10n.pdfExportEstimateBody(
                formatBytes(estimate.estimatedBytes),
                _formatDuration(l10n, estimate.estimatedSeconds),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(l10n.pdfExportContinue),
              ),
            ],
          ),
        );
        if (proceed != true || !mounted) return;
      }

      final job = PdfExportJob(
        repository: controller.repository,
        documentId: controller.documentId,
        meta: controller.meta,
        pages: pages,
        pageIndexes: indexes,
        targetPath: destination.filePath,
        overwrite: exists,
        preserveTextLayer: preserveTextLayer,
        studyTapeMode: studyTapeMode,
        assetCache: controller.assetCache,
      );
      final contextReady = Completer<BuildContext>();
      final dialogFuture = showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) {
          if (!contextReady.isCompleted) contextReady.complete(dialogContext);
          return _PdfProgressDialog(job: job);
        },
      );
      final dialogContext = await contextReady.future;
      PdfExportResult? result;
      Object? error;
      try {
        result = await job.run();
      } catch (caught) {
        error = caught;
      }
      if (error != null || result == null || result.cancelled) {
        if (dialogContext.mounted) Navigator.of(dialogContext).pop();
        await dialogFuture;
        job.dispose();
        if (!mounted) return;
        if (error != null) {
          _showErrorSnackText(l10n.exportPdfFailed(describeError(l10n, error)));
          return;
        }
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(l10n.exportCancelled)));
        return;
      }
      // Keep the progress dialog up while the Android SAF copy completes so
      // editing and repeated exports stay blocked until the file is committed.
      if (dialogContext.mounted) {
        job.progress.value = PdfExportProgress(
          phase: 'saving',
          completed: job.progress.value.completed,
          total: job.progress.value.total,
        );
      }
      try {
        await commitExportDestination(destination);
        committed = true;
      } catch (commitError) {
        if (dialogContext.mounted) Navigator.of(dialogContext).pop();
        await dialogFuture;
        job.dispose();
        if (!mounted) return;
        _showErrorSnackText(l10n.exportPdfFailed(describeError(l10n, commitError)));
        return;
      }
      if (dialogContext.mounted) Navigator.of(dialogContext).pop();
      await dialogFuture;
      job.dispose();
      if (!mounted) return;
      await _showPdfReport(result, destination.userVisiblePath);
    } finally {
      if (!committed) await discardExportDestination(destination);
    }
  }

  String _formatDuration(AppLocalizations l10n, double seconds) {
    if (seconds < 60) return l10n.durationSeconds(seconds.ceil());
    return l10n.durationMinutes((seconds / 60).toStringAsFixed(1));
  }

  Future<void> _showPdfReport(PdfExportResult result, String path) async {
    final l10n = context.l10n;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.exportPdfSuccessTitle),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.exportSavedAt),
              const SizedBox(height: 4),
              SelectableText(path),
              const SizedBox(height: 12),
              Text(l10n.exportedPagesRange(compactPageRanges(result.exportedPages))),
              if (result.fallbackPages.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(l10n.exportFallbackTitle(result.fallbackPages.length)),
                for (final fallback in result.fallbackPages)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      l10n.exportFallbackPage(
                        fallback.pageNumber,
                        fallbackReasonText(l10n, fallback.reason),
                      ),
                    ),
                  ),
              ],
              if (result.warnings.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(l10n.exportWarningsTitle(result.warnings.length)),
                for (final warning in result.warnings)
                  Text('• ${localizedPdfWarning(l10n, warning)}'),
              ],
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(l10n.done),
          ),
        ],
      ),
    );
  }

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
