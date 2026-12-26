import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../ui/motion.dart';
import '../../ui/theme.dart';

/// Custom-painted physical writing instruments (Pen, Chisel Highlighter,
/// Architectural Eraser) that rise out of the dock with spring motion when
/// selected and reflect the live ink color and brush silhouette.
enum PhysicalToolKind { pen, highlighter, eraser }

class PhysicalToolNib extends StatelessWidget {
  const PhysicalToolNib({
    super.key,
    required this.kind,
    required this.selected,
    required this.enabled,
    required this.inkColor,
    this.brushKind = BrushKind.ballpoint,
  });

  final PhysicalToolKind kind;
  final bool selected;
  final bool enabled;
  final Color inkColor;
  final BrushKind brushKind;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final reduced = MeowoMotion.reduce(context);
    final matrix = Matrix4.identity();
    if (!reduced) {
      matrix.translateByDouble(0.0, selected ? -7.5 : 1.5, 0.0, 1.0);
      if (selected) {
        matrix.rotateZ(-0.045);
      }
    }
    return AnimatedContainer(
      duration: reduced
          ? Duration.zero
          : (selected ? MeowoMotion.enterMedium : MeowoMotion.exitFast),
      curve: selected ? MeowoMotion.standard : MeowoMotion.exit,
      transform: matrix,
      transformAlignment: Alignment.bottomCenter,
      width: 34,
      height: 44,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.38,
        child: CustomPaint(
          painter: _PhysicalNibPainter(
            kind: kind,
            selected: selected,
            inkColor: inkColor,
            brushKind: brushKind,
            scheme: scheme,
            dark: dark,
          ),
        ),
      ),
    );
  }
}

class _PhysicalNibPainter extends CustomPainter {
  const _PhysicalNibPainter({
    required this.kind,
    required this.selected,
    required this.inkColor,
    required this.brushKind,
    required this.scheme,
    required this.dark,
  });

  final PhysicalToolKind kind;
  final bool selected;
  final Color inkColor;
  final BrushKind brushKind;
  final ColorScheme scheme;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    switch (kind) {
      case PhysicalToolKind.pen:
        _paintPen(canvas, size);
      case PhysicalToolKind.highlighter:
        _paintHighlighter(canvas, size);
      case PhysicalToolKind.eraser:
        _paintEraser(canvas, size);
    }
  }

  void _paintPen(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final barrelTop = 17.0;
    final barrelBottom = size.height + 2.0;
    final halfW = 6.2;

    // Soft ambient ink glow behind tip when active (radial gradient avoids
    // per-frame MaskFilter.blur offscreen FBO passes on Impeller OpenGLES).
    if (selected) {
      final glowCenter = Offset(cx, 12);
      canvas.drawCircle(
        glowCenter,
        15,
        Paint()
          ..shader = RadialGradient(
            colors: [
              inkColor.withValues(alpha: dark ? 0.30 : 0.18),
              inkColor.withValues(alpha: 0.0),
            ],
          ).createShader(Rect.fromCircle(center: glowCenter, radius: 15)),
      );
    }

    // Tapered metallic/graphite cone.
    final cone = Path()
      ..moveTo(cx - halfW, barrelTop)
      ..lineTo(cx - 2.2, 8.0)
      ..lineTo(cx + 2.2, 8.0)
      ..lineTo(cx + halfW, barrelTop)
      ..close();
    final coneShader = LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      colors: dark
          ? [const Color(0xFF454952), const Color(0xFF7B818E), const Color(0xFF343840)]
          : [const Color(0xFFD0D5DD), const Color(0xFFF6F8FB), const Color(0xFFB5BDC9)],
    ).createShader(Rect.fromLTWH(cx - halfW, 7, halfW * 2, 11));
    canvas.drawPath(cone, Paint()..shader = coneShader);

    // Nib tip silhouette varies by active BrushKind.
    final tipPaint = Paint()..color = inkColor;
    switch (brushKind) {
      case BrushKind.fountain:
        final nib = Path()
          ..moveTo(cx, 2.2)
          ..lineTo(cx + 3.2, 7.6)
          ..lineTo(cx + 2.1, 10.0)
          ..lineTo(cx - 2.1, 10.0)
          ..lineTo(cx - 3.2, 7.6)
          ..close();
        canvas.drawPath(nib, tipPaint);
        canvas.drawLine(
          Offset(cx, 3.6),
          Offset(cx, 8.4),
          Paint()
            ..color = Colors.white.withValues(alpha: 0.72)
            ..strokeWidth = 0.85,
        );
      case BrushKind.brush:
        final brush = Path()
          ..moveTo(cx, 1.5)
          ..quadraticBezierTo(cx + 4.0, 5.5, cx + 2.5, 9.6)
          ..lineTo(cx - 2.5, 9.6)
          ..quadraticBezierTo(cx - 4.0, 5.5, cx, 1.5)
          ..close();
        canvas.drawPath(brush, tipPaint);
      case BrushKind.marker:
        // Broad beveled chisel tip.
        final chisel = Path()
          ..moveTo(cx - 3.6, 4.6)
          ..lineTo(cx + 3.6, 2.2)
          ..lineTo(cx + 3.6, 9.6)
          ..lineTo(cx - 3.6, 9.6)
          ..close();
        canvas.drawPath(chisel, tipPaint);
      case BrushKind.pencil:
        // Sharpened wood collar + graphite core tip.
        final wood = Path()
          ..moveTo(cx, 2.6)
          ..lineTo(cx + 3.4, 10.6)
          ..lineTo(cx - 3.4, 10.6)
          ..close();
        canvas.drawPath(wood, Paint()..color = const Color(0xFFE5C49F));
        final lead = Path()
          ..moveTo(cx, 2.6)
          ..lineTo(cx + 1.5, 6.2)
          ..lineTo(cx - 1.5, 6.2)
          ..close();
        canvas.drawPath(lead, tipPaint);
      case BrushKind.dashed:
        final tip = Path()
          ..moveTo(cx, 2.8)
          ..lineTo(cx + 2.2, 8.6)
          ..lineTo(cx - 2.2, 8.6)
          ..close();
        canvas.drawPath(tip, tipPaint);
        // Subtle dashed collar markings.
        canvas.drawLine(
          Offset(cx - 4.2, 23.5),
          Offset(cx - 1.5, 23.5),
          Paint()
            ..color = Colors.white.withValues(alpha: 0.85)
            ..strokeWidth = 1.4
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawLine(
          Offset(cx + 1.5, 23.5),
          Offset(cx + 4.2, 23.5),
          Paint()
            ..color = Colors.white.withValues(alpha: 0.85)
            ..strokeWidth = 1.4
            ..strokeCap = StrokeCap.round,
        );
      case BrushKind.tape:
        final roller = RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(cx, 6.4), width: 10.0, height: 5.2),
          const Radius.circular(2.0),
        );
        canvas.drawRRect(roller, tipPaint);
      case BrushKind.ballpoint:
        final tip = Path()
          ..moveTo(cx, 2.8)
          ..lineTo(cx + 2.3, 8.6)
          ..lineTo(cx - 2.3, 8.6)
          ..close();
        canvas.drawPath(tip, tipPaint);
    }

    // Cylindrical barrel body with specular highlight.
    final barrelRect = RRect.fromRectAndCorners(
      Rect.fromLTRB(cx - halfW, barrelTop, cx + halfW, barrelBottom),
      topLeft: const Radius.circular(1.5),
      topRight: const Radius.circular(1.5),
    );
    final bodyBase = dark ? const Color(0xFF2B2F36) : const Color(0xFF333740);
    final bodyHi = dark ? const Color(0xFF4C5361) : const Color(0xFF5D6472);
    final barrelShader = LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      colors: [bodyBase, bodyHi, bodyBase],
      stops: const [0.0, 0.34, 1.0],
    ).createShader(barrelRect.outerRect);
    canvas.drawRRect(barrelRect, Paint()..shader = barrelShader);

    // Live ink color accent band around barrel collar.
    canvas.drawRect(
      Rect.fromLTRB(cx - halfW, barrelTop + 2.5, cx + halfW, barrelTop + 6.5),
      Paint()..color = inkColor,
    );
    // Specular sheen stripe across accent band.
    canvas.drawRect(
      Rect.fromLTRB(cx - 2.4, barrelTop + 2.5, cx - 0.5, barrelTop + 6.5),
      Paint()..color = Colors.white.withValues(alpha: 0.28),
    );
    // Fine edge outline for crisp separation.
    canvas.drawRRect(
      barrelRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.65
        ..color = Colors.black.withValues(alpha: 0.22),
    );
  }

  void _paintHighlighter(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final bodyTop = 16.0;
    final bodyBottom = size.height + 2.0;
    final halfW = 7.4;

    if (selected) {
      final glowCenter = Offset(cx, 11);
      canvas.drawCircle(
        glowCenter,
        16,
        Paint()
          ..shader = RadialGradient(
            colors: [
              inkColor.withValues(alpha: 0.34),
              inkColor.withValues(alpha: 0.0),
            ],
          ).createShader(Rect.fromCircle(center: glowCenter, radius: 16)),
      );
    }

    // Beveled translucent chisel felt tip.
    final chisel = Path()
      ..moveTo(cx - 4.4, 11.2)
      ..lineTo(cx - 3.8, 5.2)
      ..lineTo(cx + 4.4, 2.6)
      ..lineTo(cx + 4.6, 11.2)
      ..close();
    canvas.drawPath(chisel, Paint()..color = inkColor);
    canvas.drawPath(
      chisel,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7
        ..color = Colors.black.withValues(alpha: 0.18),
    );

    // Tapered collar neck.
    final neck = Path()
      ..moveTo(cx - 5.4, 11.2)
      ..lineTo(cx + 5.4, 11.2)
      ..lineTo(cx + halfW, bodyTop)
      ..lineTo(cx - halfW, bodyTop)
      ..close();
    canvas.drawPath(
      neck,
      Paint()..color = dark ? const Color(0xFF474C56) : const Color(0xFFE6EAF0),
    );

    // Wide marker barrel tinted softly with the active highlighter hue.
    final bodyRect = RRect.fromRectAndCorners(
      Rect.fromLTRB(cx - halfW, bodyTop, cx + halfW, bodyBottom),
      topLeft: const Radius.circular(2.5),
      topRight: const Radius.circular(2.5),
    );
    final bodyColor = Color.lerp(
      dark ? const Color(0xFF2D3138) : const Color(0xFFF6F7FA),
      inkColor,
      dark ? 0.26 : 0.30,
    )!;
    final bodyHi = Color.lerp(bodyColor, Colors.white, 0.35)!;
    canvas.drawRRect(
      bodyRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [bodyColor, bodyHi, bodyColor],
          stops: const [0.0, 0.32, 1.0],
        ).createShader(bodyRect.outerRect),
    );

    // Vibrant ink stripe down marker shoulder.
    canvas.drawRect(
      Rect.fromLTRB(cx - halfW, bodyTop + 3.0, cx + halfW, bodyTop + 8.0),
      Paint()..color = inkColor.withValues(alpha: 0.92),
    );
    canvas.drawRRect(
      bodyRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7
        ..color = Colors.black.withValues(alpha: 0.18),
    );
  }

  void _paintEraser(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final sleeveTop = 16.5;
    final bodyBottom = size.height + 2.0;
    final halfW = 7.4;

    if (selected) {
      final glowCenter = Offset(cx, 12);
      canvas.drawCircle(
        glowCenter,
        15,
        Paint()
          ..shader = RadialGradient(
            colors: [
              scheme.primary.withValues(alpha: 0.24),
              scheme.primary.withValues(alpha: 0.0),
            ],
          ).createShader(Rect.fromCircle(center: glowCenter, radius: 15)),
      );
    }

    // Soft bevelled pink-cream rubber block.
    final rubber = RRect.fromRectAndCorners(
      Rect.fromLTRB(cx - 6.4, 4.5, cx + 6.4, sleeveTop + 2),
      topLeft: const Radius.circular(4.2),
      topRight: const Radius.circular(4.2),
    );
    final rubberColor = dark ? const Color(0xFFE6B9BE) : const Color(0xFFF3C8CE);
    final rubberHi = dark ? const Color(0xFFF4D6D9) : const Color(0xFFFFE5E8);
    canvas.drawRRect(
      rubber,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [rubberColor, rubberHi, rubberColor],
          stops: const [0.0, 0.35, 1.0],
        ).createShader(rubber.outerRect),
    );
    canvas.drawRRect(
      rubber,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.65
        ..color = Colors.black.withValues(alpha: 0.14),
    );

    // Protective Monet-tinted architectural sleeve.
    final sleeve = RRect.fromRectAndCorners(
      Rect.fromLTRB(cx - halfW, sleeveTop, cx + halfW, bodyBottom),
      topLeft: const Radius.circular(2.0),
      topRight: const Radius.circular(2.0),
    );
    final sleeveBase = Color.lerp(
      scheme.surfaceContainerHighest,
      scheme.primary,
      selected ? 0.28 : 0.12,
    )!;
    final sleeveHi = Color.lerp(sleeveBase, Colors.white, 0.24)!;
    canvas.drawRRect(
      sleeve,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [sleeveBase, sleeveHi, sleeveBase],
          stops: const [0.0, 0.32, 1.0],
        ).createShader(sleeve.outerRect),
    );
    // Crisp accent collar stripe on sleeve.
    canvas.drawRect(
      Rect.fromLTRB(cx - halfW, sleeveTop, cx + halfW, sleeveTop + 2.4),
      Paint()..color = scheme.primary.withValues(alpha: selected ? 0.85 : 0.45),
    );
    canvas.drawRRect(
      sleeve,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7
        ..color = Colors.black.withValues(alpha: 0.16),
    );
  }

  @override
  bool shouldRepaint(covariant _PhysicalNibPainter old) =>
      old.kind != kind ||
      old.selected != selected ||
      old.inkColor != inkColor ||
      old.brushKind != brushKind ||
      old.dark != dark ||
      old.scheme.primary != scheme.primary;
}

/// Interactive real-time variable-width ink stroke preview rendered inside the
/// brush studio popover so changing brush kind, thickness, or color gives
/// immediate tactile feedback.
class LiveInkPreviewRibbon extends StatelessWidget {
  const LiveInkPreviewRibbon({
    super.key,
    required this.color,
    required this.strokeWidth,
    required this.highlighter,
    required this.brushKind,
  });

  final Color color;
  final double strokeWidth;
  final bool highlighter;
  final BrushKind brushKind;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reduced = MeowoMotion.reduce(context);
    final animDuration = reduced ? Duration.zero : MeowoMotion.enterFast;
    return Container(
      height: 58,
      decoration: BoxDecoration(
        color: AppColors.paper,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.65),
          width: 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: color),
        duration: animDuration,
        curve: MeowoMotion.standard,
        builder: (context, animatedColor, _) => CustomPaint(
          painter: _LiveInkRibbonPainter(
            color: animatedColor ?? color,
            strokeWidth: strokeWidth,
            highlighter: highlighter,
            brushKind: brushKind,
            gridColor: scheme.outlineVariant.withValues(alpha: 0.25),
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _LiveInkRibbonPainter extends CustomPainter {
  const _LiveInkRibbonPainter({
    required this.color,
    required this.strokeWidth,
    required this.highlighter,
    required this.brushKind,
    required this.gridColor,
  });

  final Color color;
  final double strokeWidth;
  final bool highlighter;
  final BrushKind brushKind;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    // Subtle studio dot-grid paper backdrop.
    final dotPaint = Paint()..color = gridColor;
    for (var x = 12.0; x < size.width; x += 14.0) {
      for (var y = 11.0; y < size.height; y += 14.0) {
        canvas.drawCircle(Offset(x, y), 0.85, dotPaint);
      }
    }

    final padX = 24.0;
    final usableW = math.max(20.0, size.width - padX * 2);
    final midY = size.height / 2;
    final amp = size.height * 0.24;
    const steps = 44;

    Offset pointAt(double t) {
      final x = padX + usableW * t;
      final y = midY - math.sin(t * math.pi * 2.0) * amp;
      return Offset(x, y);
    }

    final displayW = strokeWidth.clamp(1.0, highlighter ? 22.0 : 16.0);

    if (highlighter) {
      final path = Path()..moveTo(pointAt(0).dx, pointAt(0).dy);
      for (var i = 1; i <= steps; i++) {
        final p = pointAt(i / steps);
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color.withValues(alpha: 0.42)
          ..style = PaintingStyle.stroke
          ..strokeWidth = displayW
          ..strokeCap = StrokeCap.square
          ..strokeJoin = StrokeJoin.round,
      );
      return;
    }

    if (brushKind == BrushKind.dashed) {
      final paint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = displayW
        ..strokeCap = StrokeCap.round;
      for (var i = 0; i < steps; i += 4) {
        final a = pointAt(i / steps);
        final b = pointAt(math.min(1.0, (i + 2) / steps));
        canvas.drawLine(a, b, paint);
      }
      return;
    }

    if (brushKind == BrushKind.tape) {
      final tapeW = math.max(12.0, displayW * 2.2);
      final path = Path()..moveTo(pointAt(0).dx, pointAt(0).dy);
      for (var i = 1; i <= steps; i++) {
        final p = pointAt(i / steps);
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = tapeW
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      final sheenColor = color.computeLuminance() > 0.55
          ? const Color(0x2E000000)
          : const Color(0x36FFFFFF);
      final sheenPaint = Paint()
        ..color = sheenColor
        ..strokeWidth = tapeW * 0.55
        ..strokeCap = StrokeCap.butt;
      for (var i = 1; i < steps; i += 5) {
        final a = pointAt(i / steps);
        final b = pointAt(math.min(1.0, (i + 1.5) / steps));
        canvas.drawLine(a, b, sheenPaint);
      }
      return;
    }

    if (brushKind == BrushKind.ballpoint) {
      final path = Path()..moveTo(pointAt(0).dx, pointAt(0).dy);
      for (var i = 1; i <= steps; i++) {
        final p = pointAt(i / steps);
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = displayW
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      return;
    }

    // Variable pressure / velocity taper simulation for fountain, calligraphy, marker & pencil.
    for (var i = 0; i < steps; i++) {
      final t0 = i / steps;
      final t1 = (i + 1) / steps;
      final p0 = pointAt(t0);
      final p1 = pointAt(t1);
      final midT = (t0 + t1) * 0.5;
      double factor = 1.0;
      if (brushKind == BrushKind.fountain) {
        // Dramatic calligraphic taper at entry/exit + swell on downstrokes.
        final edge = math.pow(math.sin(midT * math.pi).clamp(0.0, 1.0), 0.75).toDouble();
        final swell = 0.42 + 1.05 * math.cos(midT * math.pi * 2.0).abs();
        factor = (edge * swell).clamp(0.20, 1.55);
      } else if (brushKind == BrushKind.brush) {
        final edge = math.pow(math.sin(midT * math.pi), 0.65).toDouble();
        final angleFactor = 0.55 + 0.75 * math.sin(midT * math.pi * 2.0).abs();
        factor = (edge * angleFactor).clamp(0.18, 1.45);
      } else if (brushKind == BrushKind.marker) {
        final chisel = 0.45 + 0.85 * math.cos(midT * math.pi * 2.0).abs();
        factor = chisel.clamp(0.42, 1.35);
      } else if (brushKind == BrushKind.pencil) {
        factor = 0.78 + 0.35 * math.sin(midT * math.pi);
      }
      if (brushKind == BrushKind.pencil) {
        final grainAlpha = (0.34 + 0.46 * ((i * 7 + 3) % 5) / 4.0).clamp(0.25, 0.85);
        canvas.drawLine(
          p0,
          p1,
          Paint()
            ..color = color.withValues(alpha: grainAlpha)
            ..strokeWidth = (displayW * factor).clamp(0.8, 22.0)
            ..strokeCap = StrokeCap.round,
        );
      } else {
        canvas.drawLine(
          p0,
          p1,
          Paint()
            ..color = color
            ..strokeWidth = (displayW * factor).clamp(0.8, 22.0)
            ..strokeCap = StrokeCap.round,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _LiveInkRibbonPainter old) =>
      old.color != color ||
      old.strokeWidth != strokeWidth ||
      old.highlighter != highlighter ||
      old.brushKind != brushKind ||
      old.gridColor != gridColor;
}
