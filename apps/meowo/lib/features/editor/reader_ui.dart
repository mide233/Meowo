import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/reading_preferences.dart';
import '../../l10n/l10n.dart';
import 'editor_bars.dart';
import 'editor_controller.dart';

/// Requests reader info (and therefore PDF page labels) once for a reading
/// book when no request is cached, loading or failed. Safe to call from a
/// mounted widget's post-frame callback; never writes or persists anything.
void maybeAutoLoadReaderInfo(EditorController controller) {
  if (controller.isDisposed) return;
  if (!controller.meta.isBook) return;
  if (controller.readerInfo != null ||
      controller.readerInfoLoading ||
      controller.readerInfoError != null) {
    return;
  }
  unawaited(controller.loadReaderInfo());
}

Future<bool> copyTextToClipboard(String text) async {
  try {
    await Clipboard.setData(ClipboardData(text: text));
    return true;
  } catch (_) {
    return false;
  }
}

void showReaderSnack(BuildContext context, String message) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 86),
        duration: const Duration(seconds: 2),
      ),
    );
}

class ReaderTopChrome extends StatelessWidget {
  const ReaderTopChrome({
    super.key,
    required this.controller,
    required this.actions,
    required this.onExitReadingMode,
    this.onSelectText,
    this.onToggleReaderLayout,
  });

  final EditorController controller;
  final EditorScreenActions actions;
  final VoidCallback onExitReadingMode;
  final VoidCallback? onSelectText;
  final VoidCallback? onToggleReaderLayout;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Material(
      key: const ValueKey('reader-top-bar'),
      color: scheme.surface.withValues(alpha: 0.94),
      elevation: 2,
      child: SafeArea(
        bottom: false,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Row(
            children: [
              IconButton(
                key: const ValueKey('reader-back'),
                tooltip: l10n.backToLibrary,
                onPressed: actions.onBack,
                icon: const Icon(Icons.arrow_back),
              ),
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        controller.meta.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    if (controller.readOnly)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Semantics(
                          label: l10n.readOnlyBanner,
                          child: Icon(Icons.lock_outline, size: 16, color: scheme.outline),
                        ),
                      ),
                  ],
                ),
              ),
              if (controller.saveStatus == SaveStatus.failed)
                IconButton(
                  key: const ValueKey('reader-save-failed'),
                  tooltip: l10n.saveFailedBody,
                  onPressed: controller.retrySave,
                  icon: Icon(Icons.error_outline, color: scheme.error),
                ),
              IconButton(
                key: const ValueKey('reader-search'),
                tooltip: l10n.readerSearch,
                onPressed: actions.onOpenSearch,
                icon: const Icon(Icons.search),
              ),
              IconButton(
                key: const ValueKey('reader-outline'),
                tooltip: l10n.readerOutline,
                onPressed: actions.onOpenOutline,
                icon: const Icon(Icons.toc),
              ),
              IconButton(
                key: const ValueKey('reader-bookmark'),
                tooltip: controller.isCurrentPageBookmarked
                    ? l10n.readerBookmarkRemove
                    : l10n.readerBookmarkAdd,
                onPressed: controller.readOnly ? null : actions.onToggleBookmark,
                icon: Icon(
                  controller.isCurrentPageBookmarked
                      ? Icons.bookmark
                      : Icons.bookmark_border,
                ),
              ),
              PopupMenuButton<String>(
                key: const ValueKey('reader-more'),
                tooltip: l10n.more,
                icon: const Icon(Icons.more_vert),
                onSelected: (value) {
                  switch (value) {
                    case 'pageText':
                      actions.onOpenPageText();
                    case 'overview':
                      actions.onOpenPagePicker();
                    case 'bookmarks':
                      actions.onOpenBookmarks();
                    case 'selectText':
                      if (onSelectText != null) {
                        onSelectText!();
                      } else {
                        controller.setTool(EditorTool.textSelect);
                      }
                    case 'hand':
                      controller.setTool(EditorTool.hand);
                    case 'toggleLayout':
                      onToggleReaderLayout?.call();
                    case 'annotate':
                      onExitReadingMode();
                  }
                },
                itemBuilder: (context) => [
                  PopupMenuItem(value: 'pageText', child: Text(l10n.readerPageText)),
                  PopupMenuItem(value: 'overview', child: Text(l10n.pageOverview)),
                  PopupMenuItem(value: 'bookmarks', child: Text(l10n.readerBookmarks)),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: 'selectText',
                    child: Text(l10n.readerSelectText),
                  ),
                  PopupMenuItem(value: 'hand', child: Text(l10n.readerHand)),
                  if (controller.meta.isBook)
                    PopupMenuItem(
                      key: const ValueKey('reader-layout-toggle'),
                      value: 'toggleLayout',
                      child: Text(
                        controller.readerLayout == ReaderLayout.scroll
                            ? l10n.readerLayoutPaged
                            : l10n.readerLayoutScroll,
                      ),
                    ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: 'annotate',
                    child: Text(controller.readOnly ? l10n.readerTools : l10n.readerAnnotate),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ReaderBottomChrome extends StatefulWidget {
  const ReaderBottomChrome({
    super.key,
    required this.controller,
    required this.onOpenPages,
    required this.onAnnotate,
    this.onPrevious,
    this.onNext,
  });

  final EditorController controller;
  final VoidCallback onOpenPages;
  final VoidCallback onAnnotate;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  State<ReaderBottomChrome> createState() => _ReaderBottomChromeState();
}

class _ReaderBottomChromeState extends State<ReaderBottomChrome> {
  bool _disposed = false;

  EditorController get controller => widget.controller;
  VoidCallback get onOpenPages => widget.onOpenPages;
  VoidCallback get onAnnotate => widget.onAnnotate;
  VoidCallback? get onPrevious => widget.onPrevious;
  VoidCallback? get onNext => widget.onNext;

  @override
  void initState() {
    super.initState();
    _scheduleReaderInfoLoad();
  }

  @override
  void didUpdateWidget(covariant ReaderBottomChrome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _scheduleReaderInfoLoad();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _scheduleReaderInfoLoad() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _disposed) return;
      maybeAutoLoadReaderInfo(widget.controller);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final total = controller.pages.length;
    final current = controller.pageIndex + 1;
    final pageToken = controller.pageLabelOrNumber(controller.pageIndex);
    final fraction = total <= 0 ? 0.0 : (current / total).clamp(0.0, 1.0);
    return Material(
      key: const ValueKey('reader-bottom-bar'),
      color: scheme.surface.withValues(alpha: 0.94),
      elevation: 3,
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 54),
          child: Row(
            children: [
              IconButton(
                key: const ValueKey('reader-prev'),
                tooltip: l10n.previousPage,
                onPressed: controller.previousSummary != null
                    ? (onPrevious ?? () => controller.turnPage(-1))
                    : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: Semantics(
                  button: true,
                  label: l10n.pageOverview,
                  child: InkWell(
                    key: const ValueKey('reader-page-button'),
                    onTap: onOpenPages,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            l10n.readingProgressFormat(pageToken, total),
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                          const SizedBox(height: 4),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: LinearProgressIndicator(
                              value: fraction,
                              minHeight: 3,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('reader-next'),
                tooltip: l10n.nextPage,
                onPressed: controller.nextSummary != null
                    ? (onNext ?? () => controller.turnPage(1))
                    : null,
                icon: const Icon(Icons.chevron_right),
              ),
              IconButton(
                key: const ValueKey('reader-annotate'),
                tooltip: controller.readOnly ? l10n.readerTools : l10n.readerAnnotate,
                onPressed: onAnnotate,
                icon: Icon(controller.readOnly ? Icons.build_outlined : Icons.edit_outlined),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> showExternalLinkDialog(BuildContext context, String url) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => _ExternalLinkDialog(url: url),
  );
}

class _ExternalLinkDialog extends StatefulWidget {
  const _ExternalLinkDialog({required this.url});

  final String url;

  @override
  State<_ExternalLinkDialog> createState() => _ExternalLinkDialogState();
}

class _ExternalLinkDialogState extends State<_ExternalLinkDialog> {
  bool _copied = false;

  Future<void> _copy() async {
    final ok = await copyTextToClipboard(widget.url);
    if (!mounted) return;
    setState(() => _copied = ok);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.externalLinkTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.externalLinkBody),
            const SizedBox(height: 12),
            SelectableText(
              widget.url,
              key: const ValueKey('external-link-url'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.close),
        ),
        FilledButton.icon(
          key: const ValueKey('external-link-copy'),
          onPressed: _copy,
          icon: const Icon(Icons.copy_outlined, size: 18),
          label: Text(_copied ? l10n.copied : l10n.copy),
        ),
      ],
    );
  }
}
