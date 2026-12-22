part of 'editor_panels.dart';

class AttachmentsSheet extends StatefulWidget {
  const AttachmentsSheet({super.key, required this.controller, required this.onAdd});

  final EditorController controller;
  final Future<void> Function() onAdd;

  @override
  State<AttachmentsSheet> createState() => _AttachmentsSheetState();
}

class _AttachmentsSheetState extends State<AttachmentsSheet> {
  List<AssetInfo>? _assets;
  Object? _error;
  bool _busy = false;
  bool _loading = true;
  int _reloadGeneration = 0;
  final Set<String> _openingIds = {};

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _reloadGeneration++;
    super.dispose();
  }

  bool _isControllerCurrent(EditorController controller, String documentId) {
    return mounted &&
        !controller.isDisposed &&
        identical(controller, widget.controller) &&
        controller.documentId == documentId;
  }

  bool _isCurrent(
    int generation,
    EditorController controller,
    String documentId,
  ) {
    return generation == _reloadGeneration &&
        _isControllerCurrent(controller, documentId);
  }

  MeowoException _saveFailedError() => MeowoException(
    'save_failed',
    'Unable to save the current document.',
  );

  Future<void> _reload() async {
    final controller = widget.controller;
    final documentId = controller.documentId;
    final generation = ++_reloadGeneration;
    if (!mounted || controller.isDisposed) return;
    setState(() {
      _error = null;
      _loading = true;
    });
    if (!controller.readOnly) {
      bool saved;
      try {
        saved = await controller.flush();
      } catch (error) {
        if (!_isCurrent(generation, controller, documentId)) return;
        setState(() {
          _loading = false;
          _error = error;
        });
        return;
      }
      if (!_isCurrent(generation, controller, documentId)) return;
      if (!saved) {
        setState(() {
          _loading = false;
          _error = _saveFailedError();
        });
        return;
      }
    }
    if (!_isCurrent(generation, controller, documentId)) return;
    try {
      final rawAssets = await controller.repository.listAssetsAsync(documentId);
      if (!_isCurrent(generation, controller, documentId)) return;
      final audioAssetIds = audioNoteAssetIdsForDocument(
        controller.repository,
        documentId,
      );
      final assets = audioAssetIds.isEmpty
          ? rawAssets
          : [
              for (final a in rawAssets)
                if (!audioAssetIds.contains(a.id)) a,
            ];
      setState(() {
        _assets = assets;
        _loading = false;
      });
    } catch (error) {
      if (!_isCurrent(generation, controller, documentId)) return;
      setState(() {
        _loading = false;
        _error = error;
      });
    }
  }

  Future<void> _add() async {
    final controller = widget.controller;
    if (_busy || controller.readOnly || controller.isDisposed || !mounted) {
      return;
    }
    final documentId = controller.documentId;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onAdd();
      if (!_isControllerCurrent(controller, documentId)) return;
      await _reload();
    } catch (error) {
      if (!_isControllerCurrent(controller, documentId)) return;
      setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(AssetInfo asset) async {
    final controller = widget.controller;
    if (_busy || _openingIds.contains(asset.id) || controller.isDisposed) {
      return;
    }
    final documentId = controller.documentId;
    setState(() {
      _openingIds.add(asset.id);
      _error = null;
    });
    try {
      await controller.openAsset(asset.id, asset.name, mime: asset.mime);
    } catch (error) {
      if (!_isControllerCurrent(controller, documentId)) return;
      setState(() => _error = error);
    } finally {
      if (mounted) {
        setState(() => _openingIds.remove(asset.id));
      }
    }
  }

  Future<void> _delete(AssetInfo asset) async {
    final controller = widget.controller;
    if (controller.readOnly ||
        asset.referenced ||
        _busy ||
        _openingIds.contains(asset.id) ||
        controller.isDisposed) {
      return;
    }
    final documentId = controller.documentId;
    final assetId = asset.id;
    final assetName = asset.name;
    final l10n = context.l10n;
    final confirmed = await showMeowoDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.delete),
        content: Text(assetName),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (!_isControllerCurrent(controller, documentId) ||
        controller.readOnly) {
      return;
    }
    AssetInfo? currentAsset;
    final currentAssets = _assets;
    if (currentAssets != null) {
      for (final candidate in currentAssets) {
        if (candidate.id == assetId) {
          currentAsset = candidate;
          break;
        }
      }
    }
    if (currentAsset == null ||
        currentAsset.referenced ||
        _busy ||
        _openingIds.contains(assetId)) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final saved = await controller.flush();
      if (!_isControllerCurrent(controller, documentId)) return;
      if (!saved) {
        setState(() => _error = _saveFailedError());
        return;
      }
      await controller.repository.deleteAssetAsync(documentId, assetId);
      if (!_isControllerCurrent(controller, documentId)) return;
      setState(() {
        final assets = _assets;
        if (assets != null) {
          _assets = [
            for (final candidate in assets)
              if (candidate.id != assetId) candidate,
          ];
        }
      });
      if (!_isControllerCurrent(controller, documentId)) return;
      await _reload();
    } catch (error) {
      if (!_isControllerCurrent(controller, documentId)) return;
      setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final assets = _assets;
    final errorText = _error == null ? null : describeError(l10n, _error!);
    final errorState = Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 40, color: scheme.error),
            const SizedBox(height: 10),
            Text(errorText ?? l10n.errorGeneric, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _loading || _busy || widget.controller.isDisposed
                  ? null
                  : _reload,
              icon: const Icon(Icons.refresh, size: 18),
              label: Text(l10n.retry),
            ),
          ],
        ),
      ),
    );
    final String contentStateKey;
    Widget content;
    if (assets == null) {
      if (_error != null && !_loading) {
        contentStateKey = 'error';
        content = errorState;
      } else {
        contentStateKey = 'loading';
        content = const Center(child: CircularProgressIndicator());
      }
    } else if (assets.isEmpty) {
      contentStateKey = 'empty';
      content = Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.attach_file, size: 52, color: scheme.outline),
              const SizedBox(height: 12),
              Text(l10n.attachmentsEmpty, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 6),
              Text(
                l10n.attachmentsEmptyBody,
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    } else {
      contentStateKey = 'list';
      content = ListView.separated(
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: assets.length,
        separatorBuilder: (_, _) => const Divider(height: 1, indent: 68),
        itemBuilder: (context, index) {
          final asset = assets[index];
          final icon = _iconFor(asset.mime, asset.name);
          final refPage = asset.references
              .map((ref) => ref.pageIndex)
              .whereType<int>()
              .map((page) => page + 1)
              .toSet()
              .join(', ');
          final subtitle = [
            formatBytes(asset.size),
            asset.referenced
                ? (refPage.isEmpty
                    ? l10n.attachmentReferenced
                    : '${l10n.attachmentReferenced} · ${l10n.attachmentRefPage(refPage)}')
                : l10n.attachmentUnreferenced,
          ].join(' · ');
          final opening = _openingIds.contains(asset.id);
          final disposed = widget.controller.isDisposed;
          final rowDisabled = _busy || opening || disposed;
          final deleteDisabled =
              widget.controller.readOnly ||
              asset.referenced ||
              _busy ||
              opening ||
              disposed;
          return ListTile(
            key: ValueKey('attachment-${asset.id}'),
            leading: Icon(icon, color: scheme.primary),
            title: Text(asset.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: rowDisabled ? null : () => _open(asset),
            trailing: widget.controller.readOnly
                ? null
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (opening)
                        const Padding(
                          padding: EdgeInsets.only(right: 4),
                          child: SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      IconButton(
                        key: ValueKey('attachment-delete-${asset.id}'),
                        tooltip: asset.referenced
                            ? l10n.attachmentDeleteBlocked
                            : l10n.delete,
                        onPressed: deleteDisabled ? null : () => _delete(asset),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
          );
        },
      );
    }
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.68,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 12, 8),
              child: Row(
                children: [
                  Icon(Icons.attach_file, color: scheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(l10n.attachments, style: Theme.of(context).textTheme.titleLarge),
                  ),
                  FilledButton.icon(
                    key: const ValueKey('attachment-add'),
                    onPressed:
                        _busy ||
                            widget.controller.readOnly ||
                            widget.controller.isDisposed
                        ? null
                        : _add,
                    icon: const Icon(Icons.add, size: 18),
                    label: Text(l10n.attachmentAdd),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            if (errorText != null && assets != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(errorText, style: TextStyle(color: scheme.error)),
                    ),
                    TextButton(
                      onPressed: _loading || _busy || widget.controller.isDisposed
                          ? null
                          : _reload,
                      child: Text(l10n.retry),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: MeowoFadeThrough(
                duration: MeowoMotion.enterFast,
                child: KeyedSubtree(
                  key: ValueKey(contentStateKey),
                  child: content,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  IconData _iconFor(String mime, String name) {
    final lower = name.toLowerCase();
    if (mime.startsWith('image/')) return Icons.image_outlined;
    if (mime == 'application/pdf' || lower.endsWith('.pdf')) return Icons.picture_as_pdf_outlined;
    if (mime.startsWith('text/')) return Icons.description_outlined;
    if (lower.endsWith('.zip')) return Icons.folder_zip_outlined;
    return Icons.insert_drive_file_outlined;
  }
}
