import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import '../core/errors.dart';
import '../core/meowo_core.dart';

/// Persistent background isolate that keeps ONE warm native `MeowoCore`
/// handle (`acquireLock: false`) alive for asynchronous SQLite queries,
/// search, imports, exports, and backups.
///
/// Eliminates the 15–50 ms per-call cold `Isolate.run` + `dlopen` + schema
/// probe overhead while keeping the UI isolate 100% free of SQLite blocking.
class NativeDbWorker {
  NativeDbWorker({required this.libraryRoot, this.readOnly = false});

  static const Duration _handshakeTimeout = Duration(seconds: 10);

  final String libraryRoot;
  final bool readOnly;

  SendPort? _sendPort;
  ReceivePort? _receivePort;
  ReceivePort? _errorPort;
  ReceivePort? _exitPort;
  Future<void>? _starting;
  Completer<Object>? _startupAbort;
  final List<Future<void>> _orphanCleanups = [];
  int _workerGeneration = 0;
  bool _disposed = false;
  int _nextId = 1;
  final Map<int, Completer<Map<String, dynamic>>> _inflight = {};

  bool get isDisposed => _disposed;

  Future<void> _ensureStarted() async {
    if (_disposed) {
      throw MeowoException('invalid_handle', 'DB worker has been closed.');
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
              MeowoException('invalid_handle', 'DB worker exited unexpectedly.'),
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
        _dbWorkerMain,
        (
          root: libraryRoot,
          readOnly: readOnly,
          readyPort: readyPort.sendPort,
          responsePort: responsePort.sendPort,
        ),
        debugName: 'meowo_db_worker',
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
        throw MeowoException(
          'invalid_handle',
          _disposed ? 'DB worker has been closed.' : 'DB worker was reset.',
        );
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
          msg ?? 'Failed to initialize DB worker.',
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
      if (identical(_errorPort, errorPort)) _errorPort = null;
      if (identical(_exitPort, exitPort)) _exitPort = null;
      if (identical(_receivePort, responsePort)) _receivePort = null;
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
      'DB worker exited unexpectedly.',
    );
    final pending = _inflight.values.toList();
    _inflight.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) completer.completeError(error);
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

  Future<Map<String, dynamic>> _request(
    String cmd,
    Map<String, dynamic> payload,
  ) async {
    await _ensureStarted();
    final port = _sendPort;
    if (_disposed || port == null) {
      throw MeowoException('invalid_handle', 'DB worker has been closed.');
    }
    final id = _nextId++;
    final completer = Completer<Map<String, dynamic>>();
    _inflight[id] = completer;
    port.send(<String, dynamic>{'cmd': cmd, 'id': id, ...payload});
    final response = await completer.future;
    if (response['ok'] != true) {
      throw MeowoException(
        response['code'] as String? ?? 'internal_error',
        response['message'] as String? ?? 'DB worker operation failed.',
      );
    }
    return response;
  }

  Future<Map<String, dynamic>> invoke(
    String op,
    Map<String, dynamic> args,
  ) async {
    final response = await _request('invoke', {'op': op, 'args': args});
    final data = response['data'];
    if (data is Map) return data.cast<String, dynamic>();
    return <String, dynamic>{};
  }

  /// Fetches a binary `MPK1` packed page off the UI isolate with zero-copy
  /// [TransferableTypedData] handoff.
  Future<Uint8List> getPagePacked(Map<String, dynamic> args) async {
    final response = await _request('get_page_packed', {'args': args});
    final transfer = response['bytes'];
    if (transfer is TransferableTypedData) {
      return transfer.materialize().asUint8List();
    }
    if (transfer is Uint8List) return transfer;
    throw MeowoException('bad_core', 'Invalid get_page_packed worker payload.');
  }

  /// Drops and restarts the underlying SQLite handle (e.g. after vault restore).
  Future<void> reset() async {
    _workerGeneration++;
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
    final abort = _startupAbort;
    _startupAbort = null;
    final starting = _starting;
    _starting = null;
    if (abort != null && !abort.isCompleted) {
      abort.complete(
        MeowoException('invalid_handle', 'DB worker was reset.'),
      );
    }
    final pending = _inflight.values.toList();
    _inflight.clear();
    for (final c in pending) {
      if (!c.isCompleted) {
        c.completeError(
          MeowoException('invalid_handle', 'DB worker was reset.'),
        );
      }
    }
    if (starting != null) {
      try {
        await starting.timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    if (_orphanCleanups.isNotEmpty) {
      try {
        await Future.wait(_orphanCleanups.toList())
            .timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
    if (port != null) {
      final ackPort = ReceivePort();
      try {
        port.send(<String, dynamic>{
          'cmd': 'close',
          'ackPort': ackPort.sendPort,
        });
        await ackPort.first.timeout(const Duration(seconds: 1));
      } catch (_) {
      } finally {
        ackPort.close();
      }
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
        MeowoException('invalid_handle', 'DB worker was disposed.'),
      );
    }
    final pending = _inflight.values.toList();
    _inflight.clear();
    for (final c in pending) {
      if (!c.isCompleted) {
        c.completeError(
          MeowoException('invalid_handle', 'DB worker was disposed.'),
        );
      }
    }
    _cleanupLocal();
  }

  /// Disposes the worker and waits until the background isolate has cleanly
  /// closed its native `MeowoCore` handle (bounded by a safety timeout).
  Future<void> disposeAndWait({
    Duration timeout = const Duration(seconds: 2),
  }) async {
    if (!_disposed) {
      _disposed = true;
      _workerGeneration++;
    }
    final abort = _startupAbort;
    _startupAbort = null;
    if (abort != null && !abort.isCompleted) {
      abort.complete(
        MeowoException('invalid_handle', 'DB worker was disposed.'),
      );
    }
    final pending = _inflight.values.toList();
    _inflight.clear();
    for (final c in pending) {
      if (!c.isCompleted) {
        c.completeError(
          MeowoException('invalid_handle', 'DB worker was disposed.'),
        );
      }
    }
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
      try {
        port.send(const {'cmd': 'close'});
      } catch (_) {}
    }
  }
}

Future<void> _dbWorkerMain(
  ({
    String root,
    bool readOnly,
    SendPort readyPort,
    SendPort responsePort,
  }) config,
) async {
  final cmdPort = ReceivePort();
  MeowoCore? core;
  try {
    core = await MeowoCore.open(
      config.root,
      acquireLock: false,
      forceReadOnly: config.readOnly,
    );
    config.readyPort.send({'ok': true, 'port': cmdPort.sendPort});
  } on MeowoException catch (e) {
    config.readyPort.send({'ok': false, 'code': e.code, 'message': e.message});
    cmdPort.close();
    return;
  } catch (e) {
    config.readyPort.send({
      'ok': false,
      'code': 'workspace_open_failed',
      'message': e.toString(),
    });
    cmdPort.close();
    return;
  }

  cmdPort.listen((dynamic raw) {
    if (raw is! Map) return;
    final cmd = raw['cmd'];
    if (cmd == 'close') {
      try {
        core?.close();
      } catch (_) {}
      core = null;
      final ackPort = raw['ackPort'];
      if (ackPort is SendPort) {
        try {
          ackPort.send(true);
        } catch (_) {}
      }
      cmdPort.close();
      return;
    }
    final id = raw['id'];
    if (id is! int || core == null) return;
    try {
      if (cmd == 'invoke') {
        final op = raw['op'] as String;
        final args = (raw['args'] as Map?)?.cast<String, dynamic>() ?? const {};
        final data = core!.call(op, args);
        config.responsePort.send({'id': id, 'ok': true, 'data': data});
      } else if (cmd == 'get_page_packed') {
        final args = (raw['args'] as Map?)?.cast<String, dynamic>() ?? const {};
        final bytes = core!.getPagePacked(args);
        config.responsePort.send({
          'id': id,
          'ok': true,
          'bytes': TransferableTypedData.fromList([bytes]),
        });
      }
    } on MeowoException catch (e) {
      config.responsePort.send({
        'id': id,
        'ok': false,
        'code': e.code,
        'message': e.message,
      });
    } catch (e) {
      config.responsePort.send({
        'id': id,
        'ok': false,
        'code': 'internal_error',
        'message': e.toString(),
      });
    }
  });
}
