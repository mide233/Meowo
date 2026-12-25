import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const int _tarBlockSize = 512;

/// Streams all real regular files under [libraryPath] into a POSIX USTAR
/// `.tar.gz` archive at [targetPath] using bounded memory.
///
/// Symlinks and special files are skipped. Returns the number of archived
/// files. Returns `0` without creating [targetPath] if there are no regular
/// files to export.
Future<int> exportLibraryDirectoryToTarGz({
  required String libraryPath,
  required String targetPath,
}) async {
  final root = Directory(libraryPath);
  if (FileSystemEntity.typeSync(libraryPath, followLinks: false) !=
      FileSystemEntityType.directory) {
    return 0;
  }

  final entries = <({File file, String relativePath})>[];
  final rootPath = root.path.endsWith(Platform.pathSeparator)
      ? root.path
      : '${root.path}${Platform.pathSeparator}';
  await for (final entity in root.list(recursive: true, followLinks: false)) {
    if (entity is! File) continue;
    final stat = await entity.stat();
    if (stat.type != FileSystemEntityType.file) continue;
    var rel = entity.path.startsWith(rootPath)
        ? entity.path.substring(rootPath.length)
        : entity.uri.pathSegments.last;
    rel = rel.replaceAll('\\', '/');
    while (rel.startsWith('./')) {
      rel = rel.substring(2);
    }
    while (rel.startsWith('/')) {
      rel = rel.substring(1);
    }
    if (rel.isEmpty) continue;
    entries.add((file: entity, relativePath: rel));
  }

  if (entries.isEmpty) {
    return 0;
  }
  entries.sort((a, b) => a.relativePath.compareTo(b.relativePath));

  final tempFile = File('$targetPath.tmp-${DateTime.now().microsecondsSinceEpoch}');
  final targetFile = File(targetPath);
  IOSink? sink;
  var completed = false;
  try {
    await tempFile.parent.create(recursive: true);
    sink = tempFile.openWrite();
    final tarStream = _buildTarStream(entries);
    await sink.addStream(gzip.encoder.bind(tarStream));
    await sink.flush();
    await sink.close();
    sink = null;
    final targetType = await FileSystemEntity.type(
      targetPath,
      followLinks: false,
    );
    if (targetType == FileSystemEntityType.notFound) {
      await tempFile.rename(targetPath);
    } else if (targetType == FileSystemEntityType.file) {
      if (!Platform.isWindows) {
        // POSIX rename(2) atomically replaces an existing regular file.
        await tempFile.rename(targetPath);
      } else {
        final backup = File(
          '$targetPath.bak-${DateTime.now().microsecondsSinceEpoch}',
        );
        await targetFile.rename(backup.path);
        try {
          await tempFile.rename(targetPath);
          try {
            await backup.delete();
          } catch (_) {}
        } catch (_) {
          try {
            await backup.rename(targetPath);
          } catch (_) {}
          rethrow;
        }
      }
    } else {
      throw FileSystemException(
        'Export destination is not a regular file.',
        targetPath,
      );
    }
    completed = true;
    return entries.length;
  } finally {
    if (sink != null) {
      try {
        await sink.close();
      } catch (_) {}
    }
    if (!completed) {
      try {
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
      } catch (_) {}
    }
  }
}

/// Deletes all direct children inside [libraryPath] while preserving the empty
/// directory so the app can initialize a fresh workspace immediately.
Future<void> clearLibraryDirectory(String libraryPath) async {
  if (FileSystemEntity.typeSync(libraryPath, followLinks: false) !=
      FileSystemEntityType.directory) {
    return;
  }
  final dir = Directory(libraryPath);
  final children = dir.listSync(followLinks: false);
  for (final entity in children) {
    await entity.delete(recursive: true);
  }
}

Stream<List<int>> _buildTarStream(
  List<({File file, String relativePath})> entries,
) async* {
  for (final entry in entries) {
    final stat = await entry.file.stat();
    if (stat.type != FileSystemEntityType.file) continue;
    final expectedSize = stat.size;
    final mtimeSeconds = (stat.modified.millisecondsSinceEpoch ~/ 1000).clamp(
      0,
      0x1FFFFFFFF,
    );
    yield _buildUstarHeader(
      path: entry.relativePath,
      size: expectedSize,
      mtimeSeconds: mtimeSeconds,
    );

    var written = 0;
    await for (final chunk in entry.file.openRead()) {
      written += chunk.length;
      if (written > expectedSize) {
        throw FileSystemException(
          'File grew while exporting backup.',
          entry.file.path,
        );
      }
      yield chunk;
    }
    if (written != expectedSize) {
      throw FileSystemException(
        'File size changed while exporting backup.',
        entry.file.path,
      );
    }

    final remainder = written % _tarBlockSize;
    if (remainder != 0) {
      yield Uint8List(_tarBlockSize - remainder);
    }
  }
  // Standard POSIX tar EOF marker: two 512-byte zero blocks.
  yield Uint8List(_tarBlockSize * 2);
}

Uint8List _buildUstarHeader({
  required String path,
  required int size,
  required int mtimeSeconds,
}) {
  final header = Uint8List(_tarBlockSize);
  final split = _splitUstarPath(path);

  _writeBytes(header, 0, split.name, 100);
  _writeOctal(header, 100, 8, 0x1A4); // 0644
  _writeOctal(header, 108, 8, 0); // uid
  _writeOctal(header, 116, 8, 0); // gid
  _writeOctal(header, 124, 12, size);
  _writeOctal(header, 136, 12, mtimeSeconds);
  // Checksum field is filled with ASCII spaces during checksum calculation.
  for (var i = 148; i < 156; i++) {
    header[i] = 0x20;
  }
  header[156] = 0x30; // '0' regular file
  _writeAscii(header, 257, 'ustar');
  header[262] = 0x00;
  _writeAscii(header, 263, '00');
  if (split.prefix.isNotEmpty) {
    _writeBytes(header, 345, split.prefix, 155);
  }

  var checksum = 0;
  for (final byte in header) {
    checksum += byte;
  }
  final checksumStr = checksum.toRadixString(8).padLeft(6, '0');
  for (var i = 0; i < 6; i++) {
    header[148 + i] = checksumStr.codeUnitAt(i);
  }
  header[154] = 0;
  header[155] = 0x20;
  return header;
}

({List<int> prefix, List<int> name}) _splitUstarPath(String path) {
  final encoded = utf8.encode(path);
  if (encoded.length <= 100) {
    return (prefix: const [], name: encoded);
  }
  // Prefer splitting on a '/' boundary so both prefix (<=155) and name (<=100)
  // stay valid UTF-8 and standard tar extractors reconstruct the exact path.
  for (var i = encoded.length - 1; i >= 1; i--) {
    if (encoded[i] == 0x2F) {
      final prefixLen = i;
      final nameLen = encoded.length - i - 1;
      if (prefixLen <= 155 && nameLen > 0 && nameLen <= 100) {
        return (
          prefix: encoded.sublist(0, prefixLen),
          name: encoded.sublist(i + 1),
        );
      }
    }
  }
  // Fallback for unusually long single path components: truncate safely on a
  // UTF-8 rune boundary to 100 bytes.
  return (prefix: const [], name: _truncateUtf8Bytes(path, 100));
}

List<int> _truncateUtf8Bytes(String input, int maxBytes) {
  final out = <int>[];
  for (final rune in input.runes) {
    final encoded = utf8.encode(String.fromCharCode(rune));
    if (out.length + encoded.length > maxBytes) break;
    out.addAll(encoded);
  }
  return out;
}

void _writeBytes(Uint8List target, int offset, List<int> bytes, int maxLen) {
  final count = bytes.length < maxLen ? bytes.length : maxLen;
  for (var i = 0; i < count; i++) {
    target[offset + i] = bytes[i];
  }
}

void _writeAscii(Uint8List target, int offset, String value) {
  for (var i = 0; i < value.length; i++) {
    target[offset + i] = value.codeUnitAt(i);
  }
}

void _writeOctal(Uint8List target, int offset, int length, int value) {
  final str = value.toRadixString(8).padLeft(length - 1, '0');
  final trimmed = str.length > length - 1
      ? str.substring(str.length - (length - 1))
      : str;
  for (var i = 0; i < trimmed.length; i++) {
    target[offset + i] = trimmed.codeUnitAt(i);
  }
  target[offset + length - 1] = 0;
}
