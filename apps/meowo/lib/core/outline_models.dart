import 'dart:convert';
import 'dart:ui' show Color;

import 'models.dart';

/// Optional page cover stored in `outline_pages.cover_json`.
enum OutlineCoverType {
  none,
  color,
  gradient,
  blob;

  static OutlineCoverType parse(String? raw) => switch (raw) {
    'color' => OutlineCoverType.color,
    'gradient' => OutlineCoverType.gradient,
    'blob' => OutlineCoverType.blob,
    _ => OutlineCoverType.none,
  };
}

class OutlineCover {
  const OutlineCover({
    this.type = OutlineCoverType.none,
    this.value = '',
    this.focalY = 0.5,
  });

  static const OutlineCover none = OutlineCover();

  final OutlineCoverType type;
  final String value;
  final double focalY;

  bool get isEmpty => type == OutlineCoverType.none || value.trim().isEmpty;

  String? toJsonString() {
    if (isEmpty) return null;
    return jsonEncode({
      'type': type.name,
      'value': value,
      'focalY': focalY.clamp(0.0, 1.0),
    });
  }

  static OutlineCover fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return OutlineCover.none;
    try {
      final map = asMap(jsonDecode(raw));
      final type = OutlineCoverType.parse(readNullableString(map['type']));
      final value = readString(map['value']);
      if (type == OutlineCoverType.none || value.isEmpty) {
        return OutlineCover.none;
      }
      return OutlineCover(
        type: type,
        value: value,
        focalY: readDouble(map['focalY'], 0.5).clamp(0.0, 1.0),
      );
    } catch (_) {
      return OutlineCover.none;
    }
  }

  /// Curated Outline-inspired solid & gradient presets.
  static const List<({String id, List<Color> colors})> gradientPresets = [
    (id: 'ocean', colors: [Color(0xFF1D4ED8), Color(0xFF06B6D4)]),
    (id: 'sunrise', colors: [Color(0xFFF97316), Color(0xFFF43F5E)]),
    (id: 'forest', colors: [Color(0xFF0F766E), Color(0xFF22C55E)]),
    (id: 'twilight', colors: [Color(0xFF4338CA), Color(0xFFA855F7)]),
    (id: 'sand', colors: [Color(0xFFD6B98C), Color(0xFF9E7B56)]),
    (id: 'slate', colors: [Color(0xFF334155), Color(0xFF64748B)]),
  ];

  static const List<String> colorPresets = [
    '#2563EB',
    '#0F766E',
    '#D97706',
    '#DC2626',
    '#7C3AED',
    '#475569',
    '#E8DCCB',
    '#DCE7DC',
  ];

  static List<Color>? gradientColorsFor(String id) {
    for (final preset in gradientPresets) {
      if (preset.id == id) return preset.colors;
    }
    return null;
  }
}

/// Summary metadata for a page in an Outline Wiki Notebook tree.
class OutlinePageSummary {
  const OutlinePageSummary({
    required this.id,
    required this.documentId,
    this.parentId,
    required this.sortKey,
    required this.title,
    this.icon = '',
    this.coverJson,
    this.pinned = false,
    this.isTemplate = false,
    this.archivedAt,
    this.trashedAt,
    required this.createdAt,
    required this.updatedAt,
    this.wordCount = 0,
    this.excerpt = '',
  });

  final String id;
  final String documentId;
  final String? parentId;
  final String sortKey;
  final String title;
  final String icon;
  final String? coverJson;
  final bool pinned;
  final bool isTemplate;
  final int? archivedAt;
  final int? trashedAt;
  final int createdAt;
  final int updatedAt;
  final int wordCount;
  final String excerpt;

  bool get isArchived => archivedAt != null;
  bool get isTrashed => trashedAt != null;
  bool get isActive => !isArchived && !isTrashed && !isTemplate;

  OutlineCover get cover => OutlineCover.fromJsonString(coverJson);

  OutlinePageSummary copyWith({
    Object? parentId = _outlineUnset,
    String? sortKey,
    String? title,
    String? icon,
    Object? coverJson = _outlineUnset,
    bool? pinned,
    bool? isTemplate,
    Object? archivedAt = _outlineUnset,
    Object? trashedAt = _outlineUnset,
    int? updatedAt,
    int? wordCount,
    String? excerpt,
  }) => OutlinePageSummary(
    id: id,
    documentId: documentId,
    parentId: identical(parentId, _outlineUnset)
        ? this.parentId
        : parentId as String?,
    sortKey: sortKey ?? this.sortKey,
    title: title ?? this.title,
    icon: icon ?? this.icon,
    coverJson: identical(coverJson, _outlineUnset)
        ? this.coverJson
        : coverJson as String?,
    pinned: pinned ?? this.pinned,
    isTemplate: isTemplate ?? this.isTemplate,
    archivedAt: identical(archivedAt, _outlineUnset)
        ? this.archivedAt
        : archivedAt as int?,
    trashedAt: identical(trashedAt, _outlineUnset)
        ? this.trashedAt
        : trashedAt as int?,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    wordCount: wordCount ?? this.wordCount,
    excerpt: excerpt ?? this.excerpt,
  );

  factory OutlinePageSummary.fromJson(Map<String, dynamic> json) =>
      OutlinePageSummary(
        id: readString(json['id']),
        documentId: readString(json['documentId']),
        parentId: readNullableString(json['parentId']),
        sortKey: readString(json['sortKey'], 'V'),
        title: readString(json['title']),
        icon: readString(json['icon']),
        coverJson: readNullableString(json['coverJson']),
        pinned: readBool(json['pinned']),
        isTemplate: readBool(json['isTemplate']),
        archivedAt: readNullableInt(json['archivedAt']),
        trashedAt: readNullableInt(json['trashedAt']),
        createdAt: readInt(json['createdAt']),
        updatedAt: readInt(json['updatedAt']),
        wordCount: readInt(json['wordCount']),
        excerpt: readString(json['excerpt']),
      );
}

const Object _outlineUnset = Object();

class OutlinePageBlobRef {
  const OutlinePageBlobRef({
    required this.sha256,
    required this.kind,
    required this.mime,
    required this.size,
  });

  final String sha256;
  final String kind;
  final String mime;
  final int size;

  factory OutlinePageBlobRef.fromJson(Map<String, dynamic> json) =>
      OutlinePageBlobRef(
        sha256: readString(json['sha256']),
        kind: readString(json['kind'], 'attachment'),
        mime: readString(json['mime'], 'application/octet-stream'),
        size: readInt(json['size']),
      );
}

class OutlinePage {
  const OutlinePage({
    required this.summary,
    required this.contentMarkdown,
    this.blobs = const [],
  });

  final OutlinePageSummary summary;
  final String contentMarkdown;
  final List<OutlinePageBlobRef> blobs;

  String get id => summary.id;
  String get documentId => summary.documentId;
  String? get parentId => summary.parentId;
  String get title => summary.title;
  String get icon => summary.icon;
  OutlineCover get cover => summary.cover;
  bool get pinned => summary.pinned;
  bool get isTemplate => summary.isTemplate;
  bool get isArchived => summary.isArchived;
  bool get isTrashed => summary.isTrashed;

  OutlinePage copyWith({
    OutlinePageSummary? summary,
    String? contentMarkdown,
    List<OutlinePageBlobRef>? blobs,
  }) => OutlinePage(
    summary: summary ?? this.summary,
    contentMarkdown: contentMarkdown ?? this.contentMarkdown,
    blobs: blobs ?? this.blobs,
  );

  factory OutlinePage.fromJson(Map<String, dynamic> json) => OutlinePage(
    summary: OutlinePageSummary.fromJson(json),
    contentMarkdown: readString(json['contentMarkdown']),
    blobs: List.unmodifiable(
      asList(json['blobs']).map((e) => OutlinePageBlobRef.fromJson(asMap(e))),
    ),
  );
}

class OutlineTreeNode {
  const OutlineTreeNode({
    required this.page,
    required this.depth,
    this.children = const [],
  });

  final OutlinePageSummary page;
  final int depth;
  final List<OutlineTreeNode> children;
}

/// Builds a cycle-safe sorted tree of Outline pages from a flat list.
List<OutlineTreeNode> buildOutlineTree(List<OutlinePageSummary> pages) {
  final byId = <String, OutlinePageSummary>{
    for (final p in pages) p.id: p,
  };
  final childrenByParent = <String?, List<OutlinePageSummary>>{};
  for (final p in pages) {
    final parent = (p.parentId != null && byId.containsKey(p.parentId))
        ? p.parentId
        : null;
    (childrenByParent[parent] ??= []).add(p);
  }
  for (final list in childrenByParent.values) {
    list.sort((a, b) {
      final sk = a.sortKey.compareTo(b.sortKey);
      if (sk != 0) return sk;
      final ct = a.createdAt.compareTo(b.createdAt);
      if (ct != 0) return ct;
      return a.id.compareTo(b.id);
    });
  }
  final visited = <String>{};
  List<OutlineTreeNode> build(String? parentId, int depth) {
    final siblings = childrenByParent[parentId];
    if (siblings == null || siblings.isEmpty) return const [];
    final nodes = <OutlineTreeNode>[];
    for (final s in siblings) {
      if (!visited.add(s.id)) continue;
      nodes.add(
        OutlineTreeNode(
          page: s,
          depth: depth,
          children: build(s.id, depth + 1),
        ),
      );
    }
    return nodes;
  }

  return build(null, 0);
}

/// Ancestor breadcrumb chain from root down to [pageId] (inclusive).
List<OutlinePageSummary> outlineAncestors(
  List<OutlinePageSummary> pages,
  String pageId,
) {
  final byId = <String, OutlinePageSummary>{for (final p in pages) p.id: p};
  final chain = <OutlinePageSummary>[];
  final visited = <String>{};
  var cur = byId[pageId];
  while (cur != null && visited.add(cur.id)) {
    chain.add(cur);
    cur = cur.parentId == null ? null : byId[cur.parentId!];
  }
  return chain.reversed.toList();
}

class OutlineSearchHit {
  const OutlineSearchHit({
    required this.pageId,
    required this.title,
    this.icon = '',
    this.before = '',
    this.match = '',
    this.after = '',
  });

  final String pageId;
  final String title;
  final String icon;
  final String before;
  final String match;
  final String after;

  factory OutlineSearchHit.fromJson(Map<String, dynamic> json) =>
      OutlineSearchHit(
        pageId: readString(json['pageId']),
        title: readString(json['title']),
        icon: readString(json['icon']),
        before: readString(json['before']),
        match: readString(json['match']),
        after: readString(json['after']),
      );
}

class OutlineHeadingAnchor {
  const OutlineHeadingAnchor({
    required this.blockId,
    required this.blockIndex,
    required this.level,
    required this.text,
  });

  final String blockId;
  final int blockIndex;
  final int level;
  final String text;
}

class OutlineExportTreeResult {
  const OutlineExportTreeResult({
    required this.targetDir,
    required this.exportedPages,
    required this.exportedBlobs,
  });

  final String targetDir;
  final int exportedPages;
  final int exportedBlobs;

  factory OutlineExportTreeResult.fromJson(Map<String, dynamic> json) =>
      OutlineExportTreeResult(
        targetDir: readString(json['targetDir']),
        exportedPages: readInt(json['exportedPages']),
        exportedBlobs: readInt(json['exportedBlobs']),
      );
}

class OutlineImportTreeResult {
  const OutlineImportTreeResult({
    required this.document,
    required this.createdDocument,
    required this.importedPages,
    required this.importedBlobs,
  });

  final DocumentSummary document;
  final bool createdDocument;
  final int importedPages;
  final int importedBlobs;

  factory OutlineImportTreeResult.fromJson(Map<String, dynamic> json) =>
      OutlineImportTreeResult(
        document: DocumentSummary.fromJson(asMap(json['document'])),
        createdDocument: readBool(json['createdDocument']),
        importedPages: readInt(json['importedPages']),
        importedBlobs: readInt(json['importedBlobs']),
      );
}
