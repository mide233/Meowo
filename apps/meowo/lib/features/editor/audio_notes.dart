import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../data/repository.dart';
import '../../platform/open_temp_cleanup.dart';

/// Workspace setting key storing a document's lightweight audio-note cue index.
String audioNotesSettingKey(String documentId) => 'audioNotes.$documentId';

/// A single timestamped ink/card cue recorded during an Audio Note session.
class AudioInkCue {
  const AudioInkCue({
    required this.offsetMs,
    required this.pageIndex,
    required this.elementId,
    this.pageId,
  });

  final int offsetMs;
  final int pageIndex;
  final String elementId;
  final String? pageId;

  Map<String, dynamic> toJson() => {
    't': offsetMs,
    'p': pageIndex,
    'e': elementId,
    if (pageId != null && pageId!.isNotEmpty) 'pid': pageId,
  };

  bool matchesPage({required int index, String? id}) {
    if (pageId != null && pageId!.isNotEmpty && id != null && id.isNotEmpty) {
      return pageId == id;
    }
    return pageIndex == index;
  }

  static AudioInkCue? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final t = raw['t'];
    final p = raw['p'];
    final e = raw['e'];
    final pid = raw['pid'];
    if (t is! int || p is! int || e is! String || e.isEmpty || t < 0 || p < 0) {
      return null;
    }
    return AudioInkCue(
      offsetMs: t,
      pageIndex: p,
      elementId: e,
      pageId: pid is String && pid.isNotEmpty ? pid : null,
    );
  }
}

/// An offline recorded audio note backed by a streaming `.m4a` document asset
/// plus timestamped stroke/card sync cues.
class AudioNoteSession {
  const AudioNoteSession({
    required this.id,
    required this.assetId,
    required this.title,
    required this.durationMs,
    required this.createdAt,
    required this.cues,
  });

  final String id;
  final String assetId;
  final String title;
  final int durationMs;
  final int createdAt;
  final List<AudioInkCue> cues;

  Map<String, dynamic> toJson() => {
    'id': id,
    'assetId': assetId,
    'title': title,
    'durationMs': durationMs,
    'createdAt': createdAt,
    'cues': [for (final c in cues) c.toJson()],
  };

  static AudioNoteSession? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final assetId = raw['assetId'];
    final title = raw['title'];
    final durationMs = raw['durationMs'];
    final createdAt = raw['createdAt'];
    if (id is! String ||
        id.isEmpty ||
        assetId is! String ||
        assetId.isEmpty ||
        title is! String ||
        durationMs is! int ||
        durationMs < 0 ||
        createdAt is! int) {
      return null;
    }
    final rawCues = raw['cues'];
    final cues = <AudioInkCue>[];
    if (rawCues is List) {
      for (final rc in rawCues) {
        final parsed = AudioInkCue.tryFromJson(rc);
        if (parsed != null) cues.add(parsed);
      }
    }
    return AudioNoteSession(
      id: id,
      assetId: assetId,
      title: title,
      durationMs: durationMs,
      createdAt: createdAt,
      cues: List.unmodifiable(cues),
    );
  }
}

/// Defensively decodes persisted `audioNotes.<docId>` JSON; malformed/corrupt
/// entries are skipped cleanly instead of throwing.
List<AudioNoteSession> decodeAudioNotes(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map || decoded['v'] != 1) return const [];
    final list = decoded['sessions'];
    if (list is! List) return const [];
    final out = <AudioNoteSession>[];
    for (final item in list) {
      final parsed = AudioNoteSession.tryFromJson(item);
      if (parsed != null) out.add(parsed);
    }
    return List.unmodifiable(out);
  } catch (_) {
    return const [];
  }
}

String encodeAudioNotes(List<AudioNoteSession> sessions) => jsonEncode({
  'v': 1,
  'sessions': [for (final s in sessions) s.toJson()],
});

/// Returns the set of asset IDs referenced by persisted Audio Notes for a doc
/// so AttachmentsSheet can protect them from accidental deletion.
Set<String> audioNoteAssetIdsForDocument(
  MeowoRepository repository,
  String documentId,
) {
  try {
    final sessions = decodeAudioNotes(
      repository.getSetting(audioNotesSettingKey(documentId)),
    );
    return {for (final s in sessions) s.assetId};
  } catch (_) {
    return const {};
  }
}

/// Formats milliseconds as `MM:SS` (or `H:MM:SS` above 1 hour).
String formatAudioTime(int ms) {
  final clamped = ms < 0 ? 0 : ms;
  final totalSeconds = clamped ~/ 1000;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
}

/// Platform audio recording & variable-speed playback bridge abstraction
/// (implemented on Android via `AudioNoteBridge.kt`, injectable in tests).
abstract class AudioSessionBridge {
  Future<bool> isSupported();
  Future<bool> startRecording(String outputPath);
  Future<({bool recording, int elapsedMs, double amplitude})> getRecordingStatus();
  Future<({String path, int durationMs})?> stopRecording();
  Future<int?> loadAudio(String path);
  Future<void> play();
  Future<void> pause();
  Future<void> seekTo(int positionMs);
  Future<void> setSpeed(double speed);
  Future<({bool playing, int positionMs, int durationMs, bool completed})>
      getPlaybackStatus();
  Future<void> stopPlayback();
}

/// Android `MethodChannel('app.meowo/audio')` bridge backed by native
/// `MediaRecorder` + `MediaPlayer`. Gracefully reports unsupported on desktop
/// platforms where the native channel is absent.
class MethodChannelAudioBridge implements AudioSessionBridge {
  MethodChannelAudioBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('app.meowo/audio');

  final MethodChannel _channel;

  @override
  Future<bool> isSupported() async {
    if (!Platform.isAndroid) return false;
    try {
      return (await _channel.invokeMethod<bool>('isSupported')) ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> startRecording(String outputPath) async {
    final ok = await _channel.invokeMethod<bool>('startRecording', {
      'path': outputPath,
    });
    return ok ?? false;
  }

  @override
  Future<({bool recording, int elapsedMs, double amplitude})>
      getRecordingStatus() async {
    final map = await _channel.invokeMapMethod<String, dynamic>(
      'getRecordingStatus',
    );
    return (
      recording: (map?['recording'] as bool?) ?? false,
      elapsedMs: (map?['elapsedMs'] as num?)?.toInt() ?? 0,
      amplitude: (map?['amplitude'] as num?)?.toDouble() ?? 0.0,
    );
  }

  @override
  Future<({String path, int durationMs})?> stopRecording() async {
    final map = await _channel.invokeMapMethod<String, dynamic>('stopRecording');
    if (map == null) return null;
    final path = map['path'] as String?;
    final durationMs = (map['durationMs'] as num?)?.toInt() ?? 0;
    if (path == null || path.isEmpty) return null;
    return (path: path, durationMs: durationMs);
  }

  @override
  Future<int?> loadAudio(String path) async {
    return (await _channel.invokeMethod<num>('loadAudio', {'path': path}))
        ?.toInt();
  }

  @override
  Future<void> play() async {
    await _channel.invokeMethod<void>('play');
  }

  @override
  Future<void> pause() async {
    await _channel.invokeMethod<void>('pause');
  }

  @override
  Future<void> seekTo(int positionMs) async {
    await _channel.invokeMethod<void>('seekTo', {'positionMs': positionMs});
  }

  @override
  Future<void> setSpeed(double speed) async {
    await _channel.invokeMethod<void>('setSpeed', {'speed': speed});
  }

  @override
  Future<({bool playing, int positionMs, int durationMs, bool completed})>
      getPlaybackStatus() async {
    final map = await _channel.invokeMapMethod<String, dynamic>(
      'getPlaybackStatus',
    );
    return (
      playing: (map?['playing'] as bool?) ?? false,
      positionMs: (map?['positionMs'] as num?)?.toInt() ?? 0,
      durationMs: (map?['durationMs'] as num?)?.toInt() ?? 0,
      completed: (map?['completed'] as bool?) ?? false,
    );
  }

  @override
  Future<void> stopPlayback() async {
    try {
      await _channel.invokeMethod<void>('stopPlayback');
    } catch (_) {}
  }
}

/// Manages a document's offline Audio Notes, live recording waveform,
/// timestamped stroke/card cue capture, progressive ink-sync dimming, and
/// tap-stroke-to-seek playback.
class AudioNoteController extends ChangeNotifier {
  AudioNoteController({
    required this.repository,
    required this.documentId,
    required this.readOnly,
    AudioSessionBridge? bridge,
    this.onDimmedElementsChanged,
  }) : _bridge = bridge ?? MethodChannelAudioBridge() {
    _loadSessionsFromStorage();
  }

  final MeowoRepository repository;
  final String documentId;
  final bool readOnly;
  final AudioSessionBridge _bridge;
  final void Function(Set<String> dimmedIds)? onDimmedElementsChanged;

  static const List<double> kSpeedSteps = [0.75, 1.0, 1.25, 1.5, 2.0];

  bool _disposed = false;
  bool _busy = false;
  List<AudioNoteSession> _sessions = const [];

  // Live recording state.
  bool _isRecording = false;
  int _recordingElapsedMs = 0;
  final List<double> _waveform = List<double>.filled(24, 0.08, growable: true);
  final List<AudioInkCue> _liveCues = [];
  Timer? _pollTimer;
  bool _pollInFlight = false;
  String? _pendingRecordingPath;

  // Live playback state & per-session extracted path cache.
  AudioNoteSession? _activeSession;
  bool _isPlaying = false;
  int _positionMs = 0;
  int _durationMs = 0;
  double _playbackSpeed = 1.0;
  int _observedPageIndex = 0;
  String? _observedPageId;
  Set<String> _lastEmittedDimmed = const {};
  final Map<String, String> _extractedPaths = {};
  String? _errorCode;

  List<AudioNoteSession> get sessions => _sessions;
  bool get isBusy => _busy;
  bool get isRecording => _isRecording;
  int get recordingElapsedMs => _recordingElapsedMs;
  List<double> get waveform => List.unmodifiable(_waveform);
  int get liveCueCount => _liveCues.length;
  AudioNoteSession? get activeSession => _activeSession;
  bool get isPlaying => _isPlaying;
  int get positionMs => _positionMs;
  int get durationMs => _durationMs;
  double get playbackSpeed => _playbackSpeed;
  String? get errorCode => _errorCode;

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  void _loadSessionsFromStorage() {
    try {
      final raw = repository.getSetting(audioNotesSettingKey(documentId));
      _sessions = decodeAudioNotes(raw);
    } catch (_) {
      _sessions = const [];
    }
  }

  /// Persists the session index to workspace settings; throws on failure so
  /// callers never falsely report saved state.
  void _saveSessionsOrThrow(List<AudioNoteSession> next) {
    if (readOnly) {
      throw StateError('workspace_read_only');
    }
    repository.setSetting(
      audioNotesSettingKey(documentId),
      next.isEmpty ? null : encodeAudioNotes(next),
    );
  }

  /// Called by `EditorController` whenever a new stroke, highlight, or card is
  /// committed during an active recording.
  void recordElementCue({
    required int pageIndex,
    required String elementId,
    String? pageId,
  }) {
    if (!_isRecording || elementId.isEmpty) return;
    _liveCues.add(
      AudioInkCue(
        offsetMs: _recordingElapsedMs,
        pageIndex: pageIndex,
        elementId: elementId,
        pageId: pageId,
      ),
    );
    _emit();
  }

  /// Updates the current visible page index/id so progressive ink-sync dimming
  /// stays aligned when flipping pages during playback.
  void setObservedPageIndex(int pageIndex, {String? pageId}) {
    if (_observedPageIndex == pageIndex && _observedPageId == pageId) return;
    _observedPageIndex = pageIndex;
    _observedPageId = pageId;
    _pushDimmedElements();
  }

  /// Returns element IDs on [pageIndex] (or [pageId]) written AFTER current
  /// playback position so `PagePainter` non-destructively dims them until the
  /// speaker reaches that moment.
  Set<String> computeDimmedElementIds(int pageIndex, {String? pageId}) {
    final session = _activeSession;
    if (session == null || session.cues.isEmpty) return const {};
    final dimmed = <String>{};
    for (final cue in session.cues) {
      if (cue.matchesPage(index: pageIndex, id: pageId) &&
          cue.offsetMs > _positionMs) {
        dimmed.add(cue.elementId);
      }
    }
    return dimmed;
  }

  /// Looks up the audio timestamp (in ms) for a tapped synced element,
  /// searching the active session first, then all document sessions.
  ({AudioNoteSession session, int offsetMs})? findCueForElement(
    String elementId,
  ) {
    final active = _activeSession;
    if (active != null) {
      for (final c in active.cues) {
        if (c.elementId == elementId) {
          return (session: active, offsetMs: c.offsetMs);
        }
      }
    }
    for (final s in _sessions) {
      for (final c in s.cues) {
        if (c.elementId == elementId) {
          return (session: s, offsetMs: c.offsetMs);
        }
      }
    }
    return null;
  }

  void _pushDimmedElements() {
    final next = computeDimmedElementIds(
      _observedPageIndex,
      pageId: _observedPageId,
    );
    if (setEquals(next, _lastEmittedDimmed)) return;
    _lastEmittedDimmed = next;
    onDimmedElementsChanged?.call(next);
  }

  Future<bool> startRecording() async {
    if (readOnly || _busy || _isRecording || _disposed) return false;
    _errorCode = null;
    _busy = true;
    _emit();
    try {
      final supported = await _bridge.isSupported();
      if (_disposed) return false;
      if (!supported) {
        _errorCode = 'unsupported';
        return false;
      }
      await stopPlayback();
      if (_disposed) return false;
      // Stage inside meowo-open/<docId>/<uuid>/ so even on hard crash the
      // existing 7-day bounded open-temp cleanup sweeps stale recordings.
      final stageDir = Directory(
        '${Directory.systemTemp.path}/meowo-open/$documentId/${IdGenerator.next()}',
      );
      protectOpenTempPath(stageDir.path);
      stageDir.createSync(recursive: true);
      final outPath = '${stageDir.path}/recording.m4a';
      final started = await _bridge.startRecording(outPath);
      if (_disposed) {
        if (started) unawaited(_bridge.stopRecording());
        _bestEffortDeleteFile(outPath);
        return false;
      }
      if (!started) {
        _bestEffortDeleteFile(outPath);
        return false;
      }
      final prevPending = _pendingRecordingPath;
      if (prevPending != null && prevPending != outPath) {
        _bestEffortDeleteFile(prevPending);
      }
      _pendingRecordingPath = outPath;
      _isRecording = true;
      _recordingElapsedMs = 0;
      _liveCues.clear();
      for (var i = 0; i < _waveform.length; i++) {
        _waveform[i] = 0.08;
      }
      _startRecordingPoll();
      return true;
    } on PlatformException catch (e) {
      _errorCode = e.code;
      return false;
    } catch (_) {
      _errorCode = 'record_failed';
      return false;
    } finally {
      _busy = false;
      _emit();
    }
  }

  void _startRecordingPoll() {
    _pollTimer?.cancel();
    _pollInFlight = false;
    _pollTimer = Timer.periodic(const Duration(milliseconds: 90), (_) async {
      if (_disposed || !_isRecording || _pollInFlight) return;
      _pollInFlight = true;
      try {
        final st = await _bridge.getRecordingStatus();
        if (_disposed || !_isRecording) return;
        if (!st.recording) {
          // Native recorder stopped unexpectedly (e.g. Activity recreation).
          _pollTimer?.cancel();
          _pollTimer = null;
          _isRecording = false;
          _errorCode = 'record_interrupted';
          _emit();
          return;
        }
        _recordingElapsedMs = st.elapsedMs;
        final bar = (0.08 + st.amplitude * 0.92).clamp(0.08, 1.0).toDouble();
        _waveform.removeAt(0);
        _waveform.add(bar);
        _emit();
      } catch (_) {
      } finally {
        _pollInFlight = false;
      }
    });
  }

  /// Whether a failed save left a recoverable recording path behind.
  bool get hasPendingRecording => _pendingRecordingPath != null;

  /// Explicitly discards a pending unsaved recording after a save failure so
  /// the user is never trapped in the editor.
  void discardPendingRecording() {
    if (_isRecording || _busy) return;
    final pending = _pendingRecordingPath;
    _pendingRecordingPath = null;
    _recordingElapsedMs = 0;
    _liveCues.clear();
    if (_errorCode == 'save_failed') {
      _errorCode = null;
    }
    if (pending != null) {
      _bestEffortDeleteFile(pending);
    }
    _emit();
  }

  /// Stops an active recording and streams the `.m4a` into the document's
  /// asset store via chunked `addAssetFromFile`. Safe to call even right
  /// before leaving a tab (pass [allowWhenDisposing] = true).
  Future<AudioNoteSession?> stopAndSaveRecording({
    required String Function(int index) defaultTitleBuilder,
    bool allowWhenDisposing = false,
  }) async {
    final wasRecording = _isRecording;
    final hasPending = _pendingRecordingPath != null;
    if ((!wasRecording && !hasPending) ||
        _busy ||
        (!allowWhenDisposing && _disposed)) {
      return null;
    }
    _busy = true;
    _errorCode = null;
    _pollTimer?.cancel();
    _pollTimer = null;
    if (wasRecording) {
      _isRecording = false;
      _emit();
    }
    String? tempPath = _pendingRecordingPath;
    _pendingRecordingPath = null;
    String? uploadedAssetId;
    var persisted = false;
    try {
      final recorded = wasRecording ? await _bridge.stopRecording() : null;
      final path = recorded?.path ?? tempPath;
      tempPath = path;
      if (path == null || !File(path).existsSync()) {
        return null;
      }
      final durationMs = recorded != null && recorded.durationMs > 0
          ? recorded.durationMs
          : _recordingElapsedMs;
      if (durationMs > 0) {
        _recordingElapsedMs = durationMs;
      }
      final title = defaultTitleBuilder(_sessions.length + 1);
      final asset = await repository.addAssetFromFile(
        documentId,
        path,
        name: 'AudioNote-${DateTime.now().millisecondsSinceEpoch}.m4a',
        mime: 'audio/mp4',
        kind: 'attachment',
      );
      uploadedAssetId = asset.id;
      final session = AudioNoteSession(
        id: IdGenerator.next(),
        assetId: asset.id,
        title: title,
        durationMs: durationMs,
        createdAt: DateTime.now().millisecondsSinceEpoch,
        cues: List<AudioInkCue>.unmodifiable(_liveCues),
      );
      final nextSessions = List<AudioNoteSession>.unmodifiable([
        session,
        ..._sessions,
      ]);
      // Persist setting index honestly before committing in-memory state.
      _saveSessionsOrThrow(nextSessions);
      _liveCues.clear();
      _sessions = nextSessions;
      persisted = true;
      return session;
    } catch (_) {
      // Roll back orphan asset if setting persistence failed.
      if (uploadedAssetId != null) {
        try {
          await repository.deleteAssetAsync(documentId, uploadedAssetId);
        } catch (_) {}
      }
      _errorCode = 'save_failed';
      return null;
    } finally {
      if (tempPath != null) {
        if (persisted) {
          _bestEffortDeleteFile(tempPath);
        } else if (_pendingRecordingPath == null &&
            File(tempPath).existsSync()) {
          // Keep the recording recoverable so a retry can still upload it.
          _pendingRecordingPath = tempPath;
        }
      }
      _busy = false;
      _emit();
    }
  }

  Future<bool> playSession(AudioNoteSession session, {int? startAtMs}) async {
    if (_busy || _isRecording || _disposed) return false;
    _errorCode = null;
    // Fast-path if already loaded.
    if (_activeSession?.id == session.id) {
      if (startAtMs != null) {
        await seekTo(startAtMs);
      }
      if (!_isPlaying) {
        await togglePlayPause();
      }
      return true;
    }
    _busy = true;
    _emit();
    try {
      final supported = await _bridge.isSupported();
      if (_disposed) return false;
      if (!supported) {
        _errorCode = 'unsupported';
        return false;
      }
      // Reuse already-extracted temp audio file if still present on disk.
      var targetPath = _extractedPaths[session.assetId];
      if (targetPath == null || !File(targetPath).existsSync()) {
        final extractDir = Directory(
          '${Directory.systemTemp.path}/meowo-open/$documentId/${IdGenerator.next()}',
        );
        protectOpenTempPath(extractDir.path);
        extractDir.createSync(recursive: true);
        targetPath = '${extractDir.path}/audio-${session.id}.m4a';
        await repository.extractAssetAsync(
          documentId,
          session.assetId,
          targetPath,
        );
        _extractedPaths[session.assetId] = targetPath;
      }
      if (_disposed) return false;
      final loadedDur = await _bridge.loadAudio(targetPath);
      if (_disposed) {
        unawaited(_bridge.stopPlayback());
        return false;
      }
      if (loadedDur == null) {
        _resetActivePlaybackState();
        _errorCode = 'play_failed';
        return false;
      }
      _activeSession = session;
      _durationMs = loadedDur > 0 ? loadedDur : session.durationMs;
      _positionMs = 0;
      await _bridge.setSpeed(_playbackSpeed);
      if (startAtMs != null && startAtMs > 0) {
        final clamped = startAtMs.clamp(0, _durationMs);
        await _bridge.seekTo(clamped);
        _positionMs = clamped;
      }
      await _bridge.play();
      if (_disposed) {
        unawaited(_bridge.stopPlayback());
        return false;
      }
      _isPlaying = true;
      _pushDimmedElements();
      _startPlaybackPoll();
      return true;
    } catch (_) {
      _resetActivePlaybackState();
      _errorCode = 'play_failed';
      return false;
    } finally {
      _busy = false;
      _emit();
    }
  }

  void _resetActivePlaybackState() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _activeSession = null;
    _isPlaying = false;
    _positionMs = 0;
    _durationMs = 0;
    _pushDimmedElements();
  }

  void _startPlaybackPoll() {
    _pollTimer?.cancel();
    _pollInFlight = false;
    _pollTimer = Timer.periodic(const Duration(milliseconds: 90), (_) async {
      if (_disposed || _activeSession == null || _pollInFlight) return;
      _pollInFlight = true;
      try {
        final st = await _bridge.getPlaybackStatus();
        if (_disposed || _activeSession == null) return;
        _isPlaying = st.playing;
        _positionMs = st.positionMs;
        if (st.durationMs > 0) _durationMs = st.durationMs;
        if (st.completed || !st.playing) {
          if (st.completed) {
            _isPlaying = false;
            _positionMs = _durationMs;
          }
          _pollTimer?.cancel();
          _pollTimer = null;
        }
        _pushDimmedElements();
        _emit();
      } catch (_) {
      } finally {
        _pollInFlight = false;
      }
    });
  }

  Future<void> togglePlayPause() async {
    if (_activeSession == null || _busy || _disposed) return;
    try {
      if (_isPlaying) {
        _pollTimer?.cancel();
        _pollTimer = null;
        await _bridge.pause();
        _isPlaying = false;
      } else {
        await _bridge.play();
        if (_disposed) return;
        _isPlaying = true;
        _startPlaybackPoll();
      }
    } catch (_) {
      _errorCode = 'play_failed';
      _isPlaying = false;
      _pollTimer?.cancel();
      _pollTimer = null;
    }
    _emit();
  }

  Future<void> seekTo(int positionMs) async {
    if (_activeSession == null || _disposed) return;
    final clamped = positionMs.clamp(0, _durationMs);
    _positionMs = clamped;
    _pushDimmedElements();
    _emit();
    try {
      await _bridge.seekTo(clamped);
    } catch (_) {}
  }

  Future<void> cycleSpeed() async {
    final idx = kSpeedSteps.indexOf(_playbackSpeed);
    final next = kSpeedSteps[(idx + 1) % kSpeedSteps.length];
    _playbackSpeed = next;
    _emit();
    try {
      await _bridge.setSpeed(next);
    } catch (_) {}
  }

  Future<void> stopPlayback() async {
    _resetActivePlaybackState();
    await _bridge.stopPlayback();
    _emit();
  }

  Future<bool> deleteSession(AudioNoteSession session) async {
    if (readOnly || _busy || _disposed) return false;
    _busy = true;
    _errorCode = null;
    _emit();
    try {
      if (_activeSession?.id == session.id) {
        await stopPlayback();
      }
      // Persist metadata first so a failed save never deletes the backing
      // asset while leaving a dangling session entry behind.
      final previous = _sessions;
      final next = List<AudioNoteSession>.unmodifiable([
        for (final s in _sessions)
          if (s.id != session.id) s,
      ]);
      _saveSessionsOrThrow(next);
      _sessions = next;
      try {
        await repository.deleteAssetAsync(documentId, session.assetId);
      } catch (e) {
        // Proceed if asset was already absent; otherwise restore metadata so a
        // retry can still remove both the session and its backing asset.
        final alreadyAbsent =
            e is MeowoException &&
            (e.code == 'asset_not_found' || e.code == 'not_found');
        if (!alreadyAbsent) {
          try {
            _saveSessionsOrThrow(previous);
            _sessions = previous;
          } catch (_) {}
          _errorCode = 'delete_failed';
          return false;
        }
      }
      _extractedPaths.remove(session.assetId);
      return true;
    } catch (_) {
      _errorCode = 'delete_failed';
      return false;
    } finally {
      _busy = false;
      _emit();
    }
  }

  void _bestEffortDeleteFile(String path) {
    try {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    _pollTimer?.cancel();
    _pollTimer = null;
    if (_lastEmittedDimmed.isNotEmpty) {
      _lastEmittedDimmed = const {};
      onDimmedElementsChanged?.call(const {});
    }
    final pending = _pendingRecordingPath;
    _pendingRecordingPath = null;
    if (_isRecording) {
      _isRecording = false;
      unawaited(
        _bridge.stopRecording().whenComplete(() {
          if (pending != null) _bestEffortDeleteFile(pending);
        }),
      );
    } else if (pending != null) {
      _bestEffortDeleteFile(pending);
    }
    if (_activeSession != null) {
      _activeSession = null;
      unawaited(_bridge.stopPlayback());
    }
    super.dispose();
  }
}
