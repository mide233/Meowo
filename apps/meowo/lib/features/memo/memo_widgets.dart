part of 'memo_screen.dart';

class _TimelineEntry {
  const _TimelineEntry.day(this.dayLabel) : memo = null;
  const _TimelineEntry.memo(this.memo) : dayLabel = null;
  final String? dayLabel;
  final MemoItemModel? memo;
}

class _MiniMdChip extends StatelessWidget {
  const _MiniMdChip(this.label, this.onTap, {this.floating = false})
      : icon = null;
  const _MiniMdChip.icon({
    required IconData this.icon,
    required this.onTap,
    this.floating = false,
  }) : label = null;

  final String? label;
  final IconData? icon;
  final VoidCallback onTap;
  final bool floating;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 6),
      child: Material(
        color: floating
            ? MeowoSurface.floatingTileColor(scheme)
            : MeowoSurface.blockColor(scheme),
        borderRadius: BorderRadius.circular(MeowoRadius.xs),
        child: InkWell(
          borderRadius: BorderRadius.circular(MeowoRadius.xs),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Center(
              child: icon != null
                  ? Icon(icon, size: MeowoIconSize.xs, color: scheme.onSurface)
                  : Text(
                      label!,
                      style: MeowoType.captionStyle(
                        scheme.onSurface,
                        weight: FontWeight.w600,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

const BorderRadius _kMemoBubbleRadius = BorderRadius.all(
  Radius.circular(MeowoRadius.lg),
);

class _MemoBubbleCard extends StatelessWidget {
  const _MemoBubbleCard({
    super.key,
    required this.memo,
    required this.controller,
    required this.styleSheet,
    required this.timeLabel,
    required this.readOnly,
    this.selectionMode = false,
    this.selected = false,
    this.highlighted = false,
    required this.onTap,
    this.onLongPress,
    this.onWikiLinkTap,
    required this.onTogglePin,
    required this.onCopyMarkdown,
    required this.onCreateTodo,
    required this.onTapTag,
    this.onOpenSourceRef,
    required this.onPromoteToNote,
    required this.onDelete,
  });

  static final RegExp _kHeadingPrefixRe = RegExp(r'^#{1,6}\s+');

  final MemoItemModel memo;
  final MemoController controller;
  final MarkdownStyleSheet styleSheet;
  final String timeLabel;
  final bool readOnly;
  final bool selectionMode;
  final bool selected;
  final bool highlighted;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final ValueChanged<String>? onWikiLinkTap;
  final VoidCallback onTogglePin;
  final VoidCallback onCopyMarkdown;
  final VoidCallback onCreateTodo;
  final ValueChanged<String> onTapTag;
  final VoidCallback? onOpenSourceRef;
  final VoidCallback onPromoteToNote;
  final VoidCallback onDelete;

  String _detailPreviewLine(AppLocalizations l10n) {
    final trimmed = memo.detailMarkdown.trim();
    if (trimmed.isNotEmpty) {
      final firstLine = trimmed
          .split('\n')
          .map((l) => l.replaceFirst(_kHeadingPrefixRe, '').trim())
          .firstWhere((l) => l.isNotEmpty, orElse: () => '');
      if (firstLine.isNotEmpty) return firstLine;
    }
    final parts = <String>[l10n.memoHasDetail];
    if (memo.detailImages.isNotEmpty) {
      parts.add(l10n.memoImagesCount(memo.detailImages.length));
    }
    if (memo.detailFiles.isNotEmpty) {
      parts.add(l10n.memoFilesCount(memo.detailFiles.length));
    }
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final isLight = scheme.brightness == Brightness.light;
    final bubbleColor = (selected || highlighted)
        ? Color.alphaBlend(
            scheme.primaryContainer.withValues(alpha: isLight ? 0.55 : 0.42),
            MeowoSurface.cardColor(scheme),
          )
        : memo.pinned
        ? Color.alphaBlend(
            scheme.primaryContainer.withValues(alpha: isLight ? 0.36 : 0.26),
            MeowoSurface.cardColor(scheme),
          )
        : Color.alphaBlend(
            scheme.primaryContainer.withValues(alpha: isLight ? 0.16 : 0.12),
            MeowoSurface.cardColor(scheme),
          );

    final basicImages = memo.basicImages;
    final basicFiles = memo.basicFiles;

    return MeowoPressScale(
      child: Material(
        color: bubbleColor,
        animationDuration: MeowoMotion.reduce(context)
            ? Duration.zero
            : MeowoMotion.enterFast,
        shape: RoundedRectangleBorder(
          borderRadius: _kMemoBubbleRadius,
          side: BorderSide(
            color: (selected || highlighted)
                ? scheme.primary
                : memo.pinned
                ? scheme.primary.withValues(alpha: 0.42)
                : MeowoSurface.dividerColor(scheme),
            width: highlighted
                ? 2.0
                : (selected ? 1.6 : (memo.pinned ? 1.15 : 0.75)),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
                onTap: onTap,
                onLongPress: onLongPress,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 12, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IgnorePointer(
                        ignoring: selectionMode,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                      if (memo.basicMarkdown.trim().isNotEmpty)
                        MeowoRichMarkdownView(
                          data: memo.basicMarkdown,
                          shrinkWrap: true,
                          onWikiLinkTap: onWikiLinkTap == null
                              ? null
                              : (target) {
                                  if (!selectionMode) onWikiLinkTap!(target);
                                },
                          onMarkdownChanged: controller.readOnly
                              ? null
                              : (next) {
                                  if (selectionMode) return;
                                  unawaited(HapticFeedback.selectionClick());
                                  try {
                                    controller.updateMemo(
                                      id: memo.id,
                                      basicMarkdown: next,
                                    );
                                  } catch (error) {
                                    showPlainErrorSnackBar(context, error);
                                  }
                                },
                          styleSheet: styleSheet,
                        ),
                      if (basicImages.isNotEmpty) ...[
                        if (memo.basicMarkdown.trim().isNotEmpty)
                          const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final img in basicImages)
                              MemoImageThumbTile(
                                documentId: memo.documentId,
                                asset: img,
                                controller: controller,
                                size: basicImages.length == 1 ? 190 : 96,
                              ),
                          ],
                        ),
                      ],
                      if (basicFiles.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final file in basicFiles)
                              ActionChip(
                                visualDensity: VisualDensity.compact,
                                avatar: const Icon(
                                  Icons.attach_file,
                                  size: MeowoIconSize.xs,
                                ),
                                label: Text(
                                  file.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: MeowoType.captionStyle(
                                    scheme.onSurface,
                                  ),
                                ),
                                onPressed: () async {
                                  try {
                                    await controller.openMemoAsset(
                                      memo.documentId,
                                      file,
                                    );
                                  } catch (error) {
                                    if (!context.mounted) return;
                                    showPlainSnackBar(context, describeError(context.l10n, error),);
                                  }
                                },
                              ),
                          ],
                        ),
                      ],
                      if (memo.hasDetail) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: MeowoSurface.cardColor(scheme)
                                .withValues(alpha: isLight ? 0.85 : 0.55),
                            borderRadius: BorderRadius.circular(MeowoRadius.sm),
                            border: MeowoSurface.hairlineBorder(context),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.article_outlined,
                                size: MeowoIconSize.xs,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  _detailPreviewLine(l10n),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: MeowoType.captionStyle(
                                    scheme.onSurface,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 2),
                              Icon(
                                Icons.chevron_right,
                                size: MeowoIconSize.xs,
                                color: scheme.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (memo.sourceRef != null && onOpenSourceRef != null) ...[
                        const SizedBox(height: 8),
                        SourceRefChip(
                          sourceRef: memo.sourceRef!,
                          onTap: onOpenSourceRef!,
                          compact: true,
                        ),
                      ],
                      if (memo.tags.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 5,
                          runSpacing: 4,
                          children: [
                            for (final tag in memo.tags)
                              InkWell(
                                borderRadius: BorderRadius.circular(100),
                                onTap: () => onTapTag(tag),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: scheme.surfaceContainerHighest
                                        .withValues(alpha: 0.72),
                                    borderRadius: BorderRadius.circular(100),
                                  ),
                                  child: Text(
                                    '#$tag',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w500,
                                      color: scheme.primary,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          MeowoReveal(
                            visible: selectionMode,
                            axis: Axis.horizontal,
                            slideOffset: const Offset(-0.15, 0),
                            alignment: AlignmentDirectional.centerStart,
                            child: Padding(
                              padding: const EdgeInsetsDirectional.only(end: 6),
                              child: MeowoIconSwap(
                                child: Icon(
                                  selected
                                      ? Icons.check_circle_rounded
                                      : Icons.radio_button_unchecked,
                                  key: ValueKey(selected),
                                  size: 18,
                                  color: selected
                                      ? scheme.primary
                                      : scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                          if (memo.pinned) ...[
                            Icon(
                              Icons.push_pin,
                              size: 12,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 4),
                          ],
                          Text(
                            timeLabel,
                            style: MeowoType.badgeStyle(
                              scheme.onSurfaceVariant,
                            ).copyWith(
                              fontWeight: FontWeight.w500,
                              fontFeatures: MeowoType.tabular,
                            ),
                          ),
                          const Spacer(),
                          AnimatedOpacity(
                            opacity: selectionMode ? 0.0 : 1.0,
                            duration: MeowoMotion.reduce(context)
                                ? Duration.zero
                                : (selectionMode
                                      ? MeowoMotion.exitFast
                                      : MeowoMotion.enterFast),
                            curve: selectionMode
                                ? MeowoMotion.exit
                                : MeowoMotion.standard,
                            child: IgnorePointer(
                              ignoring: selectionMode,
                              child: ExcludeFocus(
                                excluding: selectionMode,
                                child: ExcludeSemantics(
                                  excluding: selectionMode,
                                  child: MeowoAnchoredMenuButton<String>(
                                    tooltip: l10n.more,
                                    icon: Icon(
                                      Icons.more_horiz,
                                      size: MeowoIconSize.sm,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                    iconConstraints:
                                        MeowoControl.toolbarIconConstraints,
                                    onSelected: (v) {
                                      switch (v) {
                                        case 'detail':
                                          onTap();
                                        case 'pin':
                                          onTogglePin();
                                        case 'copy':
                                          onCopyMarkdown();
                                        case 'todo':
                                          onCreateTodo();
                                        case 'promote':
                                          onPromoteToNote();
                                        case 'delete':
                                          onDelete();
                                      }
                                    },
                                    itemBuilder: (context) => [
                                      memoActionMenuItem(
                                        value: 'detail',
                                        icon: Icons.edit_note_rounded,
                                        label: l10n.memoDetailTitle,
                                      ),
                                      if (!readOnly)
                                        memoActionMenuItem(
                                          value: 'pin',
                                          icon: memo.pinned
                                              ? Icons.push_pin_outlined
                                              : Icons.push_pin,
                                          label: memo.pinned
                                              ? l10n.memoUnpin
                                              : l10n.memoPin,
                                        ),
                                      memoActionMenuItem(
                                        value: 'copy',
                                        icon: Icons.copy_all_outlined,
                                        label: l10n.memoCopyMarkdown,
                                      ),
                                      if (!readOnly)
                                        ...memoManageMenuEntries(l10n),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
  }
}

class MemoImageThumbTile extends StatefulWidget {
  const MemoImageThumbTile({
    super.key,
    required this.documentId,
    required this.asset,
    required this.controller,
    this.size = 110,
    this.onRemove,
  });

  final String documentId;
  final MemoAssetRef asset;
  final MemoController controller;
  final double size;
  final VoidCallback? onRemove;

  @override
  State<MemoImageThumbTile> createState() => _MemoImageThumbTileState();
}

class _MemoImageThumbTileState extends State<MemoImageThumbTile> {
  MemoController get controller => widget.controller;
  String get documentId => widget.documentId;
  MemoAssetRef get asset => widget.asset;
  double get size => widget.size;
  VoidCallback? get onRemove => widget.onRemove;

  @override
  void initState() {
    super.initState();
    controller.thumbResetSignal.addListener(_onVisualReset);
    controller.ensureImageThumb(documentId, asset);
  }

  @override
  void didUpdateWidget(covariant MemoImageThumbTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.thumbResetSignal.removeListener(_onVisualReset);
      widget.controller.thumbResetSignal.addListener(_onVisualReset);
    }
    if (oldWidget.controller != widget.controller ||
        oldWidget.documentId != widget.documentId ||
        oldWidget.asset.assetId != widget.asset.assetId) {
      widget.controller.ensureImageThumb(widget.documentId, widget.asset);
    }
  }

  @override
  void dispose() {
    controller.thumbResetSignal.removeListener(_onVisualReset);
    super.dispose();
  }

  void _onVisualReset() {
    if (!mounted) return;
    controller.ensureImageThumb(documentId, asset);
  }

  Future<void> _openFullScreen(BuildContext context) async {
    try {
      final path = await controller.extractMemoAssetToTemp(documentId, asset);
      if (!context.mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            backgroundColor: Colors.black,
            appBar: AppBar(
              backgroundColor: Colors.black,
              foregroundColor: Colors.white,
              title: Text(asset.name),
            ),
            body: Center(
              child: InteractiveViewer(
                minScale: 0.5,
                maxScale: 5.0,
                child: Image.file(
                  File(path),
                  cacheWidth: 2048,
                  errorBuilder: (_, _, _) => const Icon(
                    Icons.broken_image_outlined,
                    color: Colors.white70,
                    size: 48,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    } catch (error) {
      if (!context.mounted) return;
      showPlainErrorSnackBar(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final notifier = controller.thumbNotifierFor(documentId, asset.assetId);
    final radius = BorderRadius.circular(MeowoRadius.sm);
    final assetName = asset.name.trim();
    final openLabel = assetName.isNotEmpty
        ? '${context.l10n.open} $assetName'
        : context.l10n.open;
    return Padding(
      padding: onRemove != null
          ? const EdgeInsets.only(top: 8, right: 8)
          : EdgeInsets.zero,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Semantics(
            button: true,
            label: openLabel,
            child: Tooltip(
              message: openLabel,
              child: GestureDetector(
                onTap: () => unawaited(_openFullScreen(context)),
                child: ClipRRect(
                  borderRadius: radius,
                  child: SizedBox(
                    width: size,
                    height: size,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(
                          color: MeowoSurface.blockColor(scheme),
                          child: ValueListenableBuilder<ui.Image?>(
                            valueListenable: notifier,
                            builder: (context, img, _) {
                              if (img == null) {
                                return Center(
                                  child: Icon(
                                    Icons.image_outlined,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                );
                              }
                              return RawImage(
                                image: img,
                                fit: BoxFit.cover,
                                filterQuality: FilterQuality.medium,
                              );
                            },
                          ),
                        ),
                        MeowoSurface.imageInnerOutline(
                          context,
                          borderRadius: radius,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (onRemove != null)
            Positioned(
              right: -8,
              top: -8,
              child: Tooltip(
                message: context.l10n.delete,
                child: Semantics(
                  button: true,
                  label: context.l10n.delete,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onRemove,
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: Align(
                        alignment: Alignment.topRight,
                        child: Container(
                          key: ValueKey('memo-image-remove-${asset.assetId}'),
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: scheme.inverseSurface,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: scheme.surface,
                              width: 1.5,
                            ),
                          ),
                          child: Icon(
                            Icons.close,
                            size: 14,
                            color: scheme.onInverseSurface,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
