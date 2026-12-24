import 'package:flutter/material.dart';

import 'outline_controller.dart';

class OutlineInspector extends StatelessWidget {
  const OutlineInspector({
    super.key,
    required this.controller,
    required this.zh,
    required this.onJumpToBlock,
    required this.onOpenBacklinkPage,
    required this.onExportMarkdown,
    required this.onExportTree,
    required this.onImportTree,
    this.onCloseMobile,
  });

  final OutlineController controller;
  final bool zh;
  final ValueChanged<int> onJumpToBlock;
  final void Function(String docId, String? outlinePageId) onOpenBacklinkPage;
  final VoidCallback onExportMarkdown;
  final VoidCallback onExportTree;
  final VoidCallback onImportTree;
  final VoidCallback? onCloseMobile;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tab = controller.inspectorTab;

    return Material(
      color: scheme.surfaceContainerLow,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 6, 6),
            child: Row(
              children: [
                Expanded(
                  child: SegmentedButton<int>(
                    showSelectedIcon: false,
                    style: SegmentedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      textStyle: const TextStyle(fontSize: 12),
                    ),
                    segments: [
                      ButtonSegment(value: 0, label: Text(zh ? '目录' : 'TOC')),
                      ButtonSegment(value: 1, label: Text(zh ? '反链' : 'Links')),
                      ButtonSegment(value: 2, label: Text(zh ? '信息' : 'Info')),
                    ],
                    selected: {tab},
                    onSelectionChanged: (s) => controller.setInspectorTab(s.first),
                  ),
                ),
                if (onCloseMobile != null)
                  IconButton(
                    iconSize: 18,
                    icon: const Icon(Icons.close_rounded),
                    onPressed: onCloseMobile,
                  ),
              ],
            ),
          ),
          Expanded(
            child: switch (tab) {
              0 => _buildToc(context),
              1 => _buildBacklinks(context),
              _ => _buildInfo(context),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildToc(BuildContext context) {
    final headings = controller.headings;
    final scheme = Theme.of(context).colorScheme;
    if (headings.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            zh ? '添加标题（# / ## / ###）后自动生成目录' : 'Add headings to build an outline.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      itemCount: headings.length,
      itemBuilder: (context, i) {
        final h = headings[i];
        return InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => onJumpToBlock(h.blockIndex),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              ((h.level - 1) * 12.0).clamp(0.0, 36.0) + 8,
              6,
              8,
              6,
            ),
            child: Text(
              h.text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: h.level == 1 ? 13.5 : 12.5,
                fontWeight: h.level <= 2 ? FontWeight.w600 : FontWeight.w400,
                color: scheme.onSurface,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildBacklinks(BuildContext context) {
    final bl = controller.backlinks;
    final scheme = Theme.of(context).colorScheme;
    if (bl.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            zh ? '暂无引用本页的双向链接' : 'No backlinks to this page yet.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      children: [
        for (final doc in bl.mentioningDocuments)
          ListTile(
            dense: true,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            leading: Icon(
              doc.outlinePageId != null
                  ? Icons.article_outlined
                  : Icons.description_outlined,
              size: 16,
              color: scheme.primary,
            ),
            title: Text(
              doc.outlinePageTitle?.isNotEmpty == true
                  ? doc.outlinePageTitle!
                  : doc.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13),
            ),
            subtitle: doc.outlinePageTitle?.isNotEmpty == true
                ? Text(
                    doc.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                  )
                : null,
            onTap: () => onOpenBacklinkPage(doc.id, doc.outlinePageId),
          ),
        for (final memo in bl.memos)
          ListTile(
            dense: true,
            leading: const Icon(Icons.sticky_note_2_outlined, size: 16),
            title: Text(
              memo.basicMarkdown.trim().isEmpty
                  ? (zh ? '便签' : 'Memo')
                  : memo.basicMarkdown.trim(),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5),
            ),
          ),
      ],
    );
  }

  Widget _buildInfo(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final page = controller.activePage;
    final words = controller.wordCount;
    final subCount = page == null ? 0 : controller.childPagesOf(page.id).length;
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        _StatRow(label: zh ? '字数' : 'Words', value: '$words'),
        _StatRow(label: zh ? '块数量' : 'Blocks', value: '${controller.blocks.length}'),
        _StatRow(label: zh ? '子页面' : 'Sub-pages', value: '$subCount'),
        _StatRow(
          label: zh ? '总页面数' : 'Total pages',
          value: '${controller.activePages.length}',
        ),
        const Divider(height: 24),
        Text(
          zh ? '导入与导出' : 'Import & Export',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.file_download_outlined, size: 17),
          label: Text(zh ? '导出为 Markdown' : 'Export Markdown'),
          onPressed: onExportMarkdown,
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.folder_copy_outlined, size: 17),
          label: Text(zh ? '导出整棵 Markdown 目录' : 'Export Markdown Folder'),
          onPressed: onExportTree,
        ),
        if (!controller.readOnly) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.drive_folder_upload_outlined, size: 17),
            label: Text(zh ? '导入 Markdown 目录' : 'Import Markdown Folder'),
            onPressed: onImportTree,
          ),
        ],
      ],
    );
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
          ),
          const Spacer(),
          Text(
            value,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: scheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}
