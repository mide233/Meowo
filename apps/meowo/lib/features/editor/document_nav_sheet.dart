import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../ui/error_feedback.dart';
import '../../ui/motion.dart';
import 'editor_controller.dart';
import 'editor_panels.dart';
import 'reader_sheets.dart';

enum DocumentNavTab { pages, outline }

/// Opens the unified left-docked navigation side sheet combining Pages (页面)
/// and Outline (目录) for books, or Pages directly for notes.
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
      return _DocumentNavSideSheet(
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

class _DocumentNavSideSheet extends StatefulWidget {
  const _DocumentNavSideSheet({
    required this.controller,
    required this.initialTab,
  });

  final EditorController controller;
  final DocumentNavTab initialTab;

  @override
  State<_DocumentNavSideSheet> createState() => _DocumentNavSideSheetState();
}

class _DocumentNavSideSheetState extends State<_DocumentNavSideSheet> {
  late DocumentNavTab _tab = widget.initialTab;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final media = MediaQuery.of(context);
    final screenWidth = media.size.width;
    final panelWidth = screenWidth >= 600
        ? math.min(420.0, math.max(340.0, screenWidth * 0.42))
        : math.min(380.0, screenWidth * 0.90);
    final isBook = widget.controller.meta.isBook;
    final reduced = MeowoMotion.reduce(context);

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
              child: Column(
                key: ValueKey(
                  _tab == DocumentNavTab.outline
                      ? 'outline-sheet'
                      : 'page-picker-sheet',
                ),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
                    child: Row(
                      children: [
                        if (isBook)
                          Expanded(
                            child: _NavSegmentBar(
                              selected: _tab,
                              pagesLabel: l10n.pagePickerTitle,
                              outlineLabel: l10n.readerOutline,
                              onChanged: (next) {
                                if (next == _tab) return;
                                setState(() => _tab = next);
                              },
                            ),
                          )
                        else
                          Expanded(
                            child: Row(
                              children: [
                                Icon(
                                  Icons.grid_view_outlined,
                                  size: 20,
                                  color: scheme.primary,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    l10n.pagePickerTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (isBook && _tab == DocumentNavTab.pages)
                          IconButton(
                            tooltip: l10n.bookSourceHint,
                            visualDensity: VisualDensity.compact,
                            onPressed: () =>
                                showMessageDialog(context, l10n.bookSourceHint),
                            icon: const Icon(Icons.info_outline, size: 20),
                          ),
                        IconButton(
                          key: const ValueKey('page-picker-close'),
                          tooltip: l10n.close,
                          visualDensity: VisualDensity.compact,
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close, size: 20),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: reduced
                          ? Duration.zero
                          : MeowoMotion.enterFast,
                      reverseDuration: reduced
                          ? Duration.zero
                          : MeowoMotion.exitFast,
                      switchInCurve: MeowoMotion.standard,
                      switchOutCurve: MeowoMotion.exit,
                      transitionBuilder: (child, anim) =>
                          FadeTransition(opacity: anim, child: child),
                      child: _tab == DocumentNavTab.outline && isBook
                          ? OutlineSheet(
                              key: const ValueKey('nav-body-outline'),
                              controller: widget.controller,
                              embedded: true,
                            )
                          : PagePickerSheet(
                              key: const ValueKey('nav-body-pages'),
                              controller: widget.controller,
                              embedded: true,
                            ),
                    ),
                  ),
                ],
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
    Widget buildItem({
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
            child: AnimatedContainer(
              duration: reduced ? Duration.zero : MeowoMotion.enterFast,
              curve: MeowoMotion.standard,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
              decoration: BoxDecoration(
                color: active ? scheme.surfaceContainerLowest : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                boxShadow: active
                    ? [
                        BoxShadow(
                          color: scheme.shadow.withValues(alpha: 0.08),
                          blurRadius: 6,
                          offset: const Offset(0, 1),
                        ),
                      ]
                    : const [],
              ),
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
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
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
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.55),
          width: 0.8,
        ),
      ),
      child: Row(
        children: [
          buildItem(
            key: const ValueKey('nav-tab-pages'),
            tab: DocumentNavTab.pages,
            icon: Icons.grid_view_outlined,
            label: pagesLabel,
          ),
          const SizedBox(width: 2),
          buildItem(
            key: const ValueKey('nav-tab-outline'),
            tab: DocumentNavTab.outline,
            icon: Icons.toc,
            label: outlineLabel,
          ),
        ],
      ),
    );
  }
}
