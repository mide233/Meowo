import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import 'outline_controller.dart';

class OutlinePageHeader extends StatefulWidget {
  const OutlinePageHeader({
    super.key,
    required this.controller,
    required this.onPickIcon,
    required this.onPickCover,
    required this.onOpenTemplatePicker,
    this.titleFocusNode,
  });

  final OutlineController controller;
  final VoidCallback onPickIcon;
  final VoidCallback onPickCover;
  final VoidCallback onOpenTemplatePicker;
  final FocusNode? titleFocusNode;

  @override
  State<OutlinePageHeader> createState() => _OutlinePageHeaderState();
}

class _OutlinePageHeaderState extends State<OutlinePageHeader> {
  late final TextEditingController _titleCtrl;
  int _lastVersion = -1;
  String? _lastPageId;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.controller.title);
    _lastPageId = widget.controller.activePage?.id;
    _lastVersion = widget.controller.bufferVersion;
  }

  @override
  void didUpdateWidget(covariant OutlinePageHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTitle();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    super.dispose();
  }

  void _syncTitle() {
    final pageId = widget.controller.activePage?.id;
    final ver = widget.controller.bufferVersion;
    final pageChanged = pageId != _lastPageId;
    if (pageChanged || ver != _lastVersion) {
      _lastPageId = pageId;
      _lastVersion = ver;
      final composing =
          _titleCtrl.value.composing.isValid &&
          !_titleCtrl.value.composing.isCollapsed;
      if ((pageChanged || !composing) &&
          _titleCtrl.text != widget.controller.title) {
        _titleCtrl.value = TextEditingValue(
          text: widget.controller.title,
          selection: TextSelection.collapsed(
            offset: widget.controller.title.length,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final page = ctrl.activePage;
    if (page == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final cover = page.cover;
    final readOnly = ctrl.readOnly || ctrl.readMode;
    final isEmptyPage = ctrl.isEmptyPage;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!cover.isEmpty) _buildCoverBanner(context, cover),
        Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!readOnly &&
                  (page.icon.isEmpty || cover.isEmpty || isEmptyPage))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      if (page.icon.isEmpty)
                        _QuickMetaBtn(
                          icon: Icons.sentiment_satisfied_alt_outlined,
                          label: l10n.outlineAddIcon,
                          onTap: widget.onPickIcon,
                        ),
                      if (cover.isEmpty)
                        _QuickMetaBtn(
                          icon: Icons.image_outlined,
                          label: l10n.outlineAddCover,
                          onTap: widget.onPickCover,
                        ),
                      if (isEmptyPage)
                        _QuickMetaBtn(
                          icon: Icons.dashboard_customize_outlined,
                          label: l10n.outlineApplyTemplate,
                          onTap: widget.onOpenTemplatePicker,
                        ),
                    ],
                  ),
                ),
              if (page.icon.isNotEmpty)
                GestureDetector(
                  onTap: readOnly ? null : widget.onPickIcon,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(page.icon, style: const TextStyle(fontSize: 40)),
                  ),
                ),
              if (readOnly)
                Text(
                  ctrl.title.isEmpty ? l10n.untitled : ctrl.title,
                  style: TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                    color: scheme.onSurface,
                  ),
                )
              else
                TextField(
                  controller: _titleCtrl,
                  focusNode: widget.titleFocusNode,
                  maxLines: null,
                  textInputAction: TextInputAction.next,
                  inputFormatters: [
                    FilteringTextInputFormatter.deny(RegExp(r'[\r\n]')),
                  ],
                  style: TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                    color: scheme.onSurface,
                  ),
                  decoration: MeowoSurface.borderlessInputDecoration(
                    hintText: l10n.outlineUntitledPage,
                    hintStyle: TextStyle(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.42),
                    ),
                    contentPadding: EdgeInsets.zero,
                  ),
                  onChanged: ctrl.updateTitle,
                  onSubmitted: (_) => ctrl.focusFirstBlock(),
                ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (page.pinned)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.push_pin_rounded,
                          size: MeowoIconSize.xs - 2,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          l10n.outlinePinnedBadge,
                          style: MeowoType.captionStyle(scheme.primary),
                        ),
                      ],
                    ),
                  ValueListenableBuilder<int>(
                    valueListenable: ctrl.wordCountNotifier,
                    builder: (context, _, _) {
                      final w = ctrl.wordCount;
                      final m = (w / 260).ceil().clamp(1, 999);
                      return Text(
                        l10n.outlineWordReadStats(w, m),
                        style: MeowoType.captionStyle(
                          scheme.onSurfaceVariant,
                          tabularFigures: true,
                        ),
                      );
                    },
                  ),
                  if (page.isTemplate)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.tertiaryContainer,
                        borderRadius: BorderRadius.circular(MeowoRadius.xs),
                      ),
                      child: Text(
                        l10n.outlineTemplateBadge,
                        style: MeowoType.badgeStyle(scheme.onTertiaryContainer),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Divider(height: 1, color: MeowoSurface.dividerColor(scheme)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCoverBanner(BuildContext context, OutlineCover cover) {
    final scheme = Theme.of(context).colorScheme;
    final ctrl = widget.controller;
    final l10n = context.l10n;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheW = (MediaQuery.sizeOf(context).width * dpr)
        .round()
        .clamp(400, 1600);
    Widget bg;
    if (cover.type == OutlineCoverType.gradient) {
      final colors = OutlineCover.gradientColorsFor(cover.value) ??
          const [Color(0xFF1D4ED8), Color(0xFF06B6D4)];
      bg = DecoratedBox(
        decoration: BoxDecoration(gradient: LinearGradient(colors: colors)),
      );
    } else if (cover.type == OutlineCoverType.color) {
      bg = ColoredBox(color: colorFromHex(cover.value));
    } else {
      final local = ctrl.cachedBlobFilePath(cover.value);
      if (local != null) {
        bg = Image(
          image: ResizeImage.resizeIfNeeded(
            cacheW,
            null,
            FileImage(File(local)),
          ),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              final owned = ctrl.isOwnedBlobFile(cover.value);
              ctrl.evictCachedBlob(cover.value, markFailed: owned);
              if (!owned) {
                unawaited(
                  ctrl.resolveBlobFilePath(
                    cover.value,
                    forceRetry: true,
                  ),
                );
              }
            });
            return ColoredBox(color: MeowoSurface.insetColor(scheme));
          },
        );
      } else if (ctrl.isBlobFileFailed(cover.value)) {
        bg = ColoredBox(color: MeowoSurface.insetColor(scheme));
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          ctrl.resolveBlobFilePath(cover.value);
        });
        bg = ColoredBox(color: MeowoSurface.insetColor(scheme));
      }
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(MeowoRadius.sm),
      child: SizedBox(
        height: 148,
        child: Stack(
          fit: StackFit.expand,
          children: [
            bg,
            if (!ctrl.readOnly && !ctrl.readMode)
              PositionedDirectional(
                end: 10,
                bottom: 10,
                child: FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    backgroundColor: Colors.black.withValues(alpha: 0.52),
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.edit_outlined, size: MeowoIconSize.xs),
                  label: Text(
                    l10n.outlineChangeCover,
                    style: const TextStyle(fontSize: MeowoType.caption),
                  ),
                  onPressed: widget.onPickCover,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _QuickMetaBtn extends StatelessWidget {
  const _QuickMetaBtn({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(MeowoRadius.xs),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: MeowoIconSize.xs, color: scheme.onSurfaceVariant),
            const SizedBox(width: 4),
            Text(
              label,
              style: MeowoType.captionStyle(scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class OutlineSubPagesStrip extends StatelessWidget {
  const OutlineSubPagesStrip({
    super.key,
    required this.childrenPages,
    required this.readOnly,
    required this.onOpenPage,
    required this.onAddSubPage,
  });

  final List<OutlinePageSummary> childrenPages;
  final bool readOnly;
  final ValueChanged<String> onOpenPage;
  final VoidCallback onAddSubPage;

  @override
  Widget build(BuildContext context) {
    if (childrenPages.isEmpty && readOnly) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(top: 28, bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Divider(height: 1, color: MeowoSurface.dividerColor(scheme)),
          const SizedBox(height: 12),
          Row(
            children: [
              Text(
                l10n.outlineSubPages,
                style: MeowoType.labelStyle(
                  scheme.onSurfaceVariant,
                  weight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              if (!readOnly)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.add_rounded, size: MeowoIconSize.xs),
                  label: Text(l10n.outlineNewSubPage),
                  onPressed: onAddSubPage,
                ),
            ],
          ),
          if (childrenPages.isNotEmpty) ...[
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (context, constraints) {
                final cardWidth = constraints.maxWidth >= 480
                    ? ((constraints.maxWidth - 10) / 2).clamp(200.0, 320.0)
                    : constraints.maxWidth;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final c in childrenPages)
                      InkWell(
                        borderRadius: BorderRadius.circular(MeowoRadius.sm),
                        onTap: () => onOpenPage(c.id),
                        child: Container(
                          width: cardWidth,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: MeowoSurface.cardColor(scheme),
                            borderRadius: BorderRadius.circular(MeowoRadius.sm),
                            border: MeowoSurface.hairlineBorder(context),
                          ),
                          child: Row(
                            children: [
                              Text(
                                c.icon.isEmpty ? '📄' : c.icon,
                                style: const TextStyle(fontSize: 18),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      c.title.isEmpty ? l10n.untitled : c.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: MeowoType.bodyStyle(
                                        scheme.onSurface,
                                        weight: FontWeight.w600,
                                      ),
                                    ),
                                    if (c.excerpt.isNotEmpty)
                                      Text(
                                        c.excerpt,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: MeowoType.captionStyle(
                                          scheme.onSurfaceVariant,
                                        ),
                                      ),
                                  ],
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
          ],
        ],
      ),
    );
  }
}
