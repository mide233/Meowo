part of 'editor_screen.dart';

extension _EditorScreenReader on EditorScreenState {
  void _handleEscape() {
    if (_mindmapPresentation != null) {
      _exitMindmapPresentation();
      return;
    }
    if (_focusMode) {
      _setState(() => _focusMode = false);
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
      _setState(() => _audioBarOpen = false);
      return;
    }
    if (controller.readerMode && !_readerChromeVisible) {
      _setState(() => _readerChromeVisible = true);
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

  Future<void> _openExcerptCapture(ExcerptCaptureTab initialTab) async {
    if (controller.isDisposed || controller.readOnly) return;
    final raw = controller.selectedText.trim();
    if (raw.isEmpty) return;
    final sourceDocId = controller.documentId;
    final sourceTitle = controller.meta.title;
    final sourcePageIndex = controller.pageIndex;
    final isInfinite = controller.meta.isInfinite;
    final ref = _currentSelectionSourceRef(raw);
    final companion = widget.workspace.companionTabFor(controller);
    final splitCompanionDocId =
        (companion != null && !companion.isDisposed && !companion.meta.isBook)
            ? companion.documentId
            : null;

    final result = await showExcerptCaptureSheet(
      context,
      workspace: widget.workspace,
      sourceDocId: sourceDocId,
      sourceTitle: sourceTitle,
      sourcePageIndex: sourcePageIndex,
      isInfiniteSource: isInfinite,
      excerpt: raw,
      initialTab: initialTab,
      splitCompanionDocId: splitCompanionDocId,
    );
    if (result == null || !mounted || controller.isDisposed) return;

    final l10n = context.l10n;
    final bottomMargin = controller.readerMode
        ? _readerSearchNoticeBottomMargin(
            searchBarWillBeVisible: _readerSearchBarVisible,
          )
        : null;

    try {
      switch (result) {
        case MemoCaptureResult(:final basicMarkdown, :final includeSourceRef):
          final created = await widget.workspace.memoController.sendMemo(
            basicMarkdown: basicMarkdown,
            sourceRef: includeSourceRef ? ref : null,
          );
          controller.clearTextSelection();
          if (!mounted) return;
          _showSnack(
            l10n.savedToMemoNotice,
            bottomMargin: bottomMargin,
            action: SnackBarAction(
              label: l10n.undo,
              onPressed: () {
                try {
                  widget.workspace.memoController.deleteMemo(created.id);
                } catch (_) {}
              },
            ),
          );
        case TodoCaptureResult(
          :final title,
          :final note,
          :final listId,
          :final inMyDay,
          :final important,
          :final dueDate,
          :final includeSourceRef,
        ):
          final todoCtrl = widget.workspace.todoController;
          final created = todoCtrl.addTask(
            title: title,
            listId: listId,
            myDayDate: inMyDay ? todoCtrl.today : null,
            important: important,
            dueDate: dueDate,
            note: note,
            sourceRef: includeSourceRef ? ref : null,
          );
          controller.clearTextSelection();
          if (!mounted) return;
          _showSnack(
            l10n.addedToTodoNotice,
            bottomMargin: bottomMargin,
            action: SnackBarAction(
              label: l10n.undo,
              onPressed: () {
                try {
                  todoCtrl.deleteTask(created.id);
                } catch (_) {}
              },
            ),
          );
        case NoteCaptureResult(
          :final markdown,
          :final targetDocId,
          :final newDocumentTitle,
          :final newDocumentKind,
        ):
          final sent = targetDocId != null
              ? await widget.workspace.sendExcerptToDocument(
                  targetDocId: targetDocId,
                  markdown: markdown,
                )
              : await widget.workspace.createDocumentWithExcerpt(
                  title: newDocumentTitle ?? l10n.untitled,
                  kind: newDocumentKind ?? DocumentKind.paged,
                  markdown: markdown,
                );
          if (sent == null || !mounted || controller.isDisposed) return;
          controller.clearTextSelection();
          _showSnack(
            l10n.captureSentToNote(sent.title),
            bottomMargin: bottomMargin,
            duration: const Duration(seconds: 3),
            action: sent.visibleInSplit
                ? null
                : SnackBarAction(
                    label: l10n.open,
                    onPressed: () {
                      unawaited(
                        _runGuarded(() async {
                          await widget.workspace.openDocument(sent.documentId);
                        }),
                      );
                    },
                  ),
          );
      }
    } catch (error) {
      if (!mounted) return;
      _showSnack(describeError(l10n, error));
    }
  }

  Future<void> _clipRegionToStudyBoard() async {
    final activeController = controller;
    if (_clippingRegion ||
        activeController.isDisposed ||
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
    final pageLabel = activeController.pageLabelOrNumber(liveIndex);
    final l10n = context.l10n;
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

      final pngBytes = await widget.workspace.renderBookRegionPng(
        sourceDocId: sourceDocId,
        bookSourceIndex: bookSourceIndex,
        normalizedCrop: crop,
        pageWidth: exactPageWidth,
        pageHeight: exactPageHeight,
      );
      if (pngBytes == null ||
          !mounted ||
          activeController.isDisposed ||
          !identical(controller, activeController)) {
        return;
      }
      await copyPngImageToClipboard(pngBytes);
      if (!mounted) return;
      final bottomMargin = activeController.readerMode
          ? _readerSearchNoticeBottomMargin(
              searchBarWillBeVisible: _readerSearchBarVisible,
            )
          : null;
      _showSnack(
        l10n.clippedToClipboardNotice,
        duration: const Duration(seconds: 2),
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
    if (controller.page == null) return;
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
    _setState(() {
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
    _setState(() {
      _hasToggledReaderMode = true;
      _readerChromeVisible = true;
      if (_lastLayoutWidth >= 1040) {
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
    _setState(() => _searchSheetOpen = true);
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
      if (mounted) _setState(() {});
    }
  }

  Future<void> _showNavSideSheet(DocumentNavTab initialTab) async {
    final selected = await showDocumentNavigationSideSheet(
      context,
      controller: controller,
      initialTab: initialTab,
      onTabChanged: _rememberNavTab,
      onOpenMemo: (memoId) {
        Navigator.of(context, rootNavigator: true).maybePop();
        unawaited(widget.workspace.openSourceRef(SourceRef(memoId: memoId)));
      },
      onOpenDocument: (docId) =>
          unawaited(_openBacklinkDocument(docId, popModal: true)),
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

  Future<void> _toggleNavPanel() async {
    await _commitReaderScrollAnchor();
    if (!mounted || controller.isDisposed) return;
    if (_canDockNavPanel(context)) {
      final currentlyOpen = _effectiveNavPanelOpen();
      _setState(() {
        _navPanelUserToggled = true;
        _navPanelOpen = !currentlyOpen;
      });
      return;
    }
    await _showNavSideSheet(_navPanelTab);
  }

  Future<void> _openOutline() async {
    if (!controller.meta.isBook) return;
    await _commitReaderScrollAnchor();
    if (!mounted || controller.isDisposed) return;
    if (_canDockNavPanel(context)) {
      final currentlyOpen = _effectiveNavPanelOpen();
      if (currentlyOpen && _navPanelTab == DocumentNavTab.outline) {
        _setState(() {
          _navPanelUserToggled = true;
          _navPanelOpen = false;
        });
      } else {
        _rememberNavTab(DocumentNavTab.outline);
        _setState(() {
          _navPanelUserToggled = true;
          _navPanelOpen = true;
        });
      }
      return;
    }
    _rememberNavTab(DocumentNavTab.outline);
    await _showNavSideSheet(DocumentNavTab.outline);
  }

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
        _setState(() {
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
        unawaited(_turnPageWithFeedback(1));
        return KeyEventResult.handled;
      case LogicalKeyboardKey.pageUp:
        if (event is! KeyDownEvent) return KeyEventResult.handled;
        if (spreadView != null) {
          spreadView.stepPrev();
          return KeyEventResult.handled;
        }
        unawaited(_turnPageWithFeedback(-1));
        return KeyEventResult.handled;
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
    final result = await showMeowoDialog<Object>(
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
}
