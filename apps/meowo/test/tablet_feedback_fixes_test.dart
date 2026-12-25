import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/canvas_view.dart';
import 'package:meowo/features/editor/editor_bars.dart';
import 'package:meowo/features/editor/editor_controller.dart';
import 'package:meowo/features/editor/editor_panels.dart';
import 'package:meowo/features/editor/excerpt_capture_sheet.dart';
import 'package:meowo/features/editor/reader_page_labels.dart';
import 'package:meowo/features/memo/memo_controller.dart';
import 'package:meowo/features/memo/memo_screen.dart';
import 'package:meowo/features/memo/memo_sketch_sheet.dart';
import 'package:meowo/l10n/count_text.dart';
import 'package:meowo/l10n/generated/app_localizations.dart';
import 'package:meowo/platform/export_target.dart';
import 'package:meowo/ui/swipe_action_tile.dart';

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

  group('Excerpt capture, tag conflict safety & swipe tile', () {
    test('sanitizeMemoTagInputs strips Markdown conflict symbols', () {
      expect(
        sanitizeMemoTagInputs('#复习_重点, *加粗* ~删除~ #阅读/单片机'),
        equals(['复习重点', '加粗', '删除', '阅读/单片机']),
      );
      expect(sanitizeMemoTagInputs('###   ___***'), isEmpty);
    });

    test('suggestTodoTitleFromExcerpt keeps title concise at sentence boundary', () {
      const longPassage =
          '中断优先级寄存器用于控制各中断源的响应顺序。后续还有很长一段关于硬件电路细节的展开说明与寄存器位域定义。';
      expect(
        suggestTodoTitleFromExcerpt(longPassage),
        '中断优先级寄存器用于控制各中断源的响应顺序',
      );
    });

    testWidgets('MeowoSwipeActionTile triggers start/end actions past threshold', (
      tester,
    ) async {
      var started = 0;
      var ended = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                height: 64,
                child: MeowoSwipeActionTile(
                  startAction: MeowoSwipeAction(
                    icon: Icons.push_pin,
                    label: 'Pin',
                    backgroundColor: Colors.blue.shade100,
                    foregroundColor: Colors.blue.shade900,
                    onTriggered: () => started++,
                  ),
                  endAction: MeowoSwipeAction(
                    icon: Icons.delete_outline,
                    label: 'Delete',
                    backgroundColor: Colors.red.shade100,
                    foregroundColor: Colors.red.shade900,
                    onTriggered: () => ended++,
                  ),
                  child: const ColoredBox(color: Colors.white),
                ),
              ),
            ),
          ),
        ),
      );

      // Small drag under threshold must not trigger.
      await tester.drag(find.byType(MeowoSwipeActionTile), const Offset(30, 0));
      await tester.pumpAndSettle();
      expect(started, 0);
      expect(ended, 0);

      // Drag right past threshold triggers startAction.
      await tester.drag(find.byType(MeowoSwipeActionTile), const Offset(110, 0));
      await tester.pumpAndSettle();
      expect(started, 1);
      expect(ended, 0);

      // Drag left past threshold triggers endAction.
      await tester.drag(find.byType(MeowoSwipeActionTile), const Offset(-110, 0));
      await tester.pumpAndSettle();
      expect(started, 1);
      expect(ended, 1);
    });

    testWidgets('ExcerptCaptureSheet lets user detach link and pick explicit note', (
      tester,
    ) async {
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() async => harness.dispose());
      await tester.runAsync(() async {
        await harness.workspace.createDocument(
          title: 'My Reading Notes',
          kind: DocumentKind.paged,
        );
      });
      final targetDocId = harness.workspace.activeTab!.documentId;

      ExcerptCaptureResult? captured;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  captured = await showExcerptCaptureSheet(
                    ctx,
                    workspace: harness.workspace,
                    sourceDocId: 'book-1',
                    sourceTitle: 'MCU Textbook',
                    sourcePageIndex: 5,
                    isInfiniteSource: false,
                    excerpt: 'Interrupt priority register overview.',
                    initialTab: ExcerptCaptureTab.note,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Target doc chip is selectable and link toggle detaches [[MCU Textbook#p6]].
      expect(
        find.byKey(ValueKey('capture-target-doc-$targetDocId')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('capture-link-toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('excerpt-capture-submit')));
      await tester.pumpAndSettle();

      expect(captured, isA<NoteCaptureResult>());
      final noteRes = captured! as NoteCaptureResult;
      expect(noteRes.targetDocId, targetDocId);
      expect(noteRes.markdown, isNot(contains('[[')));
      expect(noteRes.markdown, contains('Interrupt priority register overview.'));
    });

    test('OneNote infinite canvas supports multiple sheets & 4th-quadrant origin', () async {
      final harness = await createHarness();
      addTearDown(harness.dispose);
      await harness.workspace.createDocument(
        title: 'OneNote Notebook',
        kind: DocumentKind.infinite,
      );
      final tab = harness.workspace.activeTab!;
      expect(tab.meta.isInfinite, isTrue);
      expect(kInfiniteCanvasBounds.left, 0.0);
      expect(kInfiniteCanvasBounds.top, 0.0);
      expect(tab.pages.length, 1);

      // Adding, duplicating, reordering, and deleting sheets all work seamlessly.
      expect(tab.addPageAfterCurrent(), isTrue);
      expect(tab.pages.length, 2);
      expect(tab.pageIndex, 1);

      expect(tab.duplicateCurrentPage(), isTrue);
      expect(tab.pages.length, 3);
      expect(tab.canReorderPage(2), isTrue);
      expect(tab.reorderPage(2, 0), isTrue);
      expect(tab.deleteCurrentPage(), isTrue);
      expect(tab.pages.length, 2);
      await tab.flush();
    });

    testWidgets(
      'infinite canvas merges controls into top-right zoom pill, manages sheets in sidebar & syncs canvas header title',
      (tester) async {
        setTestSurface(tester, const Size(1280, 900));
        final harness = await tester.runAsync(createHarness);
        addTearDown(() async => harness!.dispose());
        await tester.runAsync(
          () => harness!.workspace.createDocument(
            title: 'Multi-Sheet Board',
            kind: DocumentKind.infinite,
          ),
        );
        await tester.pumpWidget(MeowoApp(workspace: harness!.workspace));
        await tester.pumpAndSettle();

        final l10n = l10nOf(tester);
        final tab = harness.workspace.activeTab!;
        final sheet1Id = tab.pages[0].id;
        final canvasState = tester.state<CanvasViewState>(
          find.byType(CanvasView),
        );

        // Top-right corner pill merges infinite actions with zoom indicator and
        // has NO page counter, page-turn arrows, or add-sheet button.
        expect(find.byKey(const ValueKey('page-count-button')), findsNothing);
        expect(
          find.byKey(const ValueKey('infinite-add-sheet-button')),
          findsNothing,
        );
        expect(find.byTooltip(l10n.previousPage), findsNothing);
        expect(find.byTooltip(l10n.nextPage), findsNothing);
        expect(find.byTooltip(l10n.infiniteResetOrigin), findsOneWidget);
        expect(find.byKey(const ValueKey('page-background-button')), findsOneWidget);
        // Merged pill lives on the trailing (right) half of the canvas.
        final resetRect = tester.getRect(
          find.byTooltip(l10n.infiniteResetOrigin),
        );
        expect(resetRect.left, greaterThan(640));

        // Canvas top-left header follows default sheet name when untitled.
        expect(
          canvasState.debugInfiniteHeaderTitle,
          l10n.infiniteSheetDefaultName(1),
        );

        // Infinite canvas left sidebar must NOT show the Annotations tab.
        expect(find.byKey(const ValueKey('nav-tab-pages')), findsOneWidget);
        expect(find.byKey(const ValueKey('nav-tab-links')), findsOneWidget);
        expect(find.byKey(const ValueKey('nav-tab-annotations')), findsNothing);

        // Drawing near top-left (0, 0) must keep sheet origin & header intact.
        tab.addStroke(
          const [Offset(1, 2), Offset(180, 40)],
          const [0.6, 0.6],
          false,
        );
        await tester.pumpAndSettle();
        expect(
          canvasState.debugInfiniteHeaderTitle,
          l10n.infiniteSheetDefaultName(1),
        );

        // Add a second sheet from the docked left sheet list.
        expect(find.byKey(const ValueKey('page-picker-list')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('page-picker-add-note')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('insert-note-confirm')));
        await tester.pumpAndSettle();
        expect(tab.pages.length, 2);
        expect(tab.pageIndex, 1);
        final sheet2Id = tab.pages[1].id;
        expect(
          canvasState.debugInfiniteHeaderTitle,
          l10n.infiniteSheetDefaultName(2),
        );

        // Rename Sheet 2 from the sheet list -> canvas header follows sheet name!
        await tester.tap(find.byKey(ValueKey('page-rename-$sheet2Id')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextField),
          ),
          'Brainstorm',
        );
        await tester.tap(find.widgetWithText(FilledButton, l10n.save));
        await tester.pumpAndSettle();
        expect(tab.page!.title, 'Brainstorm');
        expect(canvasState.debugInfiniteHeaderTitle, 'Brainstorm');

        // Rename Sheet 1 from the list and switch to it by tapping the list row.
        await tester.tap(find.byKey(ValueKey('page-rename-$sheet1Id')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextField),
          ),
          'Index Sheet',
        );
        await tester.tap(find.widgetWithText(FilledButton, l10n.save));
        await tester.pumpAndSettle();
        expect(tab.pages[0].title, 'Index Sheet');

        await tester.tap(find.text('Index Sheet').first);
        await tester.pumpAndSettle();
        expect(tab.pageIndex, 0);
        expect(tab.page!.id, sheet1Id);
        expect(canvasState.debugInfiniteHeaderTitle, 'Index Sheet');

        // Flush pending edits cleanly before teardown.
        await tester.runAsync(tab.flush);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'trashing or purging an open-tab document immediately removes its tab from the UI',
      (tester) async {
        setTestSurface(tester, const Size(1280, 900));
        final harness = await tester.runAsync(createHarness);
        addTearDown(() async => harness!.dispose());
        final workspace = harness!.workspace;
        await tester.runAsync(
          () => workspace.createDocument(
            title: 'Trashable Note',
            kind: DocumentKind.paged,
          ),
        );
        final docId = workspace.activeTab!.documentId;
        await tester.pumpWidget(MeowoApp(workspace: workspace));
        await tester.pumpAndSettle();

        // Return to library keeping the tab open in the top tab bar.
        workspace.showLibrary();
        await tester.pumpAndSettle();
        expect(workspace.tabs.length, 1);
        expect(find.text('Trashable Note'), findsWidgets);

        var shellTicks = 0;
        void onShell() => shellTicks++;
        workspace.shellListenable.addListener(onShell);
        addTearDown(() => workspace.shellListenable.removeListener(onShell));

        // Move document to trash -> open tab drops and shell immediately rebuilds.
        await tester.runAsync(() => workspace.deleteDocument(docId));
        await tester.pumpAndSettle();
        expect(workspace.tabs, isEmpty);
        expect(shellTicks, greaterThan(0));
        expect(find.text('Trashable Note'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'memo bubbles span full page width, show localized count subtitles, remove broken canvas menu & unclip delete icon',
      (tester) async {
        setTestSurface(tester, const Size(1280, 900));
        final harness = await tester.runAsync(createHarness);
        addTearDown(() async => harness!.dispose());
        final workspace = harness!.workspace;
        await tester.runAsync(() async {
          await workspace.memoController.sendMemo(
            basicMarkdown: 'Short memo #工作 #fff #1',
          );
          workspace.todoController.addTask(title: 'Sample task');
        });
        workspace.setHomeSection(HomeSection.memo);
        await tester.pumpWidget(MeowoApp(workspace: workspace));
        await tester.pumpAndSettle();

        final l10n = l10nOf(tester);
        // Memo subtitle uses localized count text instead of bare digit "1".
        expect(find.text(memoCountText(l10n, 1)), findsOneWidget);
        // Tag extraction only extracted #工作 (not #fff hex color or #1 number).
        expect(workspace.memoController.memos.single.tags, ['工作']);

        // Memo bubble spans nearly the full main content pane (> 700dp on 1280px tablet).
        final memoId = workspace.memoController.memos.single.id;
        final bubbleRect = tester.getRect(
          find.byKey(ValueKey('memo-bubble-$memoId')),
        );
        expect(bubbleRect.width, greaterThan(700));

        // Open bubble overflow menu -> no broken "Open as canvas note" item.
        await tester.tap(
          find.descendant(
            of: find.byKey(ValueKey('memo-bubble-$memoId')),
            matching: find.byIcon(Icons.more_horiz),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Open as canvas note'), findsNothing);
        expect(find.text('打开手写画布'), findsNothing);
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        // Switch to Todo All view -> subtitle shows localized count text, never bare digit.
        workspace.setHomeSection(HomeSection.todo);
        workspace.todoController.selectSmartFilter(TodoSmartFilter.all);
        await tester.pumpAndSettle();
        expect(find.text(todoCountText(l10n, 1)), findsOneWidget);

        // MemoImageThumbTile with onRemove encloses its top-right close button fully inside its bounds.
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Center(
                child: ClipRect(
                  child: MemoImageThumbTile(
                    documentId: memoId,
                    asset: const MemoAssetRef(
                      assetId: '0123456789abcdef',
                      name: 'pic.png',
                      mime: 'image/png',
                      size: 128,
                      isImage: true,
                    ),
                    controller: workspace.memoController,
                    size: 104,
                    onRemove: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        final tileRect = tester.getRect(find.byType(MemoImageThumbTile));
        final closeRect = tester.getRect(
          find.byKey(const ValueKey('memo-image-remove-0123456789abcdef')),
        );
        expect(closeRect.top, greaterThanOrEqualTo(tileRect.top - 0.1));
        expect(closeRect.right, lessThanOrEqualTo(tileRect.right + 0.1));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'showMemoSketchSheet downward drawing strokes never dismiss the modal sheet',
      (tester) async {
        setTestSurface(tester, const Size(800, 900));
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () => showMemoSketchSheet(context),
                  child: const Text('Sketch'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Sketch'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('memo-sketch-canvas')), findsOneWidget);

        // Perform a vigorous downward stroke inside the sketch pad.
        final canvasRect = tester.getRect(
          find.byKey(const ValueKey('memo-sketch-canvas')),
        );
        await tester.dragFrom(
          Offset(canvasRect.center.dx, canvasRect.top + 20),
          const Offset(0, 220),
        );
        await tester.pumpAndSettle();

        // Modal sheet must STILL be open and stroke committed (Done button enabled).
        expect(find.byKey(const ValueKey('memo-sketch-canvas')), findsOneWidget);
        final doneBtn = tester.widget<FilledButton>(
          find.byKey(const ValueKey('memo-sketch-done')),
        );
        expect(doneBtn.onPressed, isNotNull);

        // Explicit close button prompts discard confirmation when strokes exist.
        await tester.tap(find.byKey(const ValueKey('memo-sketch-close')));
        await tester.pumpAndSettle();
        expect(find.text('Discard sketch?'), findsOneWidget);
        await tester.tap(find.text('Discard'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('memo-sketch-canvas')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Memo thumbnails decode & render RawImage, right-swipe deletes, deep-link locates memo, My Day clears, and Todo/Memo multi-select batching work',
      (tester) async {
        setTestSurface(tester, const Size(1280, 800));
        final harness = await tester.runAsync(createHarness);
        addTearDown(() async => harness!.dispose());
        final workspace = harness!.workspace;

        // 1. Real 1x1 PNG uploaded into a Memo must decode cleanly without
        // ImmutableBuffer double-dispose and render RawImage in MemoImageThumbTile.
        final pngBytes = base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
        );
        late MemoItemModel imgMemo;
        late MemoItemModel secondMemo;
        late TodoItemModel t1;
        late TodoItemModel t2;
        await tester.runAsync(() async {
          final pngFile = File('${harness.dir.path}/tiny.png');
          await pngFile.writeAsBytes(pngBytes, flush: true);

          imgMemo = await workspace.memoController.sendMemo(
            basicMarkdown: 'Memo with real photo',
            attachments: [
              StagedMemoAttachment(
                picked: PickedFile(
                  path: pngFile.path,
                  name: 'tiny.png',
                  mime: 'image/png',
                  size: pngBytes.length,
                ),
                isImage: true,
              ),
            ],
          );
          secondMemo = await workspace.memoController.sendMemo(
            basicMarkdown: 'Second memo #pinned_test',
          );
          workspace.memoController.togglePinned(secondMemo);

          // 2. Verify TodoController.toggleMyDay removes task from My Day and persists.
          final list = workspace.todoController.createList(name: 'Projects');
          t1 = workspace.todoController.addTask(
            title: 'Daily Standup',
            myDayDate: workspace.todoController.today,
            listId: list.id,
          );
          t2 = workspace.todoController.addTask(
            title: 'Write Docs',
            myDayDate: workspace.todoController.today,
          );
        });
        expect(t1.isInMyDay(workspace.todoController.today), isTrue);
        final removedMyDay = workspace.todoController.toggleMyDay(t1);
        expect(removedMyDay.isInMyDay(workspace.todoController.today), isFalse);
        workspace.todoController.refresh();
        expect(
          workspace.todoController.itemById(t1.id)?.isInMyDay(
            workspace.todoController.today,
          ),
          isFalse,
        );

        // 3. Pump full app and verify Memo thumbnail renders RawImage + right-swipe is Delete.
        workspace.setHomeSection(HomeSection.memo);
        await tester.pumpWidget(MeowoApp(workspace: workspace));
        await tester.pumpAndSettle();

        expect(imgMemo.basicImages, hasLength(1));
        expect(find.byType(MemoImageThumbTile), findsOneWidget);
        final notifier = workspace.memoController.thumbNotifierFor(
          imgMemo.documentId,
          imgMemo.basicAssets.first.assetId,
        );
        // Pump real async frames + FakeAsync microtasks for native worker extraction + codec decode.
        for (var i = 0; i < 40 && notifier.value == null; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
        }
        expect(notifier.value, isNotNull);
        expect(
          find.descendant(
            of: find.byType(MemoImageThumbTile),
            matching: find.byType(RawImage),
          ),
          findsOneWidget,
        );

        // Right-swipe (startAction) pins/unpins; left-swipe (endAction) deletes.
        final swipeTile = tester.widget<MeowoSwipeActionTile>(
          find.byKey(ValueKey('memo-swipe-${imgMemo.id}')),
        );
        expect(swipeTile.startAction, isNotNull);
        expect(swipeTile.startAction!.icon, Icons.push_pin);
        expect(swipeTile.endAction, isNotNull);
        expect(swipeTile.endAction!.icon, Icons.delete_outline);

        // 4. Deep-link to imgMemo while pinnedOnly filter hides it -> clears filter & reveals imgMemo.
        workspace.memoController.setPinnedOnly(true);
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey('memo-bubble-${imgMemo.id}')), findsNothing);

        final jumped = await workspace.openSourceRef(
          SourceRef(memoId: imgMemo.id, documentTitle: 'Memo'),
        );
        expect(jumped, isTrue);
        await tester.pumpAndSettle();
        expect(workspace.memoController.pinnedOnly, isFalse);
        expect(
          find.byKey(ValueKey('memo-bubble-${imgMemo.id}')),
          findsOneWidget,
        );

        // 5. Memo multi-select & batch pin.
        await tester.tap(find.byKey(const ValueKey('memo-select-toggle')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('memo-batch-bar')), findsOneWidget);
        await tester.tap(find.byKey(ValueKey('memo-bubble-${imgMemo.id}')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('memo-batch-pin')));
        await tester.pumpAndSettle();
        expect(workspace.memoController.memoById(imgMemo.id)?.pinned, isTrue);

        // 6. Todo multi-select & batch remove from My Day.
        workspace.setHomeSection(HomeSection.todo);
        workspace.todoController.selectSmartFilter(TodoSmartFilter.all);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('todo-select-toggle')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('todo-batch-bar')), findsOneWidget);
        await tester.tap(find.byKey(ValueKey('todo-item-${t2.id}')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('todo-batch-myday')));
        await tester.pumpAndSettle();
        expect(
          workspace.todoController.itemById(t2.id)?.isInMyDay(
            workspace.todoController.today,
          ),
          isFalse,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
