import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Rect, Size;

export 'editor_preferences.dart';
export 'reader_models.dart';
export 'reading_preferences.dart';
export 'study_models.dart';
export 'todo_memo_models.dart';

const Object _unset = Object();

double readDouble(dynamic value, [double fallback = 0]) =>
    value is num ? value.toDouble() : fallback;

int readInt(dynamic value, [int fallback = 0]) =>
    value is num ? value.toInt() : fallback;

String readString(dynamic value, [String fallback = '']) =>
    value is String ? value : fallback;

bool readBool(dynamic value, [bool fallback = false]) =>
    value is bool ? value : fallback;

double? readNullableDouble(dynamic value) => value is num ? value.toDouble() : null;

int? readNullableInt(dynamic value) => value is num ? value.toInt() : null;

String? readNullableString(dynamic value) => value is String ? value : null;

int _readAnnotationCount(dynamic value) {
  if (value is! num || !value.isFinite) return 0;
  final count = value.toInt();
  return count < 0 ? 0 : count;
}

Map<String, dynamic> asMap(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return value.cast<String, dynamic>();
  return const <String, dynamic>{};
}

List<dynamic> asList(dynamic value) => value is List ? value : const <dynamic>[];

Color colorFromHex(String value, {Color fallback = const Color(0xFF222222)}) {
  var cleaned = value.trim();
  if (cleaned.startsWith('#')) cleaned = cleaned.substring(1);
  if (cleaned.length == 8) cleaned = cleaned.substring(2);
  if (cleaned.length != 6) return fallback;
  final parsed = int.tryParse(cleaned, radix: 16);
  if (parsed == null) return fallback;
  return Color(0xFF000000 | parsed);
}

String colorToHex(Color color) {
  final rgb = color.toARGB32() & 0xffffff;
  return '#${rgb.toRadixString(16).padLeft(6, '0')}';
}

enum DocumentKind {
  paged,
  infinite,
  book;

  static DocumentKind parse(String? value) => switch (value) {
    'infinite' => DocumentKind.infinite,
    'book' => DocumentKind.book,
    _ => DocumentKind.paged,
  };

  String get wire => name;
}

enum PageBackground {
  blank,
  ruled,
  grid,
  dotted,
  cornell,
  todo,
  music,
  isometric;

  static PageBackground parse(String? value) => switch (value) {
    'ruled' => PageBackground.ruled,
    'grid' => PageBackground.grid,
    'dotted' => PageBackground.dotted,
    'cornell' => PageBackground.cornell,
    'todo' => PageBackground.todo,
    'music' => PageBackground.music,
    'isometric' => PageBackground.isometric,
    _ => PageBackground.blank,
  };

  String get wire => name;
}

enum TextAlignment {
  left,
  center,
  right;

  static TextAlignment parse(String? value) => switch (value) {
    'center' => TextAlignment.center,
    'right' => TextAlignment.right,
    _ => TextAlignment.left,
  };
}

/// Optional semantic surface tint for [TextElement] cards (Mindmaps & Study
/// Boards). Serialized additively into `elements.data_json` (`cardTint`) and
/// omitted when [CardTint.none] for 100% backward compatibility.
enum CardTint {
  none,
  paper,
  amber,
  sage,
  sky,
  lavender,
  rose;

  static CardTint parse(String? value) => switch (value) {
    'paper' => CardTint.paper,
    'amber' => CardTint.amber,
    'sage' => CardTint.sage,
    'sky' => CardTint.sky,
    'lavender' => CardTint.lavender,
    'rose' => CardTint.rose,
    _ => CardTint.none,
  };

  /// Suggests a semantic tint matching a book highlighter [color], or [paper].
  static CardTint fromAccentColor(Color? color) {
    if (color == null) return CardTint.paper;
    final r = (color.r * 255).round();
    final g = (color.g * 255).round();
    final b = (color.b * 255).round();
    if (g > r + 20 && g >= b) return CardTint.sage;
    if (b > r + 25 && b > g) return CardTint.sky;
    if (r > g + 35 && b > g + 20) return CardTint.lavender;
    if (r > g + 45 && r > b + 30) return CardTint.rose;
    if (r >= 170 && g >= 110 && b < 140) return CardTint.amber;
    return CardTint.paper;
  }

  Color fillColor({required bool darkSurface}) => switch (this) {
    CardTint.none => const Color(0x00000000),
    CardTint.paper => darkSurface
        ? const Color(0xFF2B2D33)
        : const Color(0xFFFFFDF8),
    CardTint.amber => darkSurface
        ? const Color(0xFF3A2E20)
        : const Color(0xFFFFF5E4),
    CardTint.sage => darkSurface
        ? const Color(0xFF21342A)
        : const Color(0xFFEEF7F0),
    CardTint.sky => darkSurface
        ? const Color(0xFF1F2E3E)
        : const Color(0xFFEEF5FD),
    CardTint.lavender => darkSurface
        ? const Color(0xFF2F283E)
        : const Color(0xFFF4F0FC),
    CardTint.rose => darkSurface
        ? const Color(0xFF3C262B)
        : const Color(0xFFFDF0F2),
  };

  Color borderColor({required bool darkSurface}) => switch (this) {
    CardTint.none => const Color(0x00000000),
    CardTint.paper => darkSurface
        ? const Color(0xFF474A54)
        : const Color(0xFFDCD3C5),
    CardTint.amber => darkSurface
        ? const Color(0xFF8C6434)
        : const Color(0xFFE3BD8A),
    CardTint.sage => darkSurface
        ? const Color(0xFF437A5D)
        : const Color(0xFFAAD2B7),
    CardTint.sky => darkSurface
        ? const Color(0xFF436B94)
        : const Color(0xFFA8C8EA),
    CardTint.lavender => darkSurface
        ? const Color(0xFF6A5796)
        : const Color(0xFFC8B8E8),
    CardTint.rose => darkSurface
        ? const Color(0xFF8F4C5A)
        : const Color(0xFFE6B3BE),
  };
}

/// Returns the inner text layout rect for a [TextElement] with [bounds] and
/// [tint]. Shared across painting, `[[Wiki-Link]]` hit-testing, `- [ ]` task
/// checkbox hit-testing, inline editing, and `fitTextElementToContent` so all
/// coordinate systems stay pixel-synchronized!
Rect cardTextContentRect(Rect bounds, CardTint tint) {
  if (tint == CardTint.none || bounds.width <= 12 || bounds.height <= 12) {
    return bounds;
  }
  final padX = math.min(10.0, bounds.width * 0.14);
  final padY = math.min(8.0, bounds.height * 0.14);
  return Rect.fromLTRB(
    bounds.left + padX,
    bounds.top + padY,
    bounds.right - padX,
    bounds.bottom - padY,
  );
}

/// Alignment operation applied to a multi-element selection.
enum SelectionAlign {
  left,
  centerHorizontal,
  right,
  top,
  centerVertical,
  bottom,
}

enum BrushKind {
  ballpoint,
  fountain,
  brush,
  marker,
  pencil,
  dashed,
  tape;

  static BrushKind parse(String? raw) => switch (raw) {
    'fountain' => BrushKind.fountain,
    'brush' => BrushKind.brush,
    'marker' => BrushKind.marker,
    'pencil' => BrushKind.pencil,
    'dashed' => BrushKind.dashed,
    'tape' => BrushKind.tape,
    _ => BrushKind.ballpoint,
  };
}

class PaperSpec {
  const PaperSpec({
    required this.preset,
    required this.width,
    required this.height,
    required this.landscape,
    required this.background,
  });

  final String preset;
  final double width;
  final double height;
  final bool landscape;
  final PageBackground background;

  static const List<String> presetNames = ['A4', 'A5', 'B5', 'Letter', 'Legal'];

  static Size presetSize(String preset) => switch (preset) {
    'A5' => const Size(419.528, 595.276),
    'B5' => const Size(498.898, 708.661),
    'Letter' => const Size(612, 792),
    'Legal' => const Size(612, 1008),
    _ => const Size(595.276, 841.89),
  };

  static PaperSpec forRequest({
    String preset = 'A4',
    bool landscape = false,
    PageBackground background = PageBackground.blank,
  }) {
    final size = presetSize(preset);
    return PaperSpec(
      preset: preset,
      width: landscape ? size.height : size.width,
      height: landscape ? size.width : size.height,
      landscape: landscape,
      background: background,
    );
  }

  factory PaperSpec.fromJson(Map<String, dynamic> json) => PaperSpec(
    preset: readString(json['preset'], 'A4'),
    width: readDouble(json['width'], 595.276),
    height: readDouble(json['height'], 841.89),
    landscape: readBool(json['landscape']),
    background: PageBackground.parse(readString(json['background'])),
  );

  Map<String, dynamic> toJson() => {
    'preset': preset,
    'width': width,
    'height': height,
    'landscape': landscape,
    'background': background.wire,
  };

  Size get size => Size(width, height);
}

class BrushSettings {
  const BrushSettings({required this.penCurve, required this.highlighterCurve});

  final List<Offset> penCurve;
  final List<Offset> highlighterCurve;

  static const List<Offset> defaultCurve = [
    Offset(0, 0),
    Offset(0.25, 0.25),
    Offset(0.5, 0.5),
    Offset(0.75, 0.75),
    Offset(1, 1),
  ];

  factory BrushSettings.defaults() => const BrushSettings(
    penCurve: defaultCurve,
    highlighterCurve: defaultCurve,
  );

  List<Offset> curveFor(bool highlighter) =>
      highlighter ? highlighterCurve : penCurve;

  BrushSettings copyWith({List<Offset>? penCurve, List<Offset>? highlighterCurve}) =>
      BrushSettings(
        penCurve: penCurve ?? this.penCurve,
        highlighterCurve: highlighterCurve ?? this.highlighterCurve,
      );

  factory BrushSettings.fromJson(Map<String, dynamic> json) {
    List<Offset> readCurve(dynamic raw) {
      final points = <Offset>[];
      for (final item in asList(raw)) {
        if (item is List && item.length >= 2 && item[0] is num && item[1] is num) {
          points.add(
            Offset(
              (item[0] as num).toDouble().clamp(0, 1),
              (item[1] as num).toDouble().clamp(0, 1),
            ),
          );
        }
      }
      if (points.length < 2) return defaultCurve;
      points.sort((a, b) => a.dx.compareTo(b.dx));
      points[0] = Offset(0, points.first.dy);
      points[points.length - 1] = Offset(1, points.last.dy);
      return List.unmodifiable(points);
    }

    return BrushSettings(
      penCurve: readCurve(asMap(json['pen'])['curve']),
      highlighterCurve: readCurve(asMap(json['highlighter'])['curve']),
    );
  }

  Map<String, dynamic> toJson() => {
    'pen': {
      'curve': [
        for (final p in penCurve) [p.dx, p.dy],
      ],
    },
    'highlighter': {
      'curve': [
        for (final p in highlighterCurve) [p.dx, p.dy],
      ],
    },
  };
}

class BookInfo {
  const BookInfo({
    required this.format,
    required this.mime,
    required this.assetId,
    required this.pageCount,
    required this.title,
    required this.author,
    required this.vector,
    required this.vectorFallbackReason,
    required this.encrypted,
  });

  final String format;
  final String mime;
  final String assetId;
  final int pageCount;
  final String title;
  final String author;
  final String vector;
  final String vectorFallbackReason;
  final bool encrypted;

  bool get isPdf => format == 'pdf';
  bool get supportsVector => (vector == 'rgba' || vector == 'svg') && !encrypted;

  factory BookInfo.fromJson(Map<String, dynamic> json) => BookInfo(
    format: readString(json['format'], 'pdf'),
    mime: readString(json['mime'], 'application/pdf'),
    assetId: readString(json['assetId']),
    pageCount: readInt(json['pageCount']),
    title: readString(json['title']),
    author: readString(json['author']),
    vector: readString(json['vector'], 'raster'),
    vectorFallbackReason: readString(json['vectorFallbackReason']),
    encrypted: readBool(json['encrypted']),
  );

  Map<String, dynamic> toJson() => {
    'format': format,
    'mime': mime,
    'assetId': assetId,
    'pageCount': pageCount,
    'title': title,
    'author': author,
    'vector': vector,
    if (vectorFallbackReason.isNotEmpty) 'vectorFallbackReason': vectorFallbackReason,
    'encrypted': encrypted,
  };
}

class DocumentMeta {
  const DocumentMeta({
    required this.id,
    required this.title,
    required this.kind,
    required this.createdAt,
    required this.updatedAt,
    required this.paper,
    required this.brushes,
    required this.book,
  });

  final String id;
  final String title;
  final DocumentKind kind;
  final int createdAt;
  final int updatedAt;
  final PaperSpec paper;
  final BrushSettings brushes;
  final BookInfo? book;

  bool get isBook => kind == DocumentKind.book;
  bool get isInfinite => kind == DocumentKind.infinite;

  factory DocumentMeta.fromJson(Map<String, dynamic> json) => DocumentMeta(
    id: readString(json['id']),
    title: readString(json['title'], 'Untitled'),
    kind: DocumentKind.parse(readNullableString(json['kind'])),
    createdAt: readInt(json['createdAt']),
    updatedAt: readInt(json['updatedAt']),
    paper: PaperSpec.fromJson(asMap(json['paper'])),
    brushes: BrushSettings.fromJson(asMap(json['brushes'])),
    book: json['book'] is Map ? BookInfo.fromJson(asMap(json['book'])) : null,
  );

  DocumentMeta copyWith({
    String? title,
    int? updatedAt,
    PaperSpec? paper,
    BrushSettings? brushes,
  }) => DocumentMeta(
    id: id,
    title: title ?? this.title,
    kind: kind,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    paper: paper ?? this.paper,
    brushes: brushes ?? this.brushes,
    book: book,
  );
}

class PageMargins {
  const PageMargins({
    this.top = 0,
    this.right = 0,
    this.bottom = 0,
    this.left = 0,
  });

  static const PageMargins zero = PageMargins();
  static const double maxSidePt = 1200.0;

  final double top;
  final double right;
  final double bottom;
  final double left;

  bool get isZero => top == 0 && right == 0 && bottom == 0 && left == 0;

  double expandedWidth(double pageWidth) => pageWidth + left + right;
  double expandedHeight(double pageHeight) => pageHeight + top + bottom;

  Rect expandedRect(double pageWidth, double pageHeight) =>
      Rect.fromLTRB(-left, -top, pageWidth + right, pageHeight + bottom);

  static double _clampSide(dynamic raw) {
    final value = readDouble(raw, 0);
    if (!value.isFinite || value <= 0) return 0;
    return value.clamp(0.0, maxSidePt).toDouble();
  }

  factory PageMargins.fromJson(dynamic raw) {
    if (raw is! Map) return PageMargins.zero;
    final map = asMap(raw);
    final t = _clampSide(map['top']);
    final r = _clampSide(map['right']);
    final b = _clampSide(map['bottom']);
    final l = _clampSide(map['left']);
    if (t == 0 && r == 0 && b == 0 && l == 0) return PageMargins.zero;
    return PageMargins(top: t, right: r, bottom: b, left: l);
  }

  Map<String, dynamic> toJson() => {
    'top': top,
    'right': right,
    'bottom': bottom,
    'left': left,
  };

  PageMargins copyWith({
    double? top,
    double? right,
    double? bottom,
    double? left,
  }) => PageMargins(
    top: top ?? this.top,
    right: right ?? this.right,
    bottom: bottom ?? this.bottom,
    left: left ?? this.left,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PageMargins &&
          top == other.top &&
          right == other.right &&
          bottom == other.bottom &&
          left == other.left;

  @override
  int get hashCode => Object.hash(top, right, bottom, left);
}

class EpubReflowPage {
  const EpubReflowPage({
    required this.pageCount,
    required this.pageIndex,
    required this.width,
    required this.height,
    this.svg = '',
    required this.text,
  });

  final int pageCount;
  final int pageIndex;
  final double width;
  final double height;
  final String svg;
  final String text;

  factory EpubReflowPage.fromJson(Map<String, dynamic> json) => EpubReflowPage(
    pageCount: readInt(json['pageCount'], 1),
    pageIndex: readInt(json['pageIndex'], 0),
    width: readDouble(json['width'], 420),
    height: readDouble(json['height'], 680),
    svg: readString(json['svg']),
    text: readString(json['text']),
  );
}

class EpubAnnotationModel {
  const EpubAnnotationModel({
    required this.id,
    required this.documentId,
    required this.chapterIndex,
    required this.startOffset,
    required this.endOffset,
    required this.quoteExact,
    this.quotePrefix = '',
    this.quoteSuffix = '',
    this.color = '#FFE066',
    this.noteMarkdown = '',
    this.createdAt = 0,
    this.updatedAt = 0,
  });

  final String id;
  final String documentId;
  final int chapterIndex;
  final int startOffset;
  final int endOffset;
  final String quoteExact;
  final String quotePrefix;
  final String quoteSuffix;
  final String color;
  final String noteMarkdown;
  final int createdAt;
  final int updatedAt;

  static String _parseEpubColor(dynamic raw) {
    if (raw is String && raw.trim().isNotEmpty) return raw.trim();
    if (raw is int) {
      final rgb = raw & 0xFFFFFF;
      return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
    }
    return '#FFE066';
  }

  factory EpubAnnotationModel.fromJson(Map<String, dynamic> json) =>
      EpubAnnotationModel(
        id: readString(json['id']),
        documentId: readString(json['documentId']),
        chapterIndex: readInt(json['chapterIndex']),
        startOffset: readInt(json['startOffset']),
        endOffset: readInt(json['endOffset']),
        quoteExact: readString(json['quoteExact']),
        quotePrefix: readString(json['quotePrefix']),
        quoteSuffix: readString(json['quoteSuffix']),
        color: _parseEpubColor(json['color']),
        noteMarkdown: readString(json['noteMarkdown']),
        createdAt: readInt(json['createdAt']),
        updatedAt: readInt(json['updatedAt']),
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'documentId': documentId,
    'chapterIndex': chapterIndex,
    'startOffset': startOffset,
    'endOffset': endOffset,
    'quoteExact': quoteExact,
    'quotePrefix': quotePrefix,
    'quoteSuffix': quoteSuffix,
    'color': color,
    'noteMarkdown': noteMarkdown,
  };
}

class BookIndexStatus {
  const BookIndexStatus({
    required this.documentId,
    required this.status,
    required this.indexedPages,
    required this.totalPages,
    required this.done,
  });

  final String documentId;
  final String status;
  final int indexedPages;
  final int totalPages;
  final bool done;

  factory BookIndexStatus.fromJson(Map<String, dynamic> json) => BookIndexStatus(
    documentId: readString(json['documentId']),
    status: readString(json['status'], 'done'),
    indexedPages: readInt(json['indexedPages']),
    totalPages: readInt(json['totalPages']),
    done: readBool(json['done'], readString(json['status']) == 'done'),
  );
}

class PageSummary {
  const PageSummary({
    required this.id,
    required this.index,
    required this.width,
    required this.height,
    required this.background,
    required this.isNotePage,
    required this.sourceIndex,
    required this.sourceAssetId,
    required this.hasBody,
    this.annotationCount = 0,
    this.margins = PageMargins.zero,
    this.title = '',
  });

  final String id;
  final int index;
  final double width;
  final double height;
  final PageBackground background;
  final bool isNotePage;
  final int? sourceIndex;
  final String? sourceAssetId;
  final bool hasBody;
  final int annotationCount;
  final PageMargins margins;
  final String title;

  Size get size => Size(width, height);
  double get expandedWidth => margins.expandedWidth(width);
  double get expandedHeight => margins.expandedHeight(height);
  Size get expandedSize => Size(expandedWidth, expandedHeight);

  factory PageSummary.fromJson(Map<String, dynamic> json) => PageSummary(
    id: readString(json['id']),
    index: readInt(json['index']),
    width: readDouble(json['width'], 595.276),
    height: readDouble(json['height'], 841.89),
    background: PageBackground.parse(readNullableString(json['background'])),
    isNotePage: readBool(json['isNotePage']),
    sourceIndex: readNullableInt(json['sourceIndex']),
    sourceAssetId: readNullableString(json['sourceAssetId']),
    hasBody: readBool(json['hasBody']),
    annotationCount: _readAnnotationCount(json['annotationCount']),
    margins: PageMargins.fromJson(json['margins']),
    title: readString(json['title']),
  );

  PageSummary copyWith({
    int? index,
    PageBackground? background,
    bool? hasBody,
    int? annotationCount,
    PageMargins? margins,
    String? title,
  }) => PageSummary(
    id: id,
    index: index ?? this.index,
    width: width,
    height: height,
    background: background ?? this.background,
    isNotePage: isNotePage,
    sourceIndex: sourceIndex,
    sourceAssetId: sourceAssetId,
    hasBody: hasBody ?? this.hasBody,
    annotationCount: annotationCount ?? this.annotationCount,
    margins: margins ?? this.margins,
    title: title ?? this.title,
  );
}

class BodyText {
  const BodyText({
    required this.markdown,
    this.fontSize = 16,
    this.lineHeight = 1.5,
    this.color = const Color(0xFF2B2A27),
    this.align = TextAlignment.left,
    this.opacity = 1,
    this.x = 48,
    this.y = 48,
    this.w = 499.276,
    this.h = 745.89,
  });

  final String markdown;
  final double fontSize;
  final double lineHeight;
  final Color color;
  final TextAlignment align;
  final double opacity;
  final double x;
  final double y;
  final double w;
  final double h;

  factory BodyText.fromJson(Map<String, dynamic> json) => BodyText(
    markdown: readString(json['markdown']),
    fontSize: readDouble(json['fontSize'], 16),
    lineHeight: readDouble(json['lineHeight'], 1.5),
    color: colorFromHex(readString(json['color'], '#222222')),
    align: TextAlignment.parse(readNullableString(json['align'])),
    opacity: readDouble(json['opacity'], 1),
    x: readDouble(json['x'], 48),
    y: readDouble(json['y'], 48),
    w: readDouble(json['w'], 499.276),
    h: readDouble(json['h'], 745.89),
  );

  Map<String, dynamic> toJson() => {
    'type': 'text',
    'layoutMode': 'body',
    'markdown': markdown,
    'fontSize': fontSize,
    'lineHeight': lineHeight,
    'color': colorToHex(color),
    'align': align.name,
    'opacity': opacity,
    'x': x,
    'y': y,
    'w': w,
    'h': h,
  };

  BodyText copyWith({
    String? markdown,
    double? fontSize,
    double? lineHeight,
    Color? color,
    TextAlignment? align,
    double? opacity,
    double? x,
    double? y,
    double? w,
    double? h,
  }) => BodyText(
    markdown: markdown ?? this.markdown,
    fontSize: fontSize ?? this.fontSize,
    lineHeight: lineHeight ?? this.lineHeight,
    color: color ?? this.color,
    align: align ?? this.align,
    opacity: opacity ?? this.opacity,
    x: x ?? this.x,
    y: y ?? this.y,
    w: w ?? this.w,
    h: h ?? this.h,
  );
}

class StrokePoint {
  const StrokePoint(this.offset, [this.pressure = 1]);

  final Offset offset;
  final double pressure;

  List<double> toJson() => [offset.dx, offset.dy, pressure];

  static StrokePoint? tryParse(dynamic raw) {
    if (raw is! List || raw.length < 2 || raw[0] is! num || raw[1] is! num) {
      return null;
    }
    final dx = (raw[0] as num).toDouble();
    final dy = (raw[1] as num).toDouble();
    if (!dx.isFinite || !dy.isFinite) return null;
    final rawPressure = raw.length > 2 && raw[2] is num
        ? (raw[2] as num).toDouble()
        : 1.0;
    return StrokePoint(
      Offset(dx, dy),
      rawPressure.isFinite ? rawPressure : 1.0,
    );
  }

  factory StrokePoint.fromJson(dynamic raw) {
    final point = tryParse(raw);
    if (point == null) {
      throw const FormatException('Invalid stroke point');
    }
    return point;
  }
}

List<StrokePoint> _parseStrokePoints(dynamic raw) {
  final points = <StrokePoint>[];
  for (final item in asList(raw)) {
    final point = StrokePoint.tryParse(item);
    if (point != null) points.add(point);
  }
  return points;
}

double normalizeElementRotation(double degrees) {
  if (!degrees.isFinite) return 0;
  var mod = degrees % 360.0;
  if (mod < 0) mod += 360.0;
  if (mod >= 360.0 || mod < 1e-9 || (360.0 - mod) < 1e-9) return 0;
  return mod;
}

Offset _rotatePointAround(Offset point, Offset pivot, double radians) {
  final cosA = math.cos(radians);
  final sinA = math.sin(radians);
  final dx = point.dx - pivot.dx;
  final dy = point.dy - pivot.dy;
  return Offset(
    pivot.dx + dx * cosA - dy * sinA,
    pivot.dy + dx * sinA + dy * cosA,
  );
}

Rect _rotatedRectBounds(Rect rect, double degrees) {
  final norm = normalizeElementRotation(degrees);
  if (norm < 1e-4 || (360.0 - norm) < 1e-4) return rect;
  if ((norm - 90.0).abs() < 1e-4 || (norm - 270.0).abs() < 1e-4) {
    return Rect.fromCenter(
      center: rect.center,
      width: rect.height,
      height: rect.width,
    );
  }
  final rad = norm * math.pi / 180.0;
  final cosA = math.cos(rad).abs();
  final sinA = math.sin(rad).abs();
  return Rect.fromCenter(
    center: rect.center,
    width: rect.width * cosA + rect.height * sinA,
    height: rect.width * sinA + rect.height * cosA,
  );
}

sealed class CanvasElement {
  const CanvasElement({required this.id});
  final String id;

  String get type;
  double get opacity;
  Map<String, dynamic> toJson();

  Rect get bounds;

  /// Visible bounds after element transforms (e.g. rotation).
  Rect get visualBounds => bounds;
  Offset get position;
  CanvasElement translated(Offset delta);
  CanvasElement scaled(Rect from, Rect to);
  CanvasElement rotated(Offset pivot, double radians);

  static CanvasElement? tryFromJson(Map<String, dynamic> json) {
    final id = readString(json['id']);
    switch (readString(json['type'])) {
      case 'stroke':
        return StrokeElement.fromJson(json, id: id);
      case 'text':
        return TextElement.fromJson(json, id: id);
      case 'image':
        return ImageElement.fromJson(json, id: id);
      case 'attachment':
        return AttachmentElement.fromJson(json, id: id);
      default:
        return null;
    }
  }

  static CanvasElement fromJson(Map<String, dynamic> json) {
    final element = tryFromJson(json);
    if (element == null) {
      throw FormatException('Unknown element type: ${json['type']}');
    }
    return element;
  }
}

List<CanvasElement> _parseElements(dynamic raw) {
  final elements = <CanvasElement>[];
  for (final item in asList(raw)) {
    if (item is! Map) continue;
    final element = CanvasElement.tryFromJson(asMap(item));
    if (element != null) elements.add(element);
  }
  return elements;
}

class StrokeElement extends CanvasElement {
  StrokeElement({
    required super.id,
    required this.color,
    required this.width,
    required this.opacity,
    required this.highlighter,
    required List<StrokePoint> points,
    this.brush = BrushKind.ballpoint,
    this.fromElementId,
    this.toElementId,
  }) : points = List.unmodifiable(points);

  final Color color;
  final double width;
  @override
  final double opacity;
  final bool highlighter;
  final List<StrokePoint> points;
  final BrushKind brush;

  /// Optional source element ID for live auto-routing Study Board connectors.
  final String? fromElementId;

  /// Optional target element ID for live auto-routing Study Board connectors.
  final String? toElementId;

  bool get isConnector =>
      fromElementId != null &&
      fromElementId!.isNotEmpty &&
      toElementId != null &&
      toElementId!.isNotEmpty;

  @override
  String get type => 'stroke';

  @override
  late final Rect bounds = _computeBounds();

  Rect _computeBounds() {
    if (points.isEmpty) return Rect.zero;
    var minX = double.infinity, minY = double.infinity;
    var maxX = -double.infinity, maxY = -double.infinity;
    for (final point in points) {
      final o = point.offset;
      if (o.dx < minX) minX = o.dx;
      if (o.dy < minY) minY = o.dy;
      if (o.dx > maxX) maxX = o.dx;
      if (o.dy > maxY) maxY = o.dy;
    }
    // Peak pressure width reaches 1.3 * width (radius 0.65 * width);
    // Study Tape renders at max(12.0, width * 2.6) -> half-width max(6.0, width * 1.3).
    final pad = (!highlighter && brush == BrushKind.tape)
        ? math.max(6.0, width * 1.3) + 3
        : width * 0.65 + 3;
    return Rect.fromLTRB(minX - pad, minY - pad, maxX + pad, maxY + pad);
  }

  @override
  Offset get position => points.isEmpty ? Offset.zero : points.first.offset;

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type,
    'color': colorToHex(color),
    'width': width,
    'opacity': opacity,
    'highlighter': highlighter,
    if (brush != BrushKind.ballpoint) 'brush': brush.name,
    if (fromElementId != null && fromElementId!.isNotEmpty)
      'fromElementId': fromElementId,
    if (toElementId != null && toElementId!.isNotEmpty)
      'toElementId': toElementId,
    'points': [for (final p in points) p.toJson()],
  };

  factory StrokeElement.fromJson(Map<String, dynamic> json, {String? id}) => StrokeElement(
    id: id ?? readString(json['id']),
    color: colorFromHex(readString(json['color'], '#222222')),
    width: readDouble(json['width'], 2),
    opacity: readDouble(json['opacity'], 1),
    highlighter: readBool(json['highlighter']),
    brush: BrushKind.parse(readNullableString(json['brush'])),
    fromElementId: readNullableString(json['fromElementId']),
    toElementId: readNullableString(json['toElementId']),
    points: _parseStrokePoints(json['points']),
  );

  StrokeElement copyWith({
    Color? color,
    double? width,
    double? opacity,
    bool? highlighter,
    BrushKind? brush,
    List<StrokePoint>? points,
    String? fromElementId,
    String? toElementId,
    bool clearConnector = false,
  }) => StrokeElement(
    id: id,
    color: color ?? this.color,
    width: width ?? this.width,
    opacity: opacity ?? this.opacity,
    highlighter: highlighter ?? this.highlighter,
    brush: brush ?? this.brush,
    fromElementId: clearConnector ? null : (fromElementId ?? this.fromElementId),
    toElementId: clearConnector ? null : (toElementId ?? this.toElementId),
    points: points ?? this.points,
  );

  @override
  StrokeElement translated(Offset delta) => copyWith(
    points: [for (final p in points) StrokePoint(p.offset + delta, p.pressure)],
  );

  @override
  StrokeElement rotated(Offset pivot, double radians) {
    if (!radians.isFinite || radians.abs() < 1e-7) return this;
    final cosA = math.cos(radians);
    final sinA = math.sin(radians);
    return copyWith(
      points: [
        for (final p in points)
          StrokePoint(
            Offset(
              pivot.dx + (p.offset.dx - pivot.dx) * cosA - (p.offset.dy - pivot.dy) * sinA,
              pivot.dy + (p.offset.dx - pivot.dx) * sinA + (p.offset.dy - pivot.dy) * cosA,
            ),
            p.pressure,
          ),
      ],
    );
  }

  @override
  StrokeElement scaled(Rect from, Rect to) {
    if (from.width <= 0 || from.height <= 0) return this;
    final sx = to.width / from.width;
    final sy = to.height / from.height;
    return copyWith(
      width: width * ((sx + sy) / 2).clamp(0.05, 100),
      points: [
        for (final p in points)
          StrokePoint(
            Offset(
              to.left + (p.offset.dx - from.left) * sx,
              to.top + (p.offset.dy - from.top) * sy,
            ),
            p.pressure,
          ),
      ],
    );
  }
}

class TextElement extends CanvasElement {
  const TextElement({
    required super.id,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    required this.markdown,
    this.fontSize = 16,
    this.lineHeight = 1.5,
    this.color = const Color(0xFF222222),
    this.align = TextAlignment.left,
    this.rotation = 0,
    this.opacity = 1,
    this.cardTint = CardTint.none,
  });

  final double x;
  final double y;
  final double w;
  final double h;
  final String markdown;
  final double fontSize;
  final double lineHeight;
  final Color color;
  final TextAlignment align;
  final double rotation;
  @override
  final double opacity;
  final CardTint cardTint;

  @override
  String get type => 'text';

  @override
  Rect get bounds => Rect.fromLTWH(x, y, w, h);

  @override
  Rect get visualBounds => _rotatedRectBounds(bounds, rotation);

  @override
  Offset get position => Offset(x, y);

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type,
    'x': x,
    'y': y,
    'w': w,
    'h': h,
    'markdown': markdown,
    'fontSize': fontSize,
    'lineHeight': lineHeight,
    'color': colorToHex(color),
    'align': align.name,
    if (normalizeElementRotation(rotation) != 0)
      'rotation': normalizeElementRotation(rotation),
    'opacity': opacity,
    if (cardTint != CardTint.none) 'cardTint': cardTint.name,
  };

  factory TextElement.fromJson(Map<String, dynamic> json, {String? id}) => TextElement(
    id: id ?? readString(json['id']),
    x: readDouble(json['x'], 40),
    y: readDouble(json['y'], 40),
    w: readDouble(json['w'], 240),
    h: readDouble(json['h'], 120),
    markdown: readString(json['markdown']),
    fontSize: readDouble(json['fontSize'], 16),
    lineHeight: readDouble(json['lineHeight'], 1.5),
    color: colorFromHex(readString(json['color'], '#222222')),
    align: TextAlignment.parse(readNullableString(json['align'])),
    rotation: readDouble(json['rotation'], 0),
    opacity: readDouble(json['opacity'], 1),
    cardTint: CardTint.parse(readNullableString(json['cardTint'])),
  );

  TextElement copyWith({
    double? x,
    double? y,
    double? w,
    double? h,
    String? markdown,
    double? fontSize,
    double? lineHeight,
    Color? color,
    TextAlignment? align,
    double? rotation,
    double? opacity,
    CardTint? cardTint,
  }) => TextElement(
    id: id,
    x: x ?? this.x,
    y: y ?? this.y,
    w: w ?? this.w,
    h: h ?? this.h,
    markdown: markdown ?? this.markdown,
    fontSize: fontSize ?? this.fontSize,
    lineHeight: lineHeight ?? this.lineHeight,
    color: color ?? this.color,
    align: align ?? this.align,
    rotation: rotation ?? this.rotation,
    opacity: opacity ?? this.opacity,
    cardTint: cardTint ?? this.cardTint,
  );

  @override
  TextElement translated(Offset delta) => copyWith(x: x + delta.dx, y: y + delta.dy);

  @override
  TextElement rotated(Offset pivot, double radians) {
    if (!radians.isFinite || radians.abs() < 1e-7) return this;
    final nextCenter = _rotatePointAround(bounds.center, pivot, radians);
    final nextRot = normalizeElementRotation(rotation + radians * 180.0 / math.pi);
    return copyWith(
      x: nextCenter.dx - w / 2,
      y: nextCenter.dy - h / 2,
      rotation: nextRot,
    );
  }

  @override
  TextElement scaled(Rect from, Rect to) {
    if (from.width <= 0 || from.height <= 0) return this;
    final sx = to.width / from.width;
    final sy = to.height / from.height;
    final visual = visualBounds;
    final center = Offset(
      to.left + (visual.center.dx - from.left) * sx,
      to.top + (visual.center.dy - from.top) * sy,
    );
    final norm = normalizeElementRotation(rotation);
    final isAxis = norm < 1e-4 || (360.0 - norm) < 1e-4 || (norm - 180.0).abs() < 1e-4;
    final isQuarter = (norm - 90.0).abs() < 1e-4 || (norm - 270.0).abs() < 1e-4;
    final uniform = (sx + sy) * 0.5;
    final double newW;
    final double newH;
    if (isAxis) {
      newW = w * sx;
      newH = h * sy;
    } else if (isQuarter) {
      newW = w * sy;
      newH = h * sx;
    } else {
      newW = w * uniform;
      newH = h * uniform;
    }
    return copyWith(
      x: center.dx - newW / 2,
      y: center.dy - newH / 2,
      w: newW,
      h: newH,
      fontSize: (fontSize * uniform).clamp(4.0, 200.0),
    );
  }
}

class ImageElement extends CanvasElement {
  const ImageElement({
    required super.id,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    required this.assetId,
    this.cropLeft = 0,
    this.cropTop = 0,
    this.cropRight = 1,
    this.cropBottom = 1,
    this.rotation = 0,
    this.flipH = false,
    this.flipV = false,
    this.opacity = 1,
  });

  final double x;
  final double y;
  final double w;
  final double h;
  final String assetId;
  final double cropLeft;
  final double cropTop;
  final double cropRight;
  final double cropBottom;
  final double rotation;
  final bool flipH;
  final bool flipV;
  @override
  final double opacity;

  Rect get crop => Rect.fromLTRB(cropLeft, cropTop, cropRight, cropBottom);

  @override
  String get type => 'image';

  @override
  Rect get bounds => Rect.fromLTWH(x, y, w, h);

  @override
  Rect get visualBounds => _rotatedRectBounds(bounds, rotation);

  @override
  Offset get position => Offset(x, y);

  @override
  Map<String, dynamic> toJson() {
    final norm = normalizeElementRotation(rotation);
    return {
      'id': id,
      'type': type,
      'assetId': assetId,
      'x': x,
      'y': y,
      'w': w,
      'h': h,
      'cropLeft': cropLeft,
      'cropTop': cropTop,
      'cropRight': cropRight,
      'cropBottom': cropBottom,
      'rotation': norm == norm.roundToDouble() ? norm.round() : norm,
      'flipH': flipH,
      'flipV': flipV,
      'opacity': opacity,
    };
  }

  factory ImageElement.fromJson(Map<String, dynamic> json, {String? id}) => ImageElement(
    id: id ?? readString(json['id']),
    x: readDouble(json['x']),
    y: readDouble(json['y']),
    w: readDouble(json['w'], 200),
    h: readDouble(json['h'], 150),
    assetId: readString(json['assetId']),
    cropLeft: readDouble(json['cropLeft'], 0),
    cropTop: readDouble(json['cropTop'], 0),
    cropRight: readDouble(json['cropRight'], 1),
    cropBottom: readDouble(json['cropBottom'], 1),
    rotation: readDouble(json['rotation'], 0),
    flipH: readBool(json['flipH']),
    flipV: readBool(json['flipV']),
    opacity: readDouble(json['opacity'], 1),
  );

  ImageElement copyWith({
    double? x,
    double? y,
    double? w,
    double? h,
    String? assetId,
    double? cropLeft,
    double? cropTop,
    double? cropRight,
    double? cropBottom,
    double? rotation,
    bool? flipH,
    bool? flipV,
    double? opacity,
  }) => ImageElement(
    id: id,
    x: x ?? this.x,
    y: y ?? this.y,
    w: w ?? this.w,
    h: h ?? this.h,
    assetId: assetId ?? this.assetId,
    cropLeft: cropLeft ?? this.cropLeft,
    cropTop: cropTop ?? this.cropTop,
    cropRight: cropRight ?? this.cropRight,
    cropBottom: cropBottom ?? this.cropBottom,
    rotation: rotation ?? this.rotation,
    flipH: flipH ?? this.flipH,
    flipV: flipV ?? this.flipV,
    opacity: opacity ?? this.opacity,
  );

  @override
  ImageElement translated(Offset delta) => copyWith(x: x + delta.dx, y: y + delta.dy);

  @override
  ImageElement rotated(Offset pivot, double radians) {
    if (!radians.isFinite || radians.abs() < 1e-7) return this;
    final nextCenter = _rotatePointAround(bounds.center, pivot, radians);
    final nextRot = normalizeElementRotation(rotation + radians * 180.0 / math.pi);
    return copyWith(
      x: nextCenter.dx - w / 2,
      y: nextCenter.dy - h / 2,
      rotation: nextRot,
    );
  }

  @override
  ImageElement scaled(Rect from, Rect to) {
    if (from.width <= 0 || from.height <= 0) return this;
    final sx = to.width / from.width;
    final sy = to.height / from.height;
    final visual = visualBounds;
    final center = Offset(
      to.left + (visual.center.dx - from.left) * sx,
      to.top + (visual.center.dy - from.top) * sy,
    );
    final norm = normalizeElementRotation(rotation);
    final isQuarter = (norm - 90.0).abs() < 1e-4 || (norm - 270.0).abs() < 1e-4;
    final isAxis = norm < 1e-4 || (360.0 - norm) < 1e-4 || (norm - 180.0).abs() < 1e-4;
    final double newW;
    final double newH;
    if (isAxis) {
      newW = w * sx;
      newH = h * sy;
    } else if (isQuarter) {
      newW = visual.height * sy;
      newH = visual.width * sx;
    } else {
      final uniform = (sx + sy) * 0.5;
      newW = w * uniform;
      newH = h * uniform;
    }
    return copyWith(
      x: center.dx - newW / 2,
      y: center.dy - newH / 2,
      w: newW,
      h: newH,
    );
  }
}

class AttachmentElement extends CanvasElement {
  const AttachmentElement({
    required super.id,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    required this.assetId,
    required this.name,
    required this.mime,
    required this.size,
    this.rotation = 0,
    this.opacity = 1,
  });

  final double x;
  final double y;
  final double w;
  final double h;
  final String assetId;
  final String name;
  final String mime;
  final int size;
  final double rotation;
  @override
  final double opacity;

  @override
  String get type => 'attachment';

  @override
  Rect get bounds => Rect.fromLTWH(x, y, w, h);

  @override
  Rect get visualBounds => _rotatedRectBounds(bounds, rotation);

  @override
  Offset get position => Offset(x, y);

  @override
  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type,
    'assetId': assetId,
    'name': name,
    'mime': mime,
    'size': size,
    'x': x,
    'y': y,
    'w': w,
    'h': h,
    if (normalizeElementRotation(rotation) != 0)
      'rotation': normalizeElementRotation(rotation),
    'opacity': opacity,
  };

  factory AttachmentElement.fromJson(Map<String, dynamic> json, {String? id}) =>
      AttachmentElement(
        id: id ?? readString(json['id']),
        x: readDouble(json['x']),
        y: readDouble(json['y']),
        w: readDouble(json['w'], 240),
        h: readDouble(json['h'], 52),
        assetId: readString(json['assetId']),
        name: readString(json['name'], 'file'),
        mime: readString(json['mime'], 'application/octet-stream'),
        size: readInt(json['size']),
        rotation: readDouble(json['rotation'], 0),
        opacity: readDouble(json['opacity'], 1),
      );

  AttachmentElement copyWith({
    double? x,
    double? y,
    double? w,
    double? h,
    String? assetId,
    String? name,
    String? mime,
    int? size,
    double? rotation,
    double? opacity,
  }) => AttachmentElement(
    id: id,
    x: x ?? this.x,
    y: y ?? this.y,
    w: w ?? this.w,
    h: h ?? this.h,
    assetId: assetId ?? this.assetId,
    name: name ?? this.name,
    mime: mime ?? this.mime,
    size: size ?? this.size,
    rotation: rotation ?? this.rotation,
    opacity: opacity ?? this.opacity,
  );

  @override
  AttachmentElement translated(Offset delta) => copyWith(x: x + delta.dx, y: y + delta.dy);

  @override
  AttachmentElement rotated(Offset pivot, double radians) {
    if (!radians.isFinite || radians.abs() < 1e-7) return this;
    final nextCenter = _rotatePointAround(bounds.center, pivot, radians);
    final nextRot = normalizeElementRotation(rotation + radians * 180.0 / math.pi);
    return copyWith(
      x: nextCenter.dx - w / 2,
      y: nextCenter.dy - h / 2,
      rotation: nextRot,
    );
  }

  @override
  AttachmentElement scaled(Rect from, Rect to) {
    if (from.width <= 0 || from.height <= 0) return this;
    final sx = to.width / from.width;
    final sy = to.height / from.height;
    final visual = visualBounds;
    final center = Offset(
      to.left + (visual.center.dx - from.left) * sx,
      to.top + (visual.center.dy - from.top) * sy,
    );
    final uniform = (sx + sy) * 0.5;
    final norm = normalizeElementRotation(rotation);
    final isAxis = norm < 1e-4 || (360.0 - norm) < 1e-4 || (norm - 180.0).abs() < 1e-4;
    final isQuarter = (norm - 90.0).abs() < 1e-4 || (norm - 270.0).abs() < 1e-4;
    final double newW;
    final double newH;
    if (isAxis) {
      newW = w * sx;
      newH = h * sy;
    } else if (isQuarter) {
      newW = w * sy;
      newH = h * sx;
    } else {
      newW = w * uniform;
      newH = h * uniform;
    }
    return copyWith(
      x: center.dx - newW / 2,
      y: center.dy - newH / 2,
      w: newW,
      h: newH,
    );
  }
}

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
