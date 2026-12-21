import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../ui/error_feedback.dart';
import '../../ui/motion.dart';
import 'editor_controller.dart';
import 'editor_panels.dart';
import 'reader_sheets.dart';

enum DocumentNavTab { pages, outline }

/// Reusable unified navigation panel combining Pages (页面) and Outline (目录).
///
/// Used both as a non-blocking docked left sidebar coexisting alongside the live
/// document on tablet/desktop viewports (`docked: true`) and inside the left
/// slide-over modal sheet on narrow phones (`docked: false`).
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
    final reduced = MeowoMotion.reduce(context);

    return Material(
      color: scheme.surfaceContainerLowest,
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
            padding: const EdgeInsets.fromLTRB(12, 10, 6, 8),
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
                          size: 19,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            l10n.pagePickerTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium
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
                    icon: const Icon(Icons.info_outline, size: 19),
                  ),
                IconButton(
                  key: const ValueKey('page-picker-close'),
                  tooltip: l10n.close,
                  visualDensity: VisualDensity.compact,
                  onPressed: onClose,
                  icon: const Icon(Icons.close, size: 20),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: AnimatedSwitcher(
              duration: reduced ? Duration.zero : MeowoMotion.enterFast,
              reverseDuration: reduced ? Duration.zero : MeowoMotion.exitFast,
              switchInCurve: MeowoMotion.standard,
              switchOutCurve: MeowoMotion.exit,
              transitionBuilder: (child, anim) {
                if (reduced) {
                  return FadeTransition(opacity: anim, child: child);
                }
                final isOutline =
                    child.key == const ValueKey('nav-body-outline');
                final beginDx = isOutline ? 0.06 : -0.06;
                return FadeTransition(
                  opacity: anim,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: Offset(beginDx, 0),
                      end: Offset.zero,
                    ).animate(anim),
                    child: child,
                  ),
                );
              },
              child: effectiveTab == DocumentNavTab.outline && isBook
                  ? OutlineSheet(
                      key: const ValueKey('nav-body-outline'),
                      controller: controller,
                      embedded: true,
                      keepOpenOnNavigate: docked,
                    )
                  : PagePickerSheet(
                      key: const ValueKey('nav-body-pages'),
                      controller: controller,
                      embedded: true,
                      onSelectPage: docked ? onSelectPage : null,
                      keepOpenOnInsert: docked,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Modal left slide-over presentation used on narrow phone screens where a
/// persistent docked sidebar would leave too little space for the document.
Future<int?> showDocumentNavigationSideSheet(
  BuildContext context, {
  required EditorController controller,
  DocumentNavTab initialTab = DocumentNavTab.pages,
}) {
  final reduced = MeowoMotion.reduce(context);
  final effectiveTab = controller.meta.isBook
      ? initialTab
      : DocumentNavTab.pages;
  return showGeneralDialog<int>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: 0.34),
    transitionDuration: reduced ? Duration.zero : MeowoMotion.enterMedium,
    pageBuilder: (dialogContext, animation, secondaryAnimation) {
      return _ModalDocumentNavSheet(
        controller: controller,
        initialTab: effectiveTab,
      );
    },
    transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
      if (reduced) {
        return FadeTransition(opacity: animation, child: child);
      }
      final curved = CurvedAnimation(
        parent: animation,
        curve: MeowoMotion.standard,
        reverseCurve: MeowoMotion.exit,
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(-1.0, 0.0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      );
    },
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
        elevation: 8,
        shadowColor: scheme.shadow.withValues(alpha: 0.22),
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
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: key,
            onTap: () => onChanged(tab),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 16,
                    color: active ? scheme.primary : scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: AnimatedDefaultTextStyle(
                      duration: reduced ? Duration.zero : MeowoMotion.enterFast,
                      curve: MeowoMotion.standard,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                        color: active
                            ? scheme.onSurface
                            : scheme.onSurfaceVariant,
                      ),
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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
      height: 38,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.55),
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
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: [
                    BoxShadow(
                      color: scheme.shadow.withValues(alpha: 0.08),
                      blurRadius: 6,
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
