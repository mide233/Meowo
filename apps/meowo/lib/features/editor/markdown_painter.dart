part of 'markdown_text.dart';

@immutable
class _MarkdownPictureCacheKey {
  const _MarkdownPictureCacheKey({
    required this.markdown,
    required this.width,
    required this.height,
    required this.fontSize,
    required this.lineHeight,
    required this.colorArgb,
    required this.align,
    required this.opacity,
    required this.showOverflowMarker,
    required this.markerColorArgb,
    required this.fillBlockWidth,
  });

  final String markdown;
  final double width;
  final double height;
  final double fontSize;
  final double lineHeight;
  final int colorArgb;
  final TextAlignment align;
  final double opacity;
  final bool showOverflowMarker;
  final int markerColorArgb;
  final bool fillBlockWidth;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _MarkdownPictureCacheKey &&
          markdown == other.markdown &&
          width == other.width &&
          height == other.height &&
          fontSize == other.fontSize &&
          lineHeight == other.lineHeight &&
          colorArgb == other.colorArgb &&
          align == other.align &&
          opacity == other.opacity &&
          showOverflowMarker == other.showOverflowMarker &&
          markerColorArgb == other.markerColorArgb &&
          fillBlockWidth == other.fillBlockWidth;

  @override
  int get hashCode => Object.hash(
    markdown,
    width,
    height,
    fontSize,
    lineHeight,
    colorArgb,
    align,
    opacity,
    showOverflowMarker,
    markerColorArgb,
    fillBlockWidth,
  );
}

final LinkedHashMap<_MarkdownPictureCacheKey, ui.Picture> _markdownPictureCache =
    LinkedHashMap<_MarkdownPictureCacheKey, ui.Picture>();

/// Disposes and clears all cached Markdown card [ui.Picture]s.
@visibleForTesting
void clearMarkdownPictureCache() {
  for (final pic in _markdownPictureCache.values) {
    pic.dispose();
  }
  _markdownPictureCache.clear();
}

void _paintMarkdownDirect(
  Canvas canvas, {
  required Rect rect,
  required String markdown,
  required double fontSize,
  required double lineHeight,
  required Color color,
  required TextAlignment align,
  required double opacity,
  required bool showOverflowMarker,
  required Color markerColor,
  required bool fillBlockWidth,
}) {
  final layout = _layoutMarkdown(
    markdown: markdown,
    maxWidth: rect.width,
    fontSize: fontSize,
    lineHeight: lineHeight,
    color: color,
    align: align,
    opacity: opacity,
    maxHeight: rect.height,
    fillBlockWidth: fillBlockWidth,
  );
  try {
    canvas.save();
    canvas.clipRect(rect);
    final legacy = layout.legacyPainter;
    if (legacy != null) {
      legacy.paint(canvas, rect.topLeft);
    } else {
      canvas.save();
      canvas.translate(rect.left, rect.top);
      for (final block in layout.blocks) {
        canvas.save();
        canvas.translate(0, block.top);
        block.paint(canvas);
        canvas.restore();
      }
      canvas.restore();
    }
    canvas.restore();
    if (showOverflowMarker && layout.overflow) {
      final marker = Paint()
        ..color = markerColor.withValues(alpha: opacity.clamp(0.0, 1.0));
      canvas.drawCircle(Offset(rect.right - 5, rect.bottom - 5), 3.5, marker);
    }
  } finally {
    layout.dispose();
  }
}

/// Paints [markdown] inside [rect] with deterministic rich formatting.
void paintMarkdownText(
  Canvas canvas, {
  required Rect rect,
  required String markdown,
  required double fontSize,
  required double lineHeight,
  required Color color,
  required TextAlignment align,
  required double opacity,
  bool showOverflowMarker = true,
  Color markerColor = kMarkdownOverflowAccent,
  bool fillBlockWidth = false,
}) {
  if (rect.width <= 0 || rect.height <= 0) return;
  if (markdown.isEmpty ||
      markdown.length > _kMaxCachedMarkdownCodeUnits ||
      !rect.width.isFinite ||
      !rect.height.isFinite ||
      !fontSize.isFinite ||
      !lineHeight.isFinite ||
      !opacity.isFinite) {
    _paintMarkdownDirect(
      canvas,
      rect: rect,
      markdown: markdown,
      fontSize: fontSize,
      lineHeight: lineHeight,
      color: color,
      align: align,
      opacity: opacity,
      showOverflowMarker: showOverflowMarker,
      markerColor: markerColor,
      fillBlockWidth: fillBlockWidth,
    );
    return;
  }

  final key = _MarkdownPictureCacheKey(
    markdown: markdown,
    width: rect.width,
    height: rect.height,
    fontSize: fontSize,
    lineHeight: lineHeight,
    colorArgb: color.toARGB32(),
    align: align,
    opacity: opacity,
    showOverflowMarker: showOverflowMarker,
    markerColorArgb: markerColor.toARGB32(),
    fillBlockWidth: fillBlockWidth,
  );
  var picture = _markdownPictureCache.remove(key);
  if (picture == null) {
    final recorder = ui.PictureRecorder();
    final picCanvas = Canvas(recorder);
    _paintMarkdownDirect(
      picCanvas,
      rect: Offset.zero & rect.size,
      markdown: markdown,
      fontSize: fontSize,
      lineHeight: lineHeight,
      color: color,
      align: align,
      opacity: opacity,
      showOverflowMarker: showOverflowMarker,
      markerColor: markerColor,
      fillBlockWidth: fillBlockWidth,
    );
    picture = recorder.endRecording();
  }
  _markdownPictureCache[key] = picture;
  while (_markdownPictureCache.length > kMarkdownPictureCacheCapacity) {
    final oldestKey = _markdownPictureCache.keys.first;
    final evicted = _markdownPictureCache.remove(oldestKey);
    if (evicted != null) {
      final phase = SchedulerBinding.instance.schedulerPhase;
      if (phase == SchedulerPhase.idle ||
          phase == SchedulerPhase.postFrameCallbacks) {
        evicted.dispose();
      } else {
        SchedulerBinding.instance.addPostFrameCallback((_) => evicted.dispose());
      }
    }
  }
  canvas.save();
  canvas.translate(rect.left, rect.top);
  canvas.drawPicture(picture);
  canvas.restore();
}

/// Returns the target document title if [point] hits a rendered `[[Wiki-Link]]`
/// pill inside [rect], or `null` otherwise.
String? hitTestMarkdownWikiLink({
  required Rect rect,
  required String markdown,
  required double fontSize,
  required double lineHeight,
  required TextAlignment align,
  required Offset point,
  double hitPadding = 4.0,
}) {
  if (!markdown.contains('[[') ||
      !rect.contains(point) ||
      rect.width <= 0 ||
      rect.height <= 0) {
    return null;
  }
  final layout = _layoutMarkdown(
    markdown: markdown,
    maxWidth: rect.width,
    fontSize: fontSize,
    lineHeight: lineHeight,
    color: const Color(0xFF000000),
    align: align,
    opacity: 1.0,
    maxHeight: rect.height,
  );
  try {
    final local = point - rect.topLeft;
    for (final block in layout.blocks) {
      for (final link in block.wikiLinks) {
        final shifted = link.rect.shift(Offset(0, block.top)).inflate(hitPadding);
        if (shifted.contains(local)) return link.target;
      }
    }
    return null;
  } finally {
    layout.dispose();
  }
}

/// Returns the 0-based task item index if [point] hits a rendered Markdown task
/// checkbox inside [rect], or `null` otherwise.
int? hitTestMarkdownTaskCheckbox({
  required Rect rect,
  required String markdown,
  required double fontSize,
  required double lineHeight,
  required TextAlignment align,
  required Offset point,
  double hitPadding = 8.0,
}) {
  if (!rect.contains(point) || rect.width <= 0 || rect.height <= 0) return null;
  final layout = _layoutMarkdown(
    markdown: markdown,
    maxWidth: rect.width,
    fontSize: fontSize,
    lineHeight: lineHeight,
    color: const Color(0xFF000000),
    align: align,
    opacity: 1.0,
    maxHeight: rect.height,
  );
  try {
    final local = point - rect.topLeft;
    for (final block in layout.blocks) {
      final box = block.taskCheckboxRect;
      final idx = block.taskIndex;
      if (box == null || idx == null) continue;
      final shifted = box.shift(Offset(0, block.top)).inflate(hitPadding);
      if (shifted.contains(local)) return idx;
    }
    return null;
  } finally {
    layout.dispose();
  }
}

/// Tracks fenced code blocks line-by-line for raw Markdown scanners.
class MarkdownFenceTracker {
  String? _activeFence;

  /// Returns `true` when [trimmed] is a fence line or lies inside a fence.
  bool shouldSkip(String trimmed) {
    final fence = _activeFence;
    if (fence == null) {
      if (trimmed.startsWith('```')) {
        _activeFence = '```';
        return true;
      }
      if (trimmed.startsWith('~~~')) {
        _activeFence = '~~~';
        return true;
      }
      return false;
    }
    if (trimmed.startsWith(fence)) _activeFence = null;
    return true;
  }
}

/// Deterministically flips the [taskIndex]-th GFM task list checkbox (`[ ]` <-> `[x]`)
/// in [markdown] while preserving all other bytes, indentation, and formatting.
String toggleMarkdownTaskAt(String markdown, int taskIndex) {
  if (taskIndex < 0) return markdown;
  final lines = markdown.split('\n');
  final regex = RegExp(
    r'^(\s*(?:>\s*)*(?:[-*+]|\d+[.)])\s+\[)([ xX])(\](?=[ \t]))',
  );
  var seen = 0;
  final fence = MarkdownFenceTracker();
  for (var i = 0; i < lines.length; i++) {
    if (fence.shouldSkip(lines[i].trimLeft())) continue;
    final match = regex.firstMatch(lines[i]);
    if (match == null) continue;
    if (seen == taskIndex) {
      final checked = match.group(2)!.toLowerCase() == 'x';
      final nextMark = checked ? ' ' : 'x';
      lines[i] =
          '${match.group(1)}$nextMark${match.group(3)}${lines[i].substring(match.end)}';
      return lines.join('\n');
    }
    seen++;
  }
  return markdown;
}

/// A reusable [CustomPainter] for dialogs/previews of rich Markdown.
class MarkdownTextPainter extends CustomPainter {
  const MarkdownTextPainter({
    required this.markdown,
    required this.fontSize,
    required this.lineHeight,
    required this.color,
    required this.align,
    this.opacity = 1,
    this.showOverflowMarker = false,
    this.fillBlockWidth = false,
  });

  final String markdown;
  final double fontSize;
  final double lineHeight;
  final Color color;
  final TextAlignment align;
  final double opacity;
  final bool showOverflowMarker;
  final bool fillBlockWidth;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    paintMarkdownText(
      canvas,
      rect: Offset.zero & size,
      markdown: markdown,
      fontSize: fontSize,
      lineHeight: lineHeight,
      color: color,
      align: align,
      opacity: opacity,
      showOverflowMarker: showOverflowMarker,
      fillBlockWidth: fillBlockWidth,
    );
  }

  @override
  bool shouldRepaint(covariant MarkdownTextPainter oldDelegate) {
    return oldDelegate.markdown != markdown ||
        oldDelegate.fontSize != fontSize ||
        oldDelegate.lineHeight != lineHeight ||
        oldDelegate.color != color ||
        oldDelegate.align != align ||
        oldDelegate.opacity != opacity ||
        oldDelegate.showOverflowMarker != showOverflowMarker ||
        oldDelegate.fillBlockWidth != fillBlockWidth;
  }
}
