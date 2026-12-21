import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/models.dart';

/// Workspace setting key storing user-saved custom vector stamps.
const String customStampsSettingKey = 'editor.customStamps';
const int maxCustomStamps = 12;
const int maxStrokesPerCustomStamp = 32;
const int maxCustomStampsJsonBytes = 24 * 1024;

/// A single normalized polyline stroke in unit `[0..1] × [0..1]` stamp space.
class VectorStampStroke {
  const VectorStampStroke({
    required this.points,
    this.widthScale = 1.0,
    this.colorValue,
  });

  final List<Offset> points;
  final double widthScale;
  final int? colorValue;

  Map<String, dynamic> toJson() => {
    'pts': [
      for (final p in points)
        [
          double.parse(p.dx.toStringAsFixed(4)),
          double.parse(p.dy.toStringAsFixed(4)),
        ],
    ],
    if ((widthScale - 1.0).abs() > 0.01)
      'ws': double.parse(widthScale.toStringAsFixed(2)),
    if (colorValue != null) 'c': colorValue,
  };

  static VectorStampStroke? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final ptsRaw = raw['pts'];
    if (ptsRaw is! List || ptsRaw.length < 2) return null;
    final pts = <Offset>[];
    for (final p in ptsRaw) {
      if (p is! List || p.length < 2) continue;
      final x = (p[0] as num?)?.toDouble();
      final y = (p[1] as num?)?.toDouble();
      if (x == null || y == null || !x.isFinite || !y.isFinite) continue;
      pts.add(Offset(x.clamp(0.0, 1.0), y.clamp(0.0, 1.0)));
    }
    if (pts.length < 2) return null;
    final ws = ((raw['ws'] as num?)?.toDouble() ?? 1.0).clamp(0.4, 3.0);
    final c = raw['c'] is int ? raw['c'] as int : null;
    return VectorStampStroke(points: pts, widthScale: ws, colorValue: c);
  }
}

/// Pure vector stamp definition producing Schema-v2 [StrokeElement]s — zero PNG
/// assets, infinitely crisp on canvas & vector PDF export, and freely editable,
/// recolorable, and rotatable after insertion.
class VectorStamp {
  const VectorStamp({
    required this.id,
    required this.name,
    required this.strokes,
    this.aspectRatio = 1.0,
    this.builtIn = false,
  });

  final String id;
  final String name;
  final List<VectorStampStroke> strokes;
  final double aspectRatio;
  final bool builtIn;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'ar': double.parse(aspectRatio.toStringAsFixed(3)),
    'strokes': [for (final s in strokes) s.toJson()],
  };

  static VectorStamp? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = (raw['id'] as String?)?.trim() ?? '';
    final name = (raw['name'] as String?)?.trim() ?? '';
    final strokesRaw = raw['strokes'];
    if (id.isEmpty || name.isEmpty || strokesRaw is! List) return null;
    final strokes = <VectorStampStroke>[];
    for (final s in strokesRaw.take(maxStrokesPerCustomStamp)) {
      final parsed = VectorStampStroke.fromJson(s);
      if (parsed != null) strokes.add(parsed);
    }
    if (strokes.isEmpty) return null;
    final ar = ((raw['ar'] as num?)?.toDouble() ?? 1.0).clamp(0.25, 4.0);
    return VectorStamp(
      id: id,
      name: name,
      strokes: List<VectorStampStroke>.unmodifiable(strokes),
      aspectRatio: ar,
      builtIn: false,
    );
  }
}

List<Offset> _circlePoints(
  double cx,
  double cy,
  double rx,
  double ry, {
  int steps = 28,
}) => [
  for (var i = 0; i <= steps; i++)
    Offset(
      cx + math.cos((i / steps) * math.pi * 2) * rx,
      cy + math.sin((i / steps) * math.pi * 2) * ry,
    ),
];

List<Offset> _starPoints() {
  final pts = <Offset>[];
  for (var i = 0; i <= 10; i++) {
    final r = i.isEven ? 0.46 : 0.20;
    final a = -math.pi / 2 + i * (math.pi / 5);
    pts.add(Offset(0.5 + math.cos(a) * r, 0.52 + math.sin(a) * r));
  }
  return pts;
}

/// Built-in crisp academic & study vector stamp catalog (0 binary assets).
final List<VectorStamp> builtInVectorStamps = List<VectorStamp>.unmodifiable([
  // 1. Star ★
  VectorStamp(
    id: 'builtin-star',
    name: 'star',
    builtIn: true,
    strokes: [VectorStampStroke(points: _starPoints(), widthScale: 1.1)],
  ),
  // 2. Important (!)
  VectorStamp(
    id: 'builtin-important',
    name: 'important',
    builtIn: true,
    strokes: [
      VectorStampStroke(points: _circlePoints(0.5, 0.5, 0.45, 0.45)),
      const VectorStampStroke(
        points: [Offset(0.5, 0.23), Offset(0.5, 0.58)],
        widthScale: 1.4,
      ),
      const VectorStampStroke(
        points: [Offset(0.49, 0.72), Offset(0.51, 0.75)],
        widthScale: 1.7,
      ),
    ],
  ),
  // 3. Question (?)
  VectorStamp(
    id: 'builtin-question',
    name: 'question',
    builtIn: true,
    strokes: [
      VectorStampStroke(points: _circlePoints(0.5, 0.5, 0.45, 0.45)),
      const VectorStampStroke(
        points: [
          Offset(0.36, 0.36),
          Offset(0.41, 0.26),
          Offset(0.51, 0.23),
          Offset(0.61, 0.28),
          Offset(0.62, 0.39),
          Offset(0.53, 0.48),
          Offset(0.50, 0.56),
          Offset(0.50, 0.61),
        ],
        widthScale: 1.25,
      ),
      const VectorStampStroke(
        points: [Offset(0.49, 0.74), Offset(0.51, 0.76)],
        widthScale: 1.6,
      ),
    ],
  ),
  // 4. Checkmark ✓
  const VectorStamp(
    id: 'builtin-check',
    name: 'check',
    builtIn: true,
    strokes: [
      VectorStampStroke(
        points: [
          Offset(0.14, 0.54),
          Offset(0.39, 0.80),
          Offset(0.88, 0.22),
        ],
        widthScale: 1.45,
      ),
    ],
  ),
  // 5. Callout speech/note box
  const VectorStamp(
    id: 'builtin-callout',
    name: 'callout',
    builtIn: true,
    aspectRatio: 1.5,
    strokes: [
      VectorStampStroke(
        points: [
          Offset(0.08, 0.14),
          Offset(0.92, 0.14),
          Offset(0.92, 0.72),
          Offset(0.36, 0.72),
          Offset(0.18, 0.90),
          Offset(0.22, 0.72),
          Offset(0.08, 0.72),
          Offset(0.08, 0.14),
        ],
      ),
    ],
  ),
  // 6. Margin highlight bracket
  const VectorStamp(
    id: 'builtin-bracket',
    name: 'bracket',
    builtIn: true,
    aspectRatio: 0.42,
    strokes: [
      VectorStampStroke(
        points: [
          Offset(0.75, 0.06),
          Offset(0.35, 0.06),
          Offset(0.35, 0.44),
          Offset(0.14, 0.50),
          Offset(0.35, 0.56),
          Offset(0.35, 0.94),
          Offset(0.75, 0.94),
        ],
        widthScale: 1.25,
      ),
    ],
  ),
  // 7. 2D Coordinate Axes (X/Y + arrows + ticks)
  const VectorStamp(
    id: 'builtin-axes',
    name: 'axes',
    builtIn: true,
    aspectRatio: 1.25,
    strokes: [
      // X-axis
      VectorStampStroke(points: [Offset(0.06, 0.50), Offset(0.94, 0.50)]),
      // X arrowhead
      VectorStampStroke(
        points: [Offset(0.86, 0.44), Offset(0.94, 0.50), Offset(0.86, 0.56)],
      ),
      // Y-axis
      VectorStampStroke(points: [Offset(0.50, 0.94), Offset(0.50, 0.06)]),
      // Y arrowhead
      VectorStampStroke(
        points: [Offset(0.44, 0.14), Offset(0.50, 0.06), Offset(0.56, 0.14)],
      ),
      // Ticks
      VectorStampStroke(
        points: [Offset(0.28, 0.47), Offset(0.28, 0.53)],
        widthScale: 0.75,
      ),
      VectorStampStroke(
        points: [Offset(0.72, 0.47), Offset(0.72, 0.53)],
        widthScale: 0.75,
      ),
      VectorStampStroke(
        points: [Offset(0.47, 0.28), Offset(0.53, 0.28)],
        widthScale: 0.75,
      ),
      VectorStampStroke(
        points: [Offset(0.47, 0.72), Offset(0.53, 0.72)],
        widthScale: 0.75,
      ),
    ],
  ),
  // 8. 2-Circle Venn Diagram
  VectorStamp(
    id: 'builtin-venn',
    name: 'venn',
    builtIn: true,
    aspectRatio: 1.45,
    strokes: [
      VectorStampStroke(points: _circlePoints(0.36, 0.50, 0.30, 0.42)),
      VectorStampStroke(points: _circlePoints(0.64, 0.50, 0.30, 0.42)),
    ],
  ),
  // 9. Flowchart Decision Diamond
  const VectorStamp(
    id: 'builtin-diamond',
    name: 'diamond',
    builtIn: true,
    aspectRatio: 1.3,
    strokes: [
      VectorStampStroke(
        points: [
          Offset(0.50, 0.08),
          Offset(0.92, 0.50),
          Offset(0.50, 0.92),
          Offset(0.08, 0.50),
          Offset(0.50, 0.08),
        ],
      ),
    ],
  ),
  // 10. Right-Angle Triangle + 90° square mark
  const VectorStamp(
    id: 'builtin-right-triangle',
    name: 'rightTriangle',
    builtIn: true,
    aspectRatio: 1.2,
    strokes: [
      VectorStampStroke(
        points: [
          Offset(0.14, 0.12),
          Offset(0.14, 0.88),
          Offset(0.90, 0.88),
          Offset(0.14, 0.12),
        ],
      ),
      VectorStampStroke(
        points: [
          Offset(0.14, 0.74),
          Offset(0.28, 0.74),
          Offset(0.28, 0.88),
        ],
        widthScale: 0.85,
      ),
    ],
  ),
]);

/// Decodes custom user stamps defensively from workspace settings.
List<VectorStamp> decodeCustomStamps(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    final out = <VectorStamp>[];
    for (final entry in decoded.take(maxCustomStamps)) {
      final parsed = VectorStamp.fromJson(entry);
      if (parsed != null) out.add(parsed);
    }
    return List<VectorStamp>.unmodifiable(out);
  } catch (_) {
    return const [];
  }
}

/// Encodes custom stamps bounded to [maxCustomStamps] & [maxCustomStampsJsonBytes].
String encodeCustomStamps(List<VectorStamp> stamps) {
  final bounded = stamps.take(maxCustomStamps).toList();
  while (bounded.isNotEmpty) {
    final encoded = jsonEncode([for (final s in bounded) s.toJson()]);
    if (utf8.encode(encoded).length <= maxCustomStampsJsonBytes) {
      return encoded;
    }
    bounded.removeLast();
  }
  return '[]';
}

/// Captures selected [StrokeElement]s into a normalized reusable [VectorStamp].
VectorStamp? stampFromSelectedStrokes({
  required String id,
  required String name,
  required List<StrokeElement> strokes,
}) {
  final trimmed = name.trim();
  if (trimmed.isEmpty || strokes.isEmpty) return null;
  var minX = double.infinity;
  var minY = double.infinity;
  var maxX = double.negativeInfinity;
  var maxY = double.negativeInfinity;
  for (final s in strokes.take(maxStrokesPerCustomStamp)) {
    for (final p in s.points) {
      final px = p.offset.dx;
      final py = p.offset.dy;
      if (!px.isFinite || !py.isFinite) continue;
      if (px < minX) minX = px;
      if (py < minY) minY = py;
      if (px > maxX) maxX = px;
      if (py > maxY) maxY = py;
    }
  }
  if (!minX.isFinite || !minY.isFinite) return null;
  final spanW = math.max(1.0, maxX - minX);
  final spanH = math.max(1.0, maxY - minY);
  final ar = (spanW / spanH).clamp(0.25, 4.0);
  final outStrokes = <VectorStampStroke>[];
  for (final s in strokes.take(maxStrokesPerCustomStamp)) {
    if (s.points.isEmpty) continue;
    if (s.points.length == 1) {
      final p = s.points.first.offset;
      if (!p.dx.isFinite || !p.dy.isFinite) continue;
      final nx = ((p.dx - minX) / spanW).clamp(0.0, 1.0);
      final ny = ((p.dy - minY) / spanH).clamp(0.0, 1.0);
      outStrokes.add(
        VectorStampStroke(
          points: [
            Offset(nx, ny),
            Offset((nx + 0.02).clamp(0.0, 1.0), (ny + 0.02).clamp(0.0, 1.0)),
          ],
          widthScale: (s.width / 2.6).clamp(0.6, 2.5),
          colorValue: s.color.toARGB32(),
        ),
      );
      continue;
    }
    // Decimate dense strokes so saved JSON stays tiny & fast.
    final step = math.max(1, (s.points.length / 40).ceil());
    final pts = <Offset>[];
    for (var i = 0; i < s.points.length; i += step) {
      final p = s.points[i].offset;
      if (!p.dx.isFinite || !p.dy.isFinite) continue;
      pts.add(
        Offset(
          ((p.dx - minX) / spanW).clamp(0.0, 1.0),
          ((p.dy - minY) / spanH).clamp(0.0, 1.0),
        ),
      );
    }
    final last = s.points.last.offset;
    if (last.dx.isFinite && last.dy.isFinite) {
      final lastNorm = Offset(
        ((last.dx - minX) / spanW).clamp(0.0, 1.0),
        ((last.dy - minY) / spanH).clamp(0.0, 1.0),
      );
      if (pts.isEmpty || (pts.last - lastNorm).distanceSquared > 1e-6) {
        pts.add(lastNorm);
      }
    }
    if (pts.length >= 2) {
      outStrokes.add(
        VectorStampStroke(
          points: pts,
          widthScale: (s.width / 2.6).clamp(0.5, 2.5),
          colorValue: s.color.toARGB32(),
        ),
      );
    }
  }
  if (outStrokes.isEmpty) return null;
  return VectorStamp(
    id: id,
    name: truncateUtf8Bytes(trimmed, 40, suffix: ''),
    strokes: List<VectorStampStroke>.unmodifiable(outStrokes),
    aspectRatio: ar,
    builtIn: false,
  );
}

/// Materializes a [VectorStamp] into Schema-v2 [StrokeElement]s centered at
/// [center] with target height/width scaled by [size].
List<StrokeElement> materializeStampStrokes(
  VectorStamp stamp, {
  required Offset center,
  double size = 84.0,
  required Color defaultColor,
  double defaultWidth = 2.4,
  required String Function() nextId,
}) {
  final ar = stamp.aspectRatio.clamp(0.25, 4.0);
  final double w;
  final double h;
  if (ar >= 1.0) {
    w = size;
    h = size / ar;
  } else {
    h = size;
    w = size * ar;
  }
  final left = center.dx - w * 0.5;
  final top = center.dy - h * 0.5;
  final out = <StrokeElement>[];
  for (final s in stamp.strokes) {
    if (s.points.length < 2) continue;
    final pts = <StrokePoint>[
      for (final p in s.points)
        StrokePoint(Offset(left + p.dx * w, top + p.dy * h), 0.75),
    ];
    out.add(
      StrokeElement(
        id: nextId(),
        color: s.colorValue != null ? Color(s.colorValue!) : defaultColor,
        width: (defaultWidth * s.widthScale).clamp(1.0, 14.0),
        highlighter: false,
        opacity: 1.0,
        brush: BrushKind.ballpoint,
        points: pts,
      ),
    );
  }
  return out;
}

/// Crisp vector preview painter for both built-in and custom user stamps.
class StampPreviewPainter extends CustomPainter {
  const StampPreviewPainter({
    required this.stamp,
    required this.color,
    this.darkSurface = false,
  });

  final VectorStamp stamp;
  final Color color;
  final bool darkSurface;

  Color _adaptColor(Color raw) {
    final lum = raw.computeLuminance();
    if (darkSurface && lum < 0.08) return const Color(0xFFECEAE4);
    if (!darkSurface && lum > 0.92) return const Color(0xFF334155);
    return raw;
  }

  @override
  void paint(Canvas canvas, Size size) {
    const pad = 6.0;
    final availW = math.max(4.0, size.width - pad * 2);
    final availH = math.max(4.0, size.height - pad * 2);
    final ar = stamp.aspectRatio.clamp(0.25, 4.0);
    double w = availW;
    double h = w / ar;
    if (h > availH) {
      h = availH;
      w = h * ar;
    }
    final ox = (size.width - w) * 0.5;
    final oy = (size.height - h) * 0.5;
    for (final s in stamp.strokes) {
      if (s.points.length < 2) continue;
      final base = s.colorValue != null ? Color(s.colorValue!) : color;
      final paint = Paint()
        ..color = _adaptColor(base)
        ..style = PaintingStyle.stroke
        ..strokeWidth = (1.8 * s.widthScale).clamp(1.1, 3.6)
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      final path = Path()
        ..moveTo(ox + s.points.first.dx * w, oy + s.points.first.dy * h);
      for (var i = 1; i < s.points.length; i++) {
        path.lineTo(ox + s.points[i].dx * w, oy + s.points[i].dy * h);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant StampPreviewPainter old) =>
      old.stamp != stamp ||
      old.color != color ||
      old.darkSurface != darkSurface;
}
