part of 'models.dart';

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
    final next = _rotatedElementState(
      rotation: rotation,
      pivot: pivot,
      radians: radians,
      bounds: bounds,
      w: w,
      h: h,
    );
    if (next == null) return this;
    return copyWith(x: next.x, y: next.y, rotation: next.rotation);
  }

  @override
  TextElement scaled(Rect from, Rect to) {
    final geometry = _scaledElementGeometry(
      from: from,
      to: to,
      visual: visualBounds,
      w: w,
      h: h,
      rotation: rotation,
    );
    if (geometry == null) return this;
    return copyWith(
      x: geometry.center.dx - geometry.newW / 2,
      y: geometry.center.dy - geometry.newH / 2,
      w: geometry.newW,
      h: geometry.newH,
      fontSize: (fontSize * geometry.uniform).clamp(4.0, 200.0),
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
    final next = _rotatedElementState(
      rotation: rotation,
      pivot: pivot,
      radians: radians,
      bounds: bounds,
      w: w,
      h: h,
    );
    if (next == null) return this;
    return copyWith(x: next.x, y: next.y, rotation: next.rotation);
  }

  @override
  ImageElement scaled(Rect from, Rect to) {
    final geometry = _scaledElementGeometry(
      from: from,
      to: to,
      visual: visualBounds,
      w: w,
      h: h,
      rotation: rotation,
      quarterUsesVisual: true,
    );
    if (geometry == null) return this;
    return copyWith(
      x: geometry.center.dx - geometry.newW / 2,
      y: geometry.center.dy - geometry.newH / 2,
      w: geometry.newW,
      h: geometry.newH,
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
    final next = _rotatedElementState(
      rotation: rotation,
      pivot: pivot,
      radians: radians,
      bounds: bounds,
      w: w,
      h: h,
    );
    if (next == null) return this;
    return copyWith(x: next.x, y: next.y, rotation: next.rotation);
  }

  @override
  AttachmentElement scaled(Rect from, Rect to) {
    final geometry = _scaledElementGeometry(
      from: from,
      to: to,
      visual: visualBounds,
      w: w,
      h: h,
      rotation: rotation,
      quarterUsesVisual: false,
    );
    if (geometry == null) return this;
    return copyWith(
      x: geometry.center.dx - geometry.newW / 2,
      y: geometry.center.dy - geometry.newH / 2,
      w: geometry.newW,
      h: geometry.newH,
    );
  }
}

