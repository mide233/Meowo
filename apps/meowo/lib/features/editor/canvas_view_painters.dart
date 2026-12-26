part of 'canvas_view.dart';

class _StaticSceneKey extends PageSceneKey {
  _StaticSceneKey({
    required super.kind,
    required super.paper,
    required super.brushes,
    required super.page,
    required super.raster,
    required super.rasterTile,
    required super.imageTokens,
    super.readingTheme = ReadingTheme.paper,
    super.paperTone = PaperTone.paper,
    this.hiddenElementId,
    this.hiddenElementsVersion = 0,
    this.revealedTapeVersion = 0,
    this.audioDimmedVersion = 0,
    this.infiniteHeaderTitle = '',
    this.infiniteCullRect,
    this.pagedCullRect,
  });

  final String? hiddenElementId;
  final int hiddenElementsVersion;
  final int revealedTapeVersion;
  final int audioDimmedVersion;
  final String infiniteHeaderTitle;
  final Rect? infiniteCullRect;
  final Rect? pagedCullRect;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! _StaticSceneKey) return false;
    if (hiddenElementId != other.hiddenElementId ||
        hiddenElementsVersion != other.hiddenElementsVersion ||
        revealedTapeVersion != other.revealedTapeVersion ||
        audioDimmedVersion != other.audioDimmedVersion ||
        infiniteHeaderTitle != other.infiniteHeaderTitle ||
        infiniteCullRect != other.infiniteCullRect ||
        pagedCullRect != other.pagedCullRect) {
      return false;
    }
    return baseEquals(other);
  }

  @override
  int get hashCode => Object.hash(
    baseHash,
    hiddenElementId,
    hiddenElementsVersion,
    revealedTapeVersion,
    audioDimmedVersion,
    infiniteHeaderTitle,
    infiniteCullRect,
    pagedCullRect,
  );
}

class _CanvasLiveInk extends LiveInkState {
  List<Offset> lasso = const [];
  Offset? hoverCursor;
  double hoverRadius = 3.0;
  Color hoverColor = const Color(0xCC2B2A27);
  Rect? zoomWindowBox;
  List<({Offset point, int timeMs, int strokeId})> laserTrail = const [];
  int laserNowMs = 0;
  List<SnapGuideLine> snapGuides = const [];
  double? rotateLiveDegrees;
  double rotateLiveRadians = 0.0;
  Offset? rotatePivot;
  Rect? rotateStartBounds;
  CanvasRulerState? rulerState;
  int rulerActiveEdge = 0;
  double? rulerStrokeLengthMm;
}

class _CanvasPainter extends CustomPainter {
  _CanvasPainter({
    required this.liveInk,
    required this.page,
    required this.isInfinite,
    required this.offset,
    required this.scale,
    required this.swipeDx,
    required this.selectionBounds,
    this.selectionLocalBounds,
    this.selectionRotationRadians = 0.0,
    required this.accentColor,
    this.showRotateHandle = false,
    this.showTextReflowHandles = false,
    this.rotateLiveDegrees,
    this.snapGuides = const [],
    required this.lassoRectangle,
    required this.brushes,
    required this.textSelectionQuads,
    required this.textSelectionStart,
    required this.textSelectionEnd,
    required this.searchHighlights,
    this.regionFocusRect,
    required this.bookLinks,
    required this.showLinkOverlays,
    this.darkSurface = false,
  }) : super(repaint: liveInk);

  final _CanvasLiveInk liveInk;
  final PageModel page;
  final bool isInfinite;
  final Offset offset;
  final double scale;
  final double swipeDx;
  final Rect? selectionBounds;
  final Rect? selectionLocalBounds;
  final double selectionRotationRadians;
  final Color accentColor;
  final bool showRotateHandle;
  final bool showTextReflowHandles;
  final double? rotateLiveDegrees;
  final List<SnapGuideLine> snapGuides;
  final bool lassoRectangle;
  final BrushSettings brushes;
  final List<TextQuad> textSelectionQuads;
  final Offset? textSelectionStart;
  final Offset? textSelectionEnd;
  final List<ReaderSearchHighlight> searchHighlights;
  final Rect? regionFocusRect;
  final List<BookLink> bookLinks;
  final bool showLinkOverlays;
  final bool darkSurface;

  @override
  void paint(Canvas canvas, Size size) {
    if (isInfinite) {
      canvas.save();
      canvas.clipRect(Offset.zero & size);
      canvas.translate(offset.dx, offset.dy);
      canvas.scale(scale);
      _paintLiveOverlay(canvas);
      canvas.restore();
      return;
    }
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final pageOffset = Offset(offset.dx + swipeDx * 0.35, offset.dy);
    canvas.translate(pageOffset.dx, pageOffset.dy);
    canvas.scale(scale);
    _paintLiveOverlay(canvas);
    canvas.restore();
  }

  void _paintLiveOverlay(Canvas canvas) {
    paintReaderSearchHighlights(canvas, searchHighlights, scale: scale);
    if (regionFocusRect != null && !regionFocusRect!.isEmpty) {
      final haloRRect = RRect.fromRectAndRadius(
        regionFocusRect!,
        Radius.circular(6.0 / math.max(scale, 0.5)),
      );
      canvas.drawRRect(
        haloRRect,
        Paint()..color = AppColors.accent.withValues(alpha: 0.16),
      );
      canvas.drawRRect(
        haloRRect,
        Paint()
          ..color = AppColors.accent.withValues(alpha: 0.92)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6 / math.max(scale, 0.5),
      );
    }
    paintReaderLinkOverlays(
      canvas,
      bookLinks,
      scale: scale,
      showLinkOverlays: showLinkOverlays,
    );
    // _CanvasPainter sits in its own transparent RepaintBoundary where
    // BlendMode.multiply == srcOver; skipping multiply avoids a full-screen
    // AdvancedBlend FBO readback on every 120Hz live highlighter move event.
    liveInk.paintLive(
      canvas,
      brushes,
      darkSurface: darkSurface,
      useMultiplyHighlighter: false,
    );
    if (liveInk.laserTrail.isNotEmpty) {
      final invScale = 1.0 / math.max(scale, 0.25);
      final trail = liveInk.laserTrail;
      final nowMs = liveInk.laserNowMs;
      final glowPaint = Paint()..strokeCap = StrokeCap.round;
      final corePaint = Paint()..strokeCap = StrokeCap.round;
      for (var i = 1; i < trail.length; i++) {
        final a = trail[i - 1];
        final b = trail[i];
        if (a.strokeId != b.strokeId) continue;
        final age = (nowMs - b.timeMs).clamp(0, 1100);
        final life = 1.0 - age / 1100.0;
        if (life <= 0.01) continue;
        glowPaint
          ..color = const Color(0xFFEF4444).withValues(alpha: 0.36 * life)
          ..strokeWidth = (10.0 * life + 3.0) * invScale;
        canvas.drawLine(a.point, b.point, glowPaint);
        corePaint
          ..color = const Color(0xFFFFF5F5).withValues(alpha: 0.92 * life)
          ..strokeWidth = (3.0 * life + 1.0) * invScale;
        canvas.drawLine(a.point, b.point, corePaint);
      }
      final tip = trail.last;
      final tipLife = 1.0 - (nowMs - tip.timeMs).clamp(0, 1100) / 1100.0;
      if (tipLife > 0.02) {
        final dotPaint = Paint();
        dotPaint.color = const Color(0xFFEF4444).withValues(alpha: 0.34 * tipLife);
        canvas.drawCircle(tip.point, 10.0 * invScale, dotPaint);
        dotPaint.color = const Color(0xFFDC2626).withValues(alpha: 0.95 * tipLife);
        canvas.drawCircle(tip.point, 4.2 * invScale, dotPaint);
        dotPaint.color = Colors.white.withValues(alpha: tipLife);
        canvas.drawCircle(tip.point, 1.8 * invScale, dotPaint);
      }
    }
    if (liveInk.zoomWindowBox != null) {
      final box = liveInk.zoomWindowBox!;
      final accent = accentColor;
      canvas.drawRect(
        box,
        Paint()..color = accent.withValues(alpha: 0.08),
      );
      canvas.drawRect(
        box,
        Paint()
          ..color = accent.withValues(alpha: 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0 / math.max(scale, 0.01),
      );
    }
    if (liveInk.eraserCursor != null) {
      final center = liveInk.eraserCursor!;
      final radius = liveInk.eraserRadius;
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = darkSurface
              ? const Color(0x22F2EFE9)
              : const Color(0x1657534E),
      );
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = darkSurface
              ? const Color(0xCCF2EFE9)
              : const Color(0xCC57534E)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 / math.max(scale, 0.01),
      );
    } else if (liveInk.hoverCursor != null && liveInk.points.isEmpty) {
      final center = liveInk.hoverCursor!;
      final radius = math.max(liveInk.hoverRadius, 2.5 / math.max(scale, 0.01));
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = liveInk.hoverColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.25 / math.max(scale, 0.01),
      );
      canvas.drawCircle(
        center,
        1.2 / math.max(scale, 0.01),
        Paint()..color = liveInk.hoverColor,
      );
    }
    _paintSelection(canvas);
    final handles = textSelectionStart != null && textSelectionEnd != null
        ? (start: textSelectionStart!, end: textSelectionEnd!)
        : _textSelectionHandlePositions(textSelectionQuads);
    paintReaderTextSelection(
      canvas,
      textSelectionQuads,
      scale: scale,
      startHandle: handles?.start,
      endHandle: handles?.end,
    );
  }

  void _paintSelection(Canvas canvas) {
    final accent = accentColor;
    final lassoPoints = liveInk.lasso;
    if (lassoPoints.length >= 2) {
      final path = Path()..moveTo(lassoPoints.first.dx, lassoPoints.first.dy);
      if (lassoRectangle) {
        final rect = Rect.fromPoints(lassoPoints.first, lassoPoints.last);
        path
          ..reset()
          ..addRect(rect);
      } else {
        for (final point in lassoPoints.skip(1)) {
          path.lineTo(point.dx, point.dy);
        }
        path.close();
      }
      canvas.drawPath(path, Paint()..color = accent.withValues(alpha: 0.08));
      canvas.drawPath(
        path,
        Paint()
          ..color = accent.withValues(alpha: 0.8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2 / scale,
      );
    }
    final activeGuides =
        liveInk.snapGuides.isNotEmpty ? liveInk.snapGuides : snapGuides;
    if (activeGuides.isNotEmpty) {
      final invScale = 1.0 / math.max(scale, 0.01);
      final guidePaint = Paint()..style = PaintingStyle.stroke;
      for (final guide in activeGuides) {
        final isCenter = guide.kind == SnapGuideKind.center;
        guidePaint
          ..color = accent.withValues(alpha: isCenter ? 0.85 : 0.62)
          ..strokeWidth = (isCenter ? 1.15 : 0.9) * invScale;
        canvas.drawLine(guide.start, guide.end, guidePaint);
      }
    }
    final activeRuler = liveInk.rulerState;
    if (activeRuler != null) {
      paintCanvasRuler(
        canvas,
        ruler: activeRuler,
        scale: scale,
        accentColor: accent,
        darkSurface: darkSurface,
        activeEdgeSign: liveInk.rulerActiveEdge,
        activeLengthMm: liveInk.rulerStrokeLengthMm,
      );
    }
    final activeRotateBounds = liveInk.rotateStartBounds;
    final activeRotatePivot = liveInk.rotatePivot;
    final bool liveRotating =
        activeRotateBounds != null && activeRotatePivot != null;
    final Rect? bounds = liveRotating
        ? activeRotateBounds
        : (selectionLocalBounds ?? selectionBounds);
    if (bounds == null) return;
    final double rotationRad = liveRotating
        ? liveInk.rotateLiveRadians
        : selectionRotationRadians;
    final Offset pivot = liveRotating ? activeRotatePivot : bounds.center;
    final bool hasRotation = rotationRad.abs() > 1e-4;
    final paint = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5 / scale;
    final handleSize = 9 / scale;
    final fill = Paint()..color = const Color(0xFFFFFCF5);
    final invScale = 1.0 / math.max(scale, 0.01);

    if (hasRotation) {
      canvas.save();
      canvas.translate(pivot.dx, pivot.dy);
      canvas.rotate(rotationRad);
      canvas.translate(-pivot.dx, -pivot.dy);
    }
    canvas.drawRect(bounds, paint);
    for (final corner in [
      bounds.topLeft,
      bounds.topRight,
      bounds.bottomRight,
      bounds.bottomLeft,
    ]) {
      final handle = Rect.fromCenter(center: corner, width: handleSize, height: handleSize);
      canvas.drawRect(handle, fill);
      canvas.drawRect(handle, paint);
    }
    if (showTextReflowHandles && !hasRotation) {
      final pillW = 4.5 * invScale;
      final pillH = math.min(bounds.height * 0.45, 22 * invScale);
      final pillRadius = Radius.circular(pillW * 0.5);
      for (final edgeCenter in [bounds.centerLeft, bounds.centerRight]) {
        final pill = RRect.fromRectAndRadius(
          Rect.fromCenter(center: edgeCenter, width: pillW, height: pillH),
          pillRadius,
        );
        canvas.drawRRect(pill, fill);
        canvas.drawRRect(pill, paint);
      }
    }
    final topCenter = bounds.topCenter;
    final localRotCenter = Offset(topCenter.dx, topCenter.dy - 24 * invScale);
    if (showRotateHandle) {
      canvas.drawLine(topCenter, localRotCenter, paint);
      final r = 5.5 * invScale;
      canvas.drawCircle(localRotCenter, r, fill);
      canvas.drawCircle(localRotCenter, r, paint);
    }
    if (hasRotation) {
      canvas.restore();
    }
    if (showRotateHandle) {
      final liveDeg = liveInk.rotateLiveDegrees ?? rotateLiveDegrees;
      if (liveDeg != null) {
        final cosA = math.cos(rotationRad);
        final sinA = math.sin(rotationRad);
        final dx = localRotCenter.dx - pivot.dx;
        final dy = localRotCenter.dy - pivot.dy;
        final worldRotCenter = hasRotation
            ? Offset(
                pivot.dx + dx * cosA - dy * sinA,
                pivot.dy + dx * sinA + dy * cosA,
              )
            : localRotCenter;
        final label = '${liveDeg.round()}°';
        final tp = TextPainter(
          text: TextSpan(
            text: label,
            style: TextStyle(
              color: const Color(0xFFFFFCF5),
              fontSize: 11 * invScale,
              fontWeight: FontWeight.w600,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final padX = 6 * invScale;
        final padY = 2.5 * invScale;
        final badge = RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(worldRotCenter.dx, worldRotCenter.dy - 18 * invScale),
            width: tp.width + padX * 2,
            height: tp.height + padY * 2,
          ),
          Radius.circular(10 * invScale),
        );
        canvas.drawRRect(badge, Paint()..color = accent);
        tp.paint(
          canvas,
          Offset(badge.left + padX, badge.top + padY),
        );
        tp.dispose();
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CanvasPainter oldDelegate) {
    if (isInfinite != oldDelegate.isInfinite ||
        offset != oldDelegate.offset ||
        scale != oldDelegate.scale ||
        swipeDx != oldDelegate.swipeDx) {
      return true;
    }
    if (!identical(page, oldDelegate.page) ||
        !identical(brushes, oldDelegate.brushes) ||
        !identical(liveInk, oldDelegate.liveInk)) {
      return true;
    }
    if (selectionBounds != oldDelegate.selectionBounds ||
        selectionLocalBounds != oldDelegate.selectionLocalBounds ||
        selectionRotationRadians != oldDelegate.selectionRotationRadians ||
        accentColor != oldDelegate.accentColor ||
        showRotateHandle != oldDelegate.showRotateHandle ||
        showTextReflowHandles != oldDelegate.showTextReflowHandles ||
        rotateLiveDegrees != oldDelegate.rotateLiveDegrees ||
        !listEquals(snapGuides, oldDelegate.snapGuides) ||
        lassoRectangle != oldDelegate.lassoRectangle) {
      return true;
    }
    if (!listEquals(textSelectionQuads, oldDelegate.textSelectionQuads) ||
        textSelectionStart != oldDelegate.textSelectionStart ||
        textSelectionEnd != oldDelegate.textSelectionEnd ||
        !listEquals(searchHighlights, oldDelegate.searchHighlights) ||
        regionFocusRect != oldDelegate.regionFocusRect ||
        !listEquals(bookLinks, oldDelegate.bookLinks) ||
        showLinkOverlays != oldDelegate.showLinkOverlays ||
        darkSurface != oldDelegate.darkSurface) {
      return true;
    }
    return false;
  }
}

/// RepaintBoundary-isolated static page painter (drop shadow + cached PDF/ink
/// `ui.Picture`). Decoupled from 144Hz live stylus hover/ink repaints so
/// active drawing never re-rasterizes the full page or blur shadow.
class _CanvasStaticPainter extends CustomPainter {
  _CanvasStaticPainter({
    required this.page,
    required this.isInfinite,
    required this.offset,
    required this.scale,
    required this.staticPicture,
    this.paperTone = PaperTone.paper,
    this.staticBackingImage,
    this.staticBackingWorldRect,
    this.staticBackingDeltaStrokes = const [],
    this.staticBackingDeltaOpacity = 1.0,
    this.brushes,
    this.darkSurface = false,
    this.revealedTapeIds = const {},
    this.originMinX = 0.0,
    this.originMinY = 0.0,
  });

  final PageModel page;
  final bool isInfinite;
  final Offset offset;
  final double scale;
  final ui.Picture staticPicture;
  final PaperTone paperTone;
  final ui.Image? staticBackingImage;
  final Rect? staticBackingWorldRect;
  final List<StrokeElement> staticBackingDeltaStrokes;
  final double staticBackingDeltaOpacity;
  final BrushSettings? brushes;
  final bool darkSurface;
  final Set<String> revealedTapeIds;
  final double originMinX;
  final double originMinY;

  void _paintDeltaStrokes(Canvas canvas) {
    if (staticBackingDeltaStrokes.isEmpty) return;
    final activeBrushes = brushes ?? BrushSettings.defaults();
    for (final stroke in staticBackingDeltaStrokes) {
      paintStroke(
        canvas,
        stroke,
        staticBackingDeltaOpacity,
        activeBrushes,
        darkSurface: darkSurface,
        tapeRevealed:
            stroke.brush == BrushKind.tape &&
            revealedTapeIds.contains(stroke.id),
      );
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (isInfinite) {
      paintInfiniteBackdrop(
        canvas,
        size,
        page.background,
        offset,
        scale,
        paperTone: paperTone,
        originMinX: originMinX,
        originMinY: originMinY,
      );
      canvas.save();
      canvas.clipRect(Offset.zero & size);
      final backing = staticBackingImage;
      final bw = staticBackingWorldRect;
      if (backing != null && bw != null && !bw.isEmpty) {
        final dst = Rect.fromLTRB(
          offset.dx + bw.left * scale,
          offset.dy + bw.top * scale,
          offset.dx + bw.right * scale,
          offset.dy + bw.bottom * scale,
        );
        canvas.drawImageRect(
          backing,
          Rect.fromLTWH(
            0,
            0,
            backing.width.toDouble(),
            backing.height.toDouble(),
          ),
          dst,
          Paint()..filterQuality = FilterQuality.low,
        );
        if (staticBackingDeltaStrokes.isNotEmpty) {
          canvas.translate(offset.dx, offset.dy);
          canvas.scale(scale);
          _paintDeltaStrokes(canvas);
        }
      } else {
        canvas.translate(offset.dx, offset.dy);
        canvas.scale(scale);
        canvas.drawPicture(staticPicture);
        _paintDeltaStrokes(canvas);
      }
      canvas.restore();
      return;
    }
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final margins = page.margins;
    final rect = Rect.fromLTRB(
      offset.dx - margins.left * scale,
      offset.dy - margins.top * scale,
      offset.dx + (page.width + margins.right) * scale,
      offset.dy + (page.height + margins.bottom) * scale,
    );
    // Use analytic RRect blur instead of canvas.drawShadow(Path) so Impeller
    // OpenGLES hits its 1-pass RRectBlur shader rather than allocating a
    // full-page offscreen path shadow FBO every frame.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect.shift(const Offset(0, 4)),
        const Radius.circular(2),
      ),
      Paint()
        ..color = const Color(0x1E000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
    );
    final backing = staticBackingImage;
    if (backing != null) {
      final bw = staticBackingWorldRect ?? page.expandedRect;
      final dstRect = Rect.fromLTRB(
        offset.dx + bw.left * scale,
        offset.dy + bw.top * scale,
        offset.dx + bw.right * scale,
        offset.dy + bw.bottom * scale,
      );
      // Single GPU textured quad — eliminates per-frame path tessellation,
      // multiply highlighters, and markdown glyph redraw on Impeller.
      canvas.drawImageRect(
        backing,
        Rect.fromLTWH(
          0,
          0,
          backing.width.toDouble(),
          backing.height.toDouble(),
        ),
        dstRect,
        Paint()..filterQuality = FilterQuality.low,
      );
      if (staticBackingDeltaStrokes.isNotEmpty) {
        canvas.save();
        canvas.clipRect(rect);
        canvas.translate(offset.dx, offset.dy);
        canvas.scale(scale);
        _paintDeltaStrokes(canvas);
        canvas.restore();
      }
    } else {
      canvas.translate(offset.dx, offset.dy);
      canvas.scale(scale);
      canvas.drawPicture(staticPicture);
      _paintDeltaStrokes(canvas);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CanvasStaticPainter oldDelegate) =>
      isInfinite != oldDelegate.isInfinite ||
      paperTone != oldDelegate.paperTone ||
      offset != oldDelegate.offset ||
      scale != oldDelegate.scale ||
      darkSurface != oldDelegate.darkSurface ||
      originMinX != oldDelegate.originMinX ||
      originMinY != oldDelegate.originMinY ||
      staticBackingWorldRect != oldDelegate.staticBackingWorldRect ||
      (staticBackingDeltaOpacity - oldDelegate.staticBackingDeltaOpacity).abs() >
          1e-4 ||
      !identical(page, oldDelegate.page) ||
      !identical(staticPicture, oldDelegate.staticPicture) ||
      !identical(staticBackingImage, oldDelegate.staticBackingImage) ||
      !listEquals(
        staticBackingDeltaStrokes,
        oldDelegate.staticBackingDeltaStrokes,
      ) ||
      (staticBackingDeltaStrokes.isNotEmpty &&
          (!identical(brushes, oldDelegate.brushes) ||
              !setEquals(revealedTapeIds, oldDelegate.revealedTapeIds)));
}

/// Paints a clean OneNote-style sheet title + subtle hairline + date anchor at
/// world origin `(0, 0)` on Infinite Canvas documents. Painted underneath user
/// ink and elements so it never vanishes unexpectedly while writing.
void _paintOneNotePageHeader(
  Canvas canvas, {
  required String title,
  required int createdAtMs,
  required PageModel page,
  required bool darkSurface,
}) {
  final displayTitle = title.trim();
  if (displayTitle.isEmpty) return;
  const origin = Offset(28, 22);
  final primaryInk = darkSurface
      ? const Color(0xFFEAE4DC)
      : const Color(0xFF2B241E);
  final secondaryInk = darkSurface
      ? const Color(0xFFA69E95)
      : const Color(0xFF7D746B);
  final ruleColor = darkSurface
      ? const Color(0x33FFFFFF)
      : const Color(0x222B241E);

  final titlePainter = TextPainter(
    text: TextSpan(
      text: displayTitle,
      style: TextStyle(
        color: primaryInk,
        fontSize: 26,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.3,
        height: 1.2,
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: 440);
  titlePainter.paint(canvas, origin);

  final lineY = origin.dy + titlePainter.height + 8;
  canvas.drawLine(
    Offset(origin.dx, lineY),
    Offset(origin.dx + math.max(240.0, titlePainter.width + 24.0), lineY),
    Paint()
      ..color = ruleColor
      ..strokeWidth = 1.0,
  );
  titlePainter.dispose();

  if (createdAtMs > 0) {
    final dt = DateTime.fromMillisecondsSinceEpoch(createdAtMs);
    final dateStr =
        '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    final datePainter = TextPainter(
      text: TextSpan(
        text: dateStr,
        style: TextStyle(
          color: secondaryInk,
          fontSize: 12,
          fontWeight: FontWeight.w400,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: 320);
    datePainter.paint(canvas, Offset(origin.dx, lineY + 6));
    datePainter.dispose();
  }
}
