import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

/// A quadrilateral in display page points ordered as
/// upper-left, upper-right, lower-left, lower-right.
class TextQuad {
  const TextQuad({
    required this.ul,
    required this.ur,
    required this.ll,
    required this.lr,
  });

  final Offset ul;
  final Offset ur;
  final Offset ll;
  final Offset lr;

  Rect get bounds {
    var minX = ul.dx;
    var maxX = ul.dx;
    var minY = ul.dy;
    var maxY = ul.dy;
    for (final point in [ur, ll, lr]) {
      if (point.dx < minX) minX = point.dx;
      if (point.dx > maxX) maxX = point.dx;
      if (point.dy < minY) minY = point.dy;
      if (point.dy > maxY) maxY = point.dy;
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  Offset get center => Offset(
    (ul.dx + ur.dx + ll.dx + lr.dx) / 4,
    (ul.dy + ur.dy + ll.dy + lr.dy) / 4,
  );

  /// Twice the signed polygon area in the cyclic order ul → ur → lr → ll.
  double get _doubleArea {
    final polygon = <Offset>[ul, ur, lr, ll];
    var area = 0.0;
    for (var i = 0; i < 4; i++) {
      final a = polygon[i];
      final b = polygon[(i + 1) % 4];
      area += a.dx * b.dy - b.dx * a.dy;
    }
    return area;
  }

  bool get _isDegenerate {
    final rect = bounds;
    return rect.width <= 0 ||
        rect.height <= 0 ||
        _doubleArea.abs() <= 1e-9;
  }

  double _edgeDistance(Offset point) {
    final polygon = <Offset>[ul, ur, lr, ll];
    var best = double.infinity;
    for (var i = 0; i < 4; i++) {
      final distance = _distanceToSegment(
        point,
        polygon[i],
        polygon[(i + 1) % 4],
      );
      if (distance < best) best = distance;
    }
    return best;
  }

  /// Whether [point] lies inside (or within [tolerance] page points of) this
  /// convex quadrilateral. Degenerate zero-area quads (lines or points) match
  /// only near their edges/points.
  bool contains(Offset point, {double tolerance = 0}) {
    final allowed = math.max(0.0, tolerance) + 1e-9;
    if (_isDegenerate) return _edgeDistance(point) <= allowed;
    final polygon = <Offset>[ul, ur, lr, ll];
    var hasPositive = false;
    var hasNegative = false;
    for (var i = 0; i < 4; i++) {
      final a = polygon[i];
      final b = polygon[(i + 1) % 4];
      final dx = b.dx - a.dx;
      final dy = b.dy - a.dy;
      final cross = dx * (point.dy - a.dy) - dy * (point.dx - a.dx);
      final edgeLength = math.sqrt(dx * dx + dy * dy);
      final epsilon = 1e-9 + math.max(0.0, tolerance) * edgeLength;
      if (cross > epsilon) {
        hasPositive = true;
      } else if (cross < -epsilon) {
        hasNegative = true;
      }
      if (hasPositive && hasNegative) return false;
    }
    return true;
  }

  /// Shortest distance from [point] to the quad boundary, or zero when inside.
  double distanceTo(Offset point) {
    if (contains(point)) return 0;
    return _edgeDistance(point);
  }

  List<double> toJson() => [
    ul.dx,
    ul.dy,
    ur.dx,
    ur.dy,
    ll.dx,
    ll.dy,
    lr.dx,
    lr.dy,
  ];

  @override
  bool operator ==(Object other) =>
      other is TextQuad &&
      other.ul == ul &&
      other.ur == ur &&
      other.ll == ll &&
      other.lr == lr;

  @override
  int get hashCode => Object.hash(ul, ur, ll, lr);

  factory TextQuad.fromJson(dynamic raw) => _parseTextQuad(raw, 'TextQuad');

  static TextQuad? tryFromJson(dynamic raw) {
    try {
      return TextQuad.fromJson(raw);
    } on FormatException {
      return null;
    }
  }
}

double _distanceToSegment(Offset point, Offset a, Offset b) {
  final dx = b.dx - a.dx;
  final dy = b.dy - a.dy;
  final lengthSquared = dx * dx + dy * dy;
  if (lengthSquared <= 0) return (point - a).distance;
  var t = ((point.dx - a.dx) * dx + (point.dy - a.dy) * dy) / lengthSquared;
  if (t < 0) t = 0;
  if (t > 1) t = 1;
  final projection = Offset(a.dx + dx * t, a.dy + dy * t);
  return (point - projection).distance;
}

class PageTextChar {
  const PageTextChar({required this.c, required this.quad});

  final String c;
  final TextQuad quad;

  Map<String, dynamic> toJson() => {'c': c, 'quad': quad.toJson()};

  factory PageTextChar.fromJson(dynamic raw) {
    final map = _requireMap(raw, 'PageTextChar');
    return PageTextChar(
      c: _requireString(map, 'c', 'PageTextChar'),
      quad: _parseTextQuad(
        _requireField(map, 'quad', 'PageTextChar'),
        'PageTextChar.quad',
      ),
    );
  }
}

class PageTextLine {
  PageTextLine({
    required this.text,
    required this.bbox,
    required this.fontSize,
    List<PageTextChar> chars = const [],
  }) : chars = List.unmodifiable(chars);

  final String text;
  final Rect bbox;
  final double fontSize;
  final List<PageTextChar> chars;

  Map<String, dynamic> toJson() => {
    'text': text,
    'bbox': [bbox.left, bbox.top, bbox.right, bbox.bottom],
    'fontSize': fontSize,
    'chars': [for (final char in chars) char.toJson()],
  };

  factory PageTextLine.fromJson(dynamic raw) {
    final map = _requireMap(raw, 'PageTextLine');
    final bbox = _parseRect(
      _requireField(map, 'bbox', 'PageTextLine'),
      'PageTextLine.bbox',
    );
    final fontSize = _requireFiniteDouble(
      _requireField(map, 'fontSize', 'PageTextLine'),
      'PageTextLine.fontSize',
    );
    if (fontSize < 0) {
      throw const FormatException('Invalid PageTextLine.fontSize range');
    }
    final rawChars = map['chars'];
    final chars = <PageTextChar>[];
    if (rawChars != null) {
      if (rawChars is! List) {
        throw const FormatException('Invalid PageTextLine.chars');
      }
      for (final rawChar in rawChars) {
        chars.add(PageTextChar.fromJson(rawChar));
      }
    }
    return PageTextLine(
      text: _requireString(map, 'text', 'PageTextLine'),
      bbox: bbox,
      fontSize: fontSize,
      chars: chars,
    );
  }
}

class BookLink {
  const BookLink({
    required this.rect,
    this.uri = '',
    this.pageIndex,
    this.external = false,
  });

  final Rect rect;
  final String uri;
  final int? pageIndex;
  final bool external;

  Map<String, dynamic> toJson() => {
    'rect': [rect.left, rect.top, rect.right, rect.bottom],
    'uri': uri,
    'pageIndex': pageIndex,
    'external': external,
  };

  factory BookLink.fromJson(dynamic raw) {
    final map = _requireMap(raw, 'BookLink');
    return BookLink(
      rect: _parseRect(
        _requireField(map, 'rect', 'BookLink'),
        'BookLink.rect',
      ),
      uri: _optionalString(map, 'uri', 'BookLink'),
      pageIndex: _optionalNullableInt(map, 'pageIndex', 'BookLink'),
      external: _optionalBool(map, 'external', 'BookLink'),
    );
  }
}

class BookOutlineNode {
  BookOutlineNode({
    required this.title,
    this.pageIndex,
    this.uri = '',
    List<BookOutlineNode> children = const [],
  }) : children = List.unmodifiable(children);

  final String title;
  final int? pageIndex;
  final String uri;
  final List<BookOutlineNode> children;

  Map<String, dynamic> toJson() => {
    'title': title,
    'pageIndex': pageIndex,
    'uri': uri,
    'children': [for (final child in children) child.toJson()],
  };

  factory BookOutlineNode.fromJson(dynamic raw) {
    final budget = _OutlineBudget();
    return _parseOutlineNode(raw, budget, 0);
  }
}

const int maxBookOutlineNodes = 5000;
const int maxBookOutlineDepth = 32;

class _OutlineBudget {
  int nodes = 0;
}

BookOutlineNode _parseOutlineNode(dynamic raw, _OutlineBudget budget, int depth) {
  if (depth > maxBookOutlineDepth) {
    throw const FormatException('Book outline is too deep');
  }
  budget.nodes++;
  if (budget.nodes > maxBookOutlineNodes) {
    throw const FormatException('Book outline has too many nodes');
  }
  final map = _requireMap(raw, 'BookOutlineNode');
  final rawChildren = map['children'];
  final children = <BookOutlineNode>[];
  if (rawChildren != null) {
    if (rawChildren is! List) {
      throw const FormatException('Invalid BookOutlineNode.children');
    }
    for (final rawChild in rawChildren) {
      children.add(_parseOutlineNode(rawChild, budget, depth + 1));
    }
  }
  return BookOutlineNode(
    title: _requireString(map, 'title', 'BookOutlineNode'),
    pageIndex: _optionalNullableInt(map, 'pageIndex', 'BookOutlineNode'),
    uri: _optionalString(map, 'uri', 'BookOutlineNode'),
    children: children,
  );
}

const int maxBookReaderInfoPageLabels = 5000;

class BookReaderInfo {
  BookReaderInfo({
    required this.available,
    this.reason = '',
    this.pageCount = 0,
    List<BookOutlineNode> outline = const [],
    List<String> pageLabels = const [],
  }) : outline = List.unmodifiable(outline),
       pageLabels = pageLabels.isEmpty
           ? const []
           : List.unmodifiable(pageLabels);

  final bool available;
  final String reason;
  final int pageCount;
  final List<BookOutlineNode> outline;
  final List<String> pageLabels;

  Map<String, dynamic> toJson() => {
    'available': available,
    'reason': reason,
    'pageCount': pageCount,
    'outline': [for (final node in outline) node.toJson()],
    'pageLabels': [for (final label in pageLabels) label],
  };

  factory BookReaderInfo.fromJson(dynamic raw) {
    final map = _requireMap(raw, 'BookReaderInfo');
    final pageCount = _optionalInt(
      map,
      'pageCount',
      'BookReaderInfo',
      fallback: 0,
    );
    if (pageCount < 0) {
      throw const FormatException('Invalid BookReaderInfo.pageCount range');
    }
    final rawOutline = map['outline'];
    final outline = <BookOutlineNode>[];
    if (rawOutline != null) {
      if (rawOutline is! List) {
        throw const FormatException('Invalid BookReaderInfo.outline');
      }
      final budget = _OutlineBudget();
      for (final rawNode in rawOutline) {
        outline.add(_parseOutlineNode(rawNode, budget, 0));
      }
    }
    final rawPageLabels = map['pageLabels'];
    final pageLabels = <String>[];
    if (rawPageLabels != null) {
      if (rawPageLabels is! List) {
        throw const FormatException('Invalid BookReaderInfo.pageLabels');
      }
      if (rawPageLabels.length > maxBookReaderInfoPageLabels) {
        throw const FormatException('BookReaderInfo.pageLabels too large');
      }
      if (rawPageLabels.isNotEmpty && rawPageLabels.length != pageCount) {
        throw const FormatException(
          'Invalid BookReaderInfo.pageLabels length',
        );
      }
      for (final rawLabel in rawPageLabels) {
        if (rawLabel is! String) {
          throw const FormatException('Invalid BookReaderInfo.pageLabels');
        }
        pageLabels.add(rawLabel);
      }
    }
    return BookReaderInfo(
      available: _optionalBool(map, 'available', 'BookReaderInfo'),
      reason: _optionalString(map, 'reason', 'BookReaderInfo'),
      pageCount: pageCount,
      outline: outline,
      pageLabels: pageLabels,
    );
  }
}

class BookPageReaderData {
  BookPageReaderData({
    required this.index,
    required this.width,
    required this.height,
    List<PageTextLine> lines = const [],
    List<BookLink> links = const [],
  }) : lines = List.unmodifiable(lines),
       links = List.unmodifiable(links);

  final int index;
  final double width;
  final double height;
  final List<PageTextLine> lines;
  final List<BookLink> links;

  Map<String, dynamic> toJson() => {
    'index': index,
    'width': width,
    'height': height,
    'lines': [for (final line in lines) line.toJson()],
    'links': [for (final link in links) link.toJson()],
  };

  factory BookPageReaderData.fromJson(dynamic raw) {
    final map = _requireMap(raw, 'BookPageReaderData');
    final index = _requireInt(map, 'index', 'BookPageReaderData');
    if (index < 0) {
      throw const FormatException('Invalid BookPageReaderData.index range');
    }
    final width = _requireFiniteDouble(
      _requireField(map, 'width', 'BookPageReaderData'),
      'BookPageReaderData.width',
    );
    final height = _requireFiniteDouble(
      _requireField(map, 'height', 'BookPageReaderData'),
      'BookPageReaderData.height',
    );
    if (width <= 0 || height <= 0) {
      throw const FormatException('Invalid BookPageReaderData dimensions');
    }
    final rawLines = map['lines'];
    final lines = <PageTextLine>[];
    if (rawLines != null) {
      if (rawLines is! List) {
        throw const FormatException('Invalid BookPageReaderData.lines');
      }
      for (final rawLine in rawLines) {
        lines.add(PageTextLine.fromJson(rawLine));
      }
    }
    final rawLinks = map['links'];
    final links = <BookLink>[];
    if (rawLinks != null) {
      if (rawLinks is! List) {
        throw const FormatException('Invalid BookPageReaderData.links');
      }
      for (final rawLink in rawLinks) {
        links.add(BookLink.fromJson(rawLink));
      }
    }
    return BookPageReaderData(
      index: index,
      width: width,
      height: height,
      lines: lines,
      links: links,
    );
  }
}

class BookPageFailure {
  const BookPageFailure({required this.index, required this.error});

  final int index;
  final String error;

  Map<String, dynamic> toJson() => {'index': index, 'error': error};

  factory BookPageFailure.fromJson(dynamic raw) {
    final map = _requireMap(raw, 'BookPageFailure');
    final index = _requireInt(map, 'index', 'BookPageFailure');
    if (index < 0) {
      throw const FormatException('Invalid BookPageFailure.index range');
    }
    return BookPageFailure(
      index: index,
      error: _optionalString(map, 'error', 'BookPageFailure'),
    );
  }
}

class BookPageReaderBatch {
  BookPageReaderBatch({
    required List<BookPageReaderData> pages,
    List<BookPageFailure> failures = const [],
  }) : pages = List.unmodifiable(pages),
       failures = List.unmodifiable(failures);

  final List<BookPageReaderData> pages;
  final List<BookPageFailure> failures;

  List<int> get failedIndexes => [
    for (final failure in failures) failure.index,
  ];

  BookPageFailure? failureFor(int index) {
    for (final failure in failures) {
      if (failure.index == index) return failure;
    }
    return null;
  }

  BookPageReaderData? pageAt(int index) {
    for (final page in pages) {
      if (page.index == index) return page;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
    'pages': [for (final page in pages) page.toJson()],
    'failures': [for (final failure in failures) failure.toJson()],
  };

  factory BookPageReaderBatch.fromJson(dynamic raw) {
    final map = _requireMap(raw, 'BookPageReaderBatch');
    final rawPages = map['pages'];
    final pages = <BookPageReaderData>[];
    final seenPages = <int>{};
    if (rawPages != null) {
      if (rawPages is! List) {
        throw const FormatException('Invalid BookPageReaderBatch.pages');
      }
      for (final rawPage in rawPages) {
        final page = BookPageReaderData.fromJson(rawPage);
        if (!seenPages.add(page.index)) {
          throw const FormatException('Duplicate page index in reader batch');
        }
        pages.add(page);
      }
    }
    final rawFailures = map['failures'];
    final failures = <BookPageFailure>[];
    final seenFailures = <int>{};
    if (rawFailures != null) {
      if (rawFailures is! List) {
        throw const FormatException('Invalid BookPageReaderBatch.failures');
      }
      for (final rawFailure in rawFailures) {
        final failure = BookPageFailure.fromJson(rawFailure);
        if (!seenFailures.add(failure.index)) {
          throw const FormatException('Duplicate failure index in reader batch');
        }
        failures.add(failure);
      }
    }
    return BookPageReaderBatch(pages: pages, failures: failures);
  }
}

class BookSearchMatch {
  BookSearchMatch({
    required this.pageIndex,
    required this.snippet,
    List<TextQuad> quads = const [],
  }) : quads = List.unmodifiable(quads);

  final int pageIndex;
  final String snippet;
  final List<TextQuad> quads;

  Map<String, dynamic> toJson() => {
    'index': pageIndex,
    'snippet': snippet,
    'quads': [for (final quad in quads) quad.toJson()],
  };

  factory BookSearchMatch.fromJson(dynamic raw) {
    final map = _requireMap(raw, 'BookSearchMatch');
    final pageIndex = _requireInt(map, 'index', 'BookSearchMatch');
    if (pageIndex < 0) {
      throw const FormatException('Invalid BookSearchMatch.index range');
    }
    final rawQuads = map['quads'];
    final quads = <TextQuad>[];
    if (rawQuads != null) {
      if (rawQuads is! List) {
        throw const FormatException('Invalid BookSearchMatch.quads');
      }
      for (final rawQuad in rawQuads) {
        quads.add(_parseTextQuad(rawQuad, 'BookSearchMatch.quad'));
      }
    }
    return BookSearchMatch(
      pageIndex: pageIndex,
      snippet: _optionalString(map, 'snippet', 'BookSearchMatch'),
      quads: quads,
    );
  }
}

enum BookSearchMode {
  vector,
  storedText;

  String get wire => switch (this) {
    BookSearchMode.vector => 'vector',
    BookSearchMode.storedText => 'stored_text',
  };
}

class BookSearchResult {
  BookSearchResult({
    this.query = '',
    this.mode = BookSearchMode.vector,
    List<BookSearchMatch> matches = const [],
    this.truncated = false,
  }) : matches = List.unmodifiable(matches);

  final String query;
  final BookSearchMode mode;
  final List<BookSearchMatch> matches;
  final bool truncated;

  bool get textOnly => mode == BookSearchMode.storedText;

  Map<String, dynamic> toJson() => {
    'query': query,
    'mode': mode.wire,
    'matches': [for (final match in matches) match.toJson()],
    'truncated': truncated,
  };

  factory BookSearchResult.fromJson(dynamic raw) {
    final map = _requireMap(raw, 'BookSearchResult');
    final rawMatches = map['matches'];
    final matches = <BookSearchMatch>[];
    if (rawMatches != null) {
      if (rawMatches is! List) {
        throw const FormatException('Invalid BookSearchResult.matches');
      }
      for (final rawMatch in rawMatches) {
        matches.add(BookSearchMatch.fromJson(rawMatch));
      }
    }
    return BookSearchResult(
      query: _optionalString(map, 'query', 'BookSearchResult'),
      mode: _parseBookSearchMode(map),
      matches: matches,
      truncated: _optionalBool(map, 'truncated', 'BookSearchResult'),
    );
  }
}

BookSearchMode _parseBookSearchMode(Map<String, dynamic> map) {
  if (!map.containsKey('mode') || map['mode'] == null) {
    return BookSearchMode.vector;
  }
  final raw = map['mode'];
  if (raw is! String) {
    throw const FormatException('Invalid BookSearchResult.mode');
  }
  return switch (raw) {
    'vector' => BookSearchMode.vector,
    'stored_text' => BookSearchMode.storedText,
    _ => throw const FormatException('Invalid BookSearchResult.mode'),
  };
}

enum BookSearchStatus { idle, loading, ready, error }

class BookmarkEntry {
  const BookmarkEntry({required this.pageId, this.label = ''});

  final String pageId;
  final String label;

  BookmarkEntry copyWith({String? label}) =>
      BookmarkEntry(pageId: pageId, label: label ?? this.label);

  Map<String, dynamic> toJson() => {'p': pageId, 'label': label};

  @override
  bool operator ==(Object other) =>
      other is BookmarkEntry && other.pageId == pageId && other.label == label;

  @override
  int get hashCode => Object.hash(pageId, label);
}

// ---------------------------------------------------------------------------
// Strict JSON parsing helpers
// ---------------------------------------------------------------------------

dynamic _requireField(Map<String, dynamic> map, String key, String where) {
  if (!map.containsKey(key)) {
    throw FormatException('Missing $where.$key');
  }
  final value = map[key];
  if (value == null) {
    throw FormatException('Null $where.$key');
  }
  return value;
}

Map<String, dynamic> _requireMap(dynamic raw, String where) {
  if (raw is! Map) {
    throw FormatException('Invalid $where');
  }
  final map = <String, dynamic>{};
  for (final entry in raw.entries) {
    final key = entry.key;
    if (key is! String) {
      throw FormatException('Invalid $where key');
    }
    map[key] = entry.value;
  }
  return map;
}

String _requireString(Map<String, dynamic> map, String key, String where) {
  final value = _requireField(map, key, where);
  if (value is! String) {
    throw FormatException('Invalid $where.$key');
  }
  return value;
}

String _optionalString(
  Map<String, dynamic> map,
  String key,
  String where, {
  String fallback = '',
}) {
  if (!map.containsKey(key) || map[key] == null) return fallback;
  final value = map[key];
  if (value is! String) {
    throw FormatException('Invalid $where.$key');
  }
  return value;
}

bool _optionalBool(
  Map<String, dynamic> map,
  String key,
  String where, {
  bool fallback = false,
}) {
  if (!map.containsKey(key) || map[key] == null) return fallback;
  final value = map[key];
  if (value is! bool) {
    throw FormatException('Invalid $where.$key');
  }
  return value;
}

int _requireInt(Map<String, dynamic> map, String key, String where) {
  final value = _requireField(map, key, where);
  if (value is! int) {
    throw FormatException('Invalid $where.$key');
  }
  return value;
}

int _optionalInt(
  Map<String, dynamic> map,
  String key,
  String where, {
  int fallback = 0,
}) {
  if (!map.containsKey(key) || map[key] == null) return fallback;
  final value = map[key];
  if (value is! int) {
    throw FormatException('Invalid $where.$key');
  }
  return value;
}

int? _optionalNullableInt(Map<String, dynamic> map, String key, String where) {
  if (!map.containsKey(key) || map[key] == null) return null;
  final value = map[key];
  if (value is! int || value < 0) {
    throw FormatException('Invalid $where.$key');
  }
  return value;
}

double _requireFiniteDouble(dynamic raw, String where) {
  if (raw is! num) {
    throw FormatException('Invalid $where');
  }
  final value = raw.toDouble();
  if (!value.isFinite) {
    throw FormatException('Non-finite $where');
  }
  return value;
}

Rect _parseRect(dynamic raw, String where) {
  if (raw is! List || raw.length != 4) {
    throw FormatException('Invalid $where');
  }
  final x0 = _requireFiniteDouble(raw[0], '$where.x0');
  final y0 = _requireFiniteDouble(raw[1], '$where.y0');
  final x1 = _requireFiniteDouble(raw[2], '$where.x1');
  final y1 = _requireFiniteDouble(raw[3], '$where.y1');
  if (x1 < x0 || y1 < y0) {
    throw FormatException('Invalid $where range');
  }
  return Rect.fromLTRB(x0, y0, x1, y1);
}

TextQuad _parseTextQuad(dynamic raw, String where) {
  if (raw is! List || raw.length != 8) {
    throw FormatException('Invalid $where');
  }
  final values = <double>[];
  for (var i = 0; i < 8; i++) {
    values.add(_requireFiniteDouble(raw[i], '$where[$i]'));
  }
  return TextQuad(
    ul: Offset(values[0], values[1]),
    ur: Offset(values[2], values[3]),
    ll: Offset(values[4], values[5]),
    lr: Offset(values[6], values[7]),
  );
}
