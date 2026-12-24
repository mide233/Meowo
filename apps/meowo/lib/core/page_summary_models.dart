part of 'models.dart';

class PageLayer {
  PageLayer({
    required this.id,
    required this.index,
    required this.name,
    required this.visible,
    required this.locked,
    required this.opacity,
    required List<CanvasElement> elements,
  }) : elements = List.unmodifiable(elements);

  final String id;
  final int index;
  final String name;
  final bool visible;
  final bool locked;
  final double opacity;
  final List<CanvasElement> elements;

  factory PageLayer.fromJson(Map<String, dynamic> json) => PageLayer(
    id: readString(json['id']),
    index: readInt(json['index']),
    name: readString(json['name']),
    visible: readBool(json['visible'], true),
    locked: readBool(json['locked']),
    opacity: readDouble(json['opacity'], 1),
    elements: _parseElements(json['elements']),
  );

  Map<String, dynamic> toLayerJson() => {
    'id': id,
    'index': index,
    'name': name,
    'visible': visible,
    'locked': locked,
    'opacity': opacity,
  };

  PageLayer copyWith({
    int? index,
    String? name,
    bool? visible,
    bool? locked,
    double? opacity,
    List<CanvasElement>? elements,
  }) => PageLayer(
    id: id,
    index: index ?? this.index,
    name: name ?? this.name,
    visible: visible ?? this.visible,
    locked: locked ?? this.locked,
    opacity: opacity ?? this.opacity,
    elements: elements ?? this.elements,
  );
}

class PageModel {
  PageModel({
    required this.id,
    required this.index,
    required this.width,
    required this.height,
    required this.background,
    required this.isNotePage,
    required this.sourceIndex,
    required this.sourceAssetId,
    required this.body,
    this.textContent = '',
    this.margins = PageMargins.zero,
    this.title = '',
    required List<PageLayer> layers,
  }) : layers = List.unmodifiable(layers);

  final String id;
  final int index;
  final double width;
  final double height;
  final PageBackground background;
  final bool isNotePage;
  final int? sourceIndex;
  final String? sourceAssetId;
  final BodyText? body;

  /// Extracted source text stored alongside the page. Read-only metadata that
  /// is never written back by [toPageWriteJson].
  final String textContent;
  final PageMargins margins;
  final String title;
  final List<PageLayer> layers;

  Size get size => Size(width, height);
  double get expandedWidth => margins.expandedWidth(width);
  double get expandedHeight => margins.expandedHeight(height);
  Size get expandedSize => Size(expandedWidth, expandedHeight);
  Rect get expandedRect => margins.expandedRect(width, height);

  /// Total number of elements across all layers, computed once per immutable
  /// page model instance.
  late final int annotationCount = _countAnnotations();

  int _countAnnotations() {
    var count = 0;
    for (final layer in layers) {
      count += layer.elements.length;
    }
    return count;
  }

  PageSummary get summary => PageSummary(
    id: id,
    index: index,
    width: width,
    height: height,
    background: background,
    isNotePage: isNotePage,
    sourceIndex: sourceIndex,
    sourceAssetId: sourceAssetId,
    hasBody: body != null,
    annotationCount: annotationCount,
    margins: margins,
    title: title,
  );

  factory PageModel.fromJson(Map<String, dynamic> json) => PageModel(
    id: readString(json['id']),
    index: readInt(json['index']),
    width: readDouble(json['width'], 595.276),
    height: readDouble(json['height'], 841.89),
    background: PageBackground.parse(readNullableString(json['background'])),
    isNotePage: readBool(json['isNotePage']),
    sourceIndex: readNullableInt(json['sourceIndex']),
    sourceAssetId: readNullableString(json['sourceAssetId']),
    body: json['body'] is Map ? BodyText.fromJson(asMap(json['body'])) : null,
    textContent: readString(json['textContent']),
    margins: PageMargins.fromJson(json['margins']),
    title: readString(json['title']),
    layers: [
      for (final raw in asList(json['layers']))
        if (raw is Map) PageLayer.fromJson(asMap(raw)),
    ],
  );

  Map<String, dynamic> toPageWriteJson() => {
    'id': id,
    'index': index,
    'width': width,
    'height': height,
    'background': background.wire,
    'isNotePage': isNotePage,
    'sourceIndex': sourceIndex,
    'sourceAssetId': sourceAssetId,
    'body': body?.toJson(),
    'title': title,
    if (!margins.isZero) 'margins': margins.toJson(),
  };

  PageModel copyWith({
    int? index,
    double? width,
    double? height,
    PageBackground? background,
    bool? isNotePage,
    Object? sourceIndex = _unset,
    Object? sourceAssetId = _unset,
    Object? body = _unset,
    String? textContent,
    PageMargins? margins,
    String? title,
    List<PageLayer>? layers,
  }) => PageModel(
    id: id,
    index: index ?? this.index,
    width: width ?? this.width,
    height: height ?? this.height,
    background: background ?? this.background,
    isNotePage: isNotePage ?? this.isNotePage,
    sourceIndex: identical(sourceIndex, _unset) ? this.sourceIndex : sourceIndex as int?,
    sourceAssetId: identical(sourceAssetId, _unset)
        ? this.sourceAssetId
        : sourceAssetId as String?,
    body: identical(body, _unset) ? this.body : body as BodyText?,
    textContent: textContent ?? this.textContent,
    margins: margins ?? this.margins,
    title: title ?? this.title,
    layers: layers ?? this.layers,
  );

  late final Map<String, CanvasElement> _elementsById = _buildElementsById();

  Map<String, CanvasElement> _buildElementsById() {
    final map = <String, CanvasElement>{};
    for (final layer in layers) {
      for (final element in layer.elements) {
        map.putIfAbsent(element.id, () => element);
      }
    }
    return map;
  }

  CanvasElement? elementById(String id) => _elementsById[id];

  PageLayer? layerById(String id) {
    for (final layer in layers) {
      if (layer.id == id) return layer;
    }
    return null;
  }

  Iterable<(PageLayer, CanvasElement)> get allElements sync* {
    for (final layer in layers) {
      for (final element in layer.elements) {
        yield (layer, element);
      }
    }
  }
}

class DocumentSearchSnippet {
  const DocumentSearchSnippet({
    required this.before,
    required this.match,
    required this.after,
  });

  final String before;
  final String match;
  final String after;

  /// Full plain-text context: [before] + [match] + [after].
  String get text => '$before$match$after';

  factory DocumentSearchSnippet.fromJson(Map<String, dynamic> json) {
    final before = json['before'];
    final match = json['match'];
    final after = json['after'];
    if (before is! String || match is! String || after is! String) {
      throw const FormatException('Invalid document search snippet fields');
    }
    if (match.isEmpty) {
      throw const FormatException('Invalid document search snippet match');
    }
    return DocumentSearchSnippet(before: before, match: match, after: after);
  }

  Map<String, dynamic> toJson() => {
    'before': before,
    'match': match,
    'after': after,
  };
}

class DocumentSummary {
  DocumentSummary({
    required this.id,
    required this.title,
    required this.kind,
    required this.createdAt,
    required this.updatedAt,
    required this.folderId,
    required this.favorite,
    required this.deletedAt,
    required this.lastOpened,
    required this.pageCount,
    required this.bookFormat,
    required this.author,
    List<DocumentSearchSnippet> snippets = const [],
  }) : snippets = snippets.isEmpty ? const [] : List.unmodifiable(snippets);

  final String id;
  final String title;
  final DocumentKind kind;
  final int createdAt;
  final int updatedAt;
  final String? folderId;
  final bool favorite;
  final int? deletedAt;
  final int? lastOpened;
  final int pageCount;
  final String? bookFormat;
  final String? author;
  final List<DocumentSearchSnippet> snippets;

  factory DocumentSummary.fromJson(Map<String, dynamic> json) {
    final rawSnippets = json['snippets'];
    final snippets = <DocumentSearchSnippet>[];
    if (rawSnippets != null) {
      if (rawSnippets is! List) {
        throw const FormatException('Invalid document snippets');
      }
      if (rawSnippets.length > 3) {
        throw const FormatException('Too many document snippets');
      }
      for (final raw in rawSnippets) {
        if (raw is! Map) {
          throw const FormatException('Invalid document snippet');
        }
        final before = raw['before'];
        final match = raw['match'];
        final after = raw['after'];
        if (before is! String || match is! String || after is! String) {
          throw const FormatException('Invalid document snippet fields');
        }
        if (match.isEmpty) {
          throw const FormatException('Invalid document snippet match');
        }
        snippets.add(
          DocumentSearchSnippet(before: before, match: match, after: after),
        );
      }
    }
    return DocumentSummary(
      id: readString(json['id']),
      title: readString(json['title'], 'Untitled'),
      kind: DocumentKind.parse(readNullableString(json['kind'])),
      createdAt: readInt(json['createdAt']),
      updatedAt: readInt(json['updatedAt']),
      folderId: readNullableString(json['folderId']),
      favorite: readBool(json['favorite']),
      deletedAt: readNullableInt(json['deletedAt']),
      lastOpened: readNullableInt(json['lastOpened']),
      pageCount: readInt(json['pageCount']),
      bookFormat: readNullableString(json['bookFormat']),
      author: readNullableString(json['author']),
      snippets: snippets,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'kind': kind.wire,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
    'folderId': folderId,
    'favorite': favorite,
    'deletedAt': deletedAt,
    'lastOpened': lastOpened,
    'pageCount': pageCount,
    'bookFormat': bookFormat,
    'author': author,
    'snippets': [for (final snippet in snippets) snippet.toJson()],
  };

  bool get isDeleted => deletedAt != null;
}

class DocumentOpenResult {
  const DocumentOpenResult({required this.document, required this.pages});
  final DocumentMeta document;
  final List<PageSummary> pages;

  factory DocumentOpenResult.fromJson(Map<String, dynamic> json) => DocumentOpenResult(
    document: DocumentMeta.fromJson(asMap(json['document'])),
    pages: [
      for (final raw in asList(json['pages'])) PageSummary.fromJson(asMap(raw)),
    ],
  );
}

class FolderInfo {
  const FolderInfo({
    required this.id,
    required this.name,
    required this.parentId,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String? parentId;
  final int createdAt;

  factory FolderInfo.fromJson(Map<String, dynamic> json) => FolderInfo(
    id: readString(json['id']),
    name: readString(json['name']),
    parentId: readNullableString(json['parentId']),
    createdAt: readInt(json['createdAt']),
  );
}

class WorkspaceInfo {
  const WorkspaceInfo({
    required this.root,
    required this.version,
    required this.schema,
    required this.documentSchema,
    required this.readOnly,
    required this.documentCount,
    required this.legacyBackup,
  });

  final String root;
  final String version;
  final int schema;
  final int documentSchema;
  final bool readOnly;
  final int documentCount;
  final String? legacyBackup;

  factory WorkspaceInfo.fromJson(Map<String, dynamic> json) => WorkspaceInfo(
    root: readString(json['root']),
    version: readString(json['version']),
    schema: readInt(json['schema']),
    documentSchema: readInt(json['documentSchema']),
    readOnly: readBool(json['readOnly']),
    documentCount: readInt(json['documentCount']),
    legacyBackup: readNullableString(json['legacyBackup']),
  );
}

class AssetReference {
  const AssetReference({
    required this.pageIndex,
    required this.type,
    required this.elementId,
    required this.layerId,
  });

  final int? pageIndex;
  final String type;
  final String? elementId;
  final String? layerId;

  factory AssetReference.fromJson(Map<String, dynamic> json) => AssetReference(
    pageIndex: readNullableInt(json['pageIndex']),
    type: readString(json['type'], 'element'),
    elementId: readNullableString(json['elementId']),
    layerId: readNullableString(json['layerId']),
  );
}

class AssetInfo {
  const AssetInfo({
    required this.id,
    required this.name,
    required this.mime,
    required this.kind,
    required this.size,
    this.referenced = false,
    this.referenceCount = 0,
    this.references = const [],
  });

  final String id;
  final String name;
  final String mime;
  final String kind;
  final int size;
  final bool referenced;
  final int referenceCount;
  final List<AssetReference> references;

  factory AssetInfo.fromJson(Map<String, dynamic> json) => AssetInfo(
    id: readString(json['id']),
    name: readString(json['name']),
    mime: readString(json['mime']),
    kind: readString(json['kind']),
    size: readInt(json['size']),
    referenced: readBool(json['referenced']),
    referenceCount: readInt(json['referenceCount']),
    references: [
      for (final raw in asList(json['references'])) AssetReference.fromJson(asMap(raw)),
    ],
  );
}

class ProbeInfo {
  const ProbeInfo({
    required this.pageCount,
    required this.encrypted,
    required this.title,
    required this.author,
    required this.format,
  });

  final int pageCount;
  final bool encrypted;
  final String title;
  final String author;
  final String format;

  factory ProbeInfo.fromJson(Map<String, dynamic> json) => ProbeInfo(
    pageCount: readInt(json['pageCount']),
    encrypted: readBool(json['encrypted']),
    title: readString(json['title']),
    author: readString(json['author']),
    format: readString(json['format']),
  );
}

class ImportResult {
  const ImportResult({required this.id, required this.title, required this.pages});
  final String id;
  final String title;
  final int pages;

  factory ImportResult.fromJson(Map<String, dynamic> json) => ImportResult(
    id: readString(json['id']),
    title: readString(json['title'], 'Untitled'),
    pages: readInt(json['pages']),
  );
}
