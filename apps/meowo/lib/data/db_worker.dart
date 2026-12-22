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
  NativeDbWorker({required this.libraryRoot});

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
      throw MeowoException('invalid_handle', 'DB worker has been closed.');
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
        _dbWorkerMain,
        (
          root: libraryRoot,
          readyPort: readyPort.sendPort,
          responsePort: responsePort.sendPort,
        ),
        debugName: 'meowo_db_worker',
      );
      final handshake = await readyPort.first;
      readyPort.close();
      if (handshake is Map &&
          handshake['ok'] == true &&
          handshake['port'] is SendPort) {
        final workerPort = handshake['port'] as SendPort;
        if (_disposed) {
          try {
            workerPort.send(const {'cmd': 'close'});
          } catch (_) {}
          throw MeowoException('invalid_handle', 'DB worker has been closed.');
        }
        _sendPort = workerPort;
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

  Future<Map<String, dynamic>> invoke(
    String op,
    Map<String, dynamic> args,
  ) async {
    await _ensureStarted();
    final port = _sendPort;
    if (_disposed || port == null) {
      throw MeowoException('invalid_handle', 'DB worker has been closed.');
    }
    final id = _nextId++;
    final completer = Completer<Map<String, dynamic>>();
    _inflight[id] = completer;
    port.send(<String, dynamic>{
      'cmd': 'invoke',
      'id': id,
      'op': op,
      'args': args,
    });
    final response = await completer.future;
    if (response['ok'] != true) {
      throw MeowoException(
        response['code'] as String? ?? 'internal_error',
        response['message'] as String? ?? 'DB worker operation failed.',
      );
    }
    final data = response['data'];
    if (data is Map) return data.cast<String, dynamic>();
    return <String, dynamic>{};
  }

  /// Fetches a binary `MPK1` packed page off the UI isolate with zero-copy
  /// [TransferableTypedData] handoff.
  Future<Uint8List> getPagePacked(Map<String, dynamic> args) async {
    await _ensureStarted();
    final port = _sendPort;
    if (_disposed || port == null) {
      throw MeowoException('invalid_handle', 'DB worker has been closed.');
    }
    final id = _nextId++;
    final completer = Completer<Map<String, dynamic>>();
    _inflight[id] = completer;
    port.send(<String, dynamic>{
      'cmd': 'get_page_packed',
      'id': id,
      'args': args,
    });
    final response = await completer.future;
    if (response['ok'] != true) {
      throw MeowoException(
        response['code'] as String? ?? 'internal_error',
        response['message'] as String? ?? 'DB worker operation failed.',
      );
    }
    final transfer = response['bytes'];
    if (transfer is TransferableTypedData) {
      return transfer.materialize().asUint8List();
    }
    if (transfer is Uint8List) return transfer;
    throw MeowoException('bad_core', 'Invalid get_page_packed worker payload.');
  }

  /// Drops and restarts the underlying SQLite handle (e.g. after vault restore).
  Future<void> reset() async {
    final port = _sendPort;
    _sendPort = null;
    _receivePort?.close();
    _receivePort = null;
    if (port != null) {
      try {
        port.send(const {'cmd': 'close'});
      } catch (_) {}
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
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
    _disposed = true;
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
    _receivePort?.close();
    _receivePort = null;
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
  }

  void _cleanupLocal() {
    final port = _sendPort;
    _sendPort = null;
    _receivePort?.close();
    _receivePort = null;
    if (port != null) {
      try {
        port.send(const {'cmd': 'close'});
      } catch (_) {}
    }
  }
}

Future<void> _dbWorkerMain(
  ({String root, SendPort readyPort, SendPort responsePort}) config,
) async {
  final cmdPort = ReceivePort();
  MeowoCore? core;
  try {
    core = await MeowoCore.open(config.root, acquireLock: false);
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
