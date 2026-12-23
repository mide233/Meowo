import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';

import '../core/errors.dart';

const MethodChannel _filesChannel = MethodChannel('app.meowo/files');

/// Where an export should be written.
///
/// On desktop [filePath] is the user-chosen path and [contentUri] is null. On
/// Android, SAF only returns a content URI; exports are written to a temporary
/// file ([filePath]) and copied to [contentUri] when complete.
class ExportDestination {
  ExportDestination({
    required this.filePath,
    required this.displayName,
    required this.exists,
    this.contentUri,
  });

  final String filePath;

  /// Actual display name reported by the provider/SAF destination.
  ///
  /// Updated after create/copy because DocumentsUI disambiguates duplicate
  /// names (for example `name (1).pdf`). UI callers read [userVisiblePath].
  String displayName;
  final bool exists;
  final String? contentUri;

  bool get usesSaf => contentUri != null;

  String get userVisiblePath => usesSaf ? displayName : filePath;
}

/// A file selected for import or asset insertion.
///
/// On Android the bytes live in the app cache; call [discardPickedFile] once
/// the file has been consumed (or on failure).
class PickedFile {
  const PickedFile({
    required this.path,
    required this.name,
    required this.mime,
    this.size,
  });

  final String path;
  final String name;
  final String mime;

  /// Actual copied size when known, otherwise null.
  final int? size;
}

/// Picks one document and returns its app-readable path/name/mime/size.
///
/// On Android this uses `ACTION_OPEN_DOCUMENT` through the `app.meowo/files`
/// bridge and streams the selected document to the app cache in a background
/// thread (never loading it into memory). Returns null when the user cancels.
/// On desktop it delegates to `file_selector.openFile`.
Future<PickedFile?> pickFileForImport({
  List<String>? mimeTypes,
  List<String>? extensions,
}) async {
  if (Platform.isAndroid) {
    try {
      final raw = await _filesChannel.invokeMapMethod<String, dynamic>('openDocument', {
        if (mimeTypes != null && mimeTypes.isNotEmpty) 'mimeTypes': mimeTypes,
        if (extensions != null && extensions.isNotEmpty) 'extensions': extensions,
      });
      if (raw == null) return null;
      final path = raw['path'];
      if (path is! String || path.isEmpty) {
        throw MeowoException('file_pick_failed', 'Invalid file picker response.');
      }
      final rawName = raw['name'];
      final name = rawName is String && rawName.isNotEmpty
          ? rawName
          : path.split(Platform.pathSeparator).last;
      final rawMime = raw['mime'];
      final mime = rawMime is String && rawMime.isNotEmpty
          ? rawMime
          : _mimeTypeFromName(name);
      final rawSize = raw['size'];
      final size = rawSize is num ? rawSize.toInt() : null;
      return PickedFile(path: path, name: name, mime: mime, size: size);
    } on PlatformException catch (error) {
      throw MeowoException(
        error.code == 'busy' ? 'saf_busy' : 'file_pick_failed',
        error.message ?? error.code,
      );
    } on MissingPluginException catch (error) {
      throw MeowoException('file_pick_failed', error.toString());
    }
  }

  final ext = extensions?.where((value) => value.trim().isNotEmpty).toList() ?? const <String>[];
  final mts = mimeTypes?.where((value) => value.trim().isNotEmpty).toList() ?? const <String>[];
  final groups = <XTypeGroup>[
    if (ext.isNotEmpty || mts.isNotEmpty)
      XTypeGroup(
        label: 'Files',
        extensions: ext.isEmpty ? null : ext,
        mimeTypes: mts.isEmpty ? null : mts,
      ),
  ];
  final file = await openFile(acceptedTypeGroups: groups);
  if (file == null) return null;
  final name = file.name.isNotEmpty ? file.name : file.path.split(Platform.pathSeparator).last;
  final rawMime = file.mimeType;
  final mime = (rawMime != null && rawMime.isNotEmpty) ? rawMime : _mimeTypeFromName(name);
  int? size;
  try {
    size = await file.length();
  } catch (_) {
    size = null;
  }
  return PickedFile(path: file.path, name: name, mime: mime, size: size);
}

/// Picks one or more documents for batch import.
///
/// On Android this launches `ACTION_OPEN_DOCUMENT` with `EXTRA_ALLOW_MULTIPLE`
/// and streams every selected document to app cache on a background thread.
/// On desktop it delegates to `file_selector.openFiles`. Returns an empty list
/// when the user cancels.
Future<List<PickedFile>> pickFilesForImport({
  List<String>? mimeTypes,
  List<String>? extensions,
}) async {
  if (Platform.isAndroid) {
    try {
      final rawList = await _filesChannel.invokeListMethod<dynamic>(
        'openDocuments',
        {
          if (mimeTypes != null && mimeTypes.isNotEmpty) 'mimeTypes': mimeTypes,
          if (extensions != null && extensions.isNotEmpty)
            'extensions': extensions,
        },
      );
      if (rawList == null || rawList.isEmpty) return const [];
      final picked = <PickedFile>[];
      for (final item in rawList) {
        if (item is! Map) continue;
        final path = item['path'];
        if (path is! String || path.isEmpty) continue;
        final rawName = item['name'];
        final name = rawName is String && rawName.isNotEmpty
            ? rawName
            : path.split(Platform.pathSeparator).last;
        final rawMime = item['mime'];
        final mime = rawMime is String && rawMime.isNotEmpty
            ? rawMime
            : _mimeTypeFromName(name);
        final rawSize = item['size'];
        final size = rawSize is num ? rawSize.toInt() : null;
        picked.add(PickedFile(path: path, name: name, mime: mime, size: size));
      }
      return picked;
    } on PlatformException catch (error) {
      throw MeowoException(
        error.code == 'busy' ? 'saf_busy' : 'file_pick_failed',
        error.message ?? error.code,
      );
    } on MissingPluginException catch (error) {
      throw MeowoException('file_pick_failed', error.toString());
    }
  }

  final ext = extensions?.where((value) => value.trim().isNotEmpty).toList() ??
      const <String>[];
  final mts = mimeTypes?.where((value) => value.trim().isNotEmpty).toList() ??
      const <String>[];
  final groups = <XTypeGroup>[
    if (ext.isNotEmpty || mts.isNotEmpty)
      XTypeGroup(
        label: 'Files',
        extensions: ext.isEmpty ? null : ext,
        mimeTypes: mts.isEmpty ? null : mts,
      ),
  ];
  final files = await openFiles(acceptedTypeGroups: groups);
  if (files.isEmpty) return const [];
  final picked = <PickedFile>[];
  for (final file in files) {
    final name = file.name.isNotEmpty
        ? file.name
        : file.path.split(Platform.pathSeparator).last;
    final rawMime = file.mimeType;
    final mime = (rawMime != null && rawMime.isNotEmpty)
        ? rawMime
        : _mimeTypeFromName(name);
    int? size;
    try {
      size = await file.length();
    } catch (_) {
      size = null;
    }
    picked.add(PickedFile(path: file.path, name: name, mime: mime, size: size));
  }
  return picked;
}

/// Best-effort removal of the Android cache copy returned by [pickFileForImport].
///
/// Does nothing on desktop platforms where [PickedFile.path] is the original
/// user file.
Future<void> discardPickedFile(PickedFile file) async {
  try {
    final picked = File(file.path);
    final parent = picked.parent;
    final parentName = parent.path.split(Platform.pathSeparator).last;
    if (parentName.startsWith('meowo-sketch-')) {
      // Strictly verify the sketch temp directory is a real child of
      // Directory.systemTemp (never a user folder or symlink) before deleting.
      final stat = await FileStat.stat(parent.path);
      if (stat.type == FileSystemEntityType.directory) {
        final sysTempReal = await Directory.systemTemp.resolveSymbolicLinks();
        final parentParentReal = await parent.parent.resolveSymbolicLinks();
        if (parentParentReal == sysTempReal) {
          await parent.delete(recursive: true);
        }
      }
      return;
    }
    if (!Platform.isAndroid) return;
    if (parentName.startsWith('meowo-picked-')) {
      await parent.delete(recursive: true);
    } else if (await picked.exists()) {
      await picked.delete();
    }
  } catch (_) {
    // Cache cleanup is best effort.
  }
}

/// Sanitizes and UTF-8-byte-limits a suggested export filename.
///
/// Android's ext4/FUSE cache directory and SAF titles reject path separators;
/// keeping the final component comfortably below 255 UTF-8 bytes also avoids
/// `ENAMETOOLONG` for long Chinese/emoji titles.
String sanitizeExportFileName(String suggestedName, {String fallback = 'export'}) {
  var name = suggestedName.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_').trim();
  name = name.replaceAll(RegExp(r'[ .]+$'), '');
  if (name.isEmpty || name == '.' || name == '..') name = fallback;
  final dot = name.lastIndexOf('.');
  var stem = dot > 0 ? name.substring(0, dot) : name;
  var ext = dot > 0 ? name.substring(dot) : '';
  if (ext.isNotEmpty) {
    final extBytes = utf8.encode(ext).length;
    if (extBytes > 32 || ext.contains(' ')) {
      stem = name;
      ext = '';
    }
  }
  final extBytes = utf8.encode(ext).length;
  final maxStemBytes = 200 - extBytes;
  stem = _truncateUtf8(stem, maxStemBytes < 1 ? 1 : maxStemBytes).trim();
  stem = stem.replaceAll(RegExp(r'[ .]+$'), '');
  if (stem.isEmpty || stem == '.' || stem == '..') stem = fallback;
  return '$stem$ext';
}

String _truncateUtf8(String value, int maxBytes) {
  final out = StringBuffer();
  var used = 0;
  for (final rune in value.runes) {
    final bytes = utf8.encode(String.fromCharCode(rune)).length;
    if (used + bytes > maxBytes) break;
    out.writeCharCode(rune);
    used += bytes;
  }
  return out.toString();
}

String _mimeTypeFromName(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return 'application/octet-stream';
  final ext = name.substring(dot + 1).toLowerCase();
  const mimeTypes = <String, String>{
    'pdf': 'application/pdf',
    'epub': 'application/epub+zip',
    'md': 'text/markdown',
    'markdown': 'text/markdown',
    'txt': 'text/plain',
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'webp': 'image/webp',
    'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'zip': 'application/zip',
    'csv': 'text/csv',
    'html': 'text/html',
  };
  return mimeTypes[ext] ?? 'application/octet-stream';
}

Future<ExportDestination?> chooseExportDestination({
  required String suggestedName,
  required String mime,
}) async {
  final safeName = sanitizeExportFileName(suggestedName);
  if (Platform.isAndroid) {
    Directory? dir;
    try {
      // Create the temp directory first so a storage failure cannot leave an
      // empty SAF document behind.
      dir = await Directory.systemTemp.createTemp('meowo-export-');
      final raw = await _filesChannel.invokeMethod<dynamic>('createDocument', {
        'name': safeName,
        'mime': mime,
      });
      if (raw == null) {
        await _deleteDirectory(dir);
        return null;
      }
      String? uri;
      String? actualName;
      if (raw is String) {
        uri = raw;
      } else if (raw is Map) {
        final rawUri = raw['uri'];
        if (rawUri is String) uri = rawUri;
        final rawName = raw['displayName'];
        if (rawName is String && rawName.trim().isNotEmpty) {
          actualName = rawName.trim();
        }
      }
      if (uri == null || uri.isEmpty) {
        throw MeowoException('export_create_failed', 'Invalid document picker response.');
      }
      return ExportDestination(
        filePath: '${dir.path}${Platform.pathSeparator}$safeName',
        displayName: actualName ?? safeName,
        exists: false,
        contentUri: uri,
      );
    } on PlatformException catch (error) {
      if (dir != null) await _deleteDirectory(dir);
      throw MeowoException(
        error.code == 'busy' ? 'saf_busy' : 'export_create_failed',
        error.message ?? error.code,
      );
    } on MissingPluginException catch (error) {
      if (dir != null) await _deleteDirectory(dir);
      throw MeowoException('export_create_failed', error.toString());
    } catch (error) {
      if (dir != null) await _deleteDirectory(dir);
      if (error is MeowoException) rethrow;
      throw MeowoException('export_create_failed', error.toString());
    }
  }
  final location = await getSaveLocation(suggestedName: safeName);
  if (location == null) return null;
  final exists = await File(location.path).exists();
  return ExportDestination(
    filePath: location.path,
    displayName: location.path,
    exists: exists,
  );
}

/// Copies a completed SAF export into its destination URI and removes the
/// temporary file. Desktop exports are already at their final path.
Future<void> commitExportDestination(ExportDestination destination) async {
  if (!destination.usesSaf) return;
  final uri = destination.contentUri;
  if (uri == null) return;
  try {
    final raw = await _filesChannel.invokeMethod<dynamic>('copyFileToUri', {
      'uri': uri,
      'path': destination.filePath,
    });
    String? actualName;
    if (raw is Map) {
      final rawName = raw['displayName'];
      if (rawName is String && rawName.trim().isNotEmpty) {
        actualName = rawName.trim();
      }
    } else if (raw is String && raw.trim().isNotEmpty) {
      actualName = raw.trim();
    }
    if (actualName != null) {
      destination.displayName = actualName;
    }
  } on PlatformException catch (error) {
    await _deleteSafDocument(uri);
    if (error.code == 'cancelled') {
      throw MeowoException('export_copy_cancelled', error.message ?? 'Copy cancelled.');
    }
    throw MeowoException('export_copy_failed', error.message ?? error.code);
  } on MissingPluginException catch (error) {
    await _deleteSafDocument(uri);
    throw MeowoException('export_copy_failed', error.toString());
  } catch (error) {
    await _deleteSafDocument(uri);
    rethrow;
  } finally {
    await _deleteTemp(destination);
  }
}

Future<void> discardExportDestination(ExportDestination destination) async {
  if (!destination.usesSaf) return;
  final uri = destination.contentUri;
  if (uri != null) {
    await cancelSafCopy(uri);
  }
  await _deleteTemp(destination);
  await _deleteSafDocument(uri);
}

/// Best-effort cancellation of an in-flight SAF copy for [contentUri].
Future<void> cancelSafCopy(String contentUri) async {
  try {
    await _filesChannel.invokeMethod<void>('cancelCopy', {'uri': contentUri});
  } on PlatformException catch (_) {
    // Best-effort cancellation.
  } on MissingPluginException catch (_) {
    // Best-effort cancellation.
  }
}

/// Best-effort deletion of a SAF document previously created for export.
Future<void> deleteSafDocument(String contentUri) => _deleteSafDocument(contentUri);

Future<void> _deleteSafDocument(String? contentUri) async {
  if (contentUri == null || contentUri.isEmpty) return;
  try {
    await _filesChannel.invokeMethod<bool>('deleteDocument', {'uri': contentUri});
  } on PlatformException catch (_) {
    // Best-effort SAF cleanup.
  } on MissingPluginException catch (_) {
    // Best-effort SAF cleanup.
  }
}

Future<void> _deleteTemp(ExportDestination destination) async {
  try {
    final file = File(destination.filePath);
    final dir = file.parent;
    final dirName = dir.path.split(Platform.pathSeparator).last;
    if (dirName.startsWith('meowo-export-')) {
      await dir.delete(recursive: true);
    } else if (await file.exists()) {
      await file.delete();
    }
  } catch (_) {
    // Temporary files are best-effort cleanup.
  }
}

Future<void> _deleteDirectory(Directory dir) async {
  try {
    await dir.delete(recursive: true);
  } catch (_) {
    // Temporary files are best-effort cleanup.
  }
}

Future<void> openFileWithSystem({required String path, required String mime}) async {
  if (Platform.isAndroid) {
    try {
      await _filesChannel.invokeMethod<void>('openFile', {'path': path, 'mime': mime});
    } on PlatformException catch (error) {
      if (error.code == 'no_handler') {
        throw MeowoException(
          'attachment_open_unsupported',
          error.message ?? error.code,
        );
      }
      throw MeowoException('attachment_open_failed', error.message ?? error.code);
    } on MissingPluginException catch (error) {
      throw MeowoException('attachment_open_failed', error.toString());
    }
    return;
  }
  if (Platform.isLinux) {
    try {
      // Launch detached so xdg-open / spawned viewers never hang the UI
      // isolate by keeping inherited stdout/stderr descriptors open.
      await Process.start('xdg-open', [path], mode: ProcessStartMode.detached);
    } on ProcessException catch (error) {
      throw MeowoException('attachment_open_failed', error.message);
    }
    return;
  }
  if (Platform.isWindows) {
    try {
      await Process.start(
        'cmd',
        ['/c', 'start', '', path],
        mode: ProcessStartMode.detached,
      );
    } on ProcessException catch (error) {
      throw MeowoException('attachment_open_failed', error.message);
    }
    return;
  }
  throw MeowoException(
    'attachment_open_unsupported',
    'Opening attachments is not supported on this platform yet.',
  );
}

/// Whether [raw] is a well-formed `http://` or `https://` URL that can be
/// safely handed off to the system default browser.
bool isOpenableExternalUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return false;
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return false;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return false;
  return uri.host.isNotEmpty;
}

/// Opens a validated `http://` or `https://` URL in the system default browser.
Future<void> openExternalUrl(String raw) async {
  final trimmed = raw.trim();
  if (!isOpenableExternalUrl(trimmed)) {
    throw MeowoException('invalid_url', 'Only http/https URLs can be opened.');
  }
  if (Platform.isAndroid) {
    try {
      await _filesChannel.invokeMethod<void>('openUrl', {'url': trimmed});
    } on PlatformException catch (error) {
      throw MeowoException('url_open_failed', error.message ?? error.code);
    } on MissingPluginException catch (error) {
      throw MeowoException('url_open_failed', error.toString());
    }
    return;
  }
  if (Platform.isLinux) {
    try {
      await Process.start('xdg-open', [trimmed], mode: ProcessStartMode.detached);
    } on ProcessException catch (error) {
      throw MeowoException('url_open_failed', error.message);
    }
    return;
  }
  if (Platform.isWindows) {
    try {
      await Process.start(
        'cmd',
        ['/c', 'start', '', trimmed],
        mode: ProcessStartMode.detached,
      );
    } on ProcessException catch (error) {
      throw MeowoException('url_open_failed', error.message);
    }
    return;
  }
  throw MeowoException(
    'url_open_unsupported',
    'Opening external URLs is not supported on this platform yet.',
  );
}

/// Copies PNG image bytes to the system clipboard.
///
/// On Android, stages the PNG under `cacheDir/meowo-open/clipboard/` and
/// publishes a `FileProvider` `content://` URI via `ClipboardManager`. On
/// Linux, uses `wl-copy` (Wayland) or `xclip` (X11); on Windows, uses
/// PowerShell `Windows.Forms.Clipboard.SetImage`.
Future<void> copyPngImageToClipboard(Uint8List pngBytes) async {
  if (pngBytes.isEmpty) {
    throw MeowoException('clipboard_failed', 'Empty PNG screenshot.');
  }
  final tempFile = File(
    '${Directory.systemTemp.path}${Platform.pathSeparator}meowo-clip-${DateTime.now().microsecondsSinceEpoch}.png',
  );
  try {
    await tempFile.writeAsBytes(pngBytes, flush: true);
    if (Platform.isAndroid) {
      try {
        await _filesChannel.invokeMethod<bool>('copyImageToClipboard', {
          'path': tempFile.path,
        });
      } on PlatformException catch (error) {
        throw MeowoException(
          'clipboard_failed',
          error.message ?? error.code,
        );
      } on MissingPluginException catch (error) {
        throw MeowoException('clipboard_failed', error.toString());
      }
      return;
    }
    if (Platform.isLinux) {
      final hasWayland =
          (Platform.environment['WAYLAND_DISPLAY'] ?? '').isNotEmpty;
      if (hasWayland) {
        try {
          final proc = await Process.start('wl-copy', ['--type', 'image/png']);
          proc.stdin.add(pngBytes);
          await proc.stdin.close();
          if (await proc.exitCode == 0) return;
        } catch (_) {}
      }
      try {
        final res = await Process.run('xclip', [
          '-selection',
          'clipboard',
          '-t',
          'image/png',
          '-i',
          tempFile.path,
        ]);
        if (res.exitCode == 0) return;
      } catch (_) {}
      throw MeowoException(
        'clipboard_failed',
        'Neither wl-copy nor xclip is available to copy images.',
      );
    }
    if (Platform.isWindows) {
      final escaped = tempFile.path.replaceAll("'", "''");
      final res = await Process.run('powershell', [
        '-NoProfile',
        '-STA',
        '-Command',
        "Add-Type -AssemblyName System.Windows.Forms; "
            "\$img = [System.Drawing.Image]::FromFile('$escaped'); "
            "[System.Windows.Forms.Clipboard]::SetImage(\$img); "
            "\$img.Dispose();",
      ]);
      if (res.exitCode != 0) {
        throw MeowoException('clipboard_failed', '${res.stderr}');
      }
      return;
    }
    throw MeowoException(
      'clipboard_unsupported',
      'Image clipboard is not supported on this platform.',
    );
  } finally {
    try {
      if (await tempFile.exists()) await tempFile.delete();
    } catch (_) {}
  }
}
