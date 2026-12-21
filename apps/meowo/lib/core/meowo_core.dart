import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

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
typedef _VersionNative = Pointer<Utf8> Function();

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

  static String? _cachedPath;

  static String libraryVersion() {
    final library = DynamicLibrary.open(_resolveLibrary());
    final version = library.lookupFunction<_VersionNative, Pointer<Utf8> Function()>(
      'meowo_core_version',
    );
    return version().toDartString();
  }

  static Future<MeowoCore> open(String root, {bool acquireLock = true}) async {
    final library = DynamicLibrary.open(_resolveLibrary());
    final open = library.lookupFunction<_OpenExNative, _OpenExDart>(
      'meowo_workspace_open_ex',
    );
    final error = calloc<Pointer<Utf8>>();
    try {
      final path = root.toNativeUtf8();
      try {
        final handle = open(path, acquireLock ? 1 : 0, error);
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
