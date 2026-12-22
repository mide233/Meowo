import 'dart:async';
import 'dart:isolate';

import '../core/errors.dart';
import '../core/meowo_core.dart';

/// Persistent background isolate that keeps ONE read-only/shared native
/// `MeowoCore` handle alive across book page renders and EPUB reflow turns.
///
/// Keeping the native handle warm lets `BookSessionCache` reuse parsed MuPDF
/// documents, 8-page `fz_display_list` caches, and laid-out EPUB trees across
/// page turns and zoom tiles (reducing hot renders to ~2–8 ms) while holding
/// zero persistent SQLite locks between calls.
///
/// Pixel buffers are sent back via [TransferableTypedData] for zero-copy
/// isolate handoff.
class NativeRenderWorker {
  NativeRenderWorker({required this.libraryRoot});

  final String libraryRoot;

  SendPort? _sendPort;
  ReceivePort? _receivePort;
  Future<void>? _starting;
  bool _disposed = false;
  int _nextId = 1;
  final Map<int, Completer<Map<String, dynamic>>> _inflight = {};

  bool get isDisposed => _disposed;

  Future<void> _ensureStarted() async {
    if (_disposed) {
      throw MeowoException('invalid_handle', 'Render worker has been closed.');
    }
    if (_sendPort != null) return;
    if (_starting != null) return _starting!;
    final completer = Completer<void>();
    completer.future.ignore();
    _starting = completer.future;
    try {
      final readyPort = ReceivePort();
      final responsePort = ReceivePort();
      _receivePort = responsePort;
      responsePort.listen(_onMessage);
      await Isolate.spawn(
        _workerMain,
        (
          root: libraryRoot,
          readyPort: readyPort.sendPort,
          responsePort: responsePort.sendPort,
        ),
        debugName: 'meowo_render_worker',
      );
      final handshake = await readyPort.first;
      readyPort.close();
      if (handshake is Map && handshake['ok'] == true && handshake['port'] is SendPort) {
        final workerPort = handshake['port'] as SendPort;
        if (_disposed) {
          try {
            workerPort.send(const {'cmd': 'close'});
          } catch (_) {}
          throw MeowoException('invalid_handle', 'Render worker has been closed.');
        }
        _sendPort = workerPort;
        completer.complete();
      } else {
        final code = handshake is Map ? handshake['code'] as String? : null;
        final msg = handshake is Map ? handshake['message'] as String? : null;
        throw MeowoException(
          code ?? 'workspace_open_failed',
          msg ?? 'Failed to initialize render worker.',
        );
      }
    } catch (e, st) {
      _cleanupLocal();
      completer.completeError(e, st);
      rethrow;
    } finally {
      _starting = null;
    }
  }

  void _onMessage(dynamic message) {
    if (message is! Map) return;
    final id = message['id'];
    if (id is! int) return;
    final completer = _inflight.remove(id);
    if (completer == null || completer.isCompleted) return;
    completer.complete(message.cast<String, dynamic>());
  }

  Future<Map<String, dynamic>> _send(Map<String, dynamic> payload) async {
    await _ensureStarted();
    final port = _sendPort;
    if (_disposed || port == null) {
      throw MeowoException('invalid_handle', 'Render worker has been closed.');
    }
    final id = _nextId++;
    final completer = Completer<Map<String, dynamic>>();
    _inflight[id] = completer;
    port.send(<String, dynamic>{...payload, 'id': id});
    final response = await completer.future;
    if (response['ok'] != true) {
      throw MeowoException(
        response['code'] as String? ?? 'internal_error',
        response['message'] as String? ?? 'Render worker operation failed.',
      );
    }
    return response;
  }

  Future<RenderedRgbaBytes> renderBookPageRgba(
    String documentId,
    int pageIndex,
    double scale, {
    int clipX = 0,
    int clipY = 0,
    int clipW = 0,
    int clipH = 0,
  }) async {
    final response = await _send({
      'cmd': 'render_rgba',
      'documentId': documentId,
      'pageIndex': pageIndex,
      'scale': scale,
      'clipX': clipX,
      'clipY': clipY,
      'clipW': clipW,
      'clipH': clipH,
    });
    final ttd = response['pixels'] as TransferableTypedData;
    final pixels = ttd.materialize().asUint8List();
    return (
      pixels: pixels,
      width: response['width'] as int,
      height: response['height'] as int,
      stride: response['stride'] as int,
    );
  }

  Future<Map<String, dynamic>> invoke(String op, Map<String, dynamic> args) async {
    final response = await _send({
      'cmd': 'invoke',
      'op': op,
      'args': args,
    });
    final result = response['result'];
    if (result is Map) return result.cast<String, dynamic>();
    return <String, dynamic>{};
  }

  Future<void> evictBookSession([String? documentId]) async {
    if (_disposed || _sendPort == null) return;
    try {
      await invoke('evict_book_session', {
        if (documentId != null && documentId.isNotEmpty) 'documentId': documentId,
      });
    } catch (_) {
      // Best-effort eviction.
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final port = _sendPort;
    _sendPort = null;
    if (port != null) {
      try {
        port.send(const {'cmd': 'close'});
      } catch (_) {}
    }
    for (final completer in _inflight.values) {
      if (!completer.isCompleted) {
        completer.completeError(
          MeowoException('invalid_handle', 'Render worker was closed.'),
        );
      }
    }
    _inflight.clear();
    _cleanupLocal();
  }

  void _cleanupLocal() {
    _receivePort?.close();
    _receivePort = null;
    _sendPort = null;
  }

  static Future<void> _workerMain(
    ({String root, SendPort readyPort, SendPort responsePort}) init,
  ) async {
    MeowoCore? core;
    try {
      core = await MeowoCore.open(init.root, acquireLock: false);
    } on MeowoException catch (e) {
      init.readyPort.send({'ok': false, 'code': e.code, 'message': e.message});
      return;
    } catch (e) {
      init.readyPort.send({
        'ok': false,
        'code': 'workspace_open_failed',
        'message': e.toString(),
      });
      return;
    }

    final inbox = ReceivePort();
    init.readyPort.send({'ok': true, 'port': inbox.sendPort});

    await for (final dynamic raw in inbox) {
      if (raw is! Map) continue;
      final cmd = raw['cmd'];
      if (cmd == 'close') {
        break;
      }
      final id = raw['id'];
      try {
        if (cmd == 'render_rgba') {
          final rendered = core.renderBookPageRgba(
            raw['documentId'] as String,
            raw['pageIndex'] as int,
            (raw['scale'] as num).toDouble(),
            clipX: (raw['clipX'] as int?) ?? 0,
            clipY: (raw['clipY'] as int?) ?? 0,
            clipW: (raw['clipW'] as int?) ?? 0,
            clipH: (raw['clipH'] as int?) ?? 0,
          );
          init.responsePort.send({
            'id': id,
            'ok': true,
            'pixels': TransferableTypedData.fromList([rendered.pixels]),
            'width': rendered.width,
            'height': rendered.height,
            'stride': rendered.stride,
          });
        } else if (cmd == 'invoke') {
          final op = raw['op'] as String;
          final args = (raw['args'] as Map?)?.cast<String, dynamic>();
          final result = core.call(op, args);
          init.responsePort.send({'id': id, 'ok': true, 'result': result});
        } else {
          init.responsePort.send({
            'id': id,
            'ok': false,
            'code': 'bad_request',
            'message': 'Unknown render worker command: $cmd',
          });
        }
      } on MeowoException catch (e) {
        init.responsePort.send({
          'id': id,
          'ok': false,
          'code': e.code,
          'message': e.message,
        });
      } catch (e) {
        init.responsePort.send({
          'id': id,
          'ok': false,
          'code': 'internal_error',
          'message': e.toString(),
        });
      }
    }

    inbox.close();
    core.close();
  }
}
