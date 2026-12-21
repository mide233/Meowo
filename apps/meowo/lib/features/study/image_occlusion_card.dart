import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../core/ids.dart';
import '../../core/models.dart';
import '../../data/repository.dart';
import '../editor/ink_geometry.dart';
import '../editor/study_board_logic.dart';
import 'cloze_card.dart';

const String kImageOcclusionFenceTag = 'meowo-occlusion';
const Rect _kFullCrop = Rect.fromLTRB(0.0, 0.0, 1.0, 1.0);

/// Immutable descriptor for a native Image-Occlusion flashcard face.
class ImageOcclusionSpec {
  const ImageOcclusionSpec({
    required this.docId,
    required this.assetId,
    required this.aspect,
    required this.activeIndex,
    required this.reveal,
    required this.masks,
    this.crop = _kFullCrop,
    this.flipH = false,
    this.flipV = false,
  });

  final String docId;
  final String assetId;
  final double aspect;
  final int activeIndex;
  final bool reveal;
  final List<Rect> masks;
  final Rect crop;
  final bool flipH;
  final bool flipV;

  bool get hasCrop =>
      crop.left > 0.001 ||
      crop.top > 0.001 ||
      crop.right < 0.999 ||
      crop.bottom < 0.999;

  Map<String, dynamic> toJson() => {
    'docId': docId,
    'assetId': assetId,
    'aspect': double.parse(aspect.clamp(0.15, 8.0).toStringAsFixed(3)),
    'active': activeIndex,
    'mode': reveal ? 'reveal' : 'ask',
    if (hasCrop)
      'crop': [
        double.parse(crop.left.clamp(0.0, 1.0).toStringAsFixed(4)),
        double.parse(crop.top.clamp(0.0, 1.0).toStringAsFixed(4)),
        double.parse(crop.right.clamp(0.0, 1.0).toStringAsFixed(4)),
        double.parse(crop.bottom.clamp(0.0, 1.0).toStringAsFixed(4)),
      ],
    if (flipH) 'flipH': true,
    if (flipV) 'flipV': true,
    'masks': [
      for (final m in masks)
        [
          double.parse(m.left.clamp(0.0, 1.0).toStringAsFixed(4)),
          double.parse(m.top.clamp(0.0, 1.0).toStringAsFixed(4)),
          double.parse(m.right.clamp(0.0, 1.0).toStringAsFixed(4)),
          double.parse(m.bottom.clamp(0.0, 1.0).toStringAsFixed(4)),
        ],
    ],
  };

  static ImageOcclusionSpec? tryFromJson(Object? decoded) {
    if (decoded is! Map) return null;
    final docId = decoded['docId'];
    final assetId = decoded['assetId'];
    final rawAspect = decoded['aspect'];
    final rawActive = decoded['active'];
    final rawMode = decoded['mode'];
    final rawMasks = decoded['masks'];
    if (docId is! String ||
        docId.isEmpty ||
        assetId is! String ||
        assetId.isEmpty ||
        rawAspect is! num ||
        !rawAspect.isFinite ||
        rawAspect <= 0 ||
        rawActive is! int ||
        rawMasks is! List ||
        rawMasks.isEmpty ||
        rawMasks.length > 32) {
      return null;
    }
    var crop = _kFullCrop;
    final rawCrop = decoded['crop'];
    if (rawCrop != null) {
      if (rawCrop is! List || rawCrop.length != 4) return null;
      final cn = <double>[];
      for (final v in rawCrop) {
        if (v is! num || !v.isFinite) return null;
        cn.add(v.toDouble());
      }
      final cl = cn[0].clamp(0.0, 1.0);
      final ct = cn[1].clamp(0.0, 1.0);
      final cr = cn[2].clamp(0.0, 1.0);
      final cb = cn[3].clamp(0.0, 1.0);
      if (cr <= cl || cb <= ct) return null;
      crop = Rect.fromLTRB(cl, ct, cr, cb);
    }
    final flipH = decoded['flipH'] == true;
    final flipV = decoded['flipV'] == true;

    final masks = <Rect>[];
    for (final entry in rawMasks) {
      if (entry is! List || entry.length != 4) return null;
      final nums = <double>[];
      for (final v in entry) {
        if (v is! num || !v.isFinite) return null;
        nums.add(v.toDouble());
      }
      final l = nums[0].clamp(0.0, 1.0);
      final t = nums[1].clamp(0.0, 1.0);
      final r = nums[2].clamp(0.0, 1.0);
      final b = nums[3].clamp(0.0, 1.0);
      if (r <= l || b <= t) return null;
      masks.add(Rect.fromLTRB(l, t, r, b));
    }
    if (rawActive < 0 || rawActive >= masks.length) return null;
    return ImageOcclusionSpec(
      docId: docId,
      assetId: assetId,
      aspect: rawAspect.toDouble().clamp(0.15, 8.0),
      activeIndex: rawActive,
      reveal: rawMode == 'reveal',
      masks: List.unmodifiable(masks),
      crop: crop,
      flipH: flipH,
      flipV: flipV,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ImageOcclusionSpec &&
      other.docId == docId &&
      other.assetId == assetId &&
      other.aspect == aspect &&
      other.activeIndex == activeIndex &&
      other.reveal == reveal &&
      other.crop == crop &&
      other.flipH == flipH &&
      other.flipV == flipV &&
      listEquals(other.masks, masks);

  @override
  int get hashCode => Object.hash(
    docId,
    assetId,
    aspect,
    activeIndex,
    reveal,
    crop,
    flipH,
    flipV,
    Object.hashAll(masks),
  );
}

final RegExp _occlusionBlockPattern = RegExp(
  r'```meowo-occlusion\r?\n([^\n`]+)\r?\n```',
);

/// Extracts an optional `meowo-occlusion` fenced block and any remaining
/// Markdown (e.g., `[[Book#pN]]` caption or notes) from [markdown].
({ImageOcclusionSpec? spec, String remainingMarkdown})
parseImageOcclusionBlock(String markdown) {
  if (!markdown.contains(kImageOcclusionFenceTag)) {
    return (spec: null, remainingMarkdown: markdown);
  }
  final match = _occlusionBlockPattern.firstMatch(markdown);
  if (match == null) {
    return (spec: null, remainingMarkdown: markdown);
  }
  try {
    final decoded = jsonDecode(match.group(1)!.trim());
    final spec = ImageOcclusionSpec.tryFromJson(decoded);
    if (spec == null) {
      return (spec: null, remainingMarkdown: markdown);
    }
    final remaining = (markdown.substring(0, match.start) +
            markdown.substring(match.end))
        .trim();
    return (spec: spec, remainingMarkdown: remaining);
  } catch (_) {
    return (spec: null, remainingMarkdown: markdown);
  }
}

/// Clean human-readable summary for list previews (Backlinks, Flashcard
/// Browser) so occlusion cards never dump raw fenced JSON and Cloze cards
/// render clean `[…]` / `[hint]` blanks instead of raw `<!--c:1--> {{c1::}}`.
({bool isOcclusion, String title, String subtitle}) summarizeFlashcardFace(
  String frontMarkdown,
  String backMarkdown,
) {
  final parsedFront = parseImageOcclusionBlock(frontMarkdown);
  final parsedBack = parseImageOcclusionBlock(backMarkdown);
  final spec = parsedFront.spec ?? parsedBack.spec;
  if (spec != null) {
    final frontCaption = parsedFront.remainingMarkdown
        .replaceAll('\n', ' ')
        .trim();
    final backCaption = parsedBack.remainingMarkdown
        .replaceAll('\n', ' ')
        .trim();
    final idxLabel = '#${spec.activeIndex + 1}/${spec.masks.length}';
    final title = frontCaption.isNotEmpty
        ? frontCaption
        : (backCaption.isNotEmpty ? backCaption : 'Image Occlusion $idxLabel');
    final subtitle = frontCaption.isNotEmpty &&
            backCaption.isNotEmpty &&
            backCaption != frontCaption
        ? 'Image Occlusion · $idxLabel · $backCaption'
        : (frontCaption.isNotEmpty || backCaption.isNotEmpty
              ? 'Image Occlusion · $idxLabel'
              : '${spec.masks.length} masked region(s)');
    return (isOcclusion: true, title: title, subtitle: subtitle);
  }
  final cloze = parseClozeMarkdown(frontMarkdown);
  if (cloze.hasCloze) {
    final summary = summarizeClozeCard(cloze, backMarkdown);
    return (
      isOcclusion: false,
      title: summary.title,
      subtitle: summary.subtitle,
    );
  }
  final firstLine = frontMarkdown.split('\n').first.trim();
  final backPreview = backMarkdown.replaceAll('\n', ' ').trim();
  return (isOcclusion: false, title: firstLine, subtitle: backPreview);
}

/// Exact UTF-8 byte length of the fenced JSON block produced by
/// [encodeImageOcclusionMarkdown] for [spec] (excluding any caption).
int imageOcclusionFenceByteLength(ImageOcclusionSpec spec) {
  final payload = jsonEncode(spec.toJson());
  final block = '```$kImageOcclusionFenceTag\n$payload\n```';
  return utf8.encode(block).length;
}

/// Encodes an [ImageOcclusionSpec] into a deterministic fenced Markdown block
/// plus an optional length-bounded caption Markdown below it (truncating the
/// caption *before* encoding so the JSON fence is never severed).
String encodeImageOcclusionMarkdown(
  ImageOcclusionSpec spec, {
  String? captionMarkdown,
  int maxCaptionBytes = 2400,
}) {
  final payload = jsonEncode(spec.toJson());
  final block = '```$kImageOcclusionFenceTag\n$payload\n```';
  final rawCaption = (captionMarkdown ?? '').replaceAll('\u0000', '').trim();
  if (rawCaption.isEmpty) return block;
  final safeCaption = truncateUtf8Bytes(rawCaption, maxCaptionBytes);
  return '$block\n\n$safeCaption';
}

/// Computes normalized `[0, 1] x [0, 1]` occlusion mask rectangles for every
/// visible Study Tape (`BrushKind.tape`) stroke overlapping [image] on [page].
///
/// Handles rotated images cleanly and requires meaningful stroke overlap
/// (midpoint inside image or >= 20% local bounds overlap) to avoid false
/// slivers from neighboring diagrams.
List<Rect> collectStudyTapeMasksForImage(
  PageModel page,
  ImageElement image, {
  bool stopAfterFirst = false,
}) {
  if (image.assetId.isEmpty ||
      !image.x.isFinite ||
      !image.y.isFinite ||
      !image.w.isFinite ||
      !image.h.isFinite ||
      !image.rotation.isFinite ||
      image.w <= 1 ||
      image.h <= 1) {
    return const [];
  }
  final imgWorld = connectorElementBounds(image);
  final rotRad = -image.rotation * math.pi / 180.0;
  final hasRot = image.rotation.abs() > 1e-3;
  final cosA = hasRot ? math.cos(rotRad) : 1.0;
  final sinA = hasRot ? math.sin(rotRad) : 0.0;
  final center = image.bounds.center;

  // Determine image z-order (layerIndex, elementIndex) so tape painted strictly
  // behind an opaque image is ignored.
  int imgLayerIdx = -1;
  int imgElIdx = -1;
  for (var li = 0; li < page.layers.length; li++) {
    final els = page.layers[li].elements;
    for (var ei = 0; ei < els.length; ei++) {
      if (els[ei].id == image.id) {
        imgLayerIdx = li;
        imgElIdx = ei;
        break;
      }
    }
    if (imgLayerIdx >= 0) break;
  }

  final masks = <Rect>[];
  for (var li = 0; li < page.layers.length; li++) {
    final layer = page.layers[li];
    if (!layer.visible) continue;
    if (imgLayerIdx >= 0 && li < imgLayerIdx) continue;
    for (var ei = 0; ei < layer.elements.length; ei++) {
      if (imgLayerIdx >= 0 && li == imgLayerIdx && ei <= imgElIdx) continue;
      final el = layer.elements[ei];
      if (el is! StrokeElement ||
          el.highlighter ||
          el.brush != BrushKind.tape ||
          el.points.isEmpty) {
        continue;
      }
      final sb = el.bounds;
      if (!sb.overlaps(imgWorld)) continue;

      final halfTape = math.max(6.0, el.width * 1.3);
      var minX = double.infinity;
      var minY = double.infinity;
      var maxX = -double.infinity;
      var maxY = -double.infinity;
      for (final p in el.points) {
        var x = p.offset.dx;
        var y = p.offset.dy;
        if (!x.isFinite || !y.isFinite) continue;
        if (hasRot) {
          final dx = x - center.dx;
          final dy = y - center.dy;
          x = center.dx + dx * cosA - dy * sinA;
          y = center.dy + dx * sinA + dy * cosA;
        }
        if (x - halfTape < minX) minX = x - halfTape;
        if (y - halfTape < minY) minY = y - halfTape;
        if (x + halfTape > maxX) maxX = x + halfTape;
        if (y + halfTape > maxY) maxY = y + halfTape;
      }
      if (!minX.isFinite || !minY.isFinite || maxX <= minX || maxY <= minY) {
        continue;
      }
      final localStroke = Rect.fromLTRB(minX, minY, maxX, maxY);
      final localImg = Rect.fromLTWH(image.x, image.y, image.w, image.h);
      final inter = localStroke.intersect(localImg);
      if (inter.isEmpty || inter.width <= 0 || inter.height <= 0) continue;
      final strokeArea = math.max(1.0, localStroke.width * localStroke.height);
      final overlapFrac = (inter.width * inter.height) / strokeArea;
      if (!localImg.contains(localStroke.center) && overlapFrac < 0.20) {
        continue;
      }
      final nl = ((inter.left - image.x) / image.w).clamp(0.0, 1.0);
      final nt = ((inter.top - image.y) / image.h).clamp(0.0, 1.0);
      final nr = ((inter.right - image.x) / image.w).clamp(0.0, 1.0);
      final nb = ((inter.bottom - image.y) / image.h).clamp(0.0, 1.0);
      if (nr - nl >= 0.015 && nb - nt >= 0.015) {
        masks.add(Rect.fromLTRB(nl, nt, nr, nb));
        if (stopAfterFirst) return List.unmodifiable(masks);
      }
      if (masks.length >= 32) break;
    }
    if (masks.length >= 32) break;
  }
  masks.sort((a, b) {
    final rowCmp = (a.top * 10).floor().compareTo((b.top * 10).floor());
    if (rowCmp != 0) return rowCmp;
    return a.left.compareTo(b.left);
  });
  return List.unmodifiable(masks);
}

/// Generates one SM-2 Image-Occlusion flashcard `(front, back)` per Study Tape
/// mask drawn over each selected [ImageElement] (preserving image crop & flip).
/// Also returns the set of docked caption [TextElement] IDs consumed so callers
/// don't duplicate them as text flashcards.
({
  List<({String front, String back})> cards,
  Set<String> consumedCaptionIds,
}) extractImageOcclusionCards({
  required String documentId,
  required PageModel page,
  required Iterable<ImageElement> images,
}) {
  final allElements = <CanvasElement>[
    for (final l in page.layers)
      if (l.visible) ...l.elements,
  ];
  final connectors = allElements.whereType<StrokeElement>().where(
    (s) => s.isConnector,
  );
  final captionToImage = detectVisualExcerptCaptionPairs(
    allElements,
    connectors,
  );
  final imageToCaption = <String, TextElement>{};
  for (final e in captionToImage.entries) {
    final el = page.elementById(e.key);
    if (el is TextElement) imageToCaption[e.value] = el;
  }

  final out = <({String front, String back})>[];
  final consumedCaptions = <String>{};
  for (final image in images) {
    final masks = collectStudyTapeMasksForImage(page, image);
    if (masks.isEmpty) continue;
    final caption = imageToCaption[image.id];
    final captionMd = caption?.markdown.trim();
    if (caption != null) consumedCaptions.add(caption.id);
    final aspect = (image.w / math.max(1.0, image.h)).clamp(0.15, 8.0).toDouble();
    final crop = normalizeImageCrop(image);
    for (var i = 0; i < masks.length; i++) {
      final askSpec = ImageOcclusionSpec(
        docId: documentId,
        assetId: image.assetId,
        aspect: aspect,
        activeIndex: i,
        reveal: false,
        masks: masks,
        crop: crop,
        flipH: image.flipH,
        flipV: image.flipV,
      );
      final revealSpec = ImageOcclusionSpec(
        docId: documentId,
        assetId: image.assetId,
        aspect: aspect,
        activeIndex: i,
        reveal: true,
        masks: masks,
        crop: crop,
        flipH: image.flipH,
        flipV: image.flipV,
      );
      out.add((
        front: encodeImageOcclusionMarkdown(askSpec, captionMarkdown: captionMd),
        back: encodeImageOcclusionMarkdown(revealSpec, captionMarkdown: captionMd),
      ));
    }
  }
  return (cards: out, consumedCaptionIds: consumedCaptions);
}

/// Bounded in-memory LRU cache for decoded occlusion diagram images so flipping
/// ask -> reveal or stepping across N cards from the same diagram never
/// re-extracts or re-decodes the same PNG. Hands out ref-counted `.clone()`
/// handles so each widget owns and disposes its own handle safely.
class _OcclusionImageCache {
  static const int _maxEntries = 8;
  static const int _maxDecodeSide = 1200;

  static final LinkedHashMap<String, ui.Image> _cache = LinkedHashMap();
  static final Map<String, Future<ui.Image>> _inFlight = {};

  static String _key(MeowoRepository repo, String docId, String assetId) =>
      '${identityHashCode(repo)}::$docId::$assetId';

  static ui.Image? peekClone(
    MeowoRepository repo,
    String docId,
    String assetId,
  ) {
    final k = _key(repo, docId, assetId);
    final existing = _cache.remove(k);
    if (existing == null) return null;
    _cache[k] = existing;
    return existing.clone();
  }

  static Future<ui.Image> loadClone(
    MeowoRepository repo,
    String docId,
    String assetId,
  ) async {
    final cached = peekClone(repo, docId, assetId);
    if (cached != null) return cached;

    final k = _key(repo, docId, assetId);
    final pending = _inFlight[k];
    if (pending != null) {
      final base = await pending;
      return base.clone();
    }

    final future = _decodeFresh(repo, docId, assetId);
    _inFlight[k] = future;
    try {
      final decoded = await future;
      final prev = _cache.remove(k);
      prev?.dispose();
      _cache[k] = decoded;
      while (_cache.length > _maxEntries) {
        final oldestKey = _cache.keys.first;
        _cache.remove(oldestKey)?.dispose();
      }
      return decoded.clone();
    } finally {
      if (identical(_inFlight[k], future)) {
        _inFlight.remove(k);
      }
    }
  }

  static Future<ui.Image> _decodeFresh(
    MeowoRepository repo,
    String docId,
    String assetId,
  ) async {
    File? tempFile;
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      final occDir = Directory(
        '${Directory.systemTemp.path}${Platform.pathSeparator}meowo-assets-occlusion',
      );
      if (!await occDir.exists()) {
        await occDir.create(recursive: true);
      }
      tempFile = File(
        '${occDir.path}${Platform.pathSeparator}${IdGenerator.next()}.img',
      );
      await repo.extractAssetAsync(docId, assetId, tempFile.path);
      buffer = await ui.ImmutableBuffer.fromFilePath(tempFile.path);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final srcW = descriptor.width;
      final srcH = descriptor.height;
      int? targetW;
      int? targetH;
      if (srcW > 0 && srcH > 0 && math.max(srcW, srcH) > _maxDecodeSide) {
        final scale = _maxDecodeSide / math.max(srcW, srcH);
        targetW = math.max(1, (srcW * scale).round());
        targetH = math.max(1, (srcH * scale).round());
      }
      codec = await descriptor.instantiateCodec(
        targetWidth: targetW,
        targetHeight: targetH,
      );
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
      if (tempFile != null) {
        try {
          if (await tempFile.exists()) await tempFile.delete();
        } catch (_) {}
      }
    }
  }
}

/// Renders an interactive Image-Occlusion flashcard face backed by streaming
/// `extractAssetAsync` + `ImmutableBuffer.fromFilePath` decoding and a bounded
/// ref-counted LRU cache (zero flicker on ask -> reveal, zero upscaling OOM).
class ImageOcclusionCardView extends StatefulWidget {
  const ImageOcclusionCardView({
    super.key,
    required this.spec,
    required this.repository,
    this.maxHeight = 280,
  });

  final ImageOcclusionSpec spec;
  final MeowoRepository repository;
  final double maxHeight;

  @override
  State<ImageOcclusionCardView> createState() => _ImageOcclusionCardViewState();
}

class _ImageOcclusionCardViewState extends State<ImageOcclusionCardView> {
  ui.Image? _image;
  bool _loading = true;
  bool _failed = false;
  int _loadGen = 0;

  @override
  void initState() {
    super.initState();
    _syncOrLoadImage();
  }

  @override
  void didUpdateWidget(covariant ImageOcclusionCardView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spec.docId != widget.spec.docId ||
        oldWidget.spec.assetId != widget.spec.assetId ||
        oldWidget.repository != widget.repository) {
      _syncOrLoadImage();
    }
  }

  @override
  void dispose() {
    _loadGen++;
    _image?.dispose();
    _image = null;
    super.dispose();
  }

  void _syncOrLoadImage() {
    final hit = _OcclusionImageCache.peekClone(
      widget.repository,
      widget.spec.docId,
      widget.spec.assetId,
    );
    if (hit != null) {
      _loadGen++;
      final old = _image;
      _image = hit;
      old?.dispose();
      _loading = false;
      _failed = false;
      return;
    }
    unawaited(_loadImage());
  }

  Future<void> _loadImage() async {
    final gen = ++_loadGen;
    final old = _image;
    _image = null;
    old?.dispose();
    if (mounted) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }
    ui.Image? decoded;
    try {
      decoded = await _OcclusionImageCache.loadClone(
        widget.repository,
        widget.spec.docId,
        widget.spec.assetId,
      );
      if (!mounted || gen != _loadGen) {
        decoded.dispose();
        return;
      }
      setState(() {
        _image = decoded;
        _loading = false;
        _failed = false;
      });
      decoded = null;
    } catch (_) {
      decoded?.dispose();
      if (mounted && gen == _loadGen) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final activeNum = widget.spec.activeIndex + 1;
    final total = widget.spec.masks.length;
    final semanticLabel = _failed
        ? 'Image occlusion diagram unavailable'
        : _loading
            ? 'Loading image occlusion diagram'
            : widget.spec.reveal
                ? 'Image occlusion diagram revealed region $activeNum of $total'
                : 'Image occlusion diagram hidden region $activeNum of $total';

    return Semantics(
      image: true,
      label: semanticLabel,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: widget.maxHeight),
        child: AspectRatio(
          aspectRatio: widget.spec.aspect,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Container(
              key: ValueKey(
                'occlusion-view-${widget.spec.reveal ? 'reveal' : 'ask'}-${widget.spec.activeIndex}',
              ),
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
              child: _image != null
                  ? CustomPaint(
                      painter: _ImageOcclusionPainter(
                        image: _image!,
                        spec: widget.spec,
                      ),
                    )
                  : Center(
                      child: _loading
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                              ),
                            )
                          : Icon(
                              Icons.broken_image_outlined,
                              size: 28,
                              color: _failed
                                  ? scheme.onSurfaceVariant
                                  : scheme.outline,
                            ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ImageOcclusionPainter extends CustomPainter {
  const _ImageOcclusionPainter({required this.image, required this.spec});

  final ui.Image image;
  final ImageOcclusionSpec spec;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final imgW = image.width.toDouble();
    final imgH = image.height.toDouble();
    final src = Rect.fromLTRB(
      spec.crop.left * imgW,
      spec.crop.top * imgH,
      spec.crop.right * imgW,
      spec.crop.bottom * imgH,
    );
    final dst = Offset.zero & size;

    // Apply flipH/flipV strictly to the underlying image so occlusion masks
    // remain aligned to canvas coordinates and '?' glyphs are never mirrored.
    if (spec.flipH || spec.flipV) {
      canvas.save();
      canvas.translate(size.width * 0.5, size.height * 0.5);
      canvas.scale(spec.flipH ? -1.0 : 1.0, spec.flipV ? -1.0 : 1.0);
      canvas.translate(-size.width * 0.5, -size.height * 0.5);
      canvas.drawImageRect(
        image,
        src,
        dst,
        Paint()..filterQuality = FilterQuality.medium,
      );
      canvas.restore();
    } else {
      canvas.drawImageRect(
        image,
        src,
        dst,
        Paint()..filterQuality = FilterQuality.medium,
      );
    }

    for (var i = 0; i < spec.masks.length; i++) {
      final norm = spec.masks[i];
      final rect = Rect.fromLTRB(
        norm.left * size.width,
        norm.top * size.height,
        norm.right * size.width,
        norm.bottom * size.height,
      );
      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(5));
      final isActive = i == spec.activeIndex;

      if (isActive && spec.reveal) {
        // Peeled open: clear center showing the answer + crisp emerald highlight border!
        canvas.drawRRect(
          rrect,
          Paint()..color = const Color(0xFF1E7E5A).withValues(alpha: 0.14),
        );
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = const Color(0xFF1E7E5A)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4,
        );
      } else if (isActive) {
        // Active quiz target: warm terracotta-amber opaque cover + '?' badge.
        canvas.drawRRect(rrect, Paint()..color = const Color(0xFFB4692A));
        canvas.drawRRect(
          rrect,
          Paint()
            ..color = Colors.white.withValues(alpha: 0.85)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4,
        );
        final tp = TextPainter(
          text: TextSpan(
            text: '?',
            style: TextStyle(
              color: Colors.white,
              fontSize: (rect.height * 0.65).clamp(11.0, 22.0),
              fontWeight: FontWeight.w800,
              height: 1.0,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        if (tp.width <= rect.width + 6) {
          tp.paint(
            canvas,
            Offset(
              rect.center.dx - tp.width * 0.5,
              rect.center.dy - tp.height * 0.5,
            ),
          );
        }
        tp.dispose();
      } else {
        // Sibling mask: muted opaque warm-stone tape keeping other labels hidden.
        canvas.drawRRect(rrect, Paint()..color = const Color(0xFF5A554E));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ImageOcclusionPainter old) =>
      old.image != image || old.spec != spec;
}
