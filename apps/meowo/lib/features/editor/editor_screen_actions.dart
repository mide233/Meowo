part of 'editor_screen.dart';

extension _EditorScreenActions on EditorScreenState {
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

  Future<void> _insertText() async {
    if (!controller.requestDrawingAllowed()) return;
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

  Future<void> _insertImage() async {
    if (!controller.requestDrawingAllowed()) return;
    PickedFile? picked;
    try {
      picked = await pickFileForImport(
        mimeTypes: const ['image/png', 'image/jpeg', 'image/webp'],
        extensions: const ['png', 'jpg', 'jpeg', 'webp'],
      );
      if (picked == null || !mounted) return;
      final file = picked;
      final activeController = controller;
      final docId = activeController.documentId;
      final l10n = context.l10n;
      Future<void> discardUploaded(AssetInfo asset) async {
        try {
          await activeController.repository.deleteAssetAsync(docId, asset.id);
        } catch (_) {}
      }
      bool stillActive() =>
          mounted &&
          !activeController.isDisposed &&
          identical(controller, activeController);
      await _runGuarded(() async {
        final asset = await activeController.addAssetFromFile(
          file.path,
          kind: 'image',
          name: file.name,
          mime: file.mime,
        );
        if (asset == null) return;
        if (!stillActive()) {
          await discardUploaded(asset);
          return;
        }
        final image = await activeController.assetCache.load(asset.id);
        if (!stillActive()) {
          await discardUploaded(asset);
          return;
        }
        if (image == null) {
          await discardUploaded(asset);
          _showErrorSnackText(l10n.imageUnavailable);
          return;
        }
        final added = activeController.addImageElement(
          assetId: asset.id,
          aspectRatio: image.width / image.height,
          center: _insertionCenter,
          infinite: activeController.kind == DocumentKind.infinite,
        );
        if (!added) {
          await discardUploaded(asset);
          if (mounted && activeController.canDraw) {
            _showErrorSnackText(l10n.errorGeneric);
          }
        }
      });
    } catch (error) {
      _showErrorSnack(error);
    } finally {
      final file = picked;
      if (file != null) await discardPickedFile(file);
    }
  }

  Future<void> _insertAttachment({bool propagateErrors = false}) async {
    if (!controller.requestDrawingAllowed()) return;
    Future<void> run() async {
      PickedFile? picked;
      try {
        picked = await pickFileForImport();
        if (picked == null || !mounted) return;
        final file = picked;
        final activeController = controller;
        final docId = activeController.documentId;
        Future<void> discardUploaded(AssetInfo asset) async {
          try {
            await activeController.repository.deleteAssetAsync(docId, asset.id);
          } catch (_) {}
        }
        bool stillActive() =>
            mounted &&
            !activeController.isDisposed &&
            identical(controller, activeController);
        final asset = await activeController.addAssetFromFile(
          file.path,
          kind: 'attachment',
          name: file.name,
          mime: file.mime,
        );
        if (asset == null) return;
        if (!stillActive()) {
          await discardUploaded(asset);
          return;
        }
        final added = activeController.addAttachmentElement(
          asset: asset,
          center: _insertionCenter,
          infinite: activeController.kind == DocumentKind.infinite,
        );
        if (!added) {
          await discardUploaded(asset);
          if (mounted && activeController.canDraw) {
            _showErrorSnackText(context.l10n.errorGeneric);
          }
        }
      } finally {
        final file = picked;
        if (file != null) await discardPickedFile(file);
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
      useSafeArea: true,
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
      final activeController = controller;
      final pageId = activeController.page?.id;
      final lease = await activeController.assetCache.loadManyLease({
        element.assetId,
      });
      try {
        final image = lease.images[element.assetId];
        if (!mounted ||
            !identical(controller, activeController) ||
            activeController.isDisposed ||
            activeController.page?.id != pageId) {
          return;
        }
        if (image == null) {
          _showErrorSnackText(context.l10n.imageUnavailable);
          return;
        }
        final result = await showImageEditorDialog(
          context,
          image: image,
          element: element,
        );
        if (result == null ||
            !mounted ||
            !identical(controller, activeController) ||
            activeController.isDisposed ||
            activeController.page?.id != pageId) {
          return;
        }
        activeController.updateImageElement(
          element.id,
          cropLeft: result.crop.left,
          cropTop: result.crop.top,
          cropRight: result.crop.right,
          cropBottom: result.crop.bottom,
          rotation: result.rotation,
          flipH: result.flipH,
          flipV: result.flipV,
        );
      } finally {
        lease.release();
      }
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
      isInfinite: controller.meta.isInfinite,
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

  Future<void> _renameCurrentSheet() async {
    if (controller.readOnly || controller.isDisposed) return;
    final activeController = controller;
    final page = activeController.page;
    if (page == null) return;
    final pageId = page.id;
    final result = await showPageRenameDialog(
      context,
      initialTitle: page.title,
      isInfinite: activeController.meta.isInfinite,
    );
    if (result == null ||
        !mounted ||
        !identical(controller, activeController) ||
        activeController.isDisposed ||
        activeController.page?.id != pageId) {
      return;
    }
    activeController.renameCurrentPage(result);
  }

  Future<void> _openPagePicker() async {
    await _commitReaderScrollAnchor();
    if (!mounted || controller.isDisposed) return;
    if (_canDockNavPanel(context)) {
      final currentlyOpen = _effectiveNavPanelOpen();
      if (currentlyOpen && _navPanelTab == DocumentNavTab.pages) {
        _setState(() {
          _navPanelUserToggled = true;
          _navPanelOpen = false;
        });
      } else {
        _rememberNavTab(DocumentNavTab.pages);
        _setState(() {
          _navPanelUserToggled = true;
          _navPanelOpen = true;
        });
      }
      return;
    }
    _rememberNavTab(DocumentNavTab.pages);
    await _showNavSideSheet(DocumentNavTab.pages);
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
    final activeController = controller;
    final pageId = activeController.page?.id;
    if (pageId == null) return;
    final confirmed = await showConfirmDialog(
      context,
      title: l10n.deletePage,
      content: Text(l10n.deletePageBody),
      confirmLabel: l10n.delete,
    );
    if (!confirmed ||
        !mounted ||
        !identical(controller, activeController) ||
        activeController.isDisposed ||
        activeController.page?.id != pageId) {
      return;
    }
    activeController.deleteCurrentPage();
  }

  void _resetInfiniteOrigin() => _canvasState?.resetInfiniteOrigin();

  void _openNoteSearch() {
    if (!mounted || controller.isDisposed || controller.meta.isBook) return;
    _setState(() => _noteSearchOpen = true);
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
    _setState(() {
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
      _setState(() {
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
    _setState(() => _noteSearchIndex = wrapped);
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
      showPlainSnackBar(context, context.l10n.emptyCanvasNotice);
    }
  }

  Future<void> _toggleLayers() async {
    final renderBox = context.findRenderObject() as RenderBox?;
    final paneWidth = renderBox?.hasSize == true
        ? renderBox!.size.width
        : MediaQuery.sizeOf(context).width;
    final wide = paneWidth >= 1040;
    if (wide) {
      _setState(() => _layersPanelOpen = !_layersPanelOpen);
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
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
      controller.repository.publishTempFile(
        temp.path,
        destination.filePath,
        overwrite: destination.exists,
      );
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
    return showConfirmDialog(
      context,
      title: l10n.exportOverwriteTitle,
      content: SelectableText(l10n.exportOverwriteBody(path)),
      confirmLabel: l10n.replace,
      destructive: false,
    );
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

  Future<void> _exportSimpleFile({
    required String Function(String title) suggestedName,
    required String mime,
    required Future<void> Function(String path, {required bool overwrite})
        write,
    required String Function(AppLocalizations l10n, String visiblePath)
        successMessage,
  }) async {
    if (!await _ensureSaved()) return;
    if (!mounted) return;
    final l10n = context.l10n;
    final title = truncateUtf8(
      sanitizeFileTitle(controller.meta.title, fallback: l10n.untitled),
      200,
    );
    final destination = await _chooseExportDestination(
      suggestedName: suggestedName(title),
      mime: mime,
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
        await write(destination.filePath, overwrite: destination.exists);
        await commitExportDestination(destination);
        committed = true;
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              successMessage(l10n, destination.userVisiblePath),
            ),
          ),
        );
      });
    } finally {
      if (!committed) await discardExportDestination(destination);
    }
  }

  Future<void> _exportMeowoImpl() {
    return _exportSimpleFile(
      suggestedName: (title) => '$title.meowo',
      mime: 'application/octet-stream',
      write: (path, {required overwrite}) => widget.workspace.exportDocument(
        controller.documentId,
        path,
        overwrite: overwrite,
      ),
      successMessage: (l10n, path) => l10n.exportMeowoSuccess(path),
    );
  }

  Future<void> _exportMarkdown() => _runExport(_exportMarkdownImpl);

  Future<void> _exportMarkdownImpl() {
    return _exportSimpleFile(
      suggestedName: (title) =>
          notesMarkdownFileName(title, fallback: context.l10n.untitled),
      mime: 'text/markdown',
      write: (path, {required overwrite}) => widget.workspace.exportMarkdown(
        controller.documentId,
        path,
        overwrite: overwrite,
      ),
      successMessage: (l10n, path) => l10n.exportMeowoSuccess(path),
    );
  }

  Future<void> _exportPng() => _runExport(_exportPngImpl);

  Future<void> _exportPngImpl() async {
    await _commitReaderScrollAnchor();
    if (!await _ensureSaved()) return;
    if (!mounted) return;
    final activeController = controller;
    final l10n = context.l10n;
    final page = activeController.page;
    if (page == null) return;
    final meta = activeController.meta;
    final infinite = activeController.kind == DocumentKind.infinite;
    final title = truncateUtf8(
      sanitizeFileTitle(meta.title, fallback: l10n.untitled),
      200,
    );
    final destination = await _chooseExportDestination(
      suggestedName: infinite
          ? '$title-canvas.png'
          : '$title-page-${activeController.pageIndex + 1}.png',
      mime: 'image/png',
    );
    if (destination == null) return;
    var committed = false;
    try {
      if (!mounted ||
          activeController.isDisposed ||
          !identical(controller, activeController)) {
        return;
      }
      if (destination.exists &&
          !await _confirmOverwriteIfNeeded(destination.filePath, exists: true)) {
        return;
      }
      if (!mounted ||
          activeController.isDisposed ||
          !identical(controller, activeController)) {
        return;
      }
      await _runGuarded(() async {
        final lease = await activeController.loadImagesLeaseForPage(page);
        BookRasterPage? tempRaster;
        try {
          var raster = activeController.readerRasterForPage(page.id);
          if (raster == null &&
              !infinite &&
              !page.isNotePage &&
              meta.book != null &&
              !meta.book!.encrypted &&
              page.sourceIndex != null &&
              activeController.repository.supportsNativeRgbaRender) {
            final rendered = await activeController.repository.renderBookPageRgba(
              activeController.documentId,
              page.sourceIndex!,
              scale: 2.0,
            );
            if (rendered != null &&
                rendered.width > 0 &&
                rendered.height > 0) {
              final img = await decodeRgbaImage(
                rendered.pixels,
                rendered.width,
                rendered.height,
              );
              tempRaster = BookRasterCache.wrap(
                img,
                Size(page.width, page.height),
                2.0,
              );
              raster = tempRaster;
            }
          }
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
                  raster: raster,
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
          tempRaster?.dispose();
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
    final showScopeSelector = pages.length > 1;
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
        final proceed = await showMeowoDialog<bool>(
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
      final dialogFuture = showMeowoDialog<void>(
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
        showPlainSnackBar(context, l10n.exportCancelled);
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
    await showMeowoDialog<void>(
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
