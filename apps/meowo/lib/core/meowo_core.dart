import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'errors.dart';

typedef _OpenExNative = Uint64 Function(Pointer<Utf8>, Int32, Pointer<Pointer<Utf8>>);
typedef _OpenExDart = int Function(Pointer<Utf8>, int, Pointer<Pointer<Utf8>>);
typedef _CloseNative = Void Function(Uint64);
typedef _CloseDart = void Function(int);
typedef _InvokeNative = Pointer<Utf8> Function(Uint64, Pointer<Utf8>, Pointer<Pointer<Utf8>>);
typedef _InvokeDart = Pointer<Utf8> Function(int, Pointer<Utf8>, Pointer<Pointer<Utf8>>);
typedef _FreeNative = Void Function(Pointer<Utf8>);
typedef _FreeDart = void Function(Pointer<Utf8>);
typedef _BufferFreeNative = Void Function(Pointer<Uint8>);
typedef _BufferFreeDart = void Function(Pointer<Uint8>);
typedef _VersionNative = Pointer<Utf8> Function();
typedef _RenderRgbaNative = Pointer<Uint8> Function(
  Uint64,
  Pointer<Utf8>,
  Int32,
  Double,
  Int32,
  Int32,
  Int32,
  Int32,
  Pointer<Int32>,
  Pointer<Int32>,
  Pointer<Int32>,
  Pointer<Pointer<Utf8>>,
);
typedef _RenderRgbaDart = Pointer<Uint8> Function(
  int,
  Pointer<Utf8>,
  int,
  double,
  int,
  int,
  int,
  int,
  Pointer<Int32>,
  Pointer<Int32>,
  Pointer<Int32>,
  Pointer<Pointer<Utf8>>,
);
typedef _RenderEpubReflowRgbaNative = Pointer<Uint8> Function(
  Uint64,
  Pointer<Utf8>,
  Int32,
  Double,
  Double,
  Double,
  Double,
  Pointer<Int32>,
  Pointer<Int32>,
  Pointer<Int32>,
  Pointer<Pointer<Utf8>>,
);
typedef _RenderEpubReflowRgbaDart = Pointer<Uint8> Function(
  int,
  Pointer<Utf8>,
  int,
  double,
  double,
  double,
  double,
  Pointer<Int32>,
  Pointer<Int32>,
  Pointer<Int32>,
  Pointer<Pointer<Utf8>>,
);
typedef _GetPagePackedNative = Pointer<Uint8> Function(
  Uint64,
  Pointer<Utf8>,
  Pointer<Size>,
  Pointer<Pointer<Utf8>>,
);
typedef _GetPagePackedDart = Pointer<Uint8> Function(
  int,
  Pointer<Utf8>,
  Pointer<Size>,
  Pointer<Pointer<Utf8>>,
);
typedef _SaveDocPackedNative = Pointer<Utf8> Function(
  Uint64,
  Pointer<Uint8>,
  Size,
  Pointer<Pointer<Utf8>>,
);
typedef _SaveDocPackedDart = Pointer<Utf8> Function(
  int,
  Pointer<Uint8>,
  int,
  Pointer<Pointer<Utf8>>,
);

typedef RenderedRgbaBytes = ({
  Uint8List pixels,
  int width,
  int height,
  int stride,
});

/// Thin, synchronous wrapper around the C ABI.
///
/// The core speaks JSON for control messages and uses files for large assets,
/// so this boundary never allocates multi-megabyte strings for user data.
class MeowoCore {
  MeowoCore._(this._library, this._handle);

  final DynamicLibrary _library;
  final int _handle;
  bool _closed = false;

  late final _CloseDart _close =
      _library.lookupFunction<_CloseNative, _CloseDart>('meowo_workspace_close');
  late final _InvokeDart _invoke =
      _library.lookupFunction<_InvokeNative, _InvokeDart>('meowo_invoke');
  late final _FreeDart _free = _library.lookupFunction<_FreeNative, _FreeDart>('meowo_free');
  late final _BufferFreeDart _bufferFree =
      _library.lookupFunction<_BufferFreeNative, _BufferFreeDart>('meowo_buffer_free');
  late final _RenderRgbaDart _renderRgba =
      _library.lookupFunction<_RenderRgbaNative, _RenderRgbaDart>('meowo_render_book_page_rgba');
  late final _RenderEpubReflowRgbaDart _renderEpubReflowRgba =
      _library.lookupFunction<_RenderEpubReflowRgbaNative, _RenderEpubReflowRgbaDart>(
        'meowo_render_epub_reflow_rgba',
      );
  late final _GetPagePackedDart _getPagePacked =
      _library.lookupFunction<_GetPagePackedNative, _GetPagePackedDart>('meowo_get_page_packed');
  late final _SaveDocPackedDart _saveDocPacked =
      _library.lookupFunction<_SaveDocPackedNative, _SaveDocPackedDart>('meowo_save_document_packed');

  static String? _cachedPath;

  static String libraryVersion() {
    final library = DynamicLibrary.open(_resolveLibrary());
    final version = library.lookupFunction<_VersionNative, Pointer<Utf8> Function()>(
      'meowo_core_version',
    );
    return version().toDartString();
  }

  static Future<MeowoCore> open(
    String root, {
    bool acquireLock = true,
    bool forceReadOnly = false,
  }) async {
    final library = DynamicLibrary.open(_resolveLibrary());
    final open = library.lookupFunction<_OpenExNative, _OpenExDart>(
      'meowo_workspace_open_ex',
    );
    final error = calloc<Pointer<Utf8>>();
    try {
      final path = root.toNativeUtf8();
      try {
        final handle = open(path, forceReadOnly ? -1 : (acquireLock ? 1 : 0), error);
        if (handle == 0) {
          throw _parseError(error, library, fallbackCode: 'workspace_open_failed');
        }
        final core = MeowoCore._(library, handle);
        try {
          final info = core.call('workspace_info');
          if (info['version'] == null) {
            throw MeowoException('bad_core', 'Core version information is missing.');
          }
          return core;
        } catch (_) {
          core.close();
          rethrow;
        }
      } finally {
        malloc.free(path);
      }
    } finally {
      calloc.free(error);
    }
  }

  Map<String, dynamic> call(String op, [Map<String, dynamic>? args]) {
    if (_closed) {
      throw MeowoException('invalid_handle', 'Library handle has already been closed.');
    }
    final request = <String, dynamic>{'op': op, ...?args};
    final payload = jsonEncode(request).toNativeUtf8();
    final error = calloc<Pointer<Utf8>>();
    try {
      final result = _invoke(_handle, payload, error);
      if (result == nullptr) {
        throw _parseError(error, _library, fallbackCode: 'core_call_failed');
      }
      try {
        final dynamic decoded;
        try {
          decoded = jsonDecode(result.toDartString());
        } on FormatException catch (e) {
          throw MeowoException('bad_core', 'Core returned invalid JSON for $op: ${e.message}');
        }
        if (decoded is Map<String, dynamic>) return decoded;
        if (decoded is Map) return decoded.cast<String, dynamic>();
        throw MeowoException('bad_core', 'Core returned a non-object JSON value for $op.');
      } finally {
        _free(result);
      }
    } finally {
      malloc.free(payload);
      calloc.free(error);
    }
  }

  /// Renders a book page (or viewport-clipped high-DPI tile when
  /// [clipW] > 0 && [clipH] > 0) directly to tightly packed RGBA8888 pixels.
  RenderedRgbaBytes renderBookPageRgba(
    String documentId,
    int pageIndex,
    double scale, {
    int clipX = 0,
    int clipY = 0,
    int clipW = 0,
    int clipH = 0,
  }) {
    if (_closed) {
      throw MeowoException('invalid_handle', 'Library handle has already been closed.');
    }
    final docIdPtr = documentId.toNativeUtf8();
    final outW = calloc<Int32>();
    final outH = calloc<Int32>();
    final outStride = calloc<Int32>();
    final error = calloc<Pointer<Utf8>>();
    try {
      final raw = _renderRgba(
        _handle,
        docIdPtr,
        pageIndex,
        scale,
        clipX,
        clipY,
        clipW,
        clipH,
        outW,
        outH,
        outStride,
        error,
      );
      if (raw == nullptr) {
        throw _parseError(error, _library, fallbackCode: 'render_failed');
      }
      try {
        final w = outW.value;
        final h = outH.value;
        final stride = outStride.value;
        if (w <= 0 || h <= 0 || stride < w * 4) {
          throw MeowoException('bad_core', 'Core returned invalid RGBA dimensions.');
        }
        final totalBytes = stride * h;
        final copy = Uint8List(totalBytes);
        copy.setAll(0, raw.asTypedList(totalBytes));
        return (pixels: copy, width: w, height: h, stride: stride);
      } finally {
        _bufferFree(raw);
      }
    } finally {
      malloc.free(docIdPtr);
      calloc.free(outW);
      calloc.free(outH);
      calloc.free(outStride);
      calloc.free(error);
    }
  }

  /// Layouts (when needed) and renders a reflowable EPUB page directly to
  /// tightly packed RGBA8888 pixels without reverting to fixed A4 layout.
  RenderedRgbaBytes renderEpubReflowRgba(
    String documentId,
    int pageIndex, {
    required double width,
    required double height,
    required double fontSize,
    required double scale,
  }) {
    if (_closed) {
      throw MeowoException('invalid_handle', 'Library handle has already been closed.');
    }
    final docIdPtr = documentId.toNativeUtf8();
    final outW = calloc<Int32>();
    final outH = calloc<Int32>();
    final outStride = calloc<Int32>();
    final error = calloc<Pointer<Utf8>>();
    try {
      final raw = _renderEpubReflowRgba(
        _handle,
        docIdPtr,
        pageIndex,
        width,
        height,
        fontSize,
        scale,
        outW,
        outH,
        outStride,
        error,
      );
      if (raw == nullptr) {
        throw _parseError(error, _library, fallbackCode: 'render_failed');
      }
      try {
        final w = outW.value;
        final h = outH.value;
        final stride = outStride.value;
        if (w <= 0 || h <= 0 || stride < w * 4) {
          throw MeowoException('bad_core', 'Core returned invalid RGBA dimensions.');
        }
        final totalBytes = stride * h;
        final copy = Uint8List(totalBytes);
        copy.setAll(0, raw.asTypedList(totalBytes));
        return (pixels: copy, width: w, height: h, stride: stride);
      } finally {
        _bufferFree(raw);
      }
    } finally {
      malloc.free(docIdPtr);
      calloc.free(outW);
      calloc.free(outH);
      calloc.free(outStride);
      calloc.free(error);
    }
  }

  /// Loads one page in compact binary MPK1 format (zero JSON arrays for strokes).
  Uint8List getPagePacked(Map<String, dynamic> args) {
    if (_closed) {
      throw MeowoException('invalid_handle', 'Library handle has already been closed.');
    }
    final payload = jsonEncode(args).toNativeUtf8();
    final outSize = calloc<Size>();
    final error = calloc<Pointer<Utf8>>();
    try {
      final raw = _getPagePacked(_handle, payload, outSize, error);
      if (raw == nullptr) {
        throw _parseError(error, _library, fallbackCode: 'core_call_failed');
      }
      try {
        final len = outSize.value;
        if (len <= 0) {
          throw MeowoException('bad_core', 'Core returned empty MPK1 page payload.');
        }
        final copy = Uint8List(len);
        copy.setAll(0, raw.asTypedList(len));
        return copy;
      } finally {
        _bufferFree(raw);
      }
    } finally {
      malloc.free(payload);
      calloc.free(outSize);
      calloc.free(error);
    }
  }

  /// Saves a document batch in compact binary MPK1 format.
  Map<String, dynamic> saveDocumentPacked(Uint8List payload) {
    if (_closed) {
      throw MeowoException('invalid_handle', 'Library handle has already been closed.');
    }
    final nativeBuf = malloc<Uint8>(payload.length);
    final error = calloc<Pointer<Utf8>>();
    try {
      nativeBuf.asTypedList(payload.length).setAll(0, payload);
      final result = _saveDocPacked(_handle, nativeBuf, payload.length, error);
      if (result == nullptr) {
        throw _parseError(error, _library, fallbackCode: 'core_call_failed');
      }
      try {
        final decoded = jsonDecode(result.toDartString());
        if (decoded is Map<String, dynamic>) return decoded;
        if (decoded is Map) return decoded.cast<String, dynamic>();
        throw MeowoException('bad_core', 'Core returned non-object JSON for save_document_packed.');
      } on FormatException catch (e) {
        throw MeowoException('bad_core', 'Core returned invalid JSON: ${e.message}');
      } finally {
        _free(result);
      }
    } finally {
      malloc.free(nativeBuf);
      calloc.free(error);
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _close(_handle);
  }

  static MeowoException _parseError(
    Pointer<Pointer<Utf8>> pointer,
    DynamicLibrary library, {
    required String fallbackCode,
  }) {
    final value = pointer.value;
    if (value == nullptr) {
      return MeowoException(fallbackCode, 'Native core call failed.');
    }
    final free = library.lookupFunction<_FreeNative, _FreeDart>('meowo_free');
    final String raw;
    try {
      raw = value.toDartString();
    } finally {
      free(value);
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['code'] is String) {
        return MeowoException(
          decoded['code'] as String,
          decoded['message'] is String ? decoded['message'] as String : raw,
        );
      }
    } on FormatException {
      // Older or unexpected native errors may be plain text.
    }
    return MeowoException(fallbackCode, raw);
  }

  static String _resolveLibrary() {
    if (_cachedPath != null) return _cachedPath!;
    if (Platform.isAndroid) return _cachedPath = 'libmeowo_core.so';
    final env = Platform.environment['MEOWO_CORE_LIB'];
    if (env != null && env.isNotEmpty && File(env).existsSync()) {
      return _cachedPath = env;
    }
    final name = Platform.isWindows ? 'meowo_core.dll' : 'libmeowo_core.so';
    final candidates = <String>[];
    final executable = File(Platform.resolvedExecutable);
    candidates.add(
      '${executable.parent.path}${Platform.pathSeparator}lib${Platform.pathSeparator}$name',
    );
    candidates.add('${executable.parent.path}${Platform.pathSeparator}$name');
    var dir = Directory.current.absolute;
    for (var i = 0; i < 6; i++) {
      candidates.add('${dir.path}/packages/meowo_core/native/build/$name');
      if (Platform.isWindows) {
        candidates.add('${dir.path}/packages/meowo_core/native/build/Release/$name');
      }
      candidates.add('${dir.path}/build/$name');
      final parent = dir.parent;
      if (parent.path == dir.path) break;
      dir = parent;
    }
    for (final candidate in candidates) {
      if (File(candidate).existsSync()) return _cachedPath = candidate;
    }
    throw MeowoException(
      'core_library_missing',
      'Unable to locate $name. Build packages/meowo_core/native or set MEOWO_CORE_LIB.',
    );
  }
}
