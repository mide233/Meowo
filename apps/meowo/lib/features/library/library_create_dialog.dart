part of 'library_screen.dart';

class _ImportOverlay extends StatelessWidget {
  const _ImportOverlay({super.key, required this.workspace});
  final WorkspaceController workspace;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final label = switch (workspace.importKind) {
      ImportKind.pdf => 'PDF',
      ImportKind.epub => 'EPUB',
      ImportKind.markdown => 'Markdown',
      ImportKind.meowo => 'Meowo',
      null => '',
    };
    final phaseLabel = switch (workspace.importPhase) {
      'saving' => l10n.importPhaseSaving,
      'reading' => l10n.importPhaseReading,
      'done' => l10n.importPhaseDone,
      _ => l10n.importPhaseRendering,
    };
    return Stack(
      key: const ValueKey('import-progress'),
      children: [
        ModalBarrier(
          dismissible: false,
          color: Colors.black.withValues(alpha: 0.28),
        ),
        Center(
          child: Semantics(
            container: true,
            liveRegion: true,
            child: Card(
              elevation: 8,
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 22),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 30,
                        height: 30,
                        child: CircularProgressIndicator(strokeWidth: 3),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        l10n.importingTitle(label),
                        style: Theme.of(context).textTheme.titleMedium,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      LinearProgressIndicator(
                        value: workspace.importProgress,
                        minHeight: 5,
                        borderRadius: BorderRadius.circular(3),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        workspace.importTotal > 0
                            ? '$phaseLabel · ${l10n.importPagesProgress(workspace.importCompleted, workspace.importTotal)}'
                            : '$phaseLabel…',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        l10n.importKeepOpen,
                        style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}


class _NewDocumentSpec {
  const _NewDocumentSpec({
    required this.title,
    required this.preset,
    required this.landscape,
    required this.background,
  });

  final String title;
  final String preset;
  final bool landscape;
  final PageBackground background;
}

class _CreateDocumentDialog extends StatefulWidget {
  const _CreateDocumentDialog({required this.kind, this.scrollController});
  final DocumentKind kind;
  final ScrollController? scrollController;

  @override
  State<_CreateDocumentDialog> createState() => _CreateDocumentDialogState();
}

class _CreateDocumentDialogState extends State<_CreateDocumentDialog> {
  final TextEditingController _title = TextEditingController();
  bool _titleInitialized = false;
  String _preset = 'A4';
  bool _landscape = false;
  PageBackground _background = PageBackground.blank;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_titleInitialized) return;
    _titleInitialized = true;
    _title.text = switch (widget.kind) {
      DocumentKind.paged => context.l10n.documentTitleDefaultPaged,
      DocumentKind.infinite => context.l10n.documentTitleDefaultInfinite,
      DocumentKind.outline => context.l10n.documentTitleDefaultOutline,
      DocumentKind.book => context.l10n.documentTitleDefaultPaged,
    };
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Widget _buildFormContent(BuildContext context) {
    final l10n = context.l10n;
    final paged = widget.kind == DocumentKind.paged;
    final outline = widget.kind == DocumentKind.outline;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _title,
          autofocus: false,
          maxLength: 200,
          inputFormatters: const [Utf8ByteLimitTextInputFormatter(500)],
          decoration: InputDecoration(labelText: l10n.titleLabel),
        ),
        if (paged) ...[
          const SizedBox(height: 10),
          Text(
            l10n.paperPreset,
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 6),
          MeowoAnchoredMenuButton<String>(
            key: const ValueKey('new-doc-paper-preset'),
            tooltip: l10n.paperPreset,
            placement: MeowoMenuPlacement.belowStart,
            constraints: const BoxConstraints(minWidth: 220, maxWidth: 320),
            onSelected: (value) {
              if (value != _preset) setState(() => _preset = value);
            },
            itemBuilder: (context) => [
              for (final name in PaperSpec.presetNames)
                CheckedPopupMenuItem<String>(
                  value: name,
                  checked: name == _preset,
                  child: Text(name),
                ),
            ],
            child: Builder(
              builder: (context) {
                final scheme = Theme.of(context).colorScheme;
                return DecoratedBox(
                  decoration: ShapeDecoration(
                    color: MeowoSurface.floatingTileColor(scheme),
                    shape: MeowoSurface.superellipse(
                      12,
                      side: BorderSide(
                        color: MeowoSurface.dividerColor(scheme),
                        width: 0.9,
                      ),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.description_outlined,
                          size: MeowoIconSize.sm,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _preset,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(fontWeight: FontWeight.w500),
                          ),
                        ),
                        Icon(
                          Icons.unfold_more,
                          size: MeowoIconSize.sm,
                          color: scheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 6),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.paperLandscape),
            value: _landscape,
            onChanged: (value) => setState(() => _landscape = value),
          ),
        ],
        if (!outline) ...[
          const SizedBox(height: 10),
          Text(
            l10n.paperBackground,
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final option
                  in paged ? PageBackground.values : kInfinitePageBackgrounds)
                _PaperTemplateCard(
                  background: option,
                  label: pageBackgroundLabel(l10n, option),
                  selected: _background == option,
                  onTap: () => setState(() => _background = option),
                ),
            ],
          ),
        ],
      ],
    );
  }

  void _submit(BuildContext context) {
    Navigator.pop(
      context,
      _NewDocumentSpec(
        title: _title.text.trim(),
        preset: _preset,
        landscape: _landscape,
        background: _background,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final title = switch (widget.kind) {
      DocumentKind.paged => l10n.newPagedTitle,
      DocumentKind.infinite => l10n.newInfiniteTitle,
      DocumentKind.outline => l10n.newOutlineTitle,
      DocumentKind.book => l10n.newPagedTitle,
    };
    final sc = widget.scrollController;
    if (sc != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 12, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: l10n.close,
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              controller: sc,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: _buildFormContent(context),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              8,
              20,
              14 + MediaQuery.paddingOf(context).bottom,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(l10n.cancel),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => _submit(context),
                  child: Text(l10n.create),
                ),
              ],
            ),
          ),
        ],
      );
    }
    return AlertDialog(
      scrollable: true,
      title: Text(title),
      content: SizedBox(width: 400, child: _buildFormContent(context)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => _submit(context),
          child: Text(l10n.create),
        ),
      ],
    );
  }
}

/// Visual miniature paper template tile rendered live via [paintPaperBackground].
class _PaperTemplateCard extends StatelessWidget {
  const _PaperTemplateCard({
    required this.background,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final PageBackground background;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: ChoiceChip(
        key: ValueKey('paper-template-${background.name}'),
        selected: selected,
        showCheckmark: false,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.all(6),
        labelPadding: EdgeInsets.zero,
        backgroundColor: MeowoSurface.floatingTileColor(scheme),
        selectedColor: scheme.primaryContainer,
        side: BorderSide(
          color: selected ? scheme.primary : MeowoSurface.dividerColor(scheme),
          width: selected ? 1.8 : 0.9,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MeowoRadius.sm),
        ),
        onSelected: (_) => onTap(),
        label: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 70, maxWidth: 108),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  ExcludeSemantics(
                    child: RepaintBoundary(
                      child: SizedBox(
                        width: 54,
                        height: 66,
                        child: CustomPaint(
                          painter: _PaperTemplatePreviewPainter(
                            background,
                            borderColor: MeowoSurface.dividerColor(scheme),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (selected)
                    Positioned(
                      right: -4,
                      top: -4,
                      child: Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(
                          color: scheme.primary,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.check_rounded,
                          size: 12,
                          color: scheme.onPrimary,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? scheme.onPrimaryContainer : scheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PaperTemplatePreviewPainter extends CustomPainter {
  const _PaperTemplatePreviewPainter(
    this.background, {
    required this.borderColor,
  });

  final PageBackground background;
  final Color borderColor;

  @override
  void paint(Canvas canvas, Size size) {
    // Scale down a miniature 280x350 page so rulings/grid/Cornell lines read crisply.
    const scale = 0.2;
    canvas.save();
    canvas.scale(scale);
    paintPaperBackground(
      canvas,
      Rect.fromLTWH(0, 0, size.width / scale, size.height / scale),
      background,
      paperTone: PaperTone.paper,
    );
    canvas.restore();
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.75,
    );
  }

  @override
  bool shouldRepaint(covariant _PaperTemplatePreviewPainter oldDelegate) =>
      oldDelegate.background != background ||
      oldDelegate.borderColor != borderColor;
}
