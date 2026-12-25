import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:meowo/core/errors.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/audio_notes.dart';
import 'package:meowo/features/editor/audio_notes_bar.dart';
import 'package:meowo/l10n/generated/app_localizations.dart';

import 'test_helpers.dart';

class _FakeAudioBridge implements AudioSessionBridge {
  bool supported = true;
  bool recording = false;
  int recordingElapsedMs = 0;
  double recordingAmplitude = 0.45;
  String? recordingPath;

  String? loadedPath;
  bool playing = false;
  int positionMs = 0;
  int durationMs = 12000;
  bool completed = false;
  double speed = 1.0;

  @override
  Future<bool> isSupported() async => supported;

  @override
  Future<bool> startRecording(String outputPath) async {
    recording = true;
    recordingPath = outputPath;
    recordingElapsedMs = 0;
    return true;
  }

  @override
  Future<({bool recording, int elapsedMs, double amplitude})>
      getRecordingStatus() async {
    if (recording) {
      recordingElapsedMs += 500;
    }
    return (
      recording: recording,
      elapsedMs: recordingElapsedMs,
      amplitude: recordingAmplitude,
    );
  }

  @override
  Future<({String path, int durationMs})?> stopRecording() async {
    if (!recording || recordingPath == null) return null;
    recording = false;
    final file = File(recordingPath!);
    file.parent.createSync(recursive: true);
    // Write a tiny mock MP4 header payload so addAssetFile streams real bytes.
    file.writeAsBytesSync(const [
      0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70,
      0x4D, 0x34, 0x41, 0x20, 0x00, 0x00, 0x00, 0x00,
    ]);
    final out = (path: recordingPath!, durationMs: recordingElapsedMs);
    recordingPath = null;
    return out;
  }

  @override
  Future<int?> loadAudio(String path) async {
    if (!File(path).existsSync()) return null;
    loadedPath = path;
    positionMs = 0;
    completed = false;
    return durationMs;
  }

  @override
  Future<void> play() async {
    playing = true;
  }

  @override
  Future<void> pause() async {
    playing = false;
  }

  @override
  Future<void> seekTo(int pos) async {
    positionMs = pos.clamp(0, durationMs);
  }

  @override
  Future<void> setSpeed(double s) async {
    speed = s;
  }

  @override
  Future<({bool playing, int positionMs, int durationMs, bool completed})>
      getPlaybackStatus() async {
    return (
      playing: playing,
      positionMs: positionMs,
      durationMs: durationMs,
      completed: completed,
    );
  }

  @override
  Future<void> stopPlayback() async {
    playing = false;
    loadedPath = null;
    positionMs = 0;
  }
}

class _FailFirstAudioAssetRepository extends SyncCatalogRepository {
  _FailFirstAudioAssetRepository({
    required super.core,
    required super.libraryRoot,
  });

  bool failNext = true;

  @override
  Future<AssetInfo> addAssetFromFile(
    String documentId,
    String sourcePath, {
    String? name,
    String? mime,
    String kind = 'attachment',
  }) async {
    if (failNext) {
      failNext = false;
      throw MeowoException('storage_failed', 'upload failed');
    }
    return super.addAssetFromFile(
      documentId,
      sourcePath,
      name: name,
      mime: mime,
      kind: kind,
    );
  }
}

class _FailDeleteAudioAssetRepository extends SyncCatalogRepository {
  _FailDeleteAudioAssetRepository({
    required super.core,
    required super.libraryRoot,
  });

  bool failNext = true;

  @override
  Future<void> deleteAssetAsync(String documentId, String assetId) async {
    if (failNext) {
      failNext = false;
      throw MeowoException('storage_failed', 'delete failed');
    }
    return super.deleteAssetAsync(documentId, assetId);
  }
}

void main() {
  group('Sprint 34 — Offline Audio Notes & Timestamped Ink Sync', () {
    test('decodeAudioNotes / encodeAudioNotes & formatAudioTime defensive', () {
      expect(formatAudioTime(-50), '00:00');
      expect(formatAudioTime(0), '00:00');
      expect(formatAudioTime(65000), '01:05');
      expect(formatAudioTime(3661000), '1:01:01');

      expect(decodeAudioNotes(null), isEmpty);
      expect(decodeAudioNotes('not-json'), isEmpty);
      expect(decodeAudioNotes('{"v":99,"sessions":[]}'), isEmpty);

      final sessions = [
        const AudioNoteSession(
          id: 's1',
          assetId: 'asset-1',
          title: 'Lecture 1',
          durationMs: 42000,
          createdAt: 1700000000000,
          cues: [
            AudioInkCue(offsetMs: 1200, pageIndex: 0, elementId: 'stroke-a'),
            AudioInkCue(offsetMs: 8500, pageIndex: 0, elementId: 'stroke-b'),
            AudioInkCue(offsetMs: 15000, pageIndex: 1, elementId: 'card-c'),
          ],
        ),
      ];
      final roundTrip = decodeAudioNotes(encodeAudioNotes(sessions));
      expect(roundTrip, hasLength(1));
      expect(roundTrip.first.id, 's1');
      expect(roundTrip.first.cues, hasLength(3));
      expect(roundTrip.first.cues[1].elementId, 'stroke-b');
      expect(roundTrip.first.cues[2].pageIndex, 1);
    });

    test(
      'full recording -> cue sync -> streaming addAssetFile -> playback dimming -> seek -> speed -> delete',
      () async {
        final harness = await createHarness();
        addTearDown(harness.dispose);
        final opened = harness.repository.createDocument(
          title: 'Physics Lecture',
          kind: DocumentKind.paged,
        );
        final docId = opened.document.id;
        final bridge = _FakeAudioBridge();
        final dimmedHistory = <Set<String>>[];

        final audio = AudioNoteController(
          repository: harness.repository,
          documentId: docId,
          readOnly: false,
          bridge: bridge,
          onDimmedElementsChanged: (ids) => dimmedHistory.add(Set.of(ids)),
        );
        addTearDown(audio.dispose);

        // 1. Start recording & capture cues at different timestamps.
        expect(await audio.startRecording(), isTrue);
        expect(audio.isRecording, isTrue);

        // Advance recording poll twice so cues get distinct timestamps.
        await Future<void>.delayed(const Duration(milliseconds: 120));
        audio.recordElementCue(pageIndex: 0, elementId: 'stroke-1');
        final firstCueMs = audio.recordingElapsedMs;
        await Future<void>.delayed(const Duration(milliseconds: 120));
        audio.recordElementCue(pageIndex: 0, elementId: 'stroke-2');
        audio.recordElementCue(pageIndex: 1, elementId: 'card-p2');
        expect(audio.liveCueCount, 3);

        // 2. Stop & stream into document assets via addAssetFile.
        final saved = await audio.stopAndSaveRecording(
          defaultTitleBuilder: (n) => 'Voice Note $n',
        );
        expect(saved, isNotNull);
        expect(saved!.title, 'Voice Note 1');
        expect(saved.cues, hasLength(3));
        expect(audio.sessions, hasLength(1));

        // Verify persistence across controller reloads!
        final reloaded = AudioNoteController(
          repository: harness.repository,
          documentId: docId,
          readOnly: true,
          bridge: bridge,
        );
        addTearDown(reloaded.dispose);
        expect(reloaded.sessions, hasLength(1));
        expect(reloaded.sessions.first.assetId, saved.assetId);

        // Read-only controller must refuse recording & deletion, but allow playback!
        expect(await reloaded.startRecording(), isFalse);
        expect(await reloaded.deleteSession(saved), isFalse);
        expect(reloaded.sessions, hasLength(1));
        expect(await reloaded.playSession(saved), isTrue);
        expect(reloaded.isPlaying, isTrue);
        await reloaded.stopPlayback();

        // 3. Play back via streaming extractAssetAsync & verify progressive dimming.
        bridge.durationMs = 5000;
        expect(await audio.playSession(saved), isTrue);
        expect(audio.isPlaying, isTrue);
        expect(bridge.loadedPath, isNotNull);
        expect(File(bridge.loadedPath!).existsSync(), isTrue);

        // Pausing then cycling speed must NOT auto-start playback!
        await audio.togglePlayPause();
        expect(audio.isPlaying, isFalse);
        await audio.cycleSpeed();
        expect(audio.isPlaying, isFalse);
        expect(audio.playbackSpeed, 1.25);
        await audio.togglePlayPause();
        expect(audio.isPlaying, isTrue);

        // Reset speed back to 1.0 for full cycle test below.
        while (audio.playbackSpeed != 1.0) {
          await audio.cycleSpeed();
        }

        // At t = 0, both page-0 strokes recorded at > 0ms are dimmed.
        if (firstCueMs > 0) {
          expect(audio.computeDimmedElementIds(0), containsAll(['stroke-1', 'stroke-2']));
        }

        // Seeking to stroke-2's cue illuminates both stroke-1 & stroke-2!
        final cue2 = audio.findCueForElement('stroke-2');
        expect(cue2, isNotNull);
        await audio.seekTo(cue2!.offsetMs);
        expect(audio.computeDimmedElementIds(0), isEmpty);

        // Page 1 cue still dims when observed page switches to 1 before its timestamp.
        await audio.seekTo(0);
        audio.setObservedPageIndex(1);
        if (saved.cues.last.offsetMs > 0) {
          expect(audio.computeDimmedElementIds(1), {'card-p2'});
        }

        // 4. Speed cycling 1.0 -> 1.25 -> 1.5 -> 2.0 -> 0.75.
        expect(audio.playbackSpeed, 1.0);
        await audio.cycleSpeed();
        expect(audio.playbackSpeed, 1.25);
        expect(bridge.speed, 1.25);
        await audio.cycleSpeed();
        expect(audio.playbackSpeed, 1.5);
        await audio.cycleSpeed();
        expect(audio.playbackSpeed, 2.0);
        await audio.cycleSpeed();
        expect(audio.playbackSpeed, 0.75);

        // 4b. A failed asset deletion restores session metadata so retry can complete.
        final failingRepository = _FailDeleteAudioAssetRepository(
          core: harness.core,
          libraryRoot: harness.dir.path,
        );
        final retryAudio = AudioNoteController(
          repository: failingRepository,
          documentId: docId,
          readOnly: false,
          bridge: bridge,
        );
        addTearDown(retryAudio.dispose);
        expect(retryAudio.sessions.map((s) => s.id), contains(saved.id));
        expect(await retryAudio.deleteSession(saved), isFalse);
        expect(retryAudio.errorCode, 'delete_failed');
        expect(retryAudio.sessions.map((s) => s.id), contains(saved.id));
        final persistedAfterFailure = AudioNoteController(
          repository: harness.repository,
          documentId: docId,
          readOnly: false,
          bridge: bridge,
        );
        addTearDown(persistedAfterFailure.dispose);
        expect(
          persistedAfterFailure.sessions.map((s) => s.id),
          contains(saved.id),
        );
        failingRepository.failNext = false;
        expect(await retryAudio.deleteSession(saved), isTrue);
        expect(retryAudio.sessions, isEmpty);

        // 5. Delete session removes both setting metadata & underlying asset.
        await audio.deleteSession(saved);
        expect(audio.sessions, isEmpty);
        expect(audio.activeSession, isNull);
        final remainingAssets = await harness.repository.listAssetsAsync(docId);
        expect(remainingAssets.any((a) => a.id == saved.assetId), isFalse);
      },
    );

    testWidgets(
      'AudioNotesBar renders cleanly at 360x800@200% across Idle / Recording / Playback',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final harness = await tester.runAsync(createHarness);
        addTearDown(() async => tester.runAsync(harness!.dispose));
        final opened = await tester.runAsync(
          () async => harness!.repository.createDocument(
            title: 'Compact Audio UI',
            kind: DocumentKind.paged,
          ),
        );
        final bridge = _FakeAudioBridge();
        final audio = AudioNoteController(
          repository: harness!.repository,
          documentId: opened!.document.id,
          readOnly: false,
          bridge: bridge,
        );
        addTearDown(audio.dispose);

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('zh'),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(360, 800),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: AudioNotesBar(audio: audio, onClose: () {}),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('audio-notes-bar')), findsOneWidget);
        expect(find.byKey(const ValueKey('audio-record-btn')), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Transition to Recording state with live cues in zh & en!
        await tester.runAsync(() => audio.startRecording());
        audio.recordElementCue(pageIndex: 0, elementId: 's1', pageId: 'p0');
        audio.recordElementCue(pageIndex: 0, elementId: 's2', pageId: 'p0');
        await tester.pump();
        expect(find.byKey(const ValueKey('audio-stop-btn')), findsOneWidget);
        expect(find.byKey(const ValueKey('audio-live-cue-count')), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Stop & Save -> Playback state with >1h duration!
        bridge.durationMs = 3912000;
        final saved = await tester.runAsync(
          () => audio.stopAndSaveRecording(
            defaultTitleBuilder: (n) => 'Voice Note $n',
          ),
        );
        expect(saved, isNotNull);
        await tester.runAsync(() => audio.playSession(saved!));
        await tester.pump();
        expect(find.byKey(const ValueKey('audio-play-pause-btn')), findsOneWidget);
        expect(find.byKey(const ValueKey('audio-speed-btn')), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Close playback -> verify delete confirmation dialog works cleanly!
        await tester.runAsync(() => audio.stopPlayback());
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('audio-delete-${saved!.id}')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('audio-delete-confirm-btn')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('audio-delete-confirm-btn')));
        await tester.pump();
        await tester.runAsync(() async {
          for (var i = 0; i < 40 && audio.sessions.isNotEmpty; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        });
        await tester.pumpAndSettle();
        expect(audio.sessions, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'AudioNotesBar renders cleanly in English at 360x800@200% with cues',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final harness = await tester.runAsync(createHarness);
        addTearDown(() async => tester.runAsync(harness!.dispose));
        final opened = await tester.runAsync(
          () async => harness!.repository.createDocument(
            title: 'English Compact Audio UI',
            kind: DocumentKind.paged,
          ),
        );
        final bridge = _FakeAudioBridge();
        final audio = AudioNoteController(
          repository: harness!.repository,
          documentId: opened!.document.id,
          readOnly: false,
          bridge: bridge,
        );
        addTearDown(audio.dispose);

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(360, 800),
                textScaler: TextScaler.linear(2.0),
              ),
              child: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: AudioNotesBar(audio: audio, onClose: () {}),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.runAsync(() => audio.startRecording());
        audio.recordElementCue(pageIndex: 0, elementId: 'e1');
        await tester.pump();
        expect(find.byKey(const ValueKey('audio-stop-btn')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
    test('failed save keeps recoverable recording and retries upload', () async {
      final harness = await createHarness();
      addTearDown(harness.dispose);
      final repo = _FailFirstAudioAssetRepository(
        core: harness.core,
        libraryRoot: harness.dir.path,
      );
      final opened = repo.createDocument(
        title: 'Retry Lecture',
        kind: DocumentKind.paged,
      );
      final bridge = _FakeAudioBridge();
      final audio = AudioNoteController(
        repository: repo,
        documentId: opened.document.id,
        readOnly: false,
        bridge: bridge,
      );
      addTearDown(audio.dispose);

      expect(await audio.startRecording(), isTrue);
      bridge.recordingElapsedMs = 4200;
      expect(
        await audio.stopAndSaveRecording(
          defaultTitleBuilder: (n) => 'Retry $n',
        ),
        isNull,
      );
      expect(audio.errorCode, 'save_failed');
      expect(audio.hasPendingRecording, isTrue);
      expect(audio.sessions, isEmpty);

      final retried = await audio.stopAndSaveRecording(
        defaultTitleBuilder: (n) => 'Retry $n',
      );
      expect(retried, isNotNull);
      expect(retried!.durationMs, 4200);
      expect(audio.errorCode, isNull);
      expect(audio.hasPendingRecording, isFalse);
      expect(audio.sessions, hasLength(1));
    });

    test('discardPendingRecording clears failed recording state', () async {
      final harness = await createHarness();
      addTearDown(harness.dispose);
      final repo = _FailFirstAudioAssetRepository(
        core: harness.core,
        libraryRoot: harness.dir.path,
      );
      final opened = repo.createDocument(
        title: 'Discard Lecture',
        kind: DocumentKind.paged,
      );
      final audio = AudioNoteController(
        repository: repo,
        documentId: opened.document.id,
        readOnly: false,
        bridge: _FakeAudioBridge(),
      );
      addTearDown(audio.dispose);

      expect(await audio.startRecording(), isTrue);
      expect(
        await audio.stopAndSaveRecording(
          defaultTitleBuilder: (n) => 'Discard $n',
        ),
        isNull,
      );
      expect(audio.hasPendingRecording, isTrue);
      audio.discardPendingRecording();
      expect(audio.hasPendingRecording, isFalse);
      expect(audio.errorCode, isNull);
    });
  });
}
