import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Rect, Size;

export 'editor_preferences.dart';
export 'reader_models.dart';
export 'reading_preferences.dart';
export 'study_models.dart';
export 'todo_memo_models.dart';

part 'canvas_element_models.dart';
part 'page_summary_models.dart';

const Object _unset = Object();

double readDouble(dynamic value, [double fallback = 0]) =>
    value is num ? value.toDouble() : fallback;

int readInt(dynamic value, [int fallback = 0]) =>
    value is num ? value.toInt() : fallback;

String readString(dynamic value, [String fallback = '']) =>
    value is String ? value : fallback;

bool readBool(dynamic value, [bool fallback = false]) =>
    value is bool ? value : fallback;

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

({double x, double y, double rotation})? _rotatedElementState({
  required double rotation,
  required Offset pivot,
  required double radians,
  required Rect bounds,
  required double w,
  required double h,
}) {
  if (!radians.isFinite || radians.abs() < 1e-7) return null;
  final nextCenter = _rotatePointAround(bounds.center, pivot, radians);
  return (
    x: nextCenter.dx - w / 2,
    y: nextCenter.dy - h / 2,
    rotation: normalizeElementRotation(rotation + radians * 180.0 / math.pi),
  );
}

({
  double newW,
  double newH,
  Offset center,
  double uniform,
})? _scaledElementGeometry({
  required Rect from,
  required Rect to,
  required Rect visual,
  required double w,
  required double h,
  required double rotation,
  bool quarterUsesVisual = false,
}) {
  if (from.width <= 0 || from.height <= 0) return null;
  final sx = to.width / from.width;
  final sy = to.height / from.height;
  final center = Offset(
    to.left + (visual.center.dx - from.left) * sx,
    to.top + (visual.center.dy - from.top) * sy,
  );
  final norm = normalizeElementRotation(rotation);
  final isAxis =
      norm < 1e-4 || (360.0 - norm) < 1e-4 || (norm - 180.0).abs() < 1e-4;
  final isQuarter =
      (norm - 90.0).abs() < 1e-4 || (norm - 270.0).abs() < 1e-4;
  final uniform = (sx + sy) * 0.5;
  final double newW;
  final double newH;
  if (isAxis) {
    newW = w * sx;
    newH = h * sy;
  } else if (isQuarter) {
    if (quarterUsesVisual) {
      newW = visual.height * sy;
      newH = visual.width * sx;
    } else {
      newW = w * sy;
      newH = h * sx;
    }
  } else {
    newW = w * uniform;
    newH = h * uniform;
  }
  return (
    newW: newW,
    newH: newH,
    center: center,
    uniform: uniform,
  );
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
