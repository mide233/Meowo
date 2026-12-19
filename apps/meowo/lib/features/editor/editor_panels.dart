import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../data/export_models.dart';
import '../../l10n/count_text.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../ui/error_feedback.dart';
import '../../ui/input_dialog.dart';
import 'editor_controller.dart';

class LayersPanel extends StatelessWidget {
  const LayersPanel({super.key, required this.controller, this.onClose});

  final EditorController controller;
  final VoidCallback? onClose;

  Future<void> _rename(BuildContext context, PageLayer layer) async {
    final l10n = context.l10n;
    final result = await showTextInputDialog(
      context,
      title: l10n.layerRename,
      initialValue: layer.name,
      labelText: l10n.layerNameHint,
      hintText: l10n.layerDefault(layer.index + 1),
      maxLength: 60,
    );
    if (result != null) controller.renameLayer(layer.id, result);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final page = controller.page;
    final layers = page?.layers ?? const <PageLayer>[];
    final ordered = layers.reversed.toList();
    return Material(
      color: scheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
            child: Row(
              children: [
                Icon(Icons.layers_outlined, size: 20, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(l10n.layers, style: Theme.of(context).textTheme.titleMedium),
                ),
                IconButton(
                  key: const ValueKey('layer-add'),
                  tooltip: l10n.layerAdd,
                  onPressed: controller.readOnly ? null : controller.addLayer,
                  icon: const Icon(Icons.add),
                ),
                if (onClose != null)
                  IconButton(tooltip: l10n.close, onPressed: onClose, icon: const Icon(Icons.close)),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 6),
              itemCount: ordered.length,
              itemBuilder: (context, index) {
                final layer = ordered[index];
                final active = layer.id == controller.activeLayerId;
                final displayName = layer.name.isEmpty
                    ? l10n.layerDefault(layer.index + 1)
                    : layer.name;
                return Container(
                  margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: active ? scheme.secondaryContainer.withValues(alpha: 0.65) : null,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: layer.visible ? l10n.layerHide : l10n.layerShow,
                            onPressed: controller.readOnly
                                ? null
                                : () => controller.setLayerVisibility(layer.id, !layer.visible),
                            icon: Icon(
                              layer.visible ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                              size: 19,
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: layer.locked ? l10n.layerUnlock : l10n.layerLock,
                            onPressed: controller.readOnly
                                ? null
                                : () => controller.setLayerLocked(layer.id, !layer.locked),
                            icon: Icon(
                              layer.locked ? Icons.lock_outline : Icons.lock_open_outlined,
                              size: 18,
                            ),
                          ),
                          Expanded(
                            child: Semantics(
                              button: true,
                              selected: active,
                              label: displayName,
                              child: InkWell(
                                onTap: () => controller.selectLayer(layer.id),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 8),
                                  child: ExcludeSemantics(
                                    child: Text(
                                      displayName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                                        color: layer.visible ? null : scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (!controller.readOnly)
                            PopupMenuButton<String>(
                              tooltip: l10n.more,
                              padding: EdgeInsets.zero,
                              onSelected: (value) {
                                switch (value) {
                                  case 'rename':
                                    _rename(context, layer);
                                  case 'up':
                                    controller.moveLayer(layer.id, 1);
                                  case 'down':
                                    controller.moveLayer(layer.id, -1);
                                  case 'delete':
                                    controller.deleteLayer(layer.id);
                                }
                              },
                              itemBuilder: (context) => [
                                PopupMenuItem(value: 'rename', child: Text(l10n.layerRename)),
                                PopupMenuItem(value: 'up', child: Text(l10n.layerMoveUp)),
                                PopupMenuItem(value: 'down', child: Text(l10n.layerMoveDown)),
                                const PopupMenuDivider(),
                                PopupMenuItem(value: 'delete', child: Text(l10n.layerDelete)),
                              ],
                            ),
                        ],
                      ),
                      if (active)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                          child: _LayerOpacitySlider(controller: controller, layer: layer),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              l10n.layerOpacity,
              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

class _LayerOpacitySlider extends StatefulWidget {
  const _LayerOpacitySlider({required this.controller, required this.layer});
  final EditorController controller;
  final PageLayer layer;

  @override
  State<_LayerOpacitySlider> createState() => _LayerOpacitySliderState();
}

class _LayerOpacitySliderState extends State<_LayerOpacitySlider> {
  late double _value = widget.layer.opacity;
  bool _dragging = false;

  @override
  void didUpdateWidget(covariant _LayerOpacitySlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_dragging && oldWidget.layer.opacity != widget.layer.opacity) {
      _value = widget.layer.opacity;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Row(
      children: [
        const Icon(Icons.opacity, size: 15),
        Expanded(
          child: Semantics(
            label: l10n.layerOpacity,
            child: Slider(
              value: _value.clamp(0.0, 1.0),
              min: 0.05,
              max: 1,
              semanticFormatterCallback: (value) => '${(value * 100).round()}%',
              onChanged: widget.controller.readOnly
                  ? null
                  : (value) => setState(() {
                      _dragging = true;
                      _value = value;
                    }),
              onChangeEnd: (value) {
                setState(() {
                  _dragging = false;
                  _value = value;
                });
                widget.controller.setLayerOpacity(widget.layer.id, value);
              },
            ),
          ),
        ),
        SizedBox(
          width: 48,
          child: Text(
            '${(_value * 100).round()}%',
            textAlign: TextAlign.right,
            maxLines: 1,
            style: const TextStyle(fontSize: 11),
          ),
        ),
      ],
    );
  }
}

class PagePickerSheet extends StatelessWidget {
  const PagePickerSheet({super.key, required this.controller});

  final EditorController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final pages = controller.pages;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.78,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 12, 10),
              child: Row(
                children: [
                  Text(l10n.pagePickerTitle, style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(width: 10),
                  Text(
                    pageCountText(l10n, pages.length),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontSize: 12,
                    ),
                  ),
                  const Spacer(),
                  if (controller.meta.isBook)
                    IconButton(
                      tooltip: l10n.bookSourceHint,
                      onPressed: () => showMessageDialog(context, l10n.bookSourceHint),
                      icon: const Icon(Icons.info_outline),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final columns = width < 420
                      ? 2
                      : width < 700
                      ? 3
                      : 4;
                  return GridView.builder(
                    padding: const EdgeInsets.all(14),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisSpacing: 12,
                      crossAxisSpacing: 12,
                      childAspectRatio: 0.68,
                    ),
                    itemCount: pages.length,
                    itemBuilder: (context, index) {
                      final summary = pages[index];
                      return _PageTile(
                        controller: controller,
                        summary: summary,
                        selected: index == controller.pageIndex,
                        onTap: () => Navigator.pop(context, index),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PageTile extends StatefulWidget {
  const _PageTile({
    required this.controller,
    required this.summary,
    required this.selected,
    required this.onTap,
  });

  final EditorController controller;
  final PageSummary summary;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_PageTile> createState() => _PageTileState();
}

class _PageTileState extends State<_PageTile> {
  late Future<Uint8List?> _future = widget.controller.thumbnailFor(widget.summary);

  @override
  void didUpdateWidget(covariant _PageTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.summary.id != widget.summary.id ||
        oldWidget.summary.hasBody != widget.summary.hasBody) {
      _future = widget.controller.thumbnailFor(widget.summary);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final summary = widget.summary;
    final label = summary.isNotePage && widget.controller.meta.isBook
        ? l10n.notePageLabel
        : (widget.controller.meta.isBook ? l10n.sourcePageLabel : null);
    return Semantics(
      button: true,
      selected: widget.selected,
      label: l10n.pageIndicator(summary.index + 1, widget.controller.pages.length),
      child: Material(
        color: scheme.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: widget.selected ? scheme.primary : scheme.outlineVariant,
            width: widget.selected ? 2 : 1,
          ),
        ),
        child: InkWell(
          onTap: widget.onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Container(
                  color: scheme.surfaceContainerLowest,
                  padding: const EdgeInsets.all(8),
                  child: FutureBuilder<Uint8List?>(
                    future: _future,
                    builder: (context, snapshot) {
                      if (snapshot.hasData && snapshot.data != null) {
                        return Center(
                          child: Image.memory(
                            snapshot.data!,
                            fit: BoxFit.contain,
                            filterQuality: FilterQuality.medium,
                            gaplessPlayback: true,
                          ),
                        );
                      }
                      return Center(
                        child: Icon(
                          summary.hasBody ? Icons.notes : Icons.description_outlined,
                          color: scheme.outline,
                          size: 30,
                        ),
                      );
                    },
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
                child: Row(
                  children: [
                    ExcludeSemantics(
                      child: Text(
                        '${summary.index + 1}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (label != null) ...[
                      const SizedBox(width: 6),
                      Expanded(
                        child: ExcludeSemantics(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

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

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _error = null;
      _loading = true;
    });
    try {
      final assets = widget.controller.repository.listAssets(widget.controller.documentId);
      if (!mounted) return;
      setState(() {
        _assets = assets;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error;
      });
    }
  }

  Future<void> _add() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onAdd();
      await _reload();
    } catch (error) {
      if (mounted) {
        setState(() => _error = error);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(AssetInfo asset) async {
    setState(() => _error = null);
    try {
      await widget.controller.openAsset(asset.id, asset.name, mime: asset.mime);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error);
    }
  }

  Future<void> _delete(AssetInfo asset) async {
    if (widget.controller.readOnly || asset.referenced) return;
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.delete),
        content: Text(asset.name),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(l10n.cancel)),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _error = null);
    try {
      widget.controller.repository.deleteAsset(widget.controller.documentId, asset.id);
      await _reload();
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error);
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
              onPressed: _loading ? null : _reload,
              icon: const Icon(Icons.refresh, size: 18),
              label: Text(l10n.retry),
            ),
          ],
        ),
      ),
    );
    Widget content;
    if (assets == null) {
      content = _error != null && !_loading
          ? errorState
          : const Center(child: CircularProgressIndicator());
    } else if (assets.isEmpty) {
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
          return ListTile(
            leading: Icon(icon, color: scheme.primary),
            title: Text(asset.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
            onTap: () => _open(asset),
            trailing: widget.controller.readOnly
                ? null
                : IconButton(
                    tooltip: asset.referenced ? l10n.attachmentDeleteBlocked : l10n.delete,
                    onPressed: asset.referenced ? null : () => _delete(asset),
                    icon: const Icon(Icons.delete_outline),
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
                    onPressed: _busy || widget.controller.readOnly ? null : _add,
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
                      onPressed: _loading ? null : _reload,
                      child: Text(l10n.retry),
                    ),
                  ],
                ),
              ),
            Expanded(child: content),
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
