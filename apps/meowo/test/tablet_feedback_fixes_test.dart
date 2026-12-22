import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/editor_bars.dart';
import 'package:meowo/features/editor/editor_controller.dart';
import 'package:meowo/features/editor/editor_panels.dart';
import 'package:meowo/features/editor/reader_page_labels.dart';
import 'package:meowo/l10n/generated/app_localizations.dart';
import 'package:meowo/platform/export_target.dart';

import 'test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PDF filename-like page label filtering', () {
    test('rejects PDG/image/scan filename labels and paths', () {
      for (final bad in const [
        'leg001.pdg',
        'cov001.PDG',
        'bok002.pdg',
        'scan_001.jpg',
        'page01.jpeg',
        'img03.png',
        'sheet.tif',
        'sheet.tiff',
        'doc.pdf',
        'book.djvu',
        r'C:\scans\001',
      ]) {
        expect(
          normalizeReaderPageLabel(bad),
          isNull,
          reason: 'Expected "$bad" to be rejected as a filename-like label',
        );
      }
    });

    test('preserves legitimate custom page labels', () {
      for (final good in const [
        'i',
        'iv',
        'A-1',
        'Cover',
        '序 1',
        'Ch1-2',
        '1.2',
        'p. 12',
      ]) {
        expect(
          normalizeReaderPageLabel(good),
          good,
          reason: 'Expected "$good" to remain accepted',
        );
      }
    });
  });

  group('External URL validation', () {
    test('accepts http/https with host and rejects unsafe schemes', () {
      expect(isOpenableExternalUrl('https://example.com/docs?q=1'), isTrue);
      expect(isOpenableExternalUrl('http://127.0.0.1:8080/test'), isTrue);
      expect(isOpenableExternalUrl('  https://flutter.dev  '), isTrue);
      expect(isOpenableExternalUrl('javascript:alert(1)'), isFalse);
      expect(isOpenableExternalUrl('file:///etc/passwd'), isFalse);
      expect(isOpenableExternalUrl('mailto:user@example.com'), isFalse);
      expect(isOpenableExternalUrl('https://'), isFalse);
      expect(isOpenableExternalUrl(''), isFalse);
    });
  });

  group('Gesture settings persistence & propagation', () {
    test('toggling gestures persists and syncs to open tabs', () async {
      final harness = await createHarness();
      addTearDown(harness.dispose);
      final ws = harness.workspace;

      await ws.createDocument(title: 'Gesture Note', kind: DocumentKind.paged);
      final tab = ws.activeTab!;

      expect(ws.multiFingerGestures, isTrue);
      expect(ws.quickShapeGesture, isTrue);
      expect(tab.brushState.multiFingerGestures, isTrue);
      expect(tab.brushState.quickShape, isTrue);

      ws.setMultiFingerGestures(false);
      ws.setQuickShapeGesture(false);
      expect(tab.brushState.multiFingerGestures, isFalse);
      expect(tab.brushState.quickShape, isFalse);

      // Re-open workspace to confirm persistence in SQLite settings.
      final ws2 = WorkspaceController(repository: harness.repository);
      addTearDown(ws2.dispose);
      await ws2.initialize();
      expect(ws2.multiFingerGestures, isFalse);
      expect(ws2.quickShapeGesture, isFalse);
      await ws2.openDocument(tab.documentId);
      expect(ws2.activeTab!.brushState.multiFingerGestures, isFalse);
      expect(ws2.activeTab!.brushState.quickShape, isFalse);
    });
  });

  group('Layer 1 localization & SaveIndicator debounce', () {
    testWidgets('LayersPanel localizes legacy Layer 1 in Chinese locale', (
      tester,
    ) async {
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() async => harness.dispose());
      await tester.runAsync(
        () => harness.workspace.createDocument(
          title: 'Layer Test',
          kind: DocumentKind.paged,
        ),
      );
      final tab = harness.workspace.activeTab!;
      tab.renameLayer(tab.page!.layers.first.id, 'Layer 1');
      tab.flush();

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: LayersPanel(controller: tab)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('图层 1'), findsOneWidget);
      expect(find.text('Layer 1'), findsNothing);
    });

    testWidgets('EditorSaveIndicator debounces saving and saved transitions', (
      tester,
    ) async {
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() async => harness.dispose());
      await tester.runAsync(
        () => harness.workspace.createDocument(
          title: 'Save Debounce',
          kind: DocumentKind.paged,
        ),
      );
      final tab = harness.workspace.activeTab!;

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: EditorSaveIndicator(controller: tab, compact: false),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('save-idle')), findsOneWidget);

      // Simulate a fast save burst (<300ms): spinner must NOT flash immediately.
      tab.saveStatusNotifier.value = SaveStatus.saving;
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('save-saving')), findsNothing);

      // Complete save before debounce threshold -> settles to saved after 350ms.
      tab.saveStatusNotifier.value = SaveStatus.saved;
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byKey(const ValueKey('save-saved')), findsNothing);
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const ValueKey('save-saved')), findsOneWidget);

      // After hold duration (1100ms), returns smoothly to idle.
      await tester.pump(const Duration(milliseconds: 1200));
      expect(find.byKey(const ValueKey('save-idle')), findsOneWidget);
    });
  });
}
