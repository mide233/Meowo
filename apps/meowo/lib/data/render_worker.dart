import 'dart:async';
import 'dart:collection';
import 'dart:isolate';

import '../core/errors.dart';
import '../core/meowo_core.dart';

/// Cooperative cancellation token for queued [NativeRenderWorker] requests.
/// Cancelled requests are skipped before native MuPDF work begins.
class RenderCancelToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() {
    _cancelled = true;
  }
}

class _QueuedRenderRequest {
  _QueuedRenderRequest({
    required this.id,
    required this.payload,
    required this.completer,
    this.cancelToken,
  });

  final int id;
  final Map<String, dynamic> payload;
  final Completer<Map<String, dynamic>> completer;
  final RenderCancelToken? cancelToken;
}

/// Persistent background isolate that keeps ONE read-only/shared native
/// `MeowoCore` handle alive across book page renders and EPUB reflow turns.
///
/// Uses a 2-lane priority queue (`high` default for foreground page renders,
/// `lowPriority: true` for background Library cover renders) with cooperative
/// cancellation so active foreground page renders always preempt queued cover
/// renders.
///
/// Pixel buffers are sent back via [TransferableTypedData] for zero-copy
/// isolate handoff.
class NativeRenderWorker {
  NativeRenderWorker({required this.libraryRoot, this.readOnly = false});

  static final Object _lowPriorityZoneKey = Object();

  /// Runs [action] inside a zone where any [renderBookPageRgba] call that does
  /// not explicitly set `lowPriority` is routed to the low-priority lane.
  static R runWithLowPriority<R>(R Function() action) =>
      runZoned(action, zoneValues: {_lowPriorityZoneKey: true});

  final String libraryRoot;
  final bool readOnly;

  static const Duration _handshakeTimeout = Duration(seconds: 10);

  SendPort? _sendPort;
  ReceivePort? _receivePort;
  ReceivePort? _errorPort;
  ReceivePort? _exitPort;
  Future<void>? _starting;
  Completer<Object>? _startupAbort;
  final List<Future<void>> _orphanCleanups = [];
  bool _disposed = false;
  bool _busy = false;
  int _nextId = 1;
  int _workerGeneration = 0;
  final Map<int, Completer<Map<String, dynamic>>> _inflight = {};
  final Queue<_QueuedRenderRequest> _highQueue = Queue();
  final Queue<_QueuedRenderRequest> _lowQueue = Queue();

  bool get isDisposed => _disposed;

  Future<void> _ensureStarted() async {
    if (_disposed) {
      throw MeowoException('invalid_handle', 'Render worker has been closed.');
    }
    if (_sendPort != null) return;
    final existing = _starting;
    if (existing != null) return existing;
    final completer = Completer<void>();
    final startingFuture = completer.future;
    completer.future.ignore();
    _starting = startingFuture;
    final abort = Completer<Object>();
    _startupAbort = abort;
    final generation = ++_workerGeneration;
    ReceivePort? readyPort;
    ReceivePort? responsePort;
    ReceivePort? errorPort;
    ReceivePort? exitPort;
    var spawned = false;
    Future<dynamic>? readyFuture;
    try {
      readyPort = ReceivePort();
      responsePort = ReceivePort();
      errorPort = ReceivePort();
      exitPort = ReceivePort();
      final localErrorPort = errorPort;
      final localExitPort = exitPort;
      void onControlPortEvent(dynamic _) {
        localErrorPort.close();
        localExitPort.close();
        if (identical(_errorPort, localErrorPort)) _errorPort = null;
        if (identical(_exitPort, localExitPort)) _exitPort = null;
        if (generation != _workerGeneration) return;
        if (_sendPort == null) {
          if (!abort.isCompleted) {
            abort.complete(
              MeowoException(
                'invalid_handle',
                'Render worker exited unexpectedly.',
              ),
            );
          }
        } else {
          _handleWorkerExit(generation);
        }
      }

      errorPort.listen(onControlPortEvent);
      exitPort.listen(onControlPortEvent);
      responsePort.listen(_onMessage);
      await Isolate.spawn(
        _workerMain,
        (
          root: libraryRoot,
          readOnly: readOnly,
          readyPort: readyPort.sendPort,
          responsePort: responsePort.sendPort,
        ),
        debugName: 'meowo_render_worker',
        onError: errorPort.sendPort,
        onExit: exitPort.sendPort,
      );
      spawned = true;
      readyFuture = readyPort.first;
      final handshake = await Future.any<dynamic>([
        readyFuture,
        abort.future.then<dynamic>((error) => throw error),
      ]).timeout(_handshakeTimeout);
      readyPort.close();
      readyPort = null;
      final workerPort =
          handshake is Map && handshake['ok'] == true && handshake['port'] is SendPort
          ? handshake['port'] as SendPort
          : null;
      if (generation != _workerGeneration || _disposed) {
        if (workerPort != null) {
          try {
            workerPort.send(const {'cmd': 'close'});
          } catch (_) {}
        }
        throw MeowoException('invalid_handle', 'Render worker has been closed.');
      }
      if (workerPort != null) {
        _sendPort = workerPort;
        _receivePort = responsePort;
        responsePort = null;
        _errorPort = errorPort;
        errorPort = null;
        _exitPort = exitPort;
        exitPort = null;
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
      if (spawned && readyPort != null) {
        _retireOrphanedStartup(
          readyPort: readyPort,
          readyFuture: readyFuture,
          responsePort: responsePort,
          errorPort: errorPort,
          exitPort: exitPort,
        );
      } else {
        readyPort?.close();
        responsePort?.close();
        errorPort?.close();
        exitPort?.close();
      }
      if (identical(_receivePort, responsePort)) _receivePort = null;
      if (identical(_errorPort, errorPort)) _errorPort = null;
      if (identical(_exitPort, exitPort)) _exitPort = null;
      if (!completer.isCompleted) completer.completeError(e, st);
      rethrow;
    } finally {
      if (identical(_starting, startingFuture)) _starting = null;
      if (identical(_startupAbort, abort)) _startupAbort = null;
    }
  }

  void _retireOrphanedStartup({
    required ReceivePort readyPort,
    required Future<dynamic>? readyFuture,
    required ReceivePort? responsePort,
    required ReceivePort? errorPort,
    required ReceivePort? exitPort,
  }) {
    late final Future<void> cleanup;
    cleanup = () async {
      try {
        final dynamic handshake = await (readyFuture ?? readyPort.first)
            .timeout(_handshakeTimeout);
        if (handshake is Map && handshake['port'] is SendPort) {
          final ackPort = ReceivePort();
          try {
            (handshake['port'] as SendPort).send(<String, dynamic>{
              'cmd': 'close',
              'ackPort': ackPort.sendPort,
            });
            await ackPort.first.timeout(const Duration(seconds: 2));
          } catch (_) {
          } finally {
            ackPort.close();
          }
        }
      } catch (_) {
      } finally {
        readyPort.close();
        responsePort?.close();
        errorPort?.close();
        exitPort?.close();
      }
    }();
    _orphanCleanups.add(cleanup);
    cleanup.whenComplete(() => _orphanCleanups.remove(cleanup));
  }

  void _handleWorkerExit(int generation) {
    if (generation != _workerGeneration || _disposed) return;
    if (_sendPort == null) return;
    _sendPort = null;
    _busy = false;
    final receive = _receivePort;
    _receivePort = null;
    receive?.close();
    final errorPort = _errorPort;
    _errorPort = null;
    errorPort?.close();
    final exitPort = _exitPort;
    _exitPort = null;
    exitPort?.close();
    final error = MeowoException(
      'invalid_handle',
      'Render worker exited unexpectedly.',
    );
    final pending = _inflight.values.toList();
    _inflight.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) {
        completer.completeError(error);
      }
    }
    _failAllQueued(error);
  }

  void _onMessage(dynamic message) {
    if (message is! Map) return;
    final id = message['id'];
    if (id is! int) return;
    final completer = _inflight.remove(id);
    _busy = false;
    if (completer != null && !completer.isCompleted) {
      completer.complete(message.cast<String, dynamic>());
    }
    _pumpQueue();
  }

  _QueuedRenderRequest? _dequeueNext() {
    while (_highQueue.isNotEmpty) {
      final next = _highQueue.removeFirst();
      if (next.cancelToken?.isCancelled ?? false) {
        if (!next.completer.isCompleted) {
          next.completer.completeError(
            MeowoException('cancelled', 'Render request was cancelled.'),
          );
        }
        continue;
      }
      return next;
    }
    while (_lowQueue.isNotEmpty) {
      final next = _lowQueue.removeFirst();
      if (next.cancelToken?.isCancelled ?? false) {
        if (!next.completer.isCompleted) {
          next.completer.completeError(
            MeowoException('cancelled', 'Render request was cancelled.'),
          );
        }
        continue;
      }
      return next;
    }
    return null;
  }

  void _failAllQueued(Object error, [StackTrace? stackTrace]) {
    while (_highQueue.isNotEmpty) {
      final req = _highQueue.removeFirst();
      if (!req.completer.isCompleted) {
        req.completer.completeError(error, stackTrace);
      }
    }
    while (_lowQueue.isNotEmpty) {
      final req = _lowQueue.removeFirst();
      if (!req.completer.isCompleted) {
        req.completer.completeError(error, stackTrace);
      }
    }
  }

  void _pumpQueue() {
    if (_disposed || _busy) return;
    if (_highQueue.isEmpty && _lowQueue.isEmpty) return;
    final port = _sendPort;
    if (port == null) {
      if (_starting == null) {
        unawaited(
          _ensureStarted().then(
            (_) => _pumpQueue(),
            onError: (Object error, StackTrace stack) {
              _failAllQueued(error, stack);
            },
          ),
        );
      }
      return;
    }
    final req = _dequeueNext();
    if (req == null) return;
    _busy = true;
    _inflight[req.id] = req.completer;
    port.send(<String, dynamic>{...req.payload, 'id': req.id});
  }

  Future<Map<String, dynamic>> _send(
    Map<String, dynamic> payload, {
    bool lowPriority = false,
    RenderCancelToken? cancelToken,
  }) async {
    if (_disposed) {
      throw MeowoException('invalid_handle', 'Render worker has been closed.');
    }
    if (cancelToken?.isCancelled ?? false) {
      throw MeowoException('cancelled', 'Render request was cancelled.');
    }
    final id = _nextId++;
    final completer = Completer<Map<String, dynamic>>();
    final req = _QueuedRenderRequest(
      id: id,
      payload: payload,
      completer: completer,
      cancelToken: cancelToken,
    );
    if (lowPriority) {
      _lowQueue.add(req);
    } else {
      _highQueue.add(req);
    }
    _pumpQueue();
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
    bool lowPriority = false,
    RenderCancelToken? cancelToken,
  }) async {
    final effectiveLowPriority =
        lowPriority || (Zone.current[_lowPriorityZoneKey] == true);
    final response = await _send(
      {
        'cmd': 'render_rgba',
        'documentId': documentId,
        'pageIndex': pageIndex,
        'scale': scale,
        'clipX': clipX,
        'clipY': clipY,
        'clipW': clipW,
        'clipH': clipH,
      },
      lowPriority: effectiveLowPriority,
      cancelToken: cancelToken,
    );
    final ttd = response['pixels'] as TransferableTypedData;
    final pixels = ttd.materialize().asUint8List();
    return (
      pixels: pixels,
      width: response['width'] as int,
      height: response['height'] as int,
      stride: response['stride'] as int,
    );
  }

  Future<RenderedRgbaBytes> renderEpubReflowRgba(
    String documentId,
    int pageIndex, {
    required double width,
    required double height,
    required double fontSize,
    required double scale,
    bool lowPriority = false,
    RenderCancelToken? cancelToken,
  }) async {
    final effectiveLowPriority =
        lowPriority || (Zone.current[_lowPriorityZoneKey] == true);
    final response = await _send(
      {
        'cmd': 'render_epub_reflow_rgba',
        'documentId': documentId,
        'pageIndex': pageIndex,
        'width': width,
        'height': height,
        'fontSize': fontSize,
        'scale': scale,
      },
      lowPriority: effectiveLowPriority,
      cancelToken: cancelToken,
    );
    final ttd = response['pixels'] as TransferableTypedData;
    final pixels = ttd.materialize().asUint8List();
    return (
      pixels: pixels,
      width: response['width'] as int,
      height: response['height'] as int,
      stride: response['stride'] as int,
    );
  }

  Future<Map<String, dynamic>> invoke(
    String op,
    Map<String, dynamic> args, {
    bool lowPriority = false,
    RenderCancelToken? cancelToken,
  }) async {
    final response = await _send(
      {
        'cmd': 'invoke',
        'op': op,
        'args': args,
      },
      lowPriority: lowPriority,
      cancelToken: cancelToken,
    );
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
    _workerGeneration++;
    final abort = _startupAbort;
    _startupAbort = null;
    if (abort != null && !abort.isCompleted) {
      abort.complete(
        MeowoException('invalid_handle', 'Render worker was closed.'),
      );
    }
    _busy = false;
    final port = _sendPort;
    _sendPort = null;
    if (port != null) {
      try {
        port.send(const {'cmd': 'close'});
      } catch (_) {}
    }
    final closedErr = MeowoException('invalid_handle', 'Render worker was closed.');
    _failAllQueued(closedErr);
    for (final completer in _inflight.values) {
      if (!completer.isCompleted) {
        completer.completeError(closedErr);
      }
    }
    _inflight.clear();
    _cleanupLocal();
  }

  /// Disposes the render worker and waits until the background isolate has
  /// cleanly closed its native `MeowoCore` / MuPDF handles (bounded timeout).
  Future<void> disposeAndWait({
    Duration timeout = const Duration(seconds: 2),
  }) async {
    if (!_disposed) {
      _disposed = true;
      _workerGeneration++;
      final abort = _startupAbort;
      _startupAbort = null;
      if (abort != null && !abort.isCompleted) {
        abort.complete(
          MeowoException('invalid_handle', 'Render worker was closed.'),
        );
      }
    }
    _busy = false;
    final closedErr = MeowoException('invalid_handle', 'Render worker was closed.');
    _failAllQueued(closedErr);
    for (final completer in _inflight.values) {
      if (!completer.isCompleted) {
        completer.completeError(closedErr);
      }
    }
    _inflight.clear();
    final starting = _starting;
    if (starting != null) {
      try {
        await starting.timeout(timeout);
      } catch (_) {}
    }
    final port = _sendPort;
    _sendPort = null;
    final receive = _receivePort;
    _receivePort = null;
    receive?.close();
    final errorPort = _errorPort;
    _errorPort = null;
    errorPort?.close();
    final exitPort = _exitPort;
    _exitPort = null;
    exitPort?.close();
    if (port != null) {
      final ackPort = ReceivePort();
      try {
        port.send(<String, dynamic>{'cmd': 'close', 'ackPort': ackPort.sendPort});
        await ackPort.first.timeout(timeout);
      } catch (_) {
      } finally {
        ackPort.close();
      }
    }
    if (_orphanCleanups.isNotEmpty) {
      try {
        await Future.wait(_orphanCleanups.toList()).timeout(timeout);
      } catch (_) {}
    }
  }

  void _cleanupLocal() {
    final receive = _receivePort;
    _receivePort = null;
    receive?.close();
    final errorPort = _errorPort;
    _errorPort = null;
    errorPort?.close();
    final exitPort = _exitPort;
    _exitPort = null;
    exitPort?.close();
    final port = _sendPort;
    _sendPort = null;
    if (port != null) {
      try {
        port.send(const {'cmd': 'close'});
      } catch (_) {}
    }
  }

  static Future<void> _workerMain(
    ({
      String root,
      bool readOnly,
      SendPort readyPort,
      SendPort responsePort,
    }) init,
  ) async {
    MeowoCore? core;
    try {
      core = await MeowoCore.open(
      init.root,
      acquireLock: false,
      forceReadOnly: init.readOnly,
    );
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

    SendPort? closeAckPort;
    await for (final dynamic raw in inbox) {
      if (raw is! Map) continue;
      final cmd = raw['cmd'];
      if (cmd == 'close') {
        if (raw['ackPort'] is SendPort) {
          closeAckPort = raw['ackPort'] as SendPort;
        }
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
        } else if (cmd == 'render_epub_reflow_rgba') {
          final rendered = core.renderEpubReflowRgba(
            raw['documentId'] as String,
            raw['pageIndex'] as int,
            width: (raw['width'] as num).toDouble(),
            height: (raw['height'] as num).toDouble(),
            fontSize: (raw['fontSize'] as num).toDouble(),
            scale: (raw['scale'] as num).toDouble(),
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
    if (closeAckPort != null) {
      try {
        closeAckPort.send(true);
      } catch (_) {}
    }
  }
}
