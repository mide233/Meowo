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
  const ExportDestination({
    required this.filePath,
    required this.displayName,
    required this.exists,
    this.contentUri,
  });

  final String filePath;
  final String displayName;
  final bool exists;
  final String? contentUri;

  bool get usesSaf => contentUri != null;

  String get userVisiblePath => usesSaf ? displayName : filePath;
}

Future<ExportDestination?> chooseExportDestination({
  required String suggestedName,
  required String mime,
}) async {
  if (Platform.isAndroid) {
    final uri = await _filesChannel.invokeMethod<String>('createDocument', {
      'name': suggestedName,
      'mime': mime,
    });
    if (uri == null) return null;
    final safeName = suggestedName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final dir = await Directory.systemTemp.createTemp('meowo-export-');
    final path = '${dir.path}${Platform.pathSeparator}$safeName';
    return ExportDestination(
      filePath: path,
      displayName: safeName,
      exists: false,
      contentUri: uri,
    );
  }
  final location = await getSaveLocation(suggestedName: suggestedName);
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
  try {
    await _filesChannel.invokeMethod<void>('copyFileToUri', {
      'uri': destination.contentUri,
      'path': destination.filePath,
    });
  } finally {
    await _deleteTemp(destination);
  }
}

Future<void> discardExportDestination(ExportDestination destination) async {
  if (!destination.usesSaf) return;
  await _deleteTemp(destination);
}

Future<void> _deleteTemp(ExportDestination destination) async {
  try {
    final file = File(destination.filePath);
    final dir = file.parent;
    if (dir.path.contains('meowo-export-')) {
      await dir.delete(recursive: true);
    } else if (await file.exists()) {
      await file.delete();
    }
  } catch (_) {
    // Temporary files are best-effort cleanup.
  }
}

Future<void> openFileWithSystem({required String path, required String mime}) async {
  if (Platform.isAndroid) {
    try {
      await _filesChannel.invokeMethod<void>('openFile', {'path': path, 'mime': mime});
    } on PlatformException catch (error) {
      throw MeowoException('attachment_open_failed', error.message ?? error.code);
    }
    return;
  }
  if (Platform.isLinux) {
    final result = await Process.run('xdg-open', [path]);
    if (result.exitCode != 0) {
      throw MeowoException('attachment_open_failed', 'xdg-open exited with ${result.exitCode}');
    }
    return;
  }
  throw MeowoException(
    'attachment_open_unsupported',
    'Opening attachments is not supported on this platform yet.',
  );
}
