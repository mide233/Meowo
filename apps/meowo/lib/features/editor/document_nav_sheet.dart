import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../ui/error_feedback.dart';
import '../../ui/motion.dart';
import 'editor_controller.dart';
import 'editor_panels.dart';
import 'reader_sheets.dart';

enum DocumentNavTab { pages, outline }

/// Harmonious left-docked navigation inspector combining Pages (页面) and
/// Outline (目录). Matches the tonal surface language of [LayersPanel] and keeps
/// both tab trees mounted via [IndexedStack] so switching tabs preserves scroll
/// offset, search queries, and cached thumbnails without jarring reloads.
class DocumentNavPanel extends StatelessWidget {
  const DocumentNavPanel({
    super.key,
    required this.controller,
    required this.tab,
    required this.onTabChanged,
    required this.onClose,
    this.onSelectPage,
    this.docked = false,
  });

  final EditorController controller;
  final DocumentNavTab tab;
  final ValueChanged<DocumentNavTab> onTabChanged;
  final VoidCallback onClose;
  final ValueChanged<int>? onSelectPage;
  final bool docked;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final isBook = controller.meta.isBook;
    final effectiveTab = isBook ? tab : DocumentNavTab.pages;

    return Material(
      color: docked ? scheme.surface : scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      child: Column(
        key: ValueKey(
          effectiveTab == DocumentNavTab.outline
              ? 'outline-sheet'
              : 'page-picker-sheet',
        ),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
            child: Row(
              children: [
                if (isBook)
                  Expanded(
                    child: _NavSegmentBar(
                      selected: effectiveTab,
                      pagesLabel: l10n.pagePickerTitle,
                      outlineLabel: l10n.readerOutline,
                      onChanged: onTabChanged,
                    ),
                  )
                else
                  Expanded(
                    child: Row(
                      children: [
                        Icon(
                          Icons.grid_view_outlined,
                          size: 18,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            l10n.pagePickerTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (isBook && effectiveTab == DocumentNavTab.pages)
                  IconButton(
                    tooltip: l10n.bookSourceHint,
                    visualDensity: VisualDensity.compact,
                    onPressed: () =>
                        showMessageDialog(context, l10n.bookSourceHint),
                    icon: const Icon(Icons.info_outline, size: 18),
                  ),
                IconButton(
                  key: const ValueKey('page-picker-close'),
                  tooltip: l10n.close,
                  visualDensity: VisualDensity.compact,
                  onPressed: onClose,
                  icon: const Icon(Icons.close, size: 19),
                ),
              ],
            ),
          ),
          Divider(
            height: 1,
            color: scheme.outlineVariant.withValues(alpha: 0.55),
          ),
          Expanded(
            child: isBook
                ? IndexedStack(
                    index: effectiveTab == DocumentNavTab.pages ? 0 : 1,
                    children: [
                      PagePickerSheet(
                        key: const ValueKey('nav-body-pages'),
                        controller: controller,
                        embedded: true,
                        onSelectPage: docked ? onSelectPage : null,
                        keepOpenOnInsert: docked,
                      ),
                      OutlineSheet(
                        key: const ValueKey('nav-body-outline'),
                        controller: controller,
                        embedded: true,
                        keepOpenOnNavigate: docked,
                      ),
                    ],
                  )
                : PagePickerSheet(
                    key: const ValueKey('nav-body-pages'),
                    controller: controller,
                    embedded: true,
                    onSelectPage: docked ? onSelectPage : null,
                    keepOpenOnInsert: docked,
                  ),
          ),
        ],
      ),
    );
  }
}

/// Modal side-over presentation used on narrow phone screens where a persistent
/// docked sidebar would leave too little room for the document. Uses asymmetric
/// enter/exit durations and RTL-aware slide direction.
Future<int?> showDocumentNavigationSideSheet(
  BuildContext context, {
  required EditorController controller,
  DocumentNavTab initialTab = DocumentNavTab.pages,
}) {
  final reduced = MeowoMotion.reduce(context);
  final effectiveTab = controller.meta.isBook
      ? initialTab
      : DocumentNavTab.pages;
  return Navigator.of(context, rootNavigator: true).push<int>(
    PageRouteBuilder<int>(
      opaque: false,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black.withValues(alpha: 0.34),
      transitionDuration: reduced
          ? MeowoMotion.exitFast
          : MeowoMotion.enterMedium,
      reverseTransitionDuration: MeowoMotion.exitFast,
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return _ModalDocumentNavSheet(
          controller: controller,
          initialTab: effectiveTab,
        );
      },
      transitionsBuilder: (dialogContext, animation, secondaryAnimation, child) {
        if (reduced) {
          return FadeTransition(opacity: animation, child: child);
        }
        final isRtl = Directionality.of(dialogContext) == TextDirection.rtl;
        final curved = CurvedAnimation(
          parent: animation,
          curve: MeowoMotion.standard,
          reverseCurve: MeowoMotion.exit,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: Offset(isRtl ? 1.0 : -1.0, 0.0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        );
      },
    ),
  );
}

class _ModalDocumentNavSheet extends StatefulWidget {
  const _ModalDocumentNavSheet({
    required this.controller,
    required this.initialTab,
  });

  final EditorController controller;
  final DocumentNavTab initialTab;

  @override
  State<_ModalDocumentNavSheet> createState() => _ModalDocumentNavSheetState();
}

class _ModalDocumentNavSheetState extends State<_ModalDocumentNavSheet> {
  late DocumentNavTab _tab = widget.initialTab;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final media = MediaQuery.of(context);
    final screenWidth = media.size.width;
    final panelWidth = math.min(380.0, screenWidth * 0.90);

    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Material(
        color: scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        elevation: 6,
        shadowColor: scheme.shadow.withValues(alpha: 0.20),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadiusDirectional.horizontal(
            end: Radius.circular(24),
          ),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.65),
            width: 0.9,
          ),
        ),
        child: SizedBox(
          width: panelWidth,
          height: double.infinity,
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
              child: DocumentNavPanel(
                controller: widget.controller,
                tab: _tab,
                onTabChanged: (next) {
                  if (next != _tab) setState(() => _tab = next);
                },
                onClose: () => Navigator.of(context).pop(),
                docked: false,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavSegmentBar extends StatelessWidget {
  const _NavSegmentBar({
    required this.selected,
    required this.pagesLabel,
    required this.outlineLabel,
    required this.onChanged,
  });

  final DocumentNavTab selected;
  final String pagesLabel;
  final String outlineLabel;
  final ValueChanged<DocumentNavTab> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reduced = MeowoMotion.reduce(context);
    Widget buildLabel({
      required Key key,
      required DocumentNavTab tab,
      required IconData icon,
      required String label,
    }) {
      final active = selected == tab;
      return Expanded(
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: key,
            onTap: () => onChanged(tab),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 15,
                    color: active ? scheme.primary : scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                        color: active
                            ? scheme.onSurface
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      height: 36,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.5),
          width: 0.8,
        ),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: reduced ? Duration.zero : MeowoMotion.enterFast,
            curve: MeowoMotion.standard,
            alignment: selected == DocumentNavTab.pages
                ? AlignmentDirectional.centerStart
                : AlignmentDirectional.centerEnd,
            child: FractionallySizedBox(
              widthFactor: 0.5,
              heightFactor: 1.0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(9),
                  boxShadow: [
                    BoxShadow(
                      color: scheme.shadow.withValues(alpha: 0.08),
                      blurRadius: 5,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Row(
            children: [
              buildLabel(
                key: const ValueKey('nav-tab-pages'),
                tab: DocumentNavTab.pages,
                icon: Icons.grid_view_outlined,
                label: pagesLabel,
              ),
              buildLabel(
                key: const ValueKey('nav-tab-outline'),
                tab: DocumentNavTab.outline,
                icon: Icons.toc,
                label: outlineLabel,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
