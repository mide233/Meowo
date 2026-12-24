part of 'workspace_controller.dart';

extension _WorkspaceControllerStudy on WorkspaceController {
  Future<void> _createDocumentImpl({
    required String title,
    required DocumentKind kind,
    String paperPreset = 'A4',
    bool landscape = false,
    PageBackground background = PageBackground.blank,
    String? folderId,
  }) async {
    final previous = activeTab;
    if (previous != null) {
      final saved = await previous.flush();
      if (!saved) throw MeowoException('save_failed', 'Unable to save the current document.');
    }
    final opened = repository.createDocument(
      title: title,
      kind: kind,
      paperPreset: paperPreset,
      landscape: landscape,
      background: background,
      folderId: folderId,
    );
    if (_disposed) return;
    final controller = _makeController(opened);
    await controller.initialize();
    if (_disposed) {
      controller.dispose();
      return;
    }
    _tabs.add(controller);
    activeTab = controller;
    _notifyShell();
    await refresh(reloadReadingProgress: false);
  }

  Future<void> _openDocumentImpl(String id) async {
    final existing = _tabs.where((tab) => tab.documentId == id).firstOrNull;
    if (existing != null) {
      await _activateController(existing, touchOpened: true);
      return;
    }
    if (!_openingDocumentIds.add(id)) return;
    try {
      final previous = activeTab;
      if (previous != null) {
        final saved = await previous.flush();
        if (!saved) {
          throw MeowoException('save_failed', 'Unable to save the current document.');
        }
      }
      if (_disposed) return;
      final existingAfterFlush =
          _tabs.where((tab) => tab.documentId == id).firstOrNull;
      if (existingAfterFlush != null) {
        await _activateController(existingAfterFlush, touchOpened: true);
        return;
      }
      final opened = repository.openDocument(id);
      final controller = _makeController(opened);
      await controller.initialize();
      if (_disposed) {
        controller.dispose();
        return;
      }
      _tabs.add(controller);
      activeTab = controller;
      _notifyShell();
    } finally {
      _openingDocumentIds.remove(id);
    }
  }

  Future<void> _openDocumentAtPageImpl(
    String id, {
    int? pageIndex,
    Rect? focusNormalizedRegion,
  }) async {
    await openDocument(id);
    final tab = activeTab;
    if (_disposed || tab == null || tab.isDisposed || tab.documentId != id) {
      return;
    }
    if (pageIndex != null &&
        pageIndex >= 0 &&
        pageIndex < tab.pages.length &&
        pageIndex != tab.pageIndex) {
      await tab.goToPage(pageIndex);
    }
    if (!_disposed &&
        !tab.isDisposed &&
        focusNormalizedRegion != null &&
        focusNormalizedRegion.isFinite) {
      tab.pulseRegionFocus(tab.pageIndex, focusNormalizedRegion);
    }
  }

  Future<void> _openDocumentInSplitAtPageImpl(
    String id, {
    int? pageIndex,
    Rect? focusNormalizedRegion,
  }) async {
    if (_disposed) return;
    final primary = activeTab;
    if (primary == null || primary.documentId == id) {
      await openDocumentAtPage(
        id,
        pageIndex: pageIndex,
        focusNormalizedRegion: focusNormalizedRegion,
      );
      return;
    }
    final prevSecondary = secondaryTab;
    if (prevSecondary != null &&
        !prevSecondary.isDisposed &&
        prevSecondary.documentId != id) {
      final saved = await prevSecondary.flush();
      if (!saved) {
        throw MeowoException(
          'save_failed',
          'Unable to save the split document before switching.',
        );
      }
    }
    if (_disposed) return;
    EditorController? target =
        _tabs.where((t) => t.documentId == id && !t.isDisposed).firstOrNull;
    if (target == null) {
      if (!_openingDocumentIds.add(id)) return;
      try {
        final opened = repository.openDocument(id);
        final controller = _makeController(opened);
        await controller.initialize();
        if (_disposed) {
          controller.dispose();
          return;
        }
        _tabs.add(controller);
        target = controller;
      } finally {
        _openingDocumentIds.remove(id);
      }
    }
    if (_disposed || target.isDisposed) return;
    target.ensureForegroundResources();
    if (pageIndex != null &&
        pageIndex >= 0 &&
        pageIndex < target.pages.length &&
        pageIndex != target.pageIndex) {
      final moved = await target.goToPage(pageIndex);
      if (!moved && target.saveStatus == SaveStatus.failed) {
        throw MeowoException(
          'save_failed',
          'Unable to save pending edits before navigating to page.',
        );
      }
    }
    if (_disposed || target.isDisposed) return;
    if (activeTab == null || activeTab!.isDisposed) {
      activeTab = target;
      secondaryTab = null;
    } else if (!identical(activeTab, target)) {
      secondaryTab = target;
    }
    _notifyShell();
    if (focusNormalizedRegion != null && focusNormalizedRegion.isFinite) {
      target.pulseRegionFocus(target.pageIndex, focusNormalizedRegion);
    }
  }

  Future<({EditorController board, String baseTitle})?>
  _resolveOrCreateStudyBoard({
    required String sourceDocId,
    required String sourceTitle,
    required double viewportWidth,
    required String boardSuffix,
    bool requireInfinite = false,
  }) async {
    final splitVisible = viewportWidth >= kSplitScreenMinWidth;
    EditorController? board;
    final sourceTab = _tabs
        .where((t) => t.documentId == sourceDocId && !t.isDisposed)
        .firstOrNull;
    final companion = (splitVisible && sourceTab != null)
        ? companionTabFor(sourceTab)
        : null;
    if (companion != null &&
        !companion.isDisposed &&
        !companion.readOnly &&
        !companion.meta.isBook &&
        (!requireInfinite || companion.meta.isInfinite) &&
        companion.documentId != sourceDocId) {
      board = companion;
    }

    final baseTitle = sourceTitle.trim().isEmpty ? 'Notes' : sourceTitle.trim();
    final suffixPart = ' — $boardSuffix';
    final suffixBytes = utf8.encode(suffixPart).length;
    final baseBudget = (500 - suffixBytes).clamp(32, 460);
    final fittedBase = truncateUtf8Bytes(baseTitle, baseBudget, suffix: '');
    final boardTitle = '$fittedBase$suffixPart';
    final boardTitleLower = boardTitle.toLowerCase();

    if (board == null) {
      bool matchesKind(DocumentKind kind) =>
          requireInfinite ? kind == DocumentKind.infinite : kind != DocumentKind.book;
      DocumentSummary? existingDoc;
      for (final d in allActiveDocuments) {
        if (!d.isDeleted &&
            d.id != sourceDocId &&
            matchesKind(d.kind) &&
            d.title.trim().toLowerCase() == boardTitleLower) {
          existingDoc = d;
          break;
        }
      }
      if (existingDoc == null) {
        try {
          for (final d in repository.listDocuments(trash: false)) {
            if (!d.isDeleted &&
                d.id != sourceDocId &&
                matchesKind(d.kind) &&
                d.title.trim().toLowerCase() == boardTitleLower) {
              existingDoc = d;
              break;
            }
          }
        } catch (_) {}
      }
      if (existingDoc != null) {
        final existingId = existingDoc.id;
        final openExisting = _tabs
            .where((t) => t.documentId == existingId && !t.isDisposed)
            .firstOrNull;
        if (openExisting != null) {
          board = openExisting;
        } else {
          if (!_openingDocumentIds.add(existingId)) return null;
          try {
            final opened = repository.openDocument(existingId);
            final ctrl = _makeController(opened);
            await ctrl.initialize();
            if (_disposed) {
              ctrl.dispose();
              return null;
            }
            _tabs.add(ctrl);
            board = ctrl;
          } finally {
            _openingDocumentIds.remove(existingId);
          }
        }
      } else {
        final opened = repository.createDocument(
          title: boardTitle,
          kind: DocumentKind.infinite,
          background: PageBackground.dotted,
        );
        if (_disposed) return null;
        final newId = opened.document.id;
        _openingDocumentIds.add(newId);
        try {
          final ctrl = _makeController(opened);
          await ctrl.initialize();
          if (_disposed) {
            ctrl.dispose();
            return null;
          }
          _tabs.add(ctrl);
          board = ctrl;
        } finally {
          _openingDocumentIds.remove(newId);
        }
      }
    }
    if (_disposed || board.isDisposed) return null;
    return (board: board, baseTitle: baseTitle);
  }

  Future<bool> _presentStudyBoardAfterPin(
    EditorController board,
    double viewportWidth,
  ) async {
    final splitVisible = viewportWidth >= kSplitScreenMinWidth;
    var openedInSplit =
        splitVisible &&
        isSplitScreen &&
        (identical(activeTab, board) || identical(secondaryTab, board));
    if (splitVisible && activeTab != null && !identical(activeTab, board)) {
      final prevSecondary = secondaryTab;
      if (prevSecondary != null &&
          !prevSecondary.isDisposed &&
          !identical(prevSecondary, board)) {
        final prevSaved = await prevSecondary.flush();
        if (!prevSaved) {
          throw MeowoException(
            'save_failed',
            'Unable to save the split document before switching.',
          );
        }
      }
      if (!_disposed &&
          !board.isDisposed &&
          activeTab != null &&
          !identical(activeTab, board)) {
        board.ensureForegroundResources();
        secondaryTab = board;
        openedInSplit = true;
      }
    } else if (!openedInSplit) {
      releaseBackgroundTabResources();
    }
    _notifyShell();
    unawaited(refresh(reloadReadingProgress: false));
    return openedInSplit;
  }

  Future<
    ({
      EditorController board,
      bool openedInSplit,
      int cardsAdded,
      int chaptersAdded,
      int excerptsAdded,
      int skippedDuplicates,
    })?
  >
  _synthesizeBookMindmapImpl({
    required EditorController bookController,
    required List<MindmapExcerptInput> excerpts,
    bool populatedChaptersOnly = true,
    required double viewportWidth,
    String boardSuffix = 'Study Board',
    String untitledFallback = 'Untitled',
    String Function(int startPage, int endPage)? pageGroupLabel,
  }) async {
    if (_disposed || readOnly || _pinningExcerpt || bookController.isDisposed) {
      return null;
    }
    _pinningExcerpt = true;
    try {
      await bookController.loadReaderInfo();
      if (_disposed || bookController.isDisposed) return null;
      final outline = bookController.readerInfo?.outline ?? const [];
      final hasNonEmptyExcerpts = excerpts.any((e) => e.text.trim().isNotEmpty);
      if (!hasNonEmptyExcerpts && countMindmapOutlineNodes(outline) == 0) {
        return null;
      }
      final resolved = await _resolveOrCreateStudyBoard(
        sourceDocId: bookController.documentId,
        sourceTitle: bookController.meta.title,
        viewportWidth: viewportWidth,
        boardSuffix: boardSuffix,
        requireInfinite: true,
      );
      if (resolved == null) return null;
      final board = resolved.board;
      final boardPage = board.page;
      if (boardPage == null || !board.hasEditableLayer) {
        throw MeowoException(
          'layer_locked',
          'Unable to synthesize mindmap onto the Study Board.',
        );
      }

      final sourceToDoc = <int, int>{};
      for (var i = 0; i < bookController.pages.length; i++) {
        final s = bookController.pages[i];
        if (!s.isNotePage && s.sourceIndex != null) {
          sourceToDoc[s.sourceIndex!] = i;
        }
      }
      final plan = synthesizeBookMindmapPlan(
        boardPage: boardPage,
        bookTitle: resolved.baseTitle,
        bookAuthor: bookController.meta.book?.author,
        outline: outline,
        sourceToDocIndex: sourceToDoc,
        excerpts: excerpts,
        populatedChaptersOnly: populatedChaptersOnly,
        darkPaper: board.paperTone.isDark,
        untitledFallback: untitledFallback,
        pageGroupLabel: pageGroupLabel,
      );

      if (!plan.isEmpty) {
        board.applySynthesizedMindmap(
          newCards: plan.newCards,
          newConnectors: plan.newConnectors,
        );
        final saved = await board.flush();
        if (!saved) {
          throw MeowoException(
            'save_failed',
            'Unable to save the synthesized Mindmap.',
          );
        }
      }
      if (_disposed || board.isDisposed) return null;

      final splitVisible = viewportWidth >= kSplitScreenMinWidth;
      final bool openedInSplit;
      if (splitVisible) {
        openedInSplit = await _presentStudyBoardAfterPin(board, viewportWidth);
      } else {
        await _activateController(board);
        openedInSplit = false;
      }
      return (
        board: board,
        openedInSplit: openedInSplit,
        cardsAdded: plan.cardsAdded,
        chaptersAdded: plan.chaptersAdded,
        excerptsAdded: plan.excerptsAdded,
        skippedDuplicates: plan.skippedDuplicates,
      );
    } finally {
      _pinningExcerpt = false;
    }
  }

  Future<({String documentId, String title, bool visibleInSplit})?>
  _sendExcerptToDocumentImpl({
    required String targetDocId,
    required String markdown,
  }) async {
    if (_disposed || readOnly || _pinningExcerpt) return null;
    final trimmed = markdown.trim();
    if (trimmed.isEmpty || targetDocId.isEmpty) return null;

    _pinningExcerpt = true;
    EditorController? tempController;
    try {
      EditorController? existing;
      for (final tab in _tabs) {
        if (!tab.isDisposed && tab.documentId == targetDocId) {
          existing = tab;
          break;
        }
      }
      final EditorController target;
      if (existing != null) {
        target = existing;
      } else {
        final opened = repository.openDocument(targetDocId);
        if (_disposed) return null;
        tempController = _makeController(opened);
        await tempController.initialize();
        if (_disposed) return null;
        target = tempController;
      }
      final added = target.addCustomMarkdownCard(markdown: trimmed);
      if (added == null) {
        throw MeowoException(
          'layer_locked',
          'Unable to add card onto the target document.',
        );
      }
      final saved = await target.flush();
      if (!saved) {
        throw MeowoException(
          'save_failed',
          'Unable to save card to target document.',
        );
      }
      if (_disposed) return null;
      final title = target.meta.title;
      final visibleInSplit = isSplitScreen &&
          (activeTab?.documentId == targetDocId ||
              secondaryTab?.documentId == targetDocId);
      return (
        documentId: targetDocId,
        title: title,
        visibleInSplit: visibleInSplit,
      );
    } finally {
      tempController?.dispose();
      _pinningExcerpt = false;
    }
  }

  Future<({String documentId, String title, bool visibleInSplit})?>
  _createDocumentWithExcerptImpl({
    required String title,
    required DocumentKind kind,
    required String markdown,
  }) async {
    if (_disposed || readOnly || _pinningExcerpt) return null;
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) return null;
    final background = kind == DocumentKind.infinite
        ? PageBackground.dotted
        : PageBackground.blank;
    final opened = repository.createDocument(
      title: cleanTitle,
      kind: kind,
      background: background,
    );
    if (!_disposed) {
      unawaited(refresh(reloadFolders: false, reloadReadingProgress: false));
    }
    return sendExcerptToDocument(
      targetDocId: opened.document.id,
      markdown: markdown,
    );
  }

  Future<({Uint8List pngBytes, int width, int height, Rect region})>
  _renderBookRegionPng({
    required String sourceDocId,
    required int bookSourceIndex,
    required Rect normalizedCrop,
    required double pageWidth,
    required double pageHeight,
  }) async {
    final l = normalizedCrop.left.clamp(0.0, 0.96);
    final t = normalizedCrop.top.clamp(0.0, 0.96);
    final r = normalizedCrop.right.clamp(l + 0.04, 1.0);
    final b = normalizedCrop.bottom.clamp(t + 0.04, 1.0);

    final cropPtsW = math.max(8.0, (r - l) * pageWidth);
    final cropPtsH = math.max(8.0, (b - t) * pageHeight);
    const maxPixels = 2200.0 * 2200.0;
    const desiredScale = 2.5;
    final areaScale = math.sqrt(maxPixels / (cropPtsW * cropPtsH));
    final axisScale = 3800.0 / math.max(cropPtsW, cropPtsH);
    final scale = math
        .min(desiredScale, math.min(areaScale, axisScale))
        .clamp(0.1, 3.0)
        .toDouble();

    final maxW = math.max(16, (pageWidth * scale).round());
    final maxH = math.max(16, (pageHeight * scale).round());
    final clipX = (l * pageWidth * scale).floor().clamp(0, maxW - 1).toInt();
    final clipY = (t * pageHeight * scale).floor().clamp(0, maxH - 1).toInt();
    final clipW =
        (cropPtsW * scale).ceil().clamp(16, math.max(16, maxW - clipX)).toInt();
    final clipH =
        (cropPtsH * scale).ceil().clamp(16, math.max(16, maxH - clipY)).toInt();

    final rendered = await repository.renderBookPageRgba(
      sourceDocId,
      bookSourceIndex,
      scale: scale,
      clipX: clipX,
      clipY: clipY,
      clipW: clipW,
      clipH: clipH,
    );
    if (rendered == null || rendered.width <= 0 || rendered.height <= 0) {
      throw MeowoException(
        'render_failed',
        'Unable to render the selected book region.',
      );
    }
    final pngBytes = await rgbaPixelsToPngBytes(
      rendered.pixels,
      rendered.width,
      rendered.height,
    );
    if (pngBytes == null || pngBytes.isEmpty) {
      throw MeowoException(
        'render_failed',
        'Unable to encode the cropped region as PNG.',
      );
    }
    return (
      pngBytes: pngBytes,
      width: rendered.width,
      height: rendered.height,
      region: Rect.fromLTRB(l, t, r, b),
    );
  }

  Future<Uint8List?> _renderBookRegionPngImpl({
    required String sourceDocId,
    required int bookSourceIndex,
    required Rect normalizedCrop,
    required double pageWidth,
    required double pageHeight,
  }) async {
    if (_disposed ||
        !pageWidth.isFinite ||
        !pageHeight.isFinite ||
        pageWidth <= 0 ||
        pageHeight <= 0 ||
        bookSourceIndex < 0 ||
        !normalizedCrop.isFinite) {
      return null;
    }
    final rendered = await _renderBookRegionPng(
      sourceDocId: sourceDocId,
      bookSourceIndex: bookSourceIndex,
      normalizedCrop: normalizedCrop,
      pageWidth: pageWidth,
      pageHeight: pageHeight,
    );
    return rendered.pngBytes;
  }

  Future<({EditorController board, bool openedInSplit})?>
  _pinBookRegionToStudyBoardImpl({
    required String sourceDocId,
    required String sourceTitle,
    required int sourceDocumentPageIndex,
    required int bookSourceIndex,
    required Rect normalizedCrop,
    required double pageWidth,
    required double pageHeight,
    required double viewportWidth,
    String boardSuffix = 'Study Board',
  }) async {
    if (_disposed || readOnly || _pinningExcerpt) return null;
    if (!pageWidth.isFinite ||
        !pageHeight.isFinite ||
        pageWidth <= 0 ||
        pageHeight <= 0 ||
        bookSourceIndex < 0 ||
        !normalizedCrop.isFinite) {
      return null;
    }
    _pinningExcerpt = true;
    File? tempFile;
    try {
      // Bound BOTH pixel area (<= 2200*2200) AND single-axis dimension (<= 3800
      // safely below native kMaxTileDimension = 4096) for A0/poster PDFs.
      final rendered = await _renderBookRegionPng(
        sourceDocId: sourceDocId,
        bookSourceIndex: bookSourceIndex,
        normalizedCrop: normalizedCrop,
        pageWidth: pageWidth,
        pageHeight: pageHeight,
      );
      final pngBytes = rendered.pngBytes;

      final resolved = await _resolveOrCreateStudyBoard(
        sourceDocId: sourceDocId,
        sourceTitle: sourceTitle,
        viewportWidth: viewportWidth,
        boardSuffix: boardSuffix,
      );
      if (resolved == null) return null;
      final board = resolved.board;
      if (!board.hasEditableLayer) {
        throw MeowoException(
          'layer_locked',
          'Unable to pin visual snapshot onto the Study Board.',
        );
      }

      tempFile = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}meowo-clip-${IdGenerator.next()}.png',
      );
      await tempFile.writeAsBytes(pngBytes, flush: true);

      final asset = await repository.addAssetFromFile(
        board.documentId,
        tempFile.path,
        name: 'clip-p${sourceDocumentPageIndex + 1}.png',
        mime: 'image/png',
        kind: 'image',
      );
      if (_disposed || board.isDisposed) {
        // Best-effort orphan cleanup because no ImageElement was added yet.
        try {
          repository.deleteAsset(board.documentId, asset.id);
        } catch (_) {}
        return null;
      }

      final added = board.addVisualExcerptCard(
        assetId: asset.id,
        aspectRatio: rendered.width / rendered.height,
        sourceTitle: resolved.baseTitle,
        sourcePageIndex: sourceDocumentPageIndex,
        normalizedRegion: rendered.region,
      );
      if (added == null) {
        try {
          repository.deleteAsset(board.documentId, asset.id);
        } catch (_) {}
        throw MeowoException(
          'layer_locked',
          'Unable to pin visual snapshot onto the Study Board.',
        );
      }
      final saved = await board.flush();
      if (!saved) {
        throw MeowoException(
          'save_failed',
          'Unable to save pinned visual snapshot to Study Board.',
        );
      }
      if (_disposed || board.isDisposed) return null;
      final openedInSplit = await _presentStudyBoardAfterPin(
        board,
        viewportWidth,
      );
      return (board: board, openedInSplit: openedInSplit);
    } finally {
      if (tempFile != null) {
        try {
          if (await tempFile.exists()) await tempFile.delete();
        } catch (_) {}
      }
      _pinningExcerpt = false;
    }
  }

  Future<bool> _openSourceRefImpl(SourceRef ref) async {
    if (_disposed) return false;
    if (ref.hasDocument) {
      try {
        // Do not silently revive or open soft-deleted (trashed) documents.
        final trashed = repository.listDocuments(trash: true);
        if (trashed.any((d) => d.id == ref.documentId)) {
          return false;
        }
        await openDocumentAtPage(ref.documentId!, pageIndex: ref.pageIndex);
        return true;
      } catch (error) {
        if (error is MeowoException && error.code == 'save_failed') {
          rethrow;
        }
        // Fall through to memo if document was deleted/purged.
      }
    }
    if (ref.hasMemo) {
      try {
        repository.getMemo(ref.memoId!);
      } catch (_) {
        return false;
      }
      if (activeTab != null) {
        try {
          await showLibrary();
        } catch (_) {
          return false;
        }
        if (activeTab != null) return false;
      }
      memoController.focusMemo(ref.memoId!);
      setHomeSection(HomeSection.memo);
      return true;
    }
    return false;
  }

  Future<void> _activateTabImpl(EditorController tab) async {
    if (!_tabs.contains(tab)) return;
    if (isSplitScreen) {
      if (identical(tab, activeTab)) {
        setSplitFocusSecondary(false);
        return;
      }
      if (identical(tab, secondaryTab)) {
        setSplitFocusSecondary(true);
        return;
      }
      if (splitFocusSecondary) {
        final prev = secondaryTab;
        if (prev != null && !prev.isDisposed) {
          final saved = await prev.flush();
          if (!saved) {
            throw MeowoException('save_failed', 'Unable to save the secondary document.');
          }
        }
        secondaryTab = tab;
        tab.ensureForegroundResources();
        _notifyShell();
        return;
      }
    }
    await _activateController(tab, touchOpened: true);
  }

  bool _flushBackgroundHooks() {
    var allSaved = true;
    for (final hook in List<VoidCallback>.of(_backgroundFlushHooks)) {
      try {
        hook();
      } catch (_) {
        allSaved = false;
      }
    }
    return allSaved;
  }

  Future<void> _showLibraryImpl() async {
    final current = activeTab;
    final companion = secondaryTab;
    if (current == null && companion == null) return;
    if (current != null) {
      final saved = await current.flush();
      if (!saved) throw MeowoException('save_failed', 'Unable to save the current document.');
    }
    if (companion != null && !identical(companion, current)) {
      final saved = await companion.flush();
      if (!saved) throw MeowoException('save_failed', 'Unable to save the split document.');
    }
    if (_disposed) return;
    // Another tab may have been activated while flushing; do not discard it.
    if (!identical(activeTab, current) || !identical(secondaryTab, companion)) {
      return;
    }
    final syncIds = <String>{
      for (final tab in _tabs) tab.documentId,
      if (current != null) current.documentId,
      if (companion != null) companion.documentId,
    };
    activeTab = null;
    secondaryTab = null;
    splitScreenOpen = false;
    splitFocusSecondary = false;
    _syncReadingPositions(syncIds);
    _notifyShell();
    _flushDeferredCatalogNotify();
    await refresh(
      awaitReadingProgress: false,
      syncReadingDocumentIds: syncIds,
      silent: true,
    );
  }

  Future<void> _closeTabImpl(EditorController tab) async {
    if (!_tabs.contains(tab)) {
      _notifyShell();
      return;
    }
    if (!tab.isDisposed) {
      final saved = await tab.flush();
      if (!saved) {
        throw MeowoException(
          'save_failed',
          'Unable to save the current document.',
        );
      }
    }
    if (_disposed) return;
    final index = _tabs.indexOf(tab);
    if (index < 0) {
      _notifyShell();
      return;
    }
    final syncIds = <String>{for (final other in _tabs) other.documentId, tab.documentId};
    _tabs.removeAt(index);
    if (identical(secondaryTab, tab)) {
      secondaryTab = null;
      splitScreenOpen = false;
      splitFocusSecondary = false;
    }
    if (activeTab == tab) {
      if (secondaryTab != null && _tabs.contains(secondaryTab)) {
        activeTab = secondaryTab;
        secondaryTab = null;
        splitScreenOpen = false;
        splitFocusSecondary = false;
      } else {
        activeTab = _tabs.isEmpty
            ? null
            : _tabs[(index - 1).clamp(0, _tabs.length - 1).toInt()];
        if (activeTab == null) {
          splitScreenOpen = false;
          splitFocusSecondary = false;
        }
      }
    }
    if (!tab.isDisposed) {
      tab.dispose();
    }
    _syncReadingPositions(syncIds);
    _notifyShell();
    if (activeTab == null) {
      _flushDeferredCatalogNotify();
    }
    await refresh(reloadReadingProgress: false);
  }
}
