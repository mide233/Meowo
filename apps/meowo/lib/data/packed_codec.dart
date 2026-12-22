import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import '../core/models.dart';
import 'save_batch.dart';

const int _mpk1Magic = 0x314B504D; // "MPK1" little-endian
const int _pointBytes = 12; // float32 x, float32 y, float32 pressure

/// Encodes a [SaveBatch] into compact binary MPK1 format:
///   [u32 "MPK1"][u32 json_len][json_utf8]
///   [u32 stroke_count]([u32 id_len][id_utf8][u32 pt_count][f32[3]*pt_count]...)
///
/// Stroke elements in `upsertElements` omit `"points"` in the JSON header and
/// write their coordinates directly into the binary float32 table, eliminating
/// JSON number formatting and parsing on both sides of the C ABI.
Uint8List encodeSaveBatchMpk1(String documentId, SaveBatch batch) {
  final headerMap = <String, dynamic>{
    'documentId': documentId,
    if (batch.title != null) 'title': batch.title,
    if (batch.brushes != null) 'brushes': batch.brushes!.toJson(),
    if (batch.upsertPages.isNotEmpty)
      'upsertPages': [
        for (final page in batch.upsertPages.values) page.toPageWriteJson(),
      ],
    if (batch.deletePages.isNotEmpty) 'deletePages': batch.deletePages.toList(),
    if (batch.pageOrder != null) 'pageOrder': batch.pageOrder,
    if (batch.upsertLayers.isNotEmpty)
      'upsertLayers': [
        for (final entry in batch.upsertLayers.entries)
          {
            'id': entry.value.layer.id,
            'pageId': entry.value.pageId,
            'index': entry.value.layer.index,
            'name': entry.value.layer.name,
            'visible': entry.value.layer.visible,
            'locked': entry.value.layer.locked,
            'opacity': entry.value.layer.opacity,
          },
      ],
    if (batch.deleteLayers.isNotEmpty)
      'deleteLayers': batch.deleteLayers.toList(),
    if (batch.layerOrder.isNotEmpty)
      'layerOrder': [
        for (final entry in batch.layerOrder.entries)
          {'pageId': entry.key, 'ids': entry.value},
      ],
    if (batch.deleteElements.isNotEmpty)
      'deleteElements': batch.deleteElements.toList(),
    if (batch.elementOrder.isNotEmpty)
      'elementOrder': [
        for (final entry in batch.elementOrder.entries)
          {'layerId': entry.key, 'ids': entry.value},
      ],
  };
  final packedStrokes = <({Uint8List idBytes, StrokeElement stroke})>[];
  var strokeTableBytes = 4; // uint32 stroke_count

  if (batch.upsertElements.isNotEmpty) {
    final slimElements = <Map<String, dynamic>>[];
    for (final entry in batch.upsertElements.values) {
      final element = entry.element;
      if (element is StrokeElement) {
        // Build stroke metadata directly without calling element.toJson(),
        // avoiding double-serializing all stroke points to JSON only to drop them.
        final data = <String, dynamic>{
          'id': element.id,
          'type': element.type,
          'color': colorToHex(element.color),
          'width': element.width,
          'opacity': element.opacity,
          'highlighter': element.highlighter,
          if (element.brush != BrushKind.ballpoint) 'brush': element.brush.name,
          if (element.fromElementId != null &&
              element.fromElementId!.isNotEmpty)
            'fromElementId': element.fromElementId,
          if (element.toElementId != null && element.toElementId!.isNotEmpty)
            'toElementId': element.toElementId,
        };
        slimElements.add({
          'id': element.id,
          'layerId': entry.layerId,
          'index': entry.index,
          'data': data,
        });
        final idBytes = utf8.encode(element.id);
        final ptCount = element.points.length;
        packedStrokes.add((idBytes: idBytes, stroke: element));
        strokeTableBytes += 4 + idBytes.length + 4 + ptCount * _pointBytes;
      } else {
        slimElements.add({
          'id': element.id,
          'layerId': entry.layerId,
          'index': entry.index,
          'data': element.toJson(),
        });
      }
    }
    headerMap['upsertElements'] = slimElements;
  }

  final headerBytes = utf8.encode(jsonEncode(headerMap));

  final out = Uint8List(8 + headerBytes.length + strokeTableBytes);
  final view = ByteData.sublistView(out);
  view.setUint32(0, _mpk1Magic, Endian.little);
  view.setUint32(4, headerBytes.length, Endian.little);
  out.setRange(8, 8 + headerBytes.length, headerBytes);

  var pos = 8 + headerBytes.length;
  view.setUint32(pos, packedStrokes.length, Endian.little);
  pos += 4;
  for (final item in packedStrokes) {
    view.setUint32(pos, item.idBytes.length, Endian.little);
    pos += 4;
    out.setRange(pos, pos + item.idBytes.length, item.idBytes);
    pos += item.idBytes.length;

    final pts = item.stroke.points;
    view.setUint32(pos, pts.length, Endian.little);
    pos += 4;
    for (var i = 0; i < pts.length; i++) {
      final pt = pts[i];
      view.setFloat32(pos, pt.offset.dx, Endian.little);
      view.setFloat32(pos + 4, pt.offset.dy, Endian.little);
      view.setFloat32(pos + 8, pt.pressure, Endian.little);
      pos += _pointBytes;
    }
  }
  return out;
}

/// Decodes a compact binary MPK1 page payload returned by `meowo_get_page_packed`
/// into an immutable [PageModel], hydrating stroke points directly from
/// little-endian float32 arrays without JSON number parsing.
PageModel decodePageMpk1(Uint8List bytes) {
  if (bytes.length < 12) {
    throw const FormatException('MPK1 page payload is truncated');
  }
  final view = ByteData.sublistView(bytes);
  final magic = view.getUint32(0, Endian.little);
  if (magic != _mpk1Magic) {
    throw const FormatException('Unknown MPK1 page magic');
  }
  final jsonLen = view.getUint32(4, Endian.little);
  if (jsonLen == 0 || 8 + jsonLen + 4 > bytes.length) {
    throw const FormatException('Invalid MPK1 header length');
  }
  final headerText = utf8.decode(Uint8List.sublistView(bytes, 8, 8 + jsonLen));
  final decoded = jsonDecode(headerText);
  if (decoded is! Map) {
    throw const FormatException('MPK1 header is not a JSON object');
  }
  final map = decoded.cast<String, dynamic>();

  var pos = 8 + jsonLen;
  final strokeCount = view.getUint32(pos, Endian.little);
  pos += 4;

  final strokePoints = <String, List<StrokePoint>>{};
  for (var s = 0; s < strokeCount; s++) {
    if (pos + 4 > bytes.length) {
      throw const FormatException('MPK1 stroke id length truncated');
    }
    final idLen = view.getUint32(pos, Endian.little);
    pos += 4;
    if (idLen == 0 || pos + idLen + 4 > bytes.length) {
      throw const FormatException('MPK1 stroke id truncated');
    }
    final id = utf8.decode(Uint8List.sublistView(bytes, pos, pos + idLen));
    pos += idLen;
    final ptCount = view.getUint32(pos, Endian.little);
    pos += 4;
    final byteLen = ptCount * _pointBytes;
    if (pos + byteLen > bytes.length) {
      throw const FormatException('MPK1 stroke points truncated');
    }
    final points = List<StrokePoint>.generate(ptCount, (i) {
      final offset = pos + i * _pointBytes;
      final x = view.getFloat32(offset, Endian.little);
      final y = view.getFloat32(offset + 4, Endian.little);
      final p = view.getFloat32(offset + 8, Endian.little);
      return StrokePoint(Offset(x, y), p);
    }, growable: false);
    pos += byteLen;
    strokePoints[id] = points;
  }
  if (pos != bytes.length) {
    throw const FormatException('MPK1 payload has trailing bytes');
  }

  final rawLayers = asList(map['layers']);
  final layers = <PageLayer>[];
  for (final rawLayer in rawLayers) {
    final lm = asMap(rawLayer);
    final rawElements = asList(lm['elements']);
    final elements = <CanvasElement>[];
    for (final rawEl in rawElements) {
      final em = asMap(rawEl);
      final elType = readString(em['type']);
      final elId = readString(em['id']);
      if (elType == 'stroke' && strokePoints.containsKey(elId)) {
        elements.add(
          StrokeElement(
            id: elId,
            color: colorFromHex(readString(em['color'], '#222222')),
            width: readDouble(em['width'], 2),
            opacity: readDouble(em['opacity'], 1).clamp(0, 1).toDouble(),
            highlighter: readBool(em['highlighter']),
            brush: BrushKind.parse(readNullableString(em['brush'])),
            fromElementId: readNullableString(em['fromElementId']),
            toElementId: readNullableString(em['toElementId']),
            points: List.unmodifiable(strokePoints[elId]!),
          ),
        );
      } else {
        elements.add(CanvasElement.fromJson(em));
      }
    }
    layers.add(
      PageLayer(
        id: readString(lm['id']),
        index: readInt(lm['index']),
        name: readString(lm['name']),
        visible: readBool(lm['visible'], true),
        locked: readBool(lm['locked']),
        opacity: readDouble(lm['opacity'], 1).clamp(0, 1).toDouble(),
        elements: List.unmodifiable(elements),
      ),
    );
  }

  return PageModel(
    id: readString(map['id']),
    index: readInt(map['index']),
    width: readDouble(map['width'], 595.276),
    height: readDouble(map['height'], 841.89),
    background: PageBackground.parse(readNullableString(map['background'])),
    isNotePage: readBool(map['isNotePage']),
    sourceIndex: readNullableInt(map['sourceIndex']),
    sourceAssetId: readNullableString(map['sourceAssetId']),
    body: map['body'] is Map ? BodyText.fromJson(asMap(map['body'])) : null,
    textContent: readString(map['textContent']),
    margins: map['margins'] is Map
        ? PageMargins.fromJson(asMap(map['margins']))
        : PageMargins.zero,
    title: readString(map['title']),
    layers: List.unmodifiable(layers),
  );
}
