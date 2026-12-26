part of 'editor_screen.dart';

extension _EditorScreenChrome on EditorScreenState {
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

  void _onNotice() {
    final code = controller.notice.value;
    if (code == null) return;
    controller.notice.value = null;
    if (!mounted) return;
    // Dispatch immediately when outside build/layout so PointerDown notices on
    // locked/hidden layers appear on the very first frame without waiting for
    // an unrelated rebuild.
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.idle) {
      _presentNotice(code);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _presentNotice(code);
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  void _presentNotice(String code) {
    if (!mounted) return;
    if (code == 'save_failed') {
      _notifySaveFailure();
      return;
    }
    final l10n = context.l10n;
    if ((code == 'layer_locked' || code == 'layer_hidden') &&
        !controller.readOnly) {
      final targetId = controller.lastBlockedLayerId ?? controller.activeLayerId;
      // Keep an already-visible identical locked/hidden notice for the same
      // layer calm instead of flickering/cancelling it on repeated touches.
      if (_activeNoticeSnack != null &&
          _activeNoticeCode == code &&
          _activeNoticeLayerId == targetId) {
        return;
      }
      final targetLayer =
          targetId != null ? controller.page?.layerById(targetId) : null;
      final isLocked = code == 'layer_locked';
      final canQuickFix =
          targetLayer != null &&
          (isLocked ? targetLayer.locked : !targetLayer.visible);
      final snackController = _showSnack(
        _noticeText(l10n, code),
        duration: MediaQuery.accessibleNavigationOf(context)
            ? const Duration(minutes: 1)
            : const Duration(seconds: 6),
        action: canQuickFix
            ? SnackBarAction(
                key: ValueKey(
                  isLocked ? 'notice-unlock-layer' : 'notice-show-layer',
                ),
                label: isLocked ? l10n.layerUnlock : l10n.layerShow,
                onPressed: () {
                  if (!controller.isDisposed) {
                    if (isLocked) {
                      controller.setLayerLocked(targetLayer.id, false);
                    } else {
                      controller.setLayerVisibility(targetLayer.id, true);
                    }
                  }
                },
              )
            : null,
      );
      _activeNoticeCode = code;
      _activeNoticeLayerId = targetId;
      _activeNoticeSnack = snackController;
      unawaited(
        snackController?.closed.whenComplete(() {
          if (identical(_activeNoticeSnack, snackController)) {
            _activeNoticeSnack = null;
            _activeNoticeCode = null;
            _activeNoticeLayerId = null;
          }
        }),
      );
      return;
    }
    _activeNoticeSnack = null;
    _activeNoticeCode = null;
    _activeNoticeLayerId = null;
    _showSnack(_noticeText(l10n, code), duration: const Duration(seconds: 3));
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
      onToggleAudioNotes: () {
        _setState(() => _audioBarOpen = !_audioBarOpen);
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
      onRenameCurrentSheet: _renameCurrentSheet,
      onResetInfiniteOrigin: _resetInfiniteOrigin,
      onFitInfiniteContent: _fitInfiniteContent,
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

  Widget _audioBar(AudioNoteController audio, {required bool show}) {
    if (!show) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: AudioNotesBar(
          audio: audio,
          onClose: () => _setState(() => _audioBarOpen = false),
        ),
      ),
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
          ? child
          : SlideTransition(
              position: Tween<Offset>(
                begin: Offset(0.055 * dirSign, 0),
                end: Offset.zero,
              ).animate(_tabCurve),
              child: child,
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

  bool _canDockNavPanel(BuildContext context, {double? availableWidth}) {
    final width = availableWidth ??
        (_lastLayoutWidth > 0
            ? _lastLayoutWidth
            : MediaQuery.sizeOf(context).width);
    return width >= 760;
  }

  Future<void> _openBacklinkDocument(
    String docId, {
    String? outlinePageId,
    bool popModal = false,
  }) => _runGuarded(() async {
    if (outlinePageId != null) {
      await widget.workspace.openOutlinePage(docId, outlinePageId);
    } else {
      await widget.workspace.openDocument(docId);
    }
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
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final startInset = isRtl
        ? MediaQuery.paddingOf(context).right
        : MediaQuery.paddingOf(context).left;
    return MeowoReveal(
      visible: open,
      axis: Axis.horizontal,
      slideOffset: const Offset(-0.12, 0),
      alignment: AlignmentDirectional.centerEnd,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: panelWidth + startInset,
            child: DocumentNavPanel(
              controller: controller,
              tab: _navPanelTab,
              docked: true,
              active: open,
              onTabChanged: _rememberNavTab,
              onSelectPage: (index) => unawaited(_navigateToPage(index)),
              onOpenMemo: (memoId) => unawaited(
                widget.workspace.openSourceRef(SourceRef(memoId: memoId)),
              ),
              onOpenDocument: (docId) => unawaited(_openBacklinkDocument(docId)),
              onOpenOutlineBacklink: (docId, outlinePageId) => unawaited(
                _openBacklinkDocument(docId, outlinePageId: outlinePageId),
              ),
              onToggleTodo: (todo) {
                widget.workspace.todoController.toggleCompleted(todo);
              },
              onClose: () => _setState(() {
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
          onExitReflow: () => _setState(() => _epubReflowActive = false),
          onChromeToggle: _toggleReaderChrome,
        ),
      );
    } else {
      final readerVisible = _readerChromeVisible;
      final hasTextSelectionNow = controller.hasTextSelection;
      if (hasTextSelectionNow && !_hadTextSelection) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
        });
      }
      _hadTextSelection = hasTextSelectionNow;
      final useScroll = _readerScrollActive;
      final hideEditorChrome = _focusMode;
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
        scrollOverlayBottom =
            safeBottom + 104.0 + searchExtra + jumpBackExtra;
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
                onSaveFailure: _notifySaveFailure,
                minimapBottomInset:
                    (_lastLayoutWidth > 0
                            ? _lastLayoutWidth
                            : MediaQuery.sizeOf(context).width) >=
                        760
                    ? 84.0
                    : 12.0,
                floatingCornerPillsVisible:
                    (!isReader &&
                        !hideEditorChrome &&
                        (_lastLayoutWidth > 0
                                ? _lastLayoutWidth
                                : MediaQuery.sizeOf(context).width) >=
                            760) ||
                    (!isReader && _focusMode),
                onMinimapVisibilityChanged: (visible) {
                  if (mounted && _minimapVisible != visible) {
                    _setState(() => _minimapVisible = visible);
                  }
                },
                onAudioSeekElementTap: (elementId) {
                  final audio = _audioNotes;
                  if (audio == null || audio.isRecording) return false;
                  if (!_audioBarOpen && audio.activeSession == null) {
                    return false;
                  }
                  final cue = audio.findCueForElement(elementId);
                  if (cue == null) return false;
                  if (!_audioBarOpen) _setState(() => _audioBarOpen = true);
                  unawaited(
                    audio.playSession(cue.session, startAtMs: cue.offsetMs),
                  );
                  return true;
                },
              ),
            );

      // Single-instance surface swap avoids duplicate GlobalKeys/FocusNodes
      // during rapid Paged <-> Scroll <-> Spread toggling without allocating a
      // full-viewport offscreen FadeTransition FBO over the heavy PDF/canvas.
      final documentSurface = AnimatedContainer(
        duration: reduced ? Duration.zero : const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        color: surfaceColor,
        child: KeyedSubtree(
          key: ValueKey(
            useScroll
                ? 'surface-wrap-scroll'
                : (useSpread ? 'surface-wrap-spread' : 'surface-wrap-canvas'),
          ),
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
          onRemoveHighlight: controller.readOnly
              ? null
              : _removeSelectedTextHighlights,
          onCapture: controller.readOnly
              ? null
              : () => unawaited(_openExcerptCapture(ExcerptCaptureTab.memo)),
        ),
      );

      final readOnlyBanner = Material(
        color: scheme.tertiaryContainer,
        child: SafeArea(
          top: false,
          bottom: false,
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
              onToggleNavPanel: () => unawaited(_toggleNavPanel()),
              leadingTabsSlot: widget.leadingTabsSlot,
              hideTitle: widget.hideTitleInTopBar,
              animateTrailing: _hasToggledReaderMode,
              onExitReadingMode: () {
                unawaited(_exitReaderMode());
              },
              onSelectText: () {
                unawaited(_selectReaderText());
              },
              onSelectReaderLayout: (layout) {
                unawaited(_setReaderLayout(layout));
              },
              onToggleEpubReflow: () {
                if (controller.meta.book?.format == 'epub') {
                  _setState(() => _epubReflowActive = true);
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
            )
          else
            EditorTopBar(
              controller: controller,
              actions: actions,
              leadingTabsSlot: widget.leadingTabsSlot,
              hideTitle: widget.hideTitleInTopBar,
              animateTrailing: _hasToggledReaderMode,
              focusMode: _focusMode,
              onToggleFocus: () => _setState(() => _focusMode = !_focusMode),
              navPanelOpen: _effectiveNavPanelOpen(),
              layersPanelOpen: _layersPanelOpen,
              onToggleNavPanel: () => unawaited(_toggleNavPanel()),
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
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                        child: Center(child: textSelectionReveal),
                      ),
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
                      if (_audioNotes != null)
                        ListenableBuilder(
                          listenable: _audioNotes!,
                          builder: (context, _) {
                            final audio = _audioNotes!;
                            return _audioBar(
                              audio,
                              show:
                                  _audioBarOpen ||
                                  audio.isRecording ||
                                  audio.activeSession != null,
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
                            return _audioBar(
                              audio,
                              show:
                                  audio.isRecording ||
                                  audio.activeSession != null,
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
                          end:
                              14 +
                              (Directionality.of(context) == TextDirection.rtl
                                  ? MediaQuery.paddingOf(context).left
                                  : MediaQuery.paddingOf(context).right),
                          bottom: scrollOverlayBottom,
                          child: ValueListenableBuilder<double>(
                            valueListenable: _zoomNotifier,
                            builder: (context, zoom, _) {
                              final showZoomPill =
                                  !hasTextSelectionNow &&
                                  (readerVisible ||
                                      (zoom - 1.0).abs() > 0.015);
                              final zoomPercentLabel =
                                  '${(zoom * 100).round()}%';
                              return AnimatedSwitcher(
                                duration: reduced
                                    ? Duration.zero
                                    : MeowoMotion.enterFast,
                                reverseDuration: reduced
                                    ? Duration.zero
                                    : MeowoMotion.exitFast,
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
                            child: SafeArea(
                              top: false,
                              bottom: false,
                              child: EditorFloatingCornerPills(
                                controller: controller,
                                actions: actions,
                                zoomNotifier: _zoomNotifier,
                              ),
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
                        child: MeowoReveal(
                          visible: !isReader && _focusMode,
                          animateSize: false,
                          slideOffset: const Offset(0, -0.18),
                          alignment: AlignmentDirectional.topEnd,
                          enterDuration: MeowoMotion.enterFast,
                          exitDuration: MeowoMotion.exitFast,
                          child: SafeArea(
                            bottom: false,
                            child: Tooltip(
                              message: l10n.exitFocusMode,
                              excludeFromSemantics: true,
                              child: Semantics(
                                button: true,
                                label: l10n.exitFocusMode,
                                child: Container(
                                  key: const ValueKey('editor-focus-exit'),
                                  decoration:
                                      MeowoSurface.floatingGlassDecoration(
                                        context,
                                        radius: 999,
                                      ),
                                  child: Material(
                                    type: MaterialType.transparency,
                                    shape: const StadiumBorder(),
                                    clipBehavior: Clip.antiAlias,
                                    child: InkWell(
                                      customBorder: const StadiumBorder(),
                                      onTap: () =>
                                          _setState(() => _focusMode = false),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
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
                            if (isReader)
                              AnimatedPadding(
                                duration: reduced
                                    ? Duration.zero
                                    : MeowoMotion.exitFast,
                                curve: MeowoMotion.standard,
                                padding: EdgeInsets.fromLTRB(
                                  12,
                                  0,
                                  12,
                                  controller.hasTextSelection
                                      ? (readerVisible
                                            ? 8.0
                                            : safeBottom + 14.0)
                                      : 0.0,
                                ),
                                child: Center(child: textSelectionReveal),
                              ),
                            if (isReader)
                              _chromeVisibility(
                                visible: readerVisible,
                                hiddenOffset: const Offset(0, 0.35),
                                child: readerBottomWidgets,
                              ),
                          ],
                        ),
                      ),
                      Positioned(
                        top: 10,
                        left: 12,
                        right: 12,
                        child: MeowoReveal(
                          visible:
                              _noteSearchOpen &&
                              !controller.meta.isBook,
                          animateSize: false,
                          slideOffset: const Offset(0, -0.18),
                          alignment: Alignment.topCenter,
                          enterDuration: MeowoMotion.enterFast,
                          exitDuration: MeowoMotion.exitFast,
                          child: SafeArea(
                            top: false,
                            bottom: false,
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
                        child: Padding(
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
                                  width:
                                      248 +
                                      (Directionality.of(context) ==
                                              TextDirection.rtl
                                          ? MediaQuery.paddingOf(context).left
                                          : MediaQuery.paddingOf(
                                              context,
                                            ).right),
                                  child: LayersPanel(
                                    controller: controller,
                                    docked: true,
                                    onClose: () =>
                                        _setState(() => _layersPanelOpen = false),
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
    _setState(() => _readerChromeVisible = !_readerChromeVisible);
  }

  Future<bool> _commitReaderScrollAnchor() async {
    if (!_readerScrollActive) return true;
    final state = _readerScrollKey.currentState;
    if (state == null) return true;
    return state.commitCurrentPage();
  }

  Future<void> _setReaderLayout(ReaderLayout target) async {
    if (controller.isDisposed || !controller.meta.isBook) return;
    if (controller.readerLayout == target) {
      _requestReaderSurfaceFocus();
      return;
    }
    if (target == ReaderLayout.spread &&
        MediaQuery.sizeOf(context).width < kReaderSpreadMinWidth) {
      _showSnack(
        context.l10n.readerSpreadRequiresWide,
        bottomMargin: _readerSearchNoticeBottomMargin(
          searchBarWillBeVisible: _readerSearchBarVisible,
        ),
      );
      return;
    }
    if (target == ReaderLayout.scroll) {
      final saved = await controller.flush();
      if (!mounted || controller.isDisposed) return;
      if (!saved || controller.hasUnsavedChanges) {
        _notifySaveFailure();
        return;
      }
    } else if (_readerScrollActive) {
      final committed = await _commitReaderScrollAnchor();
      if (!mounted || controller.isDisposed) return;
      if (!committed && controller.saveStatus == SaveStatus.failed) {
        _notifySaveFailure();
        return;
      }
    }
    controller.setReaderLayout(target);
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
}
