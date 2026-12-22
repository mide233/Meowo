import 'package:flutter/material.dart';

import '../../data/export_models.dart';
import '../../l10n/l10n.dart';
import '../../ui/controls.dart';
import '../../ui/motion.dart';

/// Stable key for a scope choice chip in [PdfExportScopeDialog].
ValueKey<String> pdfExportScopeChipKey(PdfExportScope scope) =>
    ValueKey<String>('pdf-export-scope-${scope.name}');

const ValueKey<String> kPdfExportRangeFieldKey = ValueKey<String>(
  'pdf-export-range-field',
);
const ValueKey<String> kPdfExportRangeErrorKey = ValueKey<String>(
  'pdf-export-range-error',
);
const ValueKey<String> kPdfExportSubmitKey = ValueKey<String>(
  'pdf-export-submit',
);
const ValueKey<String> kPdfExportCancelKey = ValueKey<String>(
  'pdf-export-cancel',
);
const ValueKey<String> kPdfExportPreserveTextKey = ValueKey<String>(
  'pdf-export-preserve-text',
);
const ValueKey<String> kPdfExportTapeModeKey = ValueKey<String>(
  'pdf-export-tape-mode',
);

/// Result of [showPdfExportOptionsDialog] including page scope, text-layer and
/// Study Tape quiz/answer-key mode.
typedef PdfExportOptionsResult = ({
  List<int> pageIndexes,
  bool preserveTextLayer,
  StudyTapeExportMode studyTapeMode,
});

/// Opens the PDF export scope chooser with snapshots of the document pages and
/// bookmark page IDs captured at export time.
///
/// Returns the selected sorted, unique zero-based page indexes, or null when
/// cancelled. The dialog itself never mutates the controller or its data.
Future<List<int>?> showPdfExportScopeDialog(
  BuildContext context, {
  required List<PdfExportPageSnapshot> pages,
  Set<String> bookmarkedPageIds = const <String>{},
  required int currentIndex,
}) async {
  final result = await showPdfExportOptionsDialog(
    context,
    pages: pages,
    bookmarkedPageIds: bookmarkedPageIds,
    currentIndex: currentIndex,
    showPreserveTextOption: false,
  );
  return result?.pageIndexes;
}

/// Opens the PDF export chooser returning both selected page indexes and
/// whether to preserve the searchable PDF text layer.
Future<PdfExportOptionsResult?> showPdfExportOptionsDialog(
  BuildContext context, {
  required List<PdfExportPageSnapshot> pages,
  Set<String> bookmarkedPageIds = const <String>{},
  required int currentIndex,
  bool showScopeSelector = true,
  bool showPreserveTextOption = true,
  bool initialPreserveTextLayer = true,
  bool showStudyTapeOption = false,
  StudyTapeExportMode initialStudyTapeMode = StudyTapeExportMode.covered,
}) {
  final pageSnapshot = List<PdfExportPageSnapshot>.unmodifiable(pages);
  final bookmarkSnapshot = Set<String>.unmodifiable(bookmarkedPageIds);
  return showMeowoDialog<PdfExportOptionsResult>(
    context: context,
    builder: (context) => PdfExportScopeDialog(
      pages: pageSnapshot,
      bookmarkedPageIds: bookmarkSnapshot,
      currentIndex: currentIndex,
      showScopeSelector: showScopeSelector,
      showPreserveTextOption: showPreserveTextOption,
      initialPreserveTextLayer: initialPreserveTextLayer,
      showStudyTapeOption: showStudyTapeOption,
      initialStudyTapeMode: initialStudyTapeMode,
    ),
  );
}

/// PDF page scope chooser with counts for annotated, note and bookmarked pages.
class PdfExportScopeDialog extends StatefulWidget {
  const PdfExportScopeDialog({
    super.key,
    required this.pages,
    this.bookmarkedPageIds = const <String>{},
    required this.currentIndex,
    this.showScopeSelector = true,
    this.showPreserveTextOption = false,
    this.initialPreserveTextLayer = true,
    this.showStudyTapeOption = false,
    this.initialStudyTapeMode = StudyTapeExportMode.covered,
  });

  final List<PdfExportPageSnapshot> pages;
  final Set<String> bookmarkedPageIds;
  final int currentIndex;
  final bool showScopeSelector;
  final bool showPreserveTextOption;
  final bool initialPreserveTextLayer;
  final bool showStudyTapeOption;
  final StudyTapeExportMode initialStudyTapeMode;

  @override
  State<PdfExportScopeDialog> createState() => _PdfExportScopeDialogState();
}

class _PdfExportScopeDialogState extends State<PdfExportScopeDialog> {
  final _rangeController = TextEditingController();
  late final List<PdfExportPageSnapshot> _pages;
  late final Set<String> _bookmarkedPageIds;
  PdfExportScope _scope = PdfExportScope.all;
  late bool _preserveTextLayer;
  late StudyTapeExportMode _studyTapeMode;
  PageRangeFormatException? _error;

  @override
  void initState() {
    super.initState();
    _pages = List<PdfExportPageSnapshot>.unmodifiable(widget.pages);
    _bookmarkedPageIds = Set<String>.unmodifiable(widget.bookmarkedPageIds);
    _preserveTextLayer = widget.initialPreserveTextLayer;
    _studyTapeMode = widget.initialStudyTapeMode;
  }

  @override
  void dispose() {
    _rangeController.dispose();
    super.dispose();
  }

  int _countFor(PdfExportScope scope) {
    return resolvePdfExportScope(
      scope: scope,
      pages: _pages,
      bookmarkedPageIds: _bookmarkedPageIds,
      currentIndex: widget.currentIndex,
    ).length;
  }

  String _rangeError(AppLocalizations l10n, PageRangeFormatException error) {
    return switch (error.code) {
      'empty' => l10n.exportRangeEmpty,
      'empty_item' => l10n.exportRangeEmptyItem,
      'token' => l10n.exportRangeToken(error.token ?? ''),
      'start_at_one' => l10n.exportRangeStartAtOne,
      'start_end' => l10n.exportRangeStartEnd(error.token ?? ''),
      'out_of_bounds' => l10n.exportRangeOutOfBounds(
        error.page ?? 0,
        error.total ?? _pages.length,
      ),
      'no_pages' => l10n.exportRangeNoPages,
      'no_export_pages' => l10n.exportRangeNoExportPages,
      _ => l10n.exportRangeNoPages,
    };
  }

  List<int> _resolve() {
    return resolvePdfExportScope(
      scope: _scope,
      pages: _pages,
      bookmarkedPageIds: _bookmarkedPageIds,
      currentIndex: widget.currentIndex,
      customRange: _scope == PdfExportScope.custom
          ? _rangeController.text
          : null,
    );
  }

  void _selectScope(PdfExportScope scope) {
    setState(() {
      _scope = scope;
      _error = null;
    });
  }

  Widget _scopeChip({
    required PdfExportScope scope,
    required String label,
    required bool enabled,
  }) {
    return ChoiceChip(
      key: pdfExportScopeChipKey(scope),
      label: Text(label),
      selected: _scope == scope,
      onSelected: enabled ? (_) => _selectScope(scope) : null,
    );
  }

  void _submit() {
    try {
      final indexes = _resolve();
      if (indexes.isEmpty) {
        setState(() {
          _error = PageRangeFormatException(
            _pages.isEmpty ? 'no_export_pages' : 'no_pages',
          );
        });
        return;
      }
      Navigator.pop<PdfExportOptionsResult>(context, (
        pageIndexes: indexes,
        preserveTextLayer: _preserveTextLayer,
        studyTapeMode: _studyTapeMode,
      ));
    } on PageRangeFormatException catch (caught) {
      setState(() => _error = caught);
    } on FormatException {
      setState(() {
        _error = PageRangeFormatException(
          'token',
          token: _rangeController.text.trim(),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final error = _error;
    final annotatedCount = _countFor(PdfExportScope.annotated);
    final noteCount = _countFor(PdfExportScope.notes);
    final bookmarkedCount = _countFor(PdfExportScope.bookmarked);
    final allCount = _countFor(PdfExportScope.all);
    final currentCount = _countFor(PdfExportScope.current);
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 12),
      contentPadding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
      actionsPadding: const EdgeInsets.fromLTRB(22, 8, 22, 18),
      title: MeowoDialogHeader(
        icon: Icons.picture_as_pdf_outlined,
        title: l10n.exportPdfTitle,
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.showScopeSelector) ...[
              Text(l10n.exportPdfRangeBody),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _scopeChip(
                    scope: PdfExportScope.all,
                    label: l10n.exportAllPages(_pages.length),
                    enabled: allCount > 0,
                  ),
                  _scopeChip(
                    scope: PdfExportScope.current,
                    label: l10n.exportCurrentPage(widget.currentIndex + 1),
                    enabled: currentCount > 0,
                  ),
                  _scopeChip(
                    scope: PdfExportScope.custom,
                    label: l10n.exportCustomRange,
                    enabled: true,
                  ),
                  _scopeChip(
                    scope: PdfExportScope.annotated,
                    label: l10n.exportAnnotatedPages(annotatedCount),
                    enabled: annotatedCount > 0,
                  ),
                  _scopeChip(
                    scope: PdfExportScope.notes,
                    label: l10n.exportNotePages(noteCount),
                    enabled: noteCount > 0,
                  ),
                  _scopeChip(
                    scope: PdfExportScope.bookmarked,
                    label: l10n.exportBookmarkedPages(bookmarkedCount),
                    enabled: bookmarkedCount > 0,
                  ),
                ],
              ),
              MeowoReveal(
                visible: _scope == PdfExportScope.custom,
                slideOffset: const Offset(0, -0.1),
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: TextField(
                    key: kPdfExportRangeFieldKey,
                    controller: _rangeController,
                    decoration: InputDecoration(
                      hintText: l10n.exportRangeHint,
                      errorText: error == null ? null : _rangeError(l10n, error),
                    ),
                    onChanged: (_) {
                      if (_error != null) setState(() => _error = null);
                    },
                  ),
                ),
              ),
              if (_scope != PdfExportScope.custom && error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _rangeError(l10n, error),
                    key: kPdfExportRangeErrorKey,
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
            ],
            if (widget.showStudyTapeOption) ...[
              if (widget.showScopeSelector) const SizedBox(height: 12),
              Text(
                l10n.exportPdfTapeMode,
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 6),
              Wrap(
                key: kPdfExportTapeModeKey,
                spacing: 8,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    label: Text(l10n.exportPdfTapeCovered),
                    selected: _studyTapeMode == StudyTapeExportMode.covered,
                    onSelected: (_) => setState(
                      () => _studyTapeMode = StudyTapeExportMode.covered,
                    ),
                  ),
                  ChoiceChip(
                    label: Text(l10n.exportPdfTapeRevealed),
                    selected: _studyTapeMode == StudyTapeExportMode.revealed,
                    onSelected: (_) => setState(
                      () => _studyTapeMode = StudyTapeExportMode.revealed,
                    ),
                  ),
                  ChoiceChip(
                    label: Text(l10n.exportPdfTapeHidden),
                    selected: _studyTapeMode == StudyTapeExportMode.hidden,
                    onSelected: (_) => setState(
                      () => _studyTapeMode = StudyTapeExportMode.hidden,
                    ),
                  ),
                ],
              ),
            ],
            if (widget.showPreserveTextOption) ...[
              const SizedBox(height: 8),
              SwitchListTile(
                key: kPdfExportPreserveTextKey,
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(l10n.exportPdfPreserveText),
                subtitle: Text(
                  l10n.exportPdfPreserveTextHint,
                  style: const TextStyle(fontSize: 12),
                ),
                value: _preserveTextLayer,
                onChanged: (value) =>
                    setState(() => _preserveTextLayer = value),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: kPdfExportCancelKey,
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: kPdfExportSubmitKey,
          onPressed: _submit,
          child: Text(l10n.exportButton),
        ),
      ],
    );
  }
}
