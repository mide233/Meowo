part of 'library_screen.dart';

class _DocumentCard extends StatelessWidget {
  const _DocumentCard({
    super.key,
    required this.document,
    required this.coverCache,
    this.customCover,
    this.compactRow = false,
    this.heroSpotlight = false,
    required this.readingPosition,
    required this.readOnly,
    required this.selectionMode,
    required this.selected,
    this.snippet,
    this.folderName,
    this.onOpenFolder,
    this.onToggleFavorite,
    required this.onTap,
    required this.onLongPress,
    required this.onToggleSelection,
    required this.onMenu,
  });

  final DocumentSummary document;
  final DocumentCoverCache coverCache;
  final DocumentCoverTheme? customCover;
  final bool compactRow;
  final bool heroSpotlight;
  final ReadingPosition? readingPosition;
  final bool readOnly;
  final bool selectionMode;
  final bool selected;
  final DocumentSearchSnippet? snippet;
  final String? folderName;
  final VoidCallback? onOpenFolder;
  final VoidCallback? onToggleFavorite;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback onToggleSelection;
  final ValueChanged<String> onMenu;

  Widget _buildFavoriteButton(BuildContext context, {bool compact = false}) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final fav = document.favorite;
    return IconButton(
      key: ValueKey('doc-favorite-${document.id}'),
      tooltip: fav ? l10n.unfavorite : l10n.favorite,
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      constraints: compact
          ? MeowoControl.cardIconConstraints
          : MeowoControl.toolbarIconConstraints,
      onPressed: onToggleFavorite,
      icon: MeowoIconSwap(
        child: Icon(
          fav ? Icons.star : Icons.star_border,
          key: ValueKey(fav),
          size: compact ? MeowoIconSize.sm : MeowoIconSize.md,
          color: fav
              ? scheme.primary
              : scheme.onSurfaceVariant.withValues(alpha: 0.72),
        ),
      ),
    );
  }

  Widget _buildFolderChip(BuildContext context) {
    final name = folderName;
    if (name == null || name.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      key: ValueKey('doc-folder-chip-${document.id}'),
      borderRadius: BorderRadius.circular(MeowoRadius.xs),
      onTap: onOpenFolder,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
        decoration: BoxDecoration(
          color: scheme.secondaryContainer.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(MeowoRadius.xs),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.folder_outlined,
              size: 12,
              color: scheme.onSecondaryContainer,
            ),
            const SizedBox(width: 3),
            Flexible(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeowoType.badgeStyle(scheme.onSecondaryContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String? _distinctFormatBadge() {
    if (document.kind == DocumentKind.book) {
      final fmt = document.bookFormat?.toUpperCase();
      if (fmt == 'PDF' || fmt == 'EPUB') return fmt;
      return null;
    }
    return null;
  }

  Widget _buildMoreMenu(BuildContext context, bool deleted) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return MeowoAnchoredMenuButton<String>(
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      iconSize: MeowoIconSize.sm,
      iconConstraints: MeowoControl.cardIconConstraints,
      tooltip: l10n.more,
      icon: Icon(Icons.more_horiz, color: scheme.onSurfaceVariant),
      constraints: const BoxConstraints(minWidth: 176, maxWidth: 240),
      onSelected: onMenu,
      itemBuilder: (context) => deleted
          ? [
              if (!readOnly) ...[
                PopupMenuItem(value: 'restore', child: Text(l10n.restore)),
                PopupMenuItem(value: 'purge', child: Text(l10n.deleteForever)),
              ],
            ]
          : [
              PopupMenuItem(value: 'open', child: Text(l10n.open)),
              PopupMenuItem(value: 'export', child: Text(l10n.exportSnapshot)),
              if (!readOnly) ...[
                PopupMenuItem(value: 'rename', child: Text(l10n.rename)),
                PopupMenuItem(
                  value: 'favorite',
                  child: Text(document.favorite ? l10n.unfavorite : l10n.favorite),
                ),
                if (document.kind != DocumentKind.book)
                  PopupMenuItem(
                    key: ValueKey('doc-menu-cover-${document.id}'),
                    value: 'cover',
                    child: Text(l10n.coverStudioTitle),
                  ),
                PopupMenuItem(value: 'move', child: Text(l10n.moveToFolder)),
                const PopupMenuDivider(),
                PopupMenuItem(value: 'trash', child: Text(l10n.moveToTrash)),
              ],
            ],
    );
  }

  Widget _buildCoverPreview(
    BuildContext context, {
    required IconData fallbackIcon,
    required bool isMiniature,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final cover = customCover;
    if (cover != null && cover.isCustom) {
      final radius = BorderRadius.circular(isMiniature ? 6 : 8);
      return AspectRatio(
        aspectRatio: isMiniature ? 0.78 : 0.74,
        child: Container(
          key: ValueKey('cover-custom-${document.id}'),
          decoration: BoxDecoration(
            borderRadius: radius,
            boxShadow: scheme.brightness == Brightness.light
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.12),
                      blurRadius: isMiniature ? 5 : 9,
                      offset: Offset(0, isMiniature ? 1.5 : 3),
                    ),
                  ]
                : const [],
          ),
          child: VectorNotebookCover(
            theme: cover,
            title: document.title,
            compact: isMiniature,
          ),
        ),
      );
    }
    coverCache.ensureLoaded(document);
    return ValueListenableBuilder<ui.Image?>(
      valueListenable: coverCache.notifierFor(document.id),
      builder: (context, _, _) {
        final image = coverCache.peek(document);
        final isBook = document.kind == DocumentKind.book;
        final radius = BorderRadius.circular(isMiniature ? 6 : 8);
        final Widget coverWidget;
        final isLightCover = scheme.brightness == Brightness.light;
        final coverShadow = isLightCover
            ? [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: isMiniature ? 0.08 : 0.11,
                  ),
                  blurRadius: isMiniature ? 5 : 9,
                  offset: Offset(0, isMiniature ? 1.5 : 3),
                ),
              ]
            : const <BoxShadow>[];
        if (image != null) {
          coverWidget = Container(
            key: ValueKey('cover-loaded-${document.id}'),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: radius,
              boxShadow: coverShadow,
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                RawImage(
                  image: image,
                  fit: BoxFit.cover,
                  alignment: Alignment.topCenter,
                  filterQuality: FilterQuality.medium,
                ),
                if (isBook)
                  PositionedDirectional(
                    start: 0,
                    top: 0,
                    bottom: 0,
                    width: isMiniature ? 5 : 10,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: AlignmentDirectional.centerStart,
                            end: AlignmentDirectional.centerEnd,
                            colors: [
                              Colors.black.withValues(alpha: 0.14),
                              Colors.white.withValues(alpha: 0.12),
                              Colors.black.withValues(alpha: 0.04),
                              Colors.transparent,
                            ],
                            stops: const [0.0, 0.35, 0.65, 1.0],
                          ),
                        ),
                      ),
                    ),
                  ),
                // Pure neutral 1px inset outline (zero palette fringe on artwork).
                MeowoSurface.imageInnerOutline(context, borderRadius: radius),
              ],
            ),
          );
        } else {
          coverWidget = Container(
            key: ValueKey('cover-placeholder-${document.id}'),
            decoration: BoxDecoration(
              color: MeowoSurface.cardColor(scheme),
              borderRadius: radius,
              border: MeowoSurface.hairlineBorder(context),
              boxShadow: coverShadow,
            ),
            child: Center(
              child: Icon(
                fallbackIcon,
                size: isMiniature ? 22 : 30,
                color: scheme.primary.withValues(alpha: 0.72),
              ),
            ),
          );
        }
        final reduced = MeowoMotion.reduce(context);
        final Widget switched = AnimatedSwitcher(
          duration: reduced ? Duration.zero : MeowoMotion.enterFast,
          reverseDuration: reduced ? Duration.zero : MeowoMotion.exitFast,
          switchInCurve: MeowoMotion.standard,
          switchOutCurve: MeowoMotion.exit,
          child: coverWidget,
        );
        if (isMiniature || document.pageCount <= 1) {
          return switched;
        }
        // Subtle physical stacked-page edge depth for multi-page books & notes.
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              left: 5,
              top: 3,
              right: -4,
              bottom: -1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: MeowoSurface.blockColor(scheme),
                  borderRadius: radius,
                  border: Border.all(
                    color: scheme.outlineVariant.withValues(alpha: 0.7),
                    width: 0.6,
                  ),
                ),
              ),
            ),
            Positioned.fill(
              left: 2.5,
              top: 1.5,
              right: -2,
              bottom: -0.5,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: MeowoSurface.cardColor(scheme),
                  borderRadius: radius,
                  border: Border.all(
                    color: scheme.outlineVariant.withValues(alpha: 0.72),
                    width: 0.6,
                  ),
                ),
              ),
            ),
            Positioned.fill(child: switched),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final activeSnippet = snippet;
    final deleted = document.isDeleted;
    final isBook = document.kind == DocumentKind.book;
    final author = isBook ? (document.author?.trim() ?? '') : '';
    final pageCount = document.pageCount;
    final position = isBook ? readingPosition : null;
    final hasProgress = position != null && pageCount > 0;
    final currentPage = position != null && pageCount > 0
        ? (position.pageIndex + 1).clamp(1, pageCount).toInt()
        : 0;
    final progressLabel = hasProgress
        ? l10n.readingProgressFormat(currentPage, pageCount)
        : '';
    final kindLabel = switch (document.kind) {
      DocumentKind.book => l10n.kindBook,
      DocumentKind.infinite => l10n.kindInfinite,
      DocumentKind.outline => l10n.kindOutline,
      DocumentKind.paged => l10n.kindPaged,
    };
    final badgeLabel = _distinctFormatBadge();
    final icon = switch (document.kind) {
      DocumentKind.book => Icons.menu_book_outlined,
      DocumentKind.infinite => Icons.open_with,
      DocumentKind.outline => Icons.account_tree_outlined,
      DocumentKind.paged => Icons.description_outlined,
    };
    final updated = DateTime.fromMillisecondsSinceEpoch(document.updatedAt);
    final dateText =
        '${updated.year}-${updated.month.toString().padLeft(2, '0')}-${updated.day.toString().padLeft(2, '0')}';

    Widget buildMetaSection({
      Widget? trailingActions,
      double bodyEndInset = 0.0,
    }) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: EdgeInsetsDirectional.only(end: bodyEndInset),
            child: Text(
              document.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          if (author.isNotEmpty) ...[
            const SizedBox(height: 2),
            Padding(
              padding: EdgeInsetsDirectional.only(end: bodyEndInset),
              child: Text(
                author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeowoType.captionStyle(
                  scheme.onSurfaceVariant,
                  weight: FontWeight.w400,
                ),
              ),
            ),
          ],
          if (activeSnippet != null) ...[
            const SizedBox(height: 4),
            Padding(
              padding: EdgeInsetsDirectional.only(end: bodyEndInset),
              child: Semantics(
                container: true,
                label: l10n.searchMatchContext(activeSnippet.text),
                child: ExcludeSemantics(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: activeSnippet.before),
                        TextSpan(
                          text: activeSnippet.match,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            backgroundColor: scheme.tertiaryContainer,
                            color: scheme.onTertiaryContainer,
                          ),
                        ),
                        TextSpan(text: activeSnippet.after),
                      ],
                    ),
                    key: ValueKey('document-snippet-${document.id}'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.3,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 4),
          Padding(
            padding: EdgeInsetsDirectional.only(
              end: trailingActions == null ? bodyEndInset : 0.0,
            ),
            child: () {
              final largeText = MediaQuery.textScalerOf(context).scale(1.0) >= 1.35;
              final metaWrap = Wrap(
                spacing: 6,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '$kindLabel · ${pageCountText(l10n, document.pageCount)}',
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: MeowoType.captionStyle(
                      scheme.onSurfaceVariant,
                      weight: FontWeight.w400,
                    ),
                  ),
                  Text(
                    dateText,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: MeowoType.captionStyle(
                      scheme.onSurfaceVariant.withValues(alpha: 0.85),
                      weight: FontWeight.w400,
                      tabularFigures: true,
                    ),
                  ),
                  if (folderName != null && folderName!.isNotEmpty)
                    _buildFolderChip(context),
                ],
              );
              if (largeText && trailingActions != null) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: EdgeInsetsDirectional.only(end: bodyEndInset),
                      child: metaWrap,
                    ),
                    const SizedBox(height: 2),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: trailingActions,
                    ),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: metaWrap),
                  ?trailingActions,
                ],
              );
            }(),
          ),
          if (hasProgress) ...[
            const SizedBox(height: 6),
            Padding(
              padding: EdgeInsetsDirectional.only(end: bodyEndInset),
              child: Semantics(
                key: ValueKey('document-progress-${document.id}'),
                container: true,
                label: '${l10n.continueReading}: $progressLabel',
                child: ExcludeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        progressLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeowoType.captionStyle(
                          scheme.primary,
                          weight: FontWeight.w600,
                          tabularFigures: true,
                        ),
                      ),
                      const SizedBox(height: 3),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: currentPage / pageCount,
                          minHeight: 3.5,
                          backgroundColor: scheme.surfaceContainerHigh,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      );
    }

    if (heroSpotlight) {
      final percent = hasProgress
          ? ((currentPage / pageCount) * 100).round().clamp(1, 100)
          : null;
      final isLight = scheme.brightness == Brightness.light;
      return Container(
        key: const ValueKey('library-hero-spotlight'),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              scheme.primaryContainer.withValues(alpha: isLight ? 0.30 : 0.22),
              MeowoSurface.cardColor(scheme),
            ],
            stops: const [0.0, 0.52],
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: isLight
                ? Colors.black.withValues(alpha: 0.065)
                : Colors.white.withValues(alpha: 0.09),
            width: 0.85,
          ),
          boxShadow: MeowoSurface.elevatedShadows(context),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 18, 18),
              child: Row(
                children: [
                  SizedBox(
                    width: 112,
                    height: 150,
                    child: _buildCoverPreview(
                      context,
                      fallbackIcon: icon,
                      isMiniature: false,
                    ),
                  ),
                  const SizedBox(width: 24),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (badgeLabel != null)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.primary.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  badgeLabel,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.4,
                                    color: scheme.primary,
                                  ),
                                ),
                              ),
                            Text(
                              '$kindLabel · ${pageCountText(l10n, document.pageCount)} · $dateText',
                              style: TextStyle(
                                fontSize: 12,
                                color: scheme.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            if (folderName != null && folderName!.isNotEmpty)
                              _buildFolderChip(context),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          document.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                          ),
                        ),
                        if (author.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            author,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                        if (hasProgress) ...[
                          Row(
                            children: [
                              Text(
                                progressLabel,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.primary,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              const Spacer(),
                              if (percent != null)
                                Text(
                                  '$percent%',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: scheme.primary,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          TweenAnimationBuilder<double>(
                            tween: Tween<double>(
                              end: currentPage / pageCount,
                            ),
                            duration: MeowoMotion.reduce(context)
                                ? Duration.zero
                                : MeowoMotion.enterFast,
                            curve: MeowoMotion.standard,
                            builder: (context, val, _) => ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: val,
                                minHeight: 5,
                                backgroundColor:
                                    scheme.surfaceContainerHighest,
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                        ],
                        Row(
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: onTap,
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsetsDirectional.fromSTEB(
                                  14,
                                  10,
                                  16,
                                  10,
                                ),
                              ),
                              icon: Icon(
                                isBook
                                    ? Icons.auto_stories_outlined
                                    : Icons.edit_outlined,
                                size: 17,
                              ),
                              label: Text(
                                hasProgress ? l10n.continueReading : l10n.open,
                              ),
                            ),
                            const Spacer(),
                            if (onToggleFavorite != null)
                              _buildFavoriteButton(context),
                            if (!(deleted && readOnly))
                              _buildMoreMenu(context, deleted),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (compactRow) {
      return Card(
        color: selected ? scheme.secondaryContainer : null,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
            child: Row(
              children: [
                MeowoReveal(
                  visible: selectionMode,
                  axis: Axis.horizontal,
                  slideOffset: const Offset(-0.15, 0),
                  alignment: AlignmentDirectional.centerStart,
                  child: Checkbox(
                    value: selected,
                    semanticLabel: document.title,
                    onChanged: (_) => onToggleSelection(),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                SizedBox(
                  width: 54,
                  height: 70,
                  child: _buildCoverPreview(
                    context,
                    fallbackIcon: icon,
                    isMiniature: true,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: buildMetaSection()),
                if (!selectionMode && onToggleFavorite != null)
                  _buildFavoriteButton(context, compact: true)
                else if (document.favorite && !selectionMode)
                  Padding(
                    padding: const EdgeInsets.only(right: 2),
                    child: Icon(Icons.star, size: 17, color: scheme.primary),
                  ),
                if (!selectionMode && !(deleted && readOnly))
                  _buildMoreMenu(context, deleted),
              ],
            ),
          ),
        ),
      );
    }

    final Widget? footerActions = selectionMode
        ? null
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (onToggleFavorite != null)
                _buildFavoriteButton(context, compact: true)
              else if (document.favorite)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Icon(Icons.star, size: 15, color: scheme.primary),
                ),
              if (!(deleted && readOnly)) _buildMoreMenu(context, deleted),
            ],
          );

    final isLightCard = scheme.brightness == Brightness.light;
    return Card(
      color: selected
          ? scheme.primaryContainer.withValues(alpha: 0.35)
          : MeowoSurface.cardColor(scheme),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: selected
            ? BorderSide(color: scheme.primary, width: 1.8)
            : BorderSide(
                color: isLightCard
                    ? Colors.black.withValues(alpha: 0.07)
                    : Colors.white.withValues(alpha: 0.09),
                width: 0.85,
              ),
      ),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Concentric inset cover stage inside the white card shell so the
            // card boundary never dissolves into the page background and cover
            // thumbnails sit inside a crisp recessed gallery frame.
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: ColoredBox(
                          color: isLightCard
                              ? scheme.surfaceContainerHigh.withValues(
                                  alpha: 0.72,
                                )
                              : scheme.surfaceContainerHighest.withValues(
                                  alpha: 0.72,
                                ),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                            child: Center(
                              child: AspectRatio(
                                aspectRatio: 0.75,
                                child: _buildCoverPreview(
                                  context,
                                  fallbackIcon: icon,
                                  isMiniature: false,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (selectionMode)
                        Positioned(
                          left: 4,
                          top: 4,
                          child: Checkbox(
                            value: selected,
                            semanticLabel: document.title,
                            onChanged: (_) => onToggleSelection(),
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                      if (!selectionMode && badgeLabel != null)
                        PositionedDirectional(
                          start: 7,
                          top: 7,
                          child: ExcludeSemantics(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: MeowoSurface.cardColor(
                                  scheme,
                                ).withValues(alpha: 0.94),
                                borderRadius: BorderRadius.circular(7),
                              ),
                              child: Text(
                                badgeLabel,
                                style: MeowoType.badgeStyle(
                                  scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 10),
              child: buildMetaSection(
                trailingActions: footerActions,
                bodyEndInset: 8.0,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

