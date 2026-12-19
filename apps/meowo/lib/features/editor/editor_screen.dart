import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/workspace_controller.dart';
import '../../core/models.dart';
import '../../data/export_models.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../platform/export_target.dart';
import 'canvas_view.dart';
import 'editor_bars.dart';
import 'editor_controller.dart';
import 'editor_panels.dart';
import 'image_edit_dialog.dart';
import 'ink_geometry.dart';
import 'markdown_dialog.dart';
import 'page_render.dart';
import 'pdf_export_job.dart';
import 'pressure_curve_dialog.dart';
import '../../ui/error_feedback.dart';
import '../../ui/input_dialog.dart';
import '../../ui/text_limits.dart';
import '../../ui/theme.dart';

class EditorScreen extends StatefulWidget {
  const EditorScreen({super.key, required this.controller, required this.workspace});

  final EditorController controller;
  final WorkspaceController workspace;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  final _canvasKey = GlobalKey<CanvasViewState>();
  final _zoomNotifier = ValueNotifier<double>(1.0);
  bool _layersPanelOpen = true;
  bool _exportBusy = false;
  EditorController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    controller.notice.addListener(_onNotice);
  }

  @override
  void didUpdateWidget(covariant EditorScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.notice.removeListener(_onNotice);
      widget.controller.notice.addListener(_onNotice);
    }
  }

  @override
  void dispose() {
    controller.notice.removeListener(_onNotice);
    _zoomNotifier.dispose();
    super.dispose();
  }

  void _onNotice() {
    final code = controller.notice.value;
    if (code == null) return;
    controller.notice.value = null;
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final l10n = context.l10n;
      final message = _noticeText(l10n, code);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    });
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
      onOpenPagePicker: _openPagePicker,
      onAddPage: _addPage,
      onDuplicatePage: _duplicatePage,
      onDeletePage: _deletePage,
      onResetInfiniteOrigin: _resetInfiniteOrigin,
      onFitInfiniteContent: _fitInfiniteContent,
      onFitPage: () => _canvasKey.currentState?.resetToFit(),
      onToggleLayers: _toggleLayers,
      onEditSelection: _editSelection,
      onOpenSelectionAttachment: _openSelectionAttachment,
      onToggleLassoRectangle: _toggleLasso,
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
        final actions = _actions();
        final width = MediaQuery.sizeOf(context).width;
        final wide = width >= 1120;
        final shortcuts = <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true): () {
            if (!controller.readOnly) controller.undo();
          },
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true): () {
            if (!controller.readOnly) controller.redo();
          },
          const SingleActivator(LogicalKeyboardKey.keyY, control: true): () {
            if (!controller.readOnly) controller.redo();
          },
          const SingleActivator(LogicalKeyboardKey.keyC, control: true): controller.copySelection,
          const SingleActivator(LogicalKeyboardKey.keyV, control: true): () {
            if (!controller.readOnly) controller.pasteClipboard();
          },
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {
            controller.flush();
          },
          const SingleActivator(LogicalKeyboardKey.delete): () {
            if (!controller.readOnly && controller.hasSelection) controller.deleteSelection();
          },
          const SingleActivator(LogicalKeyboardKey.backspace): () {
            if (!controller.readOnly && controller.hasSelection) controller.deleteSelection();
          },
          const SingleActivator(LogicalKeyboardKey.escape): controller.clearSelection,
          const SingleActivator(LogicalKeyboardKey.keyP): () {
            if (!controller.readOnly) controller.setTool(EditorTool.pen);
          },
          const SingleActivator(LogicalKeyboardKey.keyE): () {
            if (!controller.readOnly) controller.setTool(EditorTool.eraser);
          },
          const SingleActivator(LogicalKeyboardKey.keyV): () =>
              controller.setTool(EditorTool.select),
          const SingleActivator(LogicalKeyboardKey.keyH): () => controller.setTool(EditorTool.hand),
          const SingleActivator(LogicalKeyboardKey.pageDown): () {
            if (controller.kind != DocumentKind.infinite) controller.turnPage(1);
          },
          const SingleActivator(LogicalKeyboardKey.pageUp): () {
            if (controller.kind != DocumentKind.infinite) controller.turnPage(-1);
          },
        };
        return CallbackShortcuts(
          bindings: shortcuts,
          child: Column(
            children: [
              EditorTopBar(controller: controller, actions: actions),
              if (controller.readOnly)
                Material(
                  color: Theme.of(context).colorScheme.tertiaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.lock_outline,
                          size: 15,
                          color: Theme.of(context).colorScheme.onTertiaryContainer,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            l10n.readOnlyBanner,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(context).colorScheme.onTertiaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        children: [
                          Expanded(
                            child: Container(
                              color: Theme.of(context).colorScheme.surfaceContainerLowest,
                              child: Focus(
                                autofocus: true,
                                onKeyEvent: _handleCanvasKeyEvent,
                                child: CanvasView(
                                  key: _canvasKey,
                                  controller: controller,
                                  zoomNotifier: _zoomNotifier,
                                ),
                              ),
                            ),
                          ),
                          if (controller.hasSelection) SelectionBar(controller: controller, actions: actions),
                          EditorBottomBar(
                            controller: controller,
                            actions: actions,
                            zoomNotifier: _zoomNotifier,
                          ),
                        ],
                      ),
                    ),
                    if (wide && _layersPanelOpen) ...[
                      const VerticalDivider(width: 1),
                      SizedBox(
                        width: 268,
                        child: LayersPanel(
                          controller: controller,
                          onClose: () => setState(() => _layersPanelOpen = false),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  KeyEventResult _handleCanvasKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final canvas = _canvasKey.currentState;
    if (canvas == null) return KeyEventResult.ignored;
    const panStep = 40.0;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowLeft:
        canvas.panByScreen(const Offset(panStep, 0));
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowRight:
        canvas.panByScreen(const Offset(-panStep, 0));
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowUp:
        canvas.panByScreen(const Offset(0, panStep));
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowDown:
        canvas.panByScreen(const Offset(0, -panStep));
        return KeyEventResult.handled;
      case LogicalKeyboardKey.equal ||
            LogicalKeyboardKey.add ||
            LogicalKeyboardKey.numpadAdd:
        canvas.zoomBy(1.25);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.minus || LogicalKeyboardKey.numpadSubtract:
        canvas.zoomBy(0.8);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.digit0 || LogicalKeyboardKey.numpad0:
        canvas.resetToFit();
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
  }

  // ---------------------------------------------------------------------------
  // Navigation / metadata
  // ---------------------------------------------------------------------------

  Future<void> _back() async {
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
      await controller.rename(result);
    });
  }

  // ---------------------------------------------------------------------------
  // Editing actions
  // ---------------------------------------------------------------------------

  Future<void> _pickColor() async {
    final highlighter = controller.tool == EditorTool.highlighter;
    final palette = highlighter ? AppColors.highlighterPalette : AppColors.penPalette;
    final current = controller.activeColor;
    final result = await showDialog<Color>(
      context: context,
      builder: (dialogContext) {
        final dialogL10n = dialogContext.l10n;
        return AlertDialog(
          title: Text(dialogL10n.penColor),
          content: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final color in palette)
                Builder(
                  builder: (_) {
                    final selected = color.toARGB32() == current.toARGB32();
                    return Semantics(
                      button: true,
                      selected: selected,
                      label: _colorName(dialogL10n, color),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => Navigator.pop(dialogContext, color),
                        child: Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: selected
                                  ? Theme.of(dialogContext).colorScheme.primary
                                  : Theme.of(dialogContext).colorScheme.outlineVariant,
                              width: selected ? 3 : 1,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
            ],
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
    if (result != null) controller.setActiveColor(result);
  }

  String _colorName(AppLocalizations l10n, Color color) {
    return switch (color.toARGB32()) {
      0xFF2B2A27 => l10n.colorBlack,
      0xFFB3261E => l10n.colorRed,
      0xFFB4692A => l10n.colorOrange,
      0xFF2E6B4F => l10n.colorGreen,
      0xFF275D8C => l10n.colorBlue,
      0xFF6B4C9A => l10n.colorPurple,
      0xFFD8A21B || 0xFFF4D35E => l10n.colorYellow,
      0xFF767676 => l10n.colorGray,
      0xFFFFB4A2 => l10n.colorCoral,
      0xFFA8DADC => l10n.colorCyan,
      0xFFB9E4C9 => l10n.colorMint,
      0xFFD4B8E8 => l10n.colorLavender,
      0xFFFFD6A5 => l10n.colorPeach,
      _ => l10n.penColor,
    };
  }

  Future<void> _pickWidth() async {
    final l10n = context.l10n;
    var value = controller.activeWidth;
    final result = await showDialog<double>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(l10n.strokeWidth),
          content: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('${value.toStringAsFixed(1)} pt'),
                Slider(
                  value: value.clamp(0.5, 32.0),
                  min: 0.5,
                  max: 32,
                  divisions: 63,
                  semanticFormatterCallback: (next) => '${next.toStringAsFixed(1)} pt',
                  onChanged: (next) => setDialogState(() => value = next),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, value),
              child: Text(l10n.apply),
            ),
          ],
        ),
      ),
    );
    if (result != null) controller.setActiveWidth(result);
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
      _canvasKey.currentState?.visibleWorldCenter ?? Offset.zero;

  Future<void> _insertText() async {
    final l10n = context.l10n;
    final markdown = await showMarkdownEditor(context, initial: '', title: l10n.textEditorAddTitle);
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

  Future<void> _openSelectionAttachment() async {
    final element = controller.singleSelectedElement;
    if (element is! AttachmentElement) return;
    await _runGuarded(() => controller.openAttachment(element));
  }

  void _toggleLasso() => controller.setLassoRectangle(!controller.lassoRectangle);

  // ---------------------------------------------------------------------------
  // Pages and layers
  // ---------------------------------------------------------------------------

  Future<void> _openPagePicker() async {
    if (controller.kind == DocumentKind.infinite) return;
    final selected = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => PagePickerSheet(controller: controller),
    );
    if (selected == null || !mounted) return;
    await _runGuarded(() => controller.goToPage(selected));
  }

  Future<void> _addPage() async {
    if (controller.addPageAfterCurrent()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _canvasKey.currentState?.resetToFit();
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

  void _resetInfiniteOrigin() => _canvasKey.currentState?.resetInfiniteOrigin();

  void _fitInfiniteContent() {
    final fitted = _canvasKey.currentState?.fitInfiniteContent() ?? false;
    if (!fitted && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(context.l10n.emptyCanvasNotice)));
    }
  }

  Future<void> _toggleLayers() async {
    final wide = MediaQuery.sizeOf(context).width >= 1120;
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

  Future<void> _exportPdf() => _runExport(_exportPdfImpl);

  Future<void> _exportPdfImpl() async {
    if (!await _ensureSaved()) return;
    if (!mounted) return;
    final l10n = context.l10n;
    final pages = List<PageSummary>.of(controller.pages);
    if (pages.isEmpty) {
      _showErrorSnackText(l10n.exportRangeNoExportPages);
      return;
    }
    List<int>? indexes;
    if (controller.kind == DocumentKind.infinite) {
      indexes = const [0];
    } else if (pages.length == 1) {
      indexes = const [0];
    } else {
      indexes = await _choosePdfRange(pages.length, controller.pageIndex);
      if (indexes == null || !mounted) return;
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

  Future<List<int>?> _choosePdfRange(int pageCount, int currentIndex) {
    return showDialog<List<int>>(
      context: context,
      builder: (context) => _PdfRangeDialog(pageCount: pageCount, currentIndex: currentIndex),
    );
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


class _PdfRangeDialog extends StatefulWidget {
  const _PdfRangeDialog({required this.pageCount, required this.currentIndex});
  final int pageCount;
  final int currentIndex;

  @override
  State<_PdfRangeDialog> createState() => _PdfRangeDialogState();
}

class _PdfRangeDialogState extends State<_PdfRangeDialog> {
  final _rangeController = TextEditingController();
  String _mode = 'all';
  PageRangeFormatException? _error;

  @override
  void dispose() {
    _rangeController.dispose();
    super.dispose();
  }

  String _rangeError(AppLocalizations l10n, PageRangeFormatException error) {
    return switch (error.code) {
      'empty' => l10n.exportRangeEmpty,
      'empty_item' => l10n.exportRangeEmptyItem,
      'token' => l10n.exportRangeToken(error.token ?? ''),
      'start_at_one' => l10n.exportRangeStartAtOne,
      'start_end' => l10n.exportRangeStartEnd(error.token ?? ''),
      'out_of_bounds' => l10n.exportRangeOutOfBounds(error.page ?? 0, error.total ?? widget.pageCount),
      'no_pages' => l10n.exportRangeNoPages,
      'no_export_pages' => l10n.exportRangeNoExportPages,
      _ => l10n.exportRangeNoPages,
    };
  }

  List<int> _resolve() {
    switch (_mode) {
      case 'current':
        return [widget.currentIndex.clamp(0, widget.pageCount - 1).toInt()];
      case 'custom':
        return parsePageRange(_rangeController.text, widget.pageCount);
      default:
        return List<int>.generate(widget.pageCount, (index) => index);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final error = _error;
    return AlertDialog(
      title: Text(l10n.exportPdfTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.exportPdfRangeBody),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  label: Text(l10n.exportAllPages(widget.pageCount)),
                  selected: _mode == 'all',
                  onSelected: (_) => setState(() {
                    _mode = 'all';
                    _error = null;
                  }),
                ),
                ChoiceChip(
                  label: Text(l10n.exportCurrentPage(widget.currentIndex + 1)),
                  selected: _mode == 'current',
                  onSelected: (_) => setState(() {
                    _mode = 'current';
                    _error = null;
                  }),
                ),
                ChoiceChip(
                  label: Text(l10n.exportCustomRange),
                  selected: _mode == 'custom',
                  onSelected: (_) => setState(() {
                    _mode = 'custom';
                    _error = null;
                  }),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_mode == 'custom')
              TextField(
                controller: _rangeController,
                decoration: InputDecoration(
                  hintText: l10n.exportRangeHint,
                  errorText: error == null ? null : _rangeError(l10n, error),
                ),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
              ),
            if (_mode != 'custom' && error != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _rangeError(l10n, error),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () {
            try {
              Navigator.pop(context, _resolve());
            } on PageRangeFormatException catch (caught) {
              setState(() => _error = caught);
            } on FormatException {
              setState(
                () => _error = PageRangeFormatException(
                  'token',
                  token: _rangeController.text.trim(),
                ),
              );
            }
          },
          child: Text(l10n.exportButton),
        ),
      ],
    );
  }
}
