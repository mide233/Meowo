import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../ui/surfaces.dart';
import 'outline_controller.dart';

class OutlinePageHeader extends StatefulWidget {
  const OutlinePageHeader({
    super.key,
    required this.controller,
    required this.zh,
    required this.onPickIcon,
    required this.onPickCover,
    required this.onOpenTemplatePicker,
  });

  final OutlineController controller;
  final bool zh;
  final VoidCallback onPickIcon;
  final VoidCallback onPickCover;
  final VoidCallback onOpenTemplatePicker;

  @override
  State<OutlinePageHeader> createState() => _OutlinePageHeaderState();
}

class _OutlinePageHeaderState extends State<OutlinePageHeader> {
  late final TextEditingController _titleCtrl =
      TextEditingController(text: widget.controller.title);
  int _lastVersion = -1;
  String? _lastPageId;

  @override
  void dispose() {
    _titleCtrl.dispose();
    super.dispose();
  }

  void _syncTitle() {
    final pageId = widget.controller.activePage?.id;
    final ver = widget.controller.bufferVersion;
    if (pageId != _lastPageId || ver != _lastVersion) {
      _lastPageId = pageId;
      _lastVersion = ver;
      if (_titleCtrl.text != widget.controller.title) {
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
    _syncTitle();
    final ctrl = widget.controller;
    final page = ctrl.activePage;
    if (page == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final cover = page.cover;
    final readOnly = ctrl.readOnly || ctrl.readMode;
    final words = ctrl.wordCount;
    final mins = (words / 260).ceil().clamp(1, 999);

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
                  (page.icon.isEmpty || cover.isEmpty))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      if (page.icon.isEmpty)
                        _QuickMetaBtn(
                          icon: Icons.sentiment_satisfied_alt_outlined,
                          label: widget.zh ? '添加图标' : 'Add icon',
                          onTap: widget.onPickIcon,
                        ),
                      if (cover.isEmpty)
                        _QuickMetaBtn(
                          icon: Icons.image_outlined,
                          label: widget.zh ? '添加封面' : 'Add cover',
                          onTap: widget.onPickCover,
                        ),
                      if (ctrl.blocks.length <= 1 &&
                          ctrl.blocks.first.text.isEmpty)
                        _QuickMetaBtn(
                          icon: Icons.dashboard_customize_outlined,
                          label: widget.zh ? '套用模板' : 'Template',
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
                  ctrl.title.isEmpty
                      ? (widget.zh ? '无标题' : 'Untitled')
                      : ctrl.title,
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
                  maxLines: null,
                  textInputAction: TextInputAction.next,
                  style: TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w700,
                    height: 1.2,
                    color: scheme.onSurface,
                  ),
                  decoration: MeowoSurface.borderlessInputDecoration(
                    hintText: widget.zh ? '无标题页面' : 'Untitled',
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
                          size: 13,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          widget.zh ? '已置顶' : 'Pinned',
                          style: TextStyle(fontSize: 12, color: scheme.primary),
                        ),
                      ],
                    ),
                  Text(
                    widget.zh ? '$words 字 · 约 $mins 分钟' : '$words words · $mins min read',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  if (page.isTemplate)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.tertiaryContainer,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        widget.zh ? '模板' : 'Template',
                        style: TextStyle(
                          fontSize: 11,
                          color: scheme.onTertiaryContainer,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Divider(color: scheme.outlineVariant.withValues(alpha: 0.4)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCoverBanner(BuildContext context, OutlineCover cover) {
    final scheme = Theme.of(context).colorScheme;
    final ctrl = widget.controller;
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
          image: FileImage(File(local)),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => ColoredBox(color: scheme.surfaceContainerHighest),
        );
      } else {
        ctrl.resolveBlobFilePath(cover.value);
        bg = ColoredBox(color: scheme.surfaceContainerHighest);
      }
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        height: 148,
        child: Stack(
          fit: StackFit.expand,
          children: [
            bg,
            if (!ctrl.readOnly && !ctrl.readMode)
              Positioned(
                right: 10,
                bottom: 10,
                child: FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    backgroundColor: Colors.black.withValues(alpha: 0.52),
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.edit_outlined, size: 15),
                  label: Text(
                    widget.zh ? '更换封面' : 'Change cover',
                    style: const TextStyle(fontSize: 12),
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
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: scheme.onSurfaceVariant),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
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
    required this.zh,
    required this.readOnly,
    required this.onOpenPage,
    required this.onAddSubPage,
  });

  final List<OutlinePageSummary> childrenPages;
  final bool zh;
  final bool readOnly;
  final ValueChanged<String> onOpenPage;
  final VoidCallback onAddSubPage;

  @override
  Widget build(BuildContext context) {
    if (childrenPages.isEmpty && readOnly) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 28, bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Divider(color: scheme.outlineVariant.withValues(alpha: 0.4)),
          const SizedBox(height: 12),
          Row(
            children: [
              Text(
                zh ? '子页面' : 'Sub-pages',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              if (!readOnly)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.add_rounded, size: 16),
                  label: Text(zh ? '新建子页面' : 'New sub-page'),
                  onPressed: onAddSubPage,
                ),
            ],
          ),
          if (childrenPages.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final c in childrenPages)
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => onOpenPage(c.id),
                    child: Container(
                      width: 220,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: scheme.outlineVariant.withValues(alpha: 0.55),
                        ),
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
                                  c.title.isEmpty
                                      ? (zh ? '无标题' : 'Untitled')
                                      : c.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: scheme.onSurface,
                                  ),
                                ),
                                if (c.excerpt.isNotEmpty)
                                  Text(
                                    c.excerpt,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: scheme.onSurfaceVariant,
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
            ),
          ],
        ],
      ),
    );
  }
}
