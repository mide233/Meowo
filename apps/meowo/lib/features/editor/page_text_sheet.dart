part of 'reader_sheets.dart';

// Page text
// ---------------------------------------------------------------------------

class PageTextSheet extends StatefulWidget {
  const PageTextSheet({super.key, required this.controller});

  final EditorController controller;

  @override
  State<PageTextSheet> createState() => _PageTextSheetState();
}

class _PageTextSheetState extends State<PageTextSheet> {
  bool _copied = false;
  bool _copyFailed = false;

  EditorController get controller => widget.controller;

  Future<void> _copyAll() async {
    final text = controller.page?.textContent ?? '';
    if (text.isEmpty) return;
    final ok = await copyTextToClipboard(text);
    if (!mounted) return;
    setState(() {
      _copied = ok;
      _copyFailed = !ok;
    });
    if (ok) {
      showReaderSnack(context, context.l10n.copied);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: SizedBox(
        key: const ValueKey('page-text-sheet'),
        height: _sheetHeight(context, fraction: 0.82),
        child: Column(
          children: [
            _sheetHeader(
              context,
              icon: Icons.notes,
              title: l10n.readerPageText,
            ),
            const Divider(height: 1),
            Expanded(
              child: ListenableBuilder(
                listenable: controller,
                builder: (context, _) {
                  final text = controller.page?.textContent ?? '';
                  if (text.trim().isEmpty) {
                    return _centeredState(
                      icon: Icons.notes,
                      iconColor: scheme.outline,
                      title: l10n.pageTextEmpty,
                      body: l10n.pageTextEmptyBody,
                    );
                  }
                  return SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: SelectableText(
                      text,
                      key: const ValueKey('page-text-content'),
                    ),
                  );
                },
              ),
            ),
            ListenableBuilder(
              listenable: controller,
              builder: (context, _) {
                final text = controller.page?.textContent ?? '';
                if (text.trim().isEmpty) return const SizedBox.shrink();
                return SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_copyFailed)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              l10n.copyFailed,
                              key: const ValueKey('page-text-copy-error'),
                              textAlign: TextAlign.center,
                              style: TextStyle(color: scheme.error, fontSize: 12),
                            ),
                          ),
                        FilledButton.icon(
                          key: const ValueKey('page-text-copy'),
                          onPressed: _copyAll,
                          icon: MeowoIconSwap(
                            child: Icon(
                              _copied ? Icons.check : Icons.copy_all_outlined,
                              key: ValueKey(_copied),
                              size: 18,
                            ),
                          ),
                          label: Text(_copied ? l10n.copied : l10n.copyAll),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
