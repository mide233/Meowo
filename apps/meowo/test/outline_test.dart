import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/features/editor/editor_controller.dart';
import 'package:meowo/features/editor/math_box_painter.dart';
import 'package:meowo/features/outline/outline_block_model.dart';
import 'package:meowo/features/outline/outline_block_widgets.dart';
import 'package:meowo/features/outline/outline_code_syntax.dart';
import 'package:meowo/features/outline/outline_controller.dart';
import 'package:meowo/features/outline/outline_inline_editor.dart';
import 'package:meowo/features/outline/outline_markdown_codec.dart';
import 'package:meowo/features/outline/outline_menus.dart';
import 'package:meowo/features/outline/outline_screen.dart';
import 'package:meowo/features/outline/outline_sidebar.dart';
import 'package:meowo/features/todo/embedded_task_harvester.dart';
import 'package:meowo/l10n/l10n.dart';
import 'package:meowo/ui/theme.dart';

import 'test_helpers.dart';

void main() {
  group('Outline Markdown Codec (19 block kinds)', () {
    test('round-trips all 19 block types cleanly', () {
      const sha =
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      final blocks = [
        OutlineBlock(kind: OutlineBlockKind.toc),
        OutlineBlock(kind: OutlineBlockKind.heading1, text: 'Title One'),
        OutlineBlock(kind: OutlineBlockKind.heading2, text: 'Section Two'),
        OutlineBlock(kind: OutlineBlockKind.heading3, text: 'Sub Three'),
        OutlineBlock(kind: OutlineBlockKind.heading4, text: 'Detail Four'),
        OutlineBlock(
          kind: OutlineBlockKind.paragraph,
          text: 'Hello **bold** *italic* ~~strike~~ ==mark== `code` [[Target]]',
        ),
        OutlineBlock(kind: OutlineBlockKind.bulletList, text: 'Item A'),
        OutlineBlock(
          kind: OutlineBlockKind.bulletList,
          text: 'Item A.1',
          indent: 1,
        ),
        OutlineBlock(kind: OutlineBlockKind.orderedList, text: 'First'),
        OutlineBlock(kind: OutlineBlockKind.orderedList, text: 'Second'),
        OutlineBlock(
          kind: OutlineBlockKind.todoList,
          text: 'Open task',
          checked: false,
        ),
        OutlineBlock(
          kind: OutlineBlockKind.todoList,
          text: 'Done task',
          checked: true,
        ),
        OutlineBlock(kind: OutlineBlockKind.blockquote, text: 'Quoted wisdom'),
        OutlineBlock(
          kind: OutlineBlockKind.callout,
          calloutVariant: CalloutVariant.warning,
          text: 'Watch out!',
        ),
        OutlineBlock(
          kind: OutlineBlockKind.toggle,
          text: 'More details',
          secondaryText: 'Hidden body line',
        ),
        OutlineBlock(
          kind: OutlineBlockKind.code,
          language: 'dart',
          text: 'final x = ```triple```;\nprint(x);',
        ),
        OutlineBlock(
          kind: OutlineBlockKind.table,
          rows: const [
            ['Name', 'Score', 'Rank'],
            ['Alice', '98', '1'],
            ['Bob', '87', '2'],
          ],
          alignments: const [
            TableColumnAlign.left,
            TableColumnAlign.center,
            TableColumnAlign.right,
          ],
        ),
        OutlineBlock(kind: OutlineBlockKind.divider),
        OutlineBlock(
          kind: OutlineBlockKind.math,
          text: r'\frac{a+b}{c}',
        ),
        OutlineBlock(
          kind: OutlineBlockKind.image,
          text: 'Diagram',
          url: 'meowo-blob://$sha',
          imageWidth: ImageWidthPreset.full,
          imageAlign: 'center',
        ),
        OutlineBlock(
          kind: OutlineBlockKind.attachment,
          metaName: 'spec.pdf',
          metaSize: 4096,
          metaMime: 'application/pdf',
          url: 'meowo-blob://$sha',
        ),
        OutlineBlock(
          kind: OutlineBlockKind.embed,
          url: 'child-page-id',
          metaName: 'Child Page',
          text: 'Summary line',
        ),
      ];

      final serialized = serializeOutlineBlocks(blocks);
      final parsed = parseOutlineMarkdown(serialized);
      expect(parsed.length, blocks.length);
      for (var i = 0; i < blocks.length; i++) {
        expect(parsed[i].kind, blocks[i].kind, reason: 'Mismatch at block $i');
      }
      expect(parsed[1].text, 'Title One');
      expect(parsed[7].indent, 1);
      expect(parsed[10].checked, isFalse);
      expect(parsed[11].checked, isTrue);
      expect(parsed[13].calloutVariant, CalloutVariant.warning);
      expect(parsed[14].secondaryText, 'Hidden body line');
      expect(parsed[15].text, contains('```triple```'));
      expect(parsed[16].alignments, [
        TableColumnAlign.left,
        TableColumnAlign.center,
        TableColumnAlign.right,
      ]);
      expect(parsed[19].imageWidth, ImageWidthPreset.full);
      expect(parsed[20].metaName, 'spec.pdf');
      expect(parsed[21].metaName, 'Child Page');

      final headings = extractOutlineHeadings(parsed);
      expect(headings.map((h) => h.level).toList(), [1, 2, 3, 4]);
      expect(countOutlineWords(parseOutlineMarkdown('你好世界 hello world')), 6);
    });

    test('round-trips delimiter lines, escaped lookalikes, and bracket captions', () {
      const sha =
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      final blocks = [
        OutlineBlock(
          kind: OutlineBlockKind.callout,
          text: 'before\n::: \n\\::: \n  :::  \nafter',
        ),
        OutlineBlock(
          kind: OutlineBlockKind.toggle,
          text: 'Summary',
          secondaryText: '+++\n\\+++\nbody +++ end',
        ),
        OutlineBlock(
          kind: OutlineBlockKind.embed,
          url: 'outline-page:abc',
          metaName: ':::',
          text: 'meta\n+++\n:::',
        ),
        OutlineBlock(
          kind: OutlineBlockKind.image,
          text: 'Figure [draft] \\ [v2]',
          url: 'meowo-blob://$sha',
        ),
        OutlineBlock(
          kind: OutlineBlockKind.attachment,
          metaName: 'report|[final]\\copy.pdf',
          metaSize: 42,
          metaMime: 'application/pdf',
          url: 'meowo-blob://$sha',
        ),
      ];
      final parsed = parseOutlineMarkdown(serializeOutlineBlocks(blocks));
      expect(parsed.length, blocks.length);
      expect(parsed[0].kind, OutlineBlockKind.callout);
      expect(parsed[0].text, blocks[0].text);
      expect(parsed[1].kind, OutlineBlockKind.toggle);
      expect(parsed[1].secondaryText, blocks[1].secondaryText);
      expect(parsed[2].kind, OutlineBlockKind.embed);
      expect(parsed[2].metaName, ':::');
      expect(parsed[2].text, blocks[2].text);
      expect(parsed[3].kind, OutlineBlockKind.image);
      expect(parsed[3].text, blocks[3].text);
      expect(parsed[3].url, blocks[3].url);
      expect(parsed[4].kind, OutlineBlockKind.attachment);
      expect(parsed[4].metaName, blocks[4].metaName);
      expect(parsed[4].metaSize, 42);
    });

    test('parses HTML <details><summary> toggles', () {
      const md = '<details>\n<summary>FAQ</summary>\nAnswer text\n</details>';
      final blocks = parseOutlineMarkdown(md);
      expect(blocks.length, 1);
      expect(blocks.first.kind, OutlineBlockKind.toggle);
      expect(blocks.first.text, 'FAQ');
      expect(blocks.first.secondaryText, 'Answer text');
    });
  });

  group('Outline Inline Editor helpers', () {
    test('toggleInlineMarker wraps and unwraps including CJK text', () {
      final base = const TextEditingValue(
        text: '你好世界',
        selection: TextSelection(baseOffset: 0, extentOffset: 2),
      );
      final bold = toggleInlineMarker(base, '**');
      expect(bold.text, '**你好**世界');
      final unwrapped = toggleInlineMarker(bold, '**');
      expect(unwrapped.text, '你好世界');

      final linked = applyInlineLink(
        const TextEditingValue(
          text: 'Meowo',
          selection: TextSelection(baseOffset: 0, extentOffset: 5),
        ),
        'https://example.com',
      );
      expect(linked.text, '[Meowo](https://example.com)');

      final wiki = applyWikiLink(
        const TextEditingValue(
          text: '',
          selection: TextSelection.collapsed(offset: 0),
        ),
        'Roadmap',
      );
      expect(wiki.text, '[[Roadmap]]');
    });

    test('slash filter supports English and Chinese queries', () {
      expect(filterSlashItems('callout').length, 4);
      expect(filterSlashItems('表格').length, 1);
      expect(filterSlashItems('公式').first.kind, OutlineBlockKind.math);
    });
  });

  group('OutlineController & Screen Integration (real C++ core)', () {
    late TestHarness harness;
    late MeowoRepository repo;
    late WorkspaceController workspace;

    setUp(() async {
      harness = await createHarness();
      repo = MeowoRepository(core: harness.core, libraryRoot: harness.dir.path);
      workspace = WorkspaceController(repository: repo);
      await workspace.initialize();
    });

    tearDown(() async {
      workspace.dispose();
      repo.dispose();
      harness.dispose();
    });

    test('supports full tree CRUD, input rules, slash commands, undo/redo, find/replace, and tree export/import', () async {
      final opened = repo.createDocument(
        title: 'Product Wiki',
        kind: DocumentKind.outline,
      );
      final ctrl = OutlineController(
        repository: repo,
        meta: opened.document,
        readOnly: false,
      );
      await ctrl.initialize();
      expect(ctrl.activePages.length, 1);

      final root = ctrl.activePage!;
      final child = await ctrl.createPage(
        parentId: root.id,
        title: 'Specs',
        icon: '📐',
      );
      expect(child, isNotNull);
      expect(ctrl.breadcrumbs.length, 2);

      // Preventing move into descendant
      final grandChild = await ctrl.createPage(
        parentId: child!.id,
        title: 'API',
      );
      expect(
        await ctrl.movePage(child.id, newParentId: grandChild!.id),
        isFalse,
      );

      // Real-time Markdown input rules
      ctrl.updateBlockText(0, '# ');
      expect(ctrl.blocks.first.kind, OutlineBlockKind.heading1);
      ctrl.insertBlockAfter(0);
      ctrl.updateBlockText(1, ':::tip ');
      expect(ctrl.blocks[1].kind, OutlineBlockKind.callout);
      expect(ctrl.blocks[1].calloutVariant, CalloutVariant.tip);

      // Slash command trigger & application
      ctrl.updateBlockText(1, 'Hello /table', cursorOffset: 12);
      expect(ctrl.slashTrigger?.query, 'table');
      ctrl.applySlashCommand(OutlineBlockKind.table);
      expect(ctrl.blocks[1].kind, OutlineBlockKind.table);

      // Undo/redo
      ctrl.undo();
      expect(ctrl.blocks[1].kind, OutlineBlockKind.callout);
      ctrl.redo();
      expect(ctrl.blocks[1].kind, OutlineBlockKind.table);

      // Find & Replace
      ctrl.insertBlockAfter(1, text: 'alpha beta alpha');
      ctrl.setFindOpen(true);
      ctrl.setFindQuery('alpha');
      expect(ctrl.findMatches.length, 2);
      ctrl.replaceAllMatches('gamma');
      expect(ctrl.blocks[2].text, 'gamma beta gamma');

      // Explicit flush persists to SQLite
      expect(await ctrl.flush(), isTrue);
      final reloaded = repo.getOutlinePage(opened.document.id, grandChild.id);
      expect(reloaded.contentMarkdown, contains('gamma beta gamma'));

      // Markdown folder tree export/import round-trip (outside workspace root)
      final expDir = Directory.systemTemp.createTempSync('meowo_md_tree_');
      addTearDown(() {
        if (expDir.existsSync()) expDir.deleteSync(recursive: true);
      });
      final exp = repo.exportOutlineMarkdownTree(
        opened.document.id,
        expDir.path,
        overwrite: true,
      );
      expect(exp.exportedPages, 3);

      final imp = repo.importOutlineMarkdownTree(expDir.path, title: 'Reimported');
      expect(imp.importedPages, 3);

      // Trash / Restore / Purge
      await ctrl.trashPage(child.id);
      expect(ctrl.activePages.length, 1);
      expect(ctrl.trashedPages.length, 2);
      await ctrl.restorePage(child.id);
      expect(ctrl.activePages.length, 3);
      await ctrl.purgePage(child.id);
      expect(ctrl.activePages.length, 1);

      ctrl.dispose();
    });

    Future<void> pumpOutline(
      WidgetTester tester, {
      required Size size,
      required ThemeData theme,
      double textScale = 1.0,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final opened = repo.createDocument(
        title: 'UI Wiki',
        kind: DocumentKind.outline,
      );
      final editorCtrl = EditorController(
        repository: repo,
        opened: opened,
        readOnly: false,
      );
      final ctrl = editorCtrl.outlineController!;
      await tester.runAsync(() async {
        await ctrl.initialize();
        final p = ctrl.activePage!;
        repo.updateOutlinePage(
          opened.document.id,
          p.id,
          icon: '📚',
          contentMarkdown: '''# Welcome

:::info
Local-first **Outline** block editor.
:::

+++ Expand me
Detailed notes inside toggle.
+++

```dart
final greeting = 'hello';
```

| Col A | Col B |
| :--- | ---: |
| 1 | 2 |

\$\$
\\frac{1}{2}
\$\$

- [ ] First task
''',
        );
        await ctrl.initialize(initialPageId: p.id);
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          locale: const Locale('zh'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(textScale),
            ),
            child: OutlineScreen(
              editorController: editorCtrl,
              controller: ctrl,
              workspace: workspace,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      editorCtrl.dispose();
    }

    testWidgets('desktop 1280x800 light renders all blocks and unified left nav without overflow', (
      tester,
    ) async {
      await pumpOutline(
        tester,
        size: const Size(1280, 800),
        theme: MeowoTheme.light(),
      );
      expect(find.text('Welcome'), findsWidgets);
      expect(find.text('Expand me'), findsOneWidget);
      expect(find.text('First task'), findsOneWidget);
      expect(find.byKey(const ValueKey('nav-tab-pages')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav-tab-outline')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav-tab-links')), findsOneWidget);
    });

    testWidgets('phone 360x800 @ 200% dark renders without overflow and opens side sheet', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final opened = repo.createDocument(
        title: 'UI Wiki',
        kind: DocumentKind.outline,
      );
      final editorCtrl = EditorController(
        repository: repo,
        opened: opened,
        readOnly: false,
      );
      final ctrl = editorCtrl.outlineController!;
      await tester.runAsync(() async {
        await ctrl.initialize();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: MeowoTheme.dark(),
          locale: const Locale('zh'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 800),
              textScaler: TextScaler.linear(2.0),
            ),
            child: OutlineScreen(
              editorController: editorCtrl,
              controller: ctrl,
              workspace: workspace,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('editor-nav-toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('nav-tab-pages')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav-tab-outline')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav-tab-links')), findsOneWidget);
      expect(tester.takeException(), isNull);
      editorCtrl.dispose();
    });

    testWidgets('format toolbar sits flush above soft keyboard inside outer Scaffold', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final opened = repo.createDocument(
        title: 'Keyboard Wiki',
        kind: DocumentKind.outline,
      );
      final editorCtrl = EditorController(
        repository: repo,
        opened: opened,
        readOnly: false,
      );
      final ctrl = editorCtrl.outlineController!;
      await tester.runAsync(() async {
        await ctrl.initialize();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: MeowoTheme.light(),
          locale: const Locale('zh'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 800),
              viewInsets: EdgeInsets.only(bottom: 300),
            ),
            child: Scaffold(
              body: OutlineScreen(
                editorController: editorCtrl,
                controller: ctrl,
                workspace: workspace,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final toolbarFinder = find.byType(OutlineFormatToolbar);
      expect(toolbarFinder, findsOneWidget);
      expect(tester.getBottomLeft(toolbarFinder).dy, 500.0);
      expect(tester.getSize(toolbarFinder).height, 42.0);
      expect(tester.takeException(), isNull);
      editorCtrl.dispose();
    });

    testWidgets('CJK IME composing preserves UTF-16 length and underlines slice', (
      tester,
    ) async {
      final tc = OutlineTextEditingController()
        ..value = const TextEditingValue(
          text: '**hello** nihao world',
          selection: TextSelection.collapsed(offset: 15),
          composing: TextRange(start: 10, end: 15),
        );
      TextSpan? built;
      await tester.pumpWidget(
        MaterialApp(
          theme: MeowoTheme.light(),
          home: Builder(
            builder: (context) {
              built = tc.buildTextSpan(
                context: context,
                style: const TextStyle(fontSize: 15),
                withComposing: true,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(built, isNotNull);
      expect(built!.toPlainText(), '**hello** nihao world');
      final composingSpan = built!.children!
          .whereType<TextSpan>()
          .firstWhere((s) => s.text == 'nihao');
      expect(composingSpan.style?.decoration, TextDecoration.underline);
      tc.dispose();
    });

    testWidgets('soft keyboard newline splits block and focuses newly created block', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final opened = repo.createDocument(
        title: 'Split Wiki',
        kind: DocumentKind.outline,
      );
      final editorCtrl = EditorController(
        repository: repo,
        opened: opened,
        readOnly: false,
      );
      final ctrl = editorCtrl.outlineController!;
      await tester.runAsync(() => ctrl.initialize());

      await tester.pumpWidget(
        MaterialApp(
          theme: MeowoTheme.light(),
          locale: const Locale('zh'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: OutlineScreen(
              editorController: editorCtrl,
              controller: ctrl,
              workspace: workspace,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Simulate mobile soft-keyboard tapping block 0, typing text, then pressing Enter ('\n').
      final blockFinder = find.text('输入 / 插入块，或直接写 Markdown...');
      await tester.tap(blockFinder);
      await tester.pumpAndSettle();
      final tf = find.byType(TextField).last;
      expect(tf, findsOneWidget);
      await tester.enterText(tf, 'Hello\nWorld');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(ctrl.blocks.length, 2);
      expect(ctrl.blocks[0].text, 'Hello');
      expect(ctrl.blocks[1].text, 'World');
      expect(ctrl.focusedBlockId, ctrl.blocks[1].id);
      await tester.runAsync(() => ctrl.flush());
      editorCtrl.dispose();
    });

    test('dirty open Outline tab keeps non-active tasks visible and syncs toggle', () async {
      final opened = repo.createDocument(
        title: 'Task Wiki',
        kind: DocumentKind.outline,
      );
      await workspace.openDocument(opened.document.id);
      final tab = workspace.activeTab!;
      final outline = tab.outlineController!;
      await outline.initialize();
      final p1 = outline.activePage!;
      final p2 = await outline.createPage(
        title: 'Page Two',
        contentMarkdown: '- [ ] Non-active task',
        openAfter: false,
      );
      expect(p2, isNotNull);
      // Make active page dirty with a new task.
      outline.updateBlockText(0, '- [ ] Active dirty task');
      expect(outline.hasUnsavedChanges, isTrue);

      final tasks = await harvestEmbeddedTasksNative(workspace);
      expect(tasks.any((t) => t.title == 'Active dirty task'), isTrue);
      expect(tasks.any((t) => t.title == 'Non-active task'), isTrue);

      final activeTask = tasks.firstWhere((t) => t.title == 'Active dirty task');
      final ok = await toggleEmbeddedMarkdownTask(
        workspace: workspace,
        task: activeTask,
      );
      expect(ok, isTrue);
      expect(outline.blocks.first.checked, isTrue);
      expect(
        repo.getOutlinePage(opened.document.id, p1.id).contentMarkdown,
        contains('- [x] Active dirty task'),
      );
    });

    testWidgets('focus loss clears block editing before title takes focus', (
      tester,
    ) async {
      final opened = repo.createDocument(
        title: 'Focus Wiki',
        kind: DocumentKind.outline,
      );
      final editorCtrl = EditorController(
        repository: repo,
        opened: opened,
        readOnly: false,
      );
      final ctrl = editorCtrl.outlineController!;
      await tester.runAsync(() => ctrl.initialize());

      await tester.pumpWidget(
        MaterialApp(
          theme: MeowoTheme.light(),
          locale: const Locale('zh'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: OutlineScreen(
              editorController: editorCtrl,
              controller: ctrl,
              workspace: workspace,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('输入 / 插入块，或直接写 Markdown...'));
      await tester.pumpAndSettle();
      expect(ctrl.focusedBlockId, isNotNull);

      final titleField = find.byType(TextField).first;
      await tester.tap(titleField);
      await tester.pump();
      expect(ctrl.focusedBlockId, isNull);

      await tester.enterText(titleField, 'Renamed');
      await tester.pump();
      expect(ctrl.focusedBlockId, isNull);
      expect(ctrl.title, 'Renamed');

      await tester.runAsync(() => ctrl.flush());
      editorCtrl.dispose();
    });

    testWidgets('inline leadingTabsSlot shares 48dp top bar and readOnly banner renders', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final opened = repo.createDocument(
        title: 'RO Inline Wiki',
        kind: DocumentKind.outline,
      );
      final editorCtrl = EditorController(
        repository: repo,
        opened: opened,
        readOnly: true,
      );
      final ctrl = editorCtrl.outlineController!;
      await tester.runAsync(() => ctrl.initialize());

      final tabSlot = Container(
        key: const ValueKey('test-inline-tab-slot'),
        height: 34,
        alignment: Alignment.centerLeft,
        child: const Text('Tab A'),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: MeowoTheme.light(),
          locale: const Locale('zh'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: OutlineScreen(
              editorController: editorCtrl,
              controller: ctrl,
              workspace: workspace,
              leadingTabsSlot: tabSlot,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Inline tab slot and nav toggle sit on the same horizontal row.
      final navCenterY = tester
          .getCenter(find.byKey(const ValueKey('editor-nav-toggle')))
          .dy;
      final tabCenterY = tester
          .getCenter(find.byKey(const ValueKey('test-inline-tab-slot')))
          .dy;
      expect((navCenterY - tabCenterY).abs(), lessThan(4.0));

      // Read-only banner is visible.
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(tester.takeException(), isNull);
      editorCtrl.dispose();
    });

    test('block-derived caches stay fresh after structural and find/replace mutations', () async {
      final opened = repo.createDocument(
        title: 'Cache Wiki',
        kind: DocumentKind.outline,
      );
      final ctrl = OutlineController(
        repository: repo,
        meta: opened.document,
        readOnly: false,
      );
      await ctrl.initialize();

      ctrl.updateBlockText(0, '# ');
      expect(ctrl.blocks.first.kind, OutlineBlockKind.heading1);
      ctrl.updateBlockText(0, 'Heading');
      expect(ctrl.headings.map((h) => h.text), ['Heading']);

      ctrl.convertBlockKind(0, OutlineBlockKind.paragraph);
      expect(ctrl.headings, isEmpty);

      ctrl.insertBlockAfter(
        0,
        kind: OutlineBlockKind.heading2,
        text: 'Inserted',
      );
      expect(ctrl.headings.map((h) => h.text), ['Inserted']);

      final beforeWords = ctrl.wordCountNotifier.value;
      final wordCountBefore = ctrl.wordCount;
      ctrl.insertBlockAfter(1, text: 'one two three');
      expect(ctrl.wordCount, greaterThan(wordCountBefore));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(ctrl.wordCountNotifier.value, greaterThan(beforeWords));

      final wordCountAfterInsert = ctrl.wordCount;
      ctrl.setFindOpen(true);
      ctrl.setFindQuery('one');
      ctrl.replaceAllMatches('one two');
      expect(ctrl.wordCount, greaterThan(wordCountAfterInsert));

      ctrl.dispose();
    });

    test('trashing dirty active page flushes edits so restore keeps them', () async {
      final opened = repo.createDocument(
        title: 'Trash Wiki',
        kind: DocumentKind.outline,
      );
      final ctrl = OutlineController(
        repository: repo,
        meta: opened.document,
        readOnly: false,
      );
      await ctrl.initialize();
      final page = ctrl.activePage!;

      ctrl.updateBlockText(0, 'unsaved edit before trash');
      expect(ctrl.hasUnsavedChanges, isTrue);
      await ctrl.trashPage(page.id);
      expect(
        repo.getOutlinePage(opened.document.id, page.id).contentMarkdown,
        contains('unsaved edit before trash'),
      );

      await ctrl.restorePage(page.id);
      expect(
        repo.getOutlinePage(opened.document.id, page.id).contentMarkdown,
        contains('unsaved edit before trash'),
      );
      ctrl.dispose();
    });

    test('evicting a source-path image cache never deletes the original file', () async {
      final opened = repo.createDocument(
        title: 'Blob Safety',
        kind: DocumentKind.outline,
      );
      final ctrl = OutlineController(
        repository: repo,
        meta: opened.document,
        readOnly: false,
      );
      await ctrl.initialize();
      final source = File('${harness.dir.path}/original_img.png')
        ..writeAsBytesSync([137, 80, 78, 71]);
      final block = await ctrl.insertImageFromFile(
        source.path,
        name: 'original_img.png',
        mime: 'image/png',
      );
      expect(block, isNotNull);
      final sha = block!.url.substring('meowo-blob://'.length);
      expect(ctrl.cachedBlobFilePath(sha), source.path);
      ctrl.evictCachedBlob(sha);
      expect(source.existsSync(), isTrue);
      ctrl.dispose();
    });

    test('structural edits refresh find matches and replacements stay in bounds', () async {
      final opened = repo.createDocument(
        title: 'Find Safety',
        kind: DocumentKind.outline,
      );
      final ctrl = OutlineController(
        repository: repo,
        meta: opened.document,
        readOnly: false,
      );
      await ctrl.initialize();
      ctrl.updateBlockText(0, 'alpha one');
      ctrl.insertBlockAfter(0, text: 'alpha two');
      ctrl.setFindOpen(true);
      ctrl.setFindQuery('alpha');
      expect(ctrl.findMatches.length, 2);
      ctrl.deleteBlock(1);
      expect(ctrl.findMatches.length, 1);
      expect(ctrl.findMatches.first.blockIndex, 0);
      ctrl.replaceActiveMatch('beta');
      expect(ctrl.blocks[0].text, 'beta one');
      ctrl.dispose();
    });

    test('consuming a slash trigger removes command text before special actions', () async {
      final opened = repo.createDocument(
        title: 'Slash Safety',
        kind: DocumentKind.outline,
      );
      final ctrl = OutlineController(
        repository: repo,
        meta: opened.document,
        readOnly: false,
      );
      await ctrl.initialize();
      ctrl.updateBlockText(0, 'Hello /image', cursorOffset: 12);
      expect(ctrl.slashTrigger, isNotNull);
      ctrl.consumeSlashTrigger();
      expect(ctrl.slashTrigger, isNull);
      expect(ctrl.blocks.first.text, 'Hello ');
      ctrl.dispose();
    });

    test('moving the active page updates its summary parent and sort key', () async {
      final opened = repo.createDocument(
        title: 'Move Safety',
        kind: DocumentKind.outline,
      );
      final ctrl = OutlineController(
        repository: repo,
        meta: opened.document,
        readOnly: false,
      );
      await ctrl.initialize();
      final root = ctrl.activePage!;
      final child = await ctrl.createPage(parentId: root.id, title: 'Child');
      await ctrl.selectPage(child!.id);
      expect(ctrl.activePage!.parentId, root.id);
      expect(await ctrl.movePage(child.id, newParentId: null), isTrue);
      expect(ctrl.activePage!.parentId, isNull);
      final listed = ctrl.allPages.firstWhere((p) => p.id == child.id);
      expect(listed.parentId, isNull);
      ctrl.dispose();
    });

    test('isEmptyPage only treats a blank paragraph page as empty', () async {
      final opened = repo.createDocument(
        title: 'Empty Safety',
        kind: DocumentKind.outline,
      );
      final ctrl = OutlineController(
        repository: repo,
        meta: opened.document,
        readOnly: false,
      );
      await ctrl.initialize();
      expect(ctrl.isEmptyPage, isTrue);
      ctrl.convertBlockKind(0, OutlineBlockKind.table);
      expect(ctrl.isEmptyPage, isFalse);
      ctrl.dispose();
    });

    test('outline find and replace covers table cells', () async {
      final opened = repo.createDocument(
        title: 'Table Find',
        kind: DocumentKind.outline,
      );
      final ctrl = OutlineController(
        repository: repo,
        meta: opened.document,
        readOnly: false,
      );
      await ctrl.initialize();
      ctrl.convertBlockKind(0, OutlineBlockKind.table);
      ctrl.updateTableCell(0, 0, 0, 'Alpha');
      ctrl.updateTableCell(0, 1, 1, 'alpha beta');
      ctrl.setFindOpen(true);
      ctrl.setFindQuery('alpha');
      expect(
        ctrl.findMatches
            .where((m) => m.field == OutlineFindField.tableCell)
            .length,
        2,
      );
      final first = ctrl.findMatches.firstWhere(
        (m) => m.field == OutlineFindField.tableCell,
      );
      expect(first.tableRow, 0);
      expect(first.tableColumn, 0);
      ctrl.replaceActiveMatch('Omega');
      expect(ctrl.blocks[0].rows[0][0], 'Omega');
      ctrl.replaceAllMatches('gamma');
      expect(ctrl.blocks[0].rows[0][0], 'Omega');
      expect(ctrl.blocks[0].rows[1][1], 'gamma beta');
      ctrl.dispose();
    });

    test('plain typing skips redundant full-tree notifications and async flush preserves mid-flight edits', () async {
      final opened = repo.createDocument(
        title: 'Perf Wiki',
        kind: DocumentKind.outline,
      );
      final ctrl = OutlineController(
        repository: repo,
        meta: opened.document,
        readOnly: false,
      );
      await ctrl.initialize();
      var notifications = 0;
      ctrl.addListener(() => notifications++);

      // First edit transitions saveStatus saved->saving (1 notify).
      ctrl.updateBlockText(0, 'A', cursorOffset: 1);
      final afterFirst = notifications;
      // Subsequent plain edits in the same paragraph must NOT spam notifyListeners.
      ctrl.updateBlockText(0, 'AB', cursorOffset: 2);
      ctrl.updateBlockText(0, 'ABC', cursorOffset: 3);
      ctrl.updateBlockText(0, 'ABCD', cursorOffset: 4);
      expect(notifications, afterFirst);
      expect(ctrl.wordCount, 1);

      // Kick off async flush and edit again mid-flight; flush() loops until
      // the concurrent edit is persisted rather than returning true while dirty.
      final f = ctrl.flush();
      ctrl.updateBlockText(0, 'ABCDEF', cursorOffset: 6);
      expect(await f, isTrue);
      expect(ctrl.hasUnsavedChanges, isFalse);

      final reloaded = repo.getOutlinePage(
        opened.document.id,
        ctrl.activePage!.id,
      );
      expect(reloaded.contentMarkdown, contains('ABCDEF'));
      ctrl.dispose();
    });

    testWidgets(
      'inline editor preserves snake_case and currency while styling italic and math',
      (tester) async {
        final ctrl = OutlineTextEditingController(
          text: 'foo_bar_baz and _ital_ with \$5 and \$10 plus \$5+\$10 and \$x^2\$',
        );
        addTearDown(ctrl.dispose);
        TextSpan? built;
        await tester.pumpWidget(
          MaterialApp(
            theme: MeowoTheme.light(),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  built = ctrl.buildTextSpan(
                    context: context,
                    style: const TextStyle(fontSize: 15),
                    withComposing: false,
                  );
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );

        final flat = <TextSpan>[];
        void collect(InlineSpan span) {
          if (span is TextSpan) {
            if (span.text != null && span.text!.isNotEmpty) flat.add(span);
            if (span.children != null) {
              for (final c in span.children!) {
                collect(c);
              }
            }
          }
        }
        collect(built!);

        final snake = flat.firstWhere((s) => s.text!.contains('foo_bar_baz'));
        expect(snake.style?.fontStyle, isNot(FontStyle.italic));
        final ital = flat.firstWhere((s) => s.text == 'ital');
        expect(ital.style?.fontStyle, FontStyle.italic);
        final combined = flat.map((s) => s.text).join();
        expect(combined, contains('\$5 and \$10'));
        expect(combined, contains('\$5+\$10'));
        final mathSpan = flat.firstWhere((s) => s.text == 'x^2');
        expect(mathSpan.style?.fontFamily, 'monospace');
      },
    );

    test('code syntax highlighter respects language-specific comments', () {
      const base = TextStyle(fontSize: 13, color: Colors.black);
      const commentColor = Color(0xFF6B7280);
      const keywordColor = Color(0xFF1D4ED8);

      List<TextSpan> spansOf(String code, String lang) {
        final root = OutlineCodeSyntax.highlight(
          code,
          lang,
          dark: false,
          baseStyle: base,
        );
        return (root.children ?? const []).whereType<TextSpan>().toList();
      }

      // In cpp: `#include` and `i--` must NOT swallow rest of line as comment.
      final cpp = spansOf('#include <stdio.h>\nint x = i--; return x;', 'cpp');
      expect(
        cpp.any((s) => s.text == 'return' && s.style?.color == keywordColor),
        isTrue,
      );
      expect(cpp.any((s) => s.style?.color == commentColor), isFalse);

      // In css: `#FF00AA` is not a comment.
      final css = spansOf('color: #FF00AA; return;', 'css');
      expect(css.any((s) => s.style?.color == commentColor), isFalse);

      // In python: `# note` IS a comment.
      final py = spansOf('def f(): # note', 'python');
      expect(
        py.any((s) => s.text == '# note' && s.style?.color == commentColor),
        isTrue,
      );

      // In sql: `-- note` IS a comment.
      final sql = spansOf('SELECT 1 -- note', 'sql');
      expect(
        sql.any((s) => s.text == '-- note' && s.style?.color == commentColor),
        isTrue,
      );
    });

    test('codec accepts single-dash GFM table and enforces CommonMark fence rules', () {
      // Single-dash GFM separator parses as a table.
      final tblBlocks = parseOutlineMarkdown('| A | B |\n| - | - |\n| 1 | 2 |');
      expect(tblBlocks.length, 1);
      expect(tblBlocks.first.kind, OutlineBlockKind.table);
      expect(tblBlocks.first.rows.length, 2);

      // 4-space indented backticks do NOT open a fenced code block.
      final indented = parseOutlineMarkdown('    ```dart\n    int x = 1;');
      expect(indented.every((b) => b.kind != OutlineBlockKind.code), isTrue);

      // Backtick in info string does NOT open a fenced code block.
      final badInfo = parseOutlineMarkdown('```foo`bar\nplain line');
      expect(badInfo.every((b) => b.kind != OutlineBlockKind.code), isTrue);
    });

    test('refreshBacklinks excludes self and openOutlinePage jumps across docs', () async {
      final docA = repo.createDocument(
        title: 'Wiki A',
        kind: DocumentKind.outline,
      );
      final docB = repo.createDocument(
        title: 'Wiki B',
        kind: DocumentKind.outline,
      );
      final pagesA = repo.listOutlinePages(docA.document.id);
      final pageAId = pagesA.first.id;
      repo.updateOutlinePage(
        docA.document.id,
        pageAId,
        title: 'SelfPage',
        contentMarkdown: 'Self link [[SelfPage]]',
      );
      final targetB = repo.createOutlinePage(
        docB.document.id,
        title: 'Deep Target',
        contentMarkdown: 'Cross ref [[SelfPage]]',
      );

      // Self-backlink must NOT appear on active page in docA.
      final ctrlA = OutlineController(
        repository: repo,
        meta: docA.document,
        readOnly: false,
      );
      await ctrlA.initialize();
      await ctrlA.refreshBacklinks();
      expect(
        ctrlA.backlinks.mentioningDocuments
            .any((m) => m.outlinePageId == pageAId),
        isFalse,
      );
      expect(
        ctrlA.backlinks.mentioningDocuments
            .any((m) => m.id == docB.document.id && m.outlinePageId == targetB.id),
        isTrue,
      );
      ctrlA.dispose();

      // WorkspaceController.openOutlinePage opens docB and selects targetB.
      await workspace.openOutlinePage(docB.document.id, targetB.id);
      expect(workspace.activeTab?.documentId, docB.document.id);
      expect(
        workspace.activeTab?.outlineController?.activePage?.id,
        targetB.id,
      );
    });

    test('rapid edit after undo clears redo instead of coalescing', () async {
      final created = repo.createDocument(
        title: 'Undo Redo Coalesce',
        kind: DocumentKind.outline,
      );
      final ctrl = OutlineController(
        repository: repo,
        meta: created.document,
        readOnly: false,
      );
      await ctrl.initialize();
      ctrl.updateBlockText(0, 'First edit', cursorOffset: 10);
      expect(ctrl.canUndo, isTrue);
      ctrl.undo();
      expect(ctrl.canRedo, isTrue);
      ctrl.updateBlockText(0, 'Second edit', cursorOffset: 11);
      expect(ctrl.canRedo, isFalse);
      ctrl.undo();
      expect(ctrl.blocks[0].text, isNot('Second edit'));
      ctrl.dispose();
    });

    test('find and replace handles Unicode case-folding length expansion safely',
        () async {
      final created = repo.createDocument(
        title: 'Unicode Find',
        kind: DocumentKind.outline,
      );
      final ctrl = OutlineController(
        repository: repo,
        meta: created.document,
        readOnly: false,
      );
      await ctrl.initialize();
      // Turkish capital dotted I (\u0130) expands to length 2 under toLowerCase().
      ctrl.updateBlockText(0, 'İstanbul alpha İstanbul', cursorOffset: 0);
      ctrl.setFindOpen(true);
      ctrl.setFindQuery('alpha');
      expect(ctrl.findMatches, hasLength(1));
      final m = ctrl.findMatches.single;
      expect(ctrl.blocks[0].text.substring(m.start, m.end), 'alpha');
      ctrl.replaceActiveMatch('beta');
      expect(ctrl.blocks[0].text, 'İstanbul beta İstanbul');
      ctrl.dispose();
    });

    test('replaceAllMatches with no changes preserves redo stack and undo depth',
        () async {
      final created = repo.createDocument(
        title: 'ReplaceAll NoOp',
        kind: DocumentKind.outline,
      );
      final ctrl = OutlineController(
        repository: repo,
        meta: created.document,
        readOnly: false,
      );
      await ctrl.initialize();
      ctrl.updateBlockText(0, 'Hello world', cursorOffset: 11);
      expect(ctrl.canUndo, isTrue);
      ctrl.undo();
      expect(ctrl.canRedo, isTrue);
      ctrl.setFindOpen(true);
      ctrl.setFindQuery('nonexistent');
      ctrl.replaceAllMatches('replacement');
      expect(ctrl.canRedo, isTrue);
      ctrl.setFindQuery('Hello');
      ctrl.replaceAllMatches('Hello');
      expect(ctrl.canRedo, isTrue);
      ctrl.dispose();
    });

    test('markdown roundtrip preserves tab-indented callout and toggle delimiters',
        () {
      final blocks = [
        OutlineBlock(
          kind: OutlineBlockKind.callout,
          calloutVariant: CalloutVariant.info,
          text: 'Line before\n\t:::\nLine after',
        ),
        OutlineBlock(
          kind: OutlineBlockKind.toggle,
          text: 'Summary',
          secondaryText: 'Inner before\n\t+++\nInner after',
        ),
      ];

      final serialized = serializeOutlineBlocks(blocks);
      final reparsed = parseOutlineMarkdown(serialized);
      expect(reparsed, hasLength(2));
      expect(reparsed[0].kind, OutlineBlockKind.callout);
      expect(reparsed[0].text, blocks[0].text);
      expect(reparsed[1].kind, OutlineBlockKind.toggle);
      expect(reparsed[1].secondaryText, blocks[1].secondaryText);
    });

    testWidgets(
      'sentinel controller clamps offset 0->1 and preserves CJK composing length',
      (tester) async {
        final tc = OutlineTextEditingController(useLeadingSentinel: true);
        tc.setLogicalText('**hi** 你好', collapsedOffset: 0);
        expect(tc.text, '${OutlineTextEditingController.leadingSentinel}**hi** 你好');
        expect(tc.selection.baseOffset, 1);

        // Attempting to place cursor at raw offset 0 clamps back to 1.
        tc.value = tc.value.copyWith(
          selection: const TextSelection.collapsed(offset: 0),
        );
        expect(tc.selection.baseOffset, 1);

        // Composing range shifted by sentinel matches exact UTF-16 length.
        tc.value = const TextEditingValue(
          text: '${OutlineTextEditingController.leadingSentinel}**hi** nihao',
          selection: TextSelection.collapsed(offset: 13),
          composing: TextRange(start: 8, end: 13),
        );
        TextSpan? built;
        await tester.pumpWidget(
          MaterialApp(
            theme: MeowoTheme.light(),
            home: Builder(
              builder: (context) {
                built = tc.buildTextSpan(
                  context: context,
                  style: const TextStyle(fontSize: 15),
                  withComposing: true,
                );
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        expect(
          built!.toPlainText(),
          '${OutlineTextEditingController.leadingSentinel}**hi** nihao',
        );
        final composingSpan = built!.children!
            .whereType<TextSpan>()
            .firstWhere((s) => s.text == 'nihao');
        expect(composingSpan.style?.decoration, TextDecoration.underline);
        tc.dispose();
      },
    );

    testWidgets(
      'soft keyboard backspace deletes blank lines and merges blocks cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final opened = repo.createDocument(
          title: 'Backspace Wiki',
          kind: DocumentKind.outline,
        );
        final editorCtrl = EditorController(
          repository: repo,
          opened: opened,
          readOnly: false,
        );
        final ctrl = editorCtrl.outlineController!;
        await tester.runAsync(() => ctrl.initialize());

        await tester.pumpWidget(
          MaterialApp(
            theme: MeowoTheme.light(),
            locale: const Locale('zh'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: Scaffold(
              body: OutlineScreen(
                editorController: editorCtrl,
                controller: ctrl,
                workspace: workspace,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap block 0 and create a blank second line via soft-keyboard newline.
        await tester.tap(find.text('输入 / 插入块，或直接写 Markdown...'));
        await tester.pumpAndSettle();
        final firstTf = find.byType(TextField).last;
        await tester.enterText(firstTf, 'First\n');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(ctrl.blocks.length, 2);
        expect(ctrl.blocks[0].text, 'First');
        expect(ctrl.blocks[1].text, '');
        expect(ctrl.focusedBlockId, ctrl.blocks[1].id);

        // Simulated Android IME Backspace deletes the leading sentinel -> '' with offset 0.
        await tester.enterText(find.byType(TextField).last, '');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(ctrl.blocks.length, 1);
        expect(ctrl.blocks[0].text, 'First');
        expect(ctrl.focusedBlockId, ctrl.blocks[0].id);

        // Create a second non-empty block and delete sentinel to merge it into First.
        await tester.enterText(find.byType(TextField).last, 'First\nSecond');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(ctrl.blocks.length, 2);
        expect(ctrl.blocks[1].text, 'Second');

        // Backspace at offset 0 of non-empty block removes only the sentinel.
        final tf2 = tester.widget<TextField>(find.byType(TextField).last);
        tf2.controller!.value = const TextEditingValue(
          text: 'Second',
          selection: TextSelection.collapsed(offset: 0),
        );
        tf2.onChanged!('Second');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(ctrl.blocks.length, 1);
        expect(ctrl.blocks[0].text, 'FirstSecond');

        // Blank top line (index 0) above another block can also be deleted via Backspace.
        ctrl.splitBlockAtWithText(0, 'Below', 0);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(ctrl.blocks.length, 2);
        expect(ctrl.blocks[0].text, '');
        ctrl.focusBlock(ctrl.blocks[0].id, offset: 0);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        ctrl.mergeWithPreviousBlock(0);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(ctrl.blocks.length, 1);
        expect(ctrl.blocks[0].text, 'Below');

        await tester.runAsync(() => ctrl.flush());
        editorCtrl.dispose();
      },
    );

    test(
      'flush loops until concurrent edits are persisted and never returns true while dirty',
      () async {
        final created = repo.createDocument(
          title: 'Concurrent Flush',
          kind: DocumentKind.outline,
        );
        final ctrl = OutlineController(
          repository: repo,
          meta: created.document,
          readOnly: false,
        );
        await ctrl.initialize();
        ctrl.updateBlockText(0, 'v1', cursorOffset: 2);
        final f = ctrl.flush();
        // Mutate while the first async flush is in flight.
        ctrl.updateBlockText(0, 'v2', cursorOffset: 2);
        final ok = await f;
        expect(ok, isTrue);
        expect(ctrl.hasUnsavedChanges, isFalse);
        final reloaded = repo.getOutlinePage(
          created.document.id,
          ctrl.activePage!.id,
        );
        expect(reloaded.contentMarkdown, 'v2');
        ctrl.dispose();
      },
    );

    test(
      'void input rule appends trailing paragraph, undo restores focus, and slash/replace bump version',
      () async {
        final created = repo.createDocument(
          title: 'Wave1 Rules',
          kind: DocumentKind.outline,
        );
        final ctrl = OutlineController(
          repository: repo,
          meta: created.document,
          readOnly: false,
        );
        await ctrl.initialize();

        // Typing '---' creates a divider and focuses a new trailing paragraph.
        ctrl.updateBlockText(0, '---', cursorOffset: 3);
        expect(ctrl.blocks, hasLength(2));
        expect(ctrl.blocks[0].kind, OutlineBlockKind.divider);
        expect(ctrl.blocks[1].kind, OutlineBlockKind.paragraph);
        expect(ctrl.focusedBlockId, ctrl.blocks[1].id);

        // Undo restores focus to an existing block instead of dangling id.
        ctrl.undo();
        expect(ctrl.blocks, hasLength(1));
        expect(ctrl.focusedBlockId, ctrl.blocks[0].id);

        // insertSlashTrigger on a void block inserts a paragraph below and bumps bufferVersion.
        ctrl.convertBlockKind(0, OutlineBlockKind.divider);
        final vBefore = ctrl.bufferVersion;
        ctrl.insertSlashTrigger(0);
        expect(ctrl.blocks, hasLength(2));
        expect(ctrl.blocks[1].text, '/');
        expect(ctrl.bufferVersion, greaterThan(vBefore));
        expect(ctrl.slashTrigger, isNotNull);

        // '$$' without trailing space does NOT trigger math block immediately.
        ctrl.applyTextReplacement(1, r'$$x^2$$', 7);
        ctrl.updateBlockText(1, r'$$', cursorOffset: 2);
        expect(ctrl.blocks[1].kind, OutlineBlockKind.paragraph);
        ctrl.updateBlockText(1, r'$$ ', cursorOffset: 3);
        expect(ctrl.blocks[1].kind, OutlineBlockKind.math);

        ctrl.dispose();
      },
    );

    testWidgets(
      'sentinel controller clamps non-collapsed select-all during composing and OutlineInlineDisplay keeps maxLines on cache hit',
      (tester) async {
        final tc = OutlineTextEditingController(useLeadingSentinel: true);
        tc.value = const TextEditingValue(
          text: '${OutlineTextEditingController.leadingSentinel}nihao',
          selection: TextSelection(baseOffset: 0, extentOffset: 6),
          composing: TextRange(start: 1, end: 6),
        );
        expect(tc.selection.baseOffset, 1);
        expect(tc.selection.extentOffset, 6);
        tc.dispose();

        // Rebuild OutlineInlineDisplay twice with identical inputs to exercise cache hit.
        const widget = OutlineInlineDisplay(
          text: 'Very long attachment filename for ellipsis check',
          style: TextStyle(fontSize: 14),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: MeowoTheme.light(),
            home: const Scaffold(body: SizedBox(width: 120, child: widget)),
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: MeowoTheme.light(),
            home: const Scaffold(
              body: SizedBox(width: 120, child: KeyedSubtree(key: ValueKey('r'), child: widget)),
            ),
          ),
        );
        final rich = tester.widget<Text>(find.byType(Text).first);
        expect(rich.maxLines, 1);
        expect(rich.overflow, TextOverflow.ellipsis);
      },
    );

    test(
      'Round-2: 1-column table round-trip, CRLF cell strip, and multiline paste',
      () {
        final oneCol = OutlineBlock(
          kind: OutlineBlockKind.table,
          rows: [
            ['OnlyCol\r\nTitle'],
            ['Val\r1'],
          ],
          alignments: const [TableColumnAlign.center],
        );
        final md = serializeOutlineBlocks([oneCol]);
        final reparsed = parseOutlineMarkdown(md);
        expect(reparsed, hasLength(1));
        expect(reparsed.first.kind, OutlineBlockKind.table);
        expect(reparsed.first.rows[0], hasLength(1));
        expect(reparsed.first.rows[0][0], 'OnlyCol Title');
        expect(reparsed.first.rows[1][0], 'Val 1');

        // Void blocks expose empty plainTextForSearch.
        final div = OutlineBlock(kind: OutlineBlockKind.divider, text: 'stale');
        expect(div.plainTextForSearch, isEmpty);
      },
    );

    test(
      'Round-2: initialize+selectPage race clears loading, cascade trash/search/undo/multiline',
      () async {
        final opened = repo.createDocument(
          title: 'Round2 Outline',
          kind: DocumentKind.outline,
        );
        final ctrl = OutlineController(
          repository: repo,
          meta: opened.document,
          readOnly: false,
        );
        final parent = await ctrl.createPage(
          title: 'Parent',
          contentMarkdown: 'Parent body',
        );
        final child = await ctrl.createPage(
          parentId: parent!.id,
          title: 'Child',
          contentMarkdown: 'Child body',
        );
        // Fire initialize and immediately selectPage (simulating backlink open).
        final initF = ctrl.initialize();
        final selOk = await ctrl.selectPage(child!.id);
        await initF;
        expect(selOk, isTrue);
        expect(ctrl.loading, isFalse);
        expect(ctrl.activePage?.id, child.id);

        // Mobile sidebar search bumps treeNotifier.
        final beforeTree = ctrl.treeNotifier.value;
        await ctrl.setSidebarSearchQuery('Parent');
        expect(ctrl.treeNotifier.value, greaterThan(beforeTree));
        await ctrl.setSidebarSearchQuery('');

        // Multiline paste splits cleanly across blocks.
        ctrl.insertMultilineText(0, 'L1\r\nL2\nL3', 5);
        expect(ctrl.blocks.map((b) => b.text).toList(), ['L1', 'L2', 'L3']);

        // Undo title syncs _allPages summary title immediately.
        final beforeTitle = ctrl.title;
        ctrl.updateTitle('Renamed Child');
        expect(
          ctrl.allPages.firstWhere((p) => p.id == child.id).title,
          'Renamed Child',
        );
        ctrl.undo();
        expect(ctrl.title, beforeTitle);
        expect(
          ctrl.allPages.firstWhere((p) => p.id == child.id).title,
          beforeTitle,
        );

        // Trashing parent while child is active switches off trashed descendant.
        ctrl.updateBlockText(0, 'Edited before parent trash');
        await ctrl.trashPage(parent.id);
        expect(ctrl.activePage?.id, isNot(child.id));
        ctrl.dispose();
      },
    );

    test(
      'divider *** preserves syntax, supports editing, re-committing, and backspace delete',
      () async {
        final created = repo.createDocument(
          title: 'Divider Edit',
          kind: DocumentKind.outline,
        );
        final ctrl = OutlineController(
          repository: repo,
          meta: created.document,
          readOnly: false,
        );
        await ctrl.initialize();

        // *** input rule creates a divider and preserves '***' marker.
        ctrl.updateBlockText(0, '***', cursorOffset: 3);
        expect(ctrl.blocks, hasLength(2));
        expect(ctrl.blocks[0].kind, OutlineBlockKind.divider);
        expect(ctrl.blocks[0].dividerMarker, '***');
        expect(serializeOutlineBlocks([ctrl.blocks[0]]), '***');
        expect(
          serializeOutlineBlocks([OutlineBlock(kind: OutlineBlockKind.divider)]),
          '---',
        );

        // Round-trip parse preserves '***' and '___'.
        final reparsed = parseOutlineMarkdown('***\n\n___\n\n---');
        expect(
          reparsed.map((b) => b.dividerMarker).toList(),
          ['***', '___', '---'],
        );

        // editDividerBlock converts '***' divider back to a focused paragraph.
        ctrl.editDividerBlock(0);
        expect(ctrl.blocks[0].kind, OutlineBlockKind.paragraph);
        expect(ctrl.blocks[0].text, '***');
        expect(ctrl.focusedBlockId, ctrl.blocks[0].id);
        expect(ctrl.consumePendingFocusOffset(), 3);

        // Editing '***' into text does not re-trigger divider rule.
        ctrl.updateBlockText(0, '***bold italic***', cursorOffset: 17);
        expect(ctrl.blocks[0].kind, OutlineBlockKind.paragraph);
        expect(ctrl.blocks[0].text, '***bold italic***');

        // Reverting text to '***' while focused stays editable until blur or Enter.
        ctrl.updateBlockText(0, '***', cursorOffset: 3, applyInputRules: false);
        expect(ctrl.blocks[0].kind, OutlineBlockKind.paragraph);
        ctrl.focusBlock(null);
        ctrl.commitDividerIfSyntax(0);
        expect(ctrl.blocks[0].kind, OutlineBlockKind.divider);
        expect(ctrl.blocks[0].dividerMarker, '***');

        // Edit again and press Enter (splitBlockAtWithText) -> commits divider & focuses paragraph below.
        ctrl.editDividerBlock(0);
        ctrl.splitBlockAtWithText(0, '***', 3);
        expect(ctrl.blocks[0].kind, OutlineBlockKind.divider);
        expect(ctrl.blocks[0].dividerMarker, '***');
        expect(ctrl.focusedBlockId, ctrl.blocks[1].id);

        // Backspace from empty paragraph below deletes the divider and keeps paragraph focused.
        ctrl.mergeWithPreviousBlock(1);
        expect(ctrl.blocks, hasLength(2));
        expect(ctrl.blocks[0].kind, OutlineBlockKind.paragraph);
        expect(ctrl.focusedBlockId, ctrl.blocks[0].id);

        // Backspace from non-empty paragraph below also deletes the divider without losing text.
        ctrl.updateBlockText(0, '---', cursorOffset: 3);
        ctrl.updateBlockText(1, 'Keep me', cursorOffset: 7);
        ctrl.mergeWithPreviousBlock(1);
        expect(ctrl.blocks, hasLength(1));
        expect(ctrl.blocks[0].text, 'Keep me');
        expect(ctrl.focusedBlockId, ctrl.blocks[0].id);

        ctrl.dispose();
      },
    );

    testWidgets(
      'tapping *** divider in OutlineBlockRow switches to editable TextField',
      (tester) async {
        final created = repo.createDocument(
          title: 'Divider Tap',
          kind: DocumentKind.outline,
        );
        final ctrl = OutlineController(
          repository: repo,
          meta: created.document,
          readOnly: false,
        );
        await tester.runAsync(() async {
          await ctrl.initialize();
          ctrl.updateBlockText(0, '***', cursorOffset: 3);
        });
        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: MeowoTheme.light(),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: ListenableBuilder(
                  listenable: ctrl,
                  builder: (context, _) => OutlineBlockRow(
                    index: 0,
                    block: ctrl.blocks[0],
                    orderedNumber: 0,
                    controller: ctrl,
                    isFocused: ctrl.focusedBlockId == ctrl.blocks[0].id,
                    isActiveFind: false,
                    onWikiLinkTap: (_) {},
                    onLinkTap: (_) {},
                    onOpenPage: (_) {},
                    onOpenAttachment: (_, _, _) {},
                    onCopyFeedback: () {},
                    onActiveControllerChanged: (_, {previous}) {},
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(Divider), findsOneWidget);
          expect(find.byType(TextField), findsNothing);

          await tester.tap(find.byType(Divider));
          await tester.pumpAndSettle();

          expect(ctrl.blocks[0].kind, OutlineBlockKind.paragraph);
          expect(ctrl.blocks[0].text, '***');
          final field = tester.widget<TextField>(find.byType(TextField));
          expect(field.controller?.text.replaceAll('\u200B', ''), '***');
        } finally {
          ctrl.dispose();
        }
      },
    );

    testWidgets(
      'live inline preview: unfocused renders 2D MathBoxWidget, focused shows live math preview pill & diagnostics',
      (tester) async {
        final opened = repo.createDocument(
          title: 'Live Math Preview',
          kind: DocumentKind.outline,
        );
        final ctrl = OutlineController(
          repository: repo,
          meta: opened.document,
          readOnly: false,
        );
        await tester.runAsync(() async {
          await ctrl.initialize();
          ctrl.updateBlockText(
            0,
            r'Euler: $e^{i\pi}+1=0$ done',
            applyInputRules: false,
          );
          ctrl.focusBlock(null);
        });
        try {
          await tester.pumpWidget(
            MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: MeowoTheme.light(),
              home: Scaffold(
                body: ListenableBuilder(
                  listenable: ctrl,
                  builder: (context, _) => OutlineBlockRow(
                    index: 0,
                    block: ctrl.blocks[0],
                    orderedNumber: 0,
                    controller: ctrl,
                    isFocused: ctrl.focusedBlockId == ctrl.blocks[0].id,
                    isActiveFind: false,
                    onWikiLinkTap: (_) {},
                    onLinkTap: (_) {},
                    onOpenPage: (_) {},
                    onOpenAttachment: (_, _, _) {},
                    onCopyFeedback: () {},
                    onActiveControllerChanged: (_, {previous}) {},
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Unfocused WYSIWYG mode renders inline MathBoxWidget directly.
          expect(find.byType(MathBoxWidget), findsOneWidget);

          // Focus block & place cursor inside `$...$` -> live preview pill appears.
          ctrl.focusBlock(ctrl.blocks[0].id, offset: 12);
          await tester.pump();
          await tester.pump();
          expect(find.byType(TextField), findsOneWidget);
          expect(find.byType(MathBoxWidget), findsOneWidget);

          // Invalid LaTeX inside `$...$` shows gentle diagnostic without crashing.
          ctrl.updateBlockText(
            0,
            r'Bad: $\frac{1{2}$ end',
            cursorOffset: 12,
            applyInputRules: false,
          );
          final tf = tester.widget<TextField>(find.byType(TextField));
          (tf.controller! as OutlineTextEditingController).setLogicalText(
            r'Bad: $\frac{1{2}$ end',
            collapsedOffset: 12,
          );
          await tester.pump();
          await tester.pump();
          expect(find.byType(MathBoxWidget), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          ctrl.dispose();
        }
      },
    );

    test(
      'offset-preserving nested inline spans, smart Markdown paste, and extended input rules',
      () async {
        // 1. UTF-16 offset preservation across nested bold/italic/code/math/CJK
        final tc = OutlineTextEditingController(useLeadingSentinel: true);
        const sample = r'你好 ***粗斜体*** **加粗 *斜体* `code`** $x^2$ __下划线__';
        tc.setLogicalValue(
          const TextEditingValue(
            text: sample,
            selection: TextSelection.collapsed(offset: 6),
            composing: TextRange(start: 0, end: 2),
          ),
        );
        expect(tc.logicalText, sample);
        expect(activeInlineMathAtCursor(sample, sample.indexOf('x^2')), 'x^2');
        expect(activeInlineMathAtCursor(r'Price $10 or $20', 8), isNull);
        tc.dispose();

        // 2. Smart Markdown paste + single-step undo + extended input rules
        final opened = repo.createDocument(
          title: 'Smart Paste & Rules',
          kind: DocumentKind.outline,
        );
        final ctrl = OutlineController(
          repository: repo,
          meta: opened.document,
          readOnly: false,
        );
        try {
          await ctrl.initialize();
          ctrl.insertMultilineText(0, '# Title\n\n- Item A\n- Item B\n\n```dart\nfinal x = 1;\n```', 0);
          expect(ctrl.blocks.length, 4);
          expect(ctrl.blocks[0].kind, OutlineBlockKind.heading1);
          expect(ctrl.blocks[1].kind, OutlineBlockKind.bulletList);
          expect(ctrl.blocks[3].kind, OutlineBlockKind.code);
          expect(ctrl.blocks[3].language, 'dart');

          // Single undo reverts entire pasted Markdown.
          ctrl.undo();
          expect(ctrl.blocks.length, 1);

          // Extended input rules: H5, H6, alpha list, fenced lang, nested quote.
          ctrl.updateBlockText(0, '##### ');
          expect(ctrl.blocks[0].kind, OutlineBlockKind.heading5);
          ctrl.convertBlockKind(0, OutlineBlockKind.paragraph);
          ctrl.updateBlockText(0, '###### ');
          expect(ctrl.blocks[0].kind, OutlineBlockKind.heading6);
          ctrl.convertBlockKind(0, OutlineBlockKind.paragraph);
          ctrl.updateBlockText(0, '```python ');
          expect(ctrl.blocks[0].kind, OutlineBlockKind.code);
          expect(ctrl.blocks[0].language, 'python');
          ctrl.convertBlockKind(0, OutlineBlockKind.paragraph);
          ctrl.updateBlockText(0, 'a. ');
          expect(ctrl.blocks[0].kind, OutlineBlockKind.orderedList);
          expect(ctrl.blocks[0].listMarker, 'a');
          ctrl.convertBlockKind(0, OutlineBlockKind.paragraph);
          ctrl.updateBlockText(0, '>> ');
          expect(ctrl.blocks[0].kind, OutlineBlockKind.blockquote);
          expect(ctrl.blocks[0].quoteDepth, 2);
        } finally {
          ctrl.dispose();
        }
      },
    );

    testWidgets(
      'OUTLINE_EDIT-06: *** and [TOC] never trap focus or lose cursor after deleting trailing blank line',
      (tester) async {
        final opened = repo.createDocument(
          title: 'Void Focus Recovery',
          kind: DocumentKind.outline,
        );
        final ctrl = OutlineController(
          repository: repo,
          meta: opened.document,
          readOnly: false,
        );
        try {
          await tester.runAsync(() => ctrl.initialize());
          ctrl.updateBlockText(0, 'Top line', applyInputRules: false);
          ctrl.insertBlockAfter(0, text: '');

          await tester.pumpWidget(
            MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: MeowoTheme.light(),
              home: Scaffold(
                body: ListenableBuilder(
                  listenable: ctrl,
                  builder: (context, _) => ListView(
                    children: [
                      for (var i = 0; i < ctrl.blocks.length; i++)
                        OutlineBlockRow(
                          key: ValueKey('row-${ctrl.blocks[i].id}'),
                          index: i,
                          block: ctrl.blocks[i],
                          orderedNumber: 1,
                          controller: ctrl,
                          isFocused: ctrl.focusedBlockId == ctrl.blocks[i].id,
                          isActiveFind: false,
                          onWikiLinkTap: (_) {},
                          onLinkTap: (_) {},
                          onOpenPage: (_) {},
                          onOpenAttachment: (_, _, _) {},
                          onCopyFeedback: () {},
                          onActiveControllerChanged: (_, {previous}) {},
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pump();

          // Convert block 1 into [TOC]: creates & focuses trailing paragraph (block 2).
          ctrl.updateBlockText(1, '[TOC]', cursorOffset: 5);
          await tester.pump();
          await tester.pump();
          expect(ctrl.blocks, hasLength(3));
          expect(ctrl.blocks[1].kind, OutlineBlockKind.toc);
          expect(ctrl.focusedBlockId, ctrl.blocks[2].id);

          // Tapping block 0 ("Top line") switches focus cleanly to block 0!
          await tester.tap(find.text('Top line'));
          await tester.pump();
          await tester.pump();
          expect(ctrl.focusedBlockId, ctrl.blocks[0].id);
          expect(find.byType(TextField), findsOneWidget);

          // Now backspace on empty block 2 right below [TOC] -> removes [TOC] and keeps cursor alive!
          ctrl.mergeWithPreviousBlock(2);
          await tester.pump();
          await tester.pump();
          expect(ctrl.blocks.any((b) => b.kind == OutlineBlockKind.toc), isFalse);
          expect(ctrl.blocks.any((b) => b.isTextual), isTrue);
          expect(ctrl.focusedBlockId, isNotNull);

          // Deleting the only textual block when a divider remains still preserves an editable paragraph!
          ctrl.updateBlockText(0, '***', cursorOffset: 3);
          ctrl.deleteBlock(1);
          expect(ctrl.blocks.any((b) => b.isTextual), isTrue);
          expect(ctrl.focusedBlockId, isNotNull);
        } finally {
          ctrl.dispose();
        }
      },
    );

    test(
      'OUTLINE_TREE-05: countOutlineWords ignores Markdown markup, URLs, HTML tags, and non-prose blocks',
      () {
        final blocks = [
          OutlineBlock(
            kind: OutlineBlockKind.paragraph,
            text: '__中文__ _斜体_ \'测试\' [OpenAI](https://openai.com/blog/news)',
          ),
          OutlineBlock(
            kind: OutlineBlockKind.paragraph,
            text: '[[target-id|别名]] snake_case don\'t',
          ),
          OutlineBlock(
            kind: OutlineBlockKind.table,
            rows: [
              ['甲<br>乙', 'foo'],
            ],
            alignments: [TableColumnAlign.left, TableColumnAlign.left],
          ),
          OutlineBlock(
            kind: OutlineBlockKind.attachment,
            metaName: 'report_final_2026.pdf',
            url: 'meowo-blob://abc',
          ),
          OutlineBlock(
            kind: OutlineBlockKind.embed,
            metaName: 'Embedded Page Title',
            url: 'page-123',
          ),
          OutlineBlock(kind: OutlineBlockKind.divider),
          OutlineBlock(kind: OutlineBlockKind.toc),
        ];
        // Block 0: 中 文 斜 体 测 试 (6) + OpenAI (1) = 7
        // Block 1: 别 名 (2) + snake_case (1) + don't (1) = 4
        // Block 2: 甲 乙 (2) + foo (1) = 3 (HTML <br> excluded)
        // Attachment, embed, divider, toc = 0
        expect(countOutlineWords(blocks), 14);
        expect(countOutlineWords([OutlineBlock(kind: OutlineBlockKind.paragraph)]), 0);
      },
    );

    testWidgets(
      'OUTLINE_EDIT-02: list input rules (- , 3. , a. , [] ) preserve EditableTextState without dismissing keyboard',
      (tester) async {
        final opened = repo.createDocument(
          title: 'List Input Rule Focus',
          kind: DocumentKind.outline,
        );
        final ctrl = OutlineController(
          repository: repo,
          meta: opened.document,
          readOnly: false,
        );
        try {
          await tester.runAsync(() => ctrl.initialize());
          ctrl.focusBlock(ctrl.blocks.first.id, offset: 0);

          await tester.pumpWidget(
            MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: MeowoTheme.light(),
              home: Scaffold(
                body: ListenableBuilder(
                  listenable: ctrl,
                  builder: (context, _) => ListView(
                    children: [
                      for (var i = 0; i < ctrl.blocks.length; i++)
                        OutlineBlockRow(
                          key: ValueKey('row-${ctrl.blocks[i].id}'),
                          index: i,
                          block: ctrl.blocks[i],
                          orderedNumber: ctrl.orderedListNumbers[i],
                          controller: ctrl,
                          isFocused: ctrl.focusedBlockId == ctrl.blocks[i].id,
                          isActiveFind: false,
                          onWikiLinkTap: (_) {},
                          onLinkTap: (_) {},
                          onOpenPage: (_) {},
                          onOpenAttachment: (_, _, _) {},
                          onCopyFeedback: () {},
                          onActiveControllerChanged: (_, {previous}) {},
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump();

          final samples = [
            ('- ', OutlineBlockKind.bulletList),
            ('3. ', OutlineBlockKind.orderedList),
            ('a. ', OutlineBlockKind.orderedList),
            ('[] ', OutlineBlockKind.todoList),
          ];
          for (final (trigger, expectedKind) in samples) {
            ctrl.convertBlockKind(0, OutlineBlockKind.paragraph);
            ctrl.updateBlockText(0, '', applyInputRules: false);
            ctrl.focusBlock(ctrl.blocks[0].id, offset: 0);
            await tester.pump();
            await tester.pump();

            final editableBefore = tester.state<EditableTextState>(
              find.byType(EditableText),
            );
            ctrl.updateBlockText(0, trigger, cursorOffset: trigger.length);
            await tester.pump();
            await tester.pump();

            expect(ctrl.blocks[0].kind, expectedKind);
            final editableAfter = tester.state<EditableTextState>(
              find.byType(EditableText),
            );
            expect(
              identical(editableBefore, editableAfter),
              isTrue,
              reason: 'Input rule "$trigger" must reparent EditableText without unmounting it',
            );
          }
        } finally {
          ctrl.dispose();
        }
      },
    );

    testWidgets(
      'OUTLINE_TREE-02: dragging a nested subpage onto root drop header promotes it to top-level root',
      (tester) async {
        final opened = repo.createDocument(
          title: 'Root Drag Wiki',
          kind: DocumentKind.outline,
        );
        final ctrl = OutlineController(
          repository: repo,
          meta: opened.document,
          readOnly: false,
        );
        try {
          await tester.runAsync(() => ctrl.initialize());
          final rootId = ctrl.activePage!.id;
          final child = await tester.runAsync(
            () => ctrl.createPage(parentId: rootId, title: 'Child Note'),
          );
          expect(child!.parentId, rootId);

          await tester.pumpWidget(
            MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: MeowoTheme.light(),
              home: Scaffold(
                body: SizedBox(
                  width: 300,
                  height: 600,
                  child: ListenableBuilder(
                    listenable: ctrl.treeNotifier,
                    builder: (context, _) => OutlineSidebar(
                      controller: ctrl,
                      onSelectPage: (_) {},
                      onCreatePage: ({parentId}) {},
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final headerTarget = find.byKey(
            const ValueKey('outline-root-drop-header'),
          );
          expect(headerTarget, findsOneWidget);
          final childFinder = find.text('Child Note');
          expect(childFinder, findsOneWidget);

          final dragGesture = await tester.startGesture(
            tester.getCenter(childFinder),
          );
          await tester.pump(const Duration(milliseconds: 600));
          await dragGesture.moveTo(tester.getCenter(headerTarget));
          await tester.pump();
          await dragGesture.up();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pumpAndSettle();

          final moved = ctrl.allPages.firstWhere((p) => p.id == child.id);
          expect(moved.parentId, isNull);
        } finally {
          ctrl.dispose();
        }
      },
    );

    testWidgets(
      'OUTLINE_EDIT-07: image block vertical edge handles drag-resize width and persist =Wx in Markdown',
      (tester) async {
        final opened = repo.createDocument(
          title: 'Image Resize Wiki',
          kind: DocumentKind.outline,
        );
        final ctrl = OutlineController(
          repository: repo,
          meta: opened.document,
          readOnly: false,
        );
        try {
          await tester.runAsync(() => ctrl.initialize());
          ctrl.insertBlockAfter(
            0,
            kind: OutlineBlockKind.image,
            text: 'Diagram',
          );
          final imgId = ctrl.blocks[1].id;
          ctrl.setImageStyle(1, imagePxWidth: 320);

          await tester.pumpWidget(
            MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: MeowoTheme.light(),
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 600,
                    child: ListenableBuilder(
                      listenable: ctrl,
                      builder: (context, _) => OutlineBlockRow(
                        key: ValueKey('row-$imgId'),
                        index: 1,
                        block: ctrl.blocks[1],
                        orderedNumber: 1,
                        controller: ctrl,
                        isFocused: false,
                        isActiveFind: false,
                        onWikiLinkTap: (_) {},
                        onLinkTap: (_) {},
                        onOpenPage: (_) {},
                        onOpenAttachment: (_, _, _) {},
                        onCopyFeedback: () {},
                        onActiveControllerChanged: (_, {previous}) {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();

          final leftHandle = find.byKey(
            ValueKey('outline-image-resize-left-$imgId'),
          );
          final rightHandle = find.byKey(
            ValueKey('outline-image-resize-right-$imgId'),
          );
          expect(leftHandle, findsOneWidget);
          expect(rightHandle, findsOneWidget);

          // Drag right handle +40px (center align multiplies by 2 -> ~400px).
          await tester.drag(rightHandle, const Offset(40, 0));
          await tester.pump();
          expect(ctrl.blocks[1].imagePxWidth, greaterThan(340));
          final md = serializeOutlineBlocks([ctrl.blocks[1]]);
          expect(md, contains('=${ctrl.blocks[1].imagePxWidth}x'));

          // Undo restores prior width in a single step.
          ctrl.undo();
          expect(ctrl.blocks[1].imagePxWidth, 320);
        } finally {
          ctrl.dispose();
        }
      },
    );

    test(
      'Sign-off regression: sole textual block preserved on mergeWithPreviousBlock(0), image =Wx preserves align, LaTeX & adjacent links word count',
      () async {
        final created = repo.createDocument(
          title: 'SignOff Outline',
          kind: DocumentKind.outline,
        );
        final ctrl = OutlineController(
          repository: repo,
          meta: created.document,
          readOnly: false,
        );
        await ctrl.initialize();
        try {
          // Create [paragraph(""), toc] and backspace at block 0 -> must keep sole textual block.
          ctrl.insertBlockAfter(0, kind: OutlineBlockKind.toc);
          ctrl.updateBlockText(0, '', cursorOffset: 0);
          ctrl.mergeWithPreviousBlock(0);
          expect(ctrl.blocks.any((b) => b.isTextual), isTrue);

          // focusFirstBlock on leading non-textual block focuses a textual block.
          ctrl.deleteBlock(0);
          expect(ctrl.blocks.any((b) => b.isTextual), isTrue);
          ctrl.focusFirstBlock();
          final focused = ctrl.blocks.firstWhere(
            (b) => b.id == ctrl.focusedBlockId,
          );
          expect(focused.isTextual, isTrue);

          // Image =Wx preserves non-center imageAlign round-trip.
          final img = OutlineBlock(
            kind: OutlineBlockKind.image,
            text: 'cap',
            url: 'meowo-blob://abc',
            imagePxWidth: 420,
            imageAlign: 'left',
          );
          final md = serializeOutlineBlocks([img]);
          expect(md, '![cap](meowo-blob://abc =420x "align=left")');
          final parsed = parseOutlineMarkdown(md);
          expect(parsed.single.imagePxWidth, 420);
          expect(parsed.single.imageAlign, 'left');

          // Word count strips LaTeX commands and separates adjacent inline links.
          expect(
            countOutlineWords(
              parseOutlineMarkdown(r'hello[world](https://x.com) $\frac{a}{b}$'),
            ),
            4,
          );
          expect(
            countOutlineWords(
              parseOutlineMarkdown(
                '\$\$\n\\begin{pmatrix} a & b \\\\ c & d \\end{pmatrix}\n\$\$',
              ),
            ),
            4,
          );

          // Decimal numbers, inline highlights/bold, bare URLs, autolinks, and
          // character counts stay accurate (regression from tablet screenshot).
          final stats = countOutlineStats(
            parseOutlineMarkdown(
              'ghurxr7xt8zt8zt8x58\n\n'
              't8xr7xt8x\n\n'
              '58d8\n\n'
              't7x58\n\n'
              '7r58dd d5d5f\n\n'
              '==mark==\n\n'
              '9.99',
            ),
          );
          expect(stats.words, 8);
          expect(stats.chars, 56);

          final richStats = countOutlineStats(
            parseOutlineMarkdown(
              'foo**bar** 1,000.50 v1.0.27 https://github.com/outline/outline '
              '<https://example.com/a/b> ２０２６年 \\\$100 和 \\\$200 \$\\alpha + \\beta\$',
            ),
          );
          // foo**bar**(1) + 1,000.50(1) + v1.0.27(1) + url1(1) + url2(1)
          // + ２０２６(1) + 年(1) + 100(1) + 和(1) + 200(1) + math(1) = 11
          expect(richStats.words, 11);
        } finally {
          ctrl.dispose();
        }
      },
    );
  });
}
