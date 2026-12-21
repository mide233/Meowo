import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/library/workspace_health_dialog.dart';
import 'package:meowo/features/memo/memo_detail_screen.dart';
import 'package:meowo/l10n/generated/app_localizations.dart';

import 'test_helpers.dart';

Widget _wrapApp(Widget child) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  group('Sprint 13 Vault Backup/Restore & Memo STEM Formula Composer', () {
    testWidgets(
      'WorkspaceController roundtrips full .meowo-vault backup and atomic restore',
      (tester) async {
        final harness = await tester.runAsync(createHarness);
        final outDir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('meowo-vault-ui-test-'),
        );
        addTearDown(() async {
          await tester.runAsync(harness!.dispose);
          await tester.runAsync(() async {
            if (outDir != null && outDir.existsSync()) {
              outDir.deleteSync(recursive: true);
            }
          });
        });

        await tester.runAsync(() async {
          await harness!.workspace.createDocument(
            title: 'Backup Note',
            kind: DocumentKind.paged,
          );
          final createdId = harness.workspace.activeTab!.documentId;
          harness.workspace.repository.createMemo(
            basicMarkdown: 'Formula memo #stem',
          );
          await harness.workspace.showLibrary();

          final backupPath = '${outDir!.path}/snapshot.meowo-vault';
          final exported = await harness.workspace.repository
              .exportWorkspaceBackupAsync(backupPath);
          expect(exported.documentCount, greaterThanOrEqualTo(2));
          expect(exported.size, greaterThan(1024));

          final inspected = await harness.workspace.repository
              .inspectWorkspaceBackupAsync(backupPath);
          expect(inspected.valid, isTrue);
          expect(inspected.documentCount, exported.documentCount);

          // Mutate workspace after backup.
          await harness.workspace.purgeDocument(createdId);
          await harness.workspace.createDocument(
            title: 'Temporary Replacement',
            kind: DocumentKind.paged,
          );
          await harness.workspace.showLibrary();
          expect(
            harness.workspace.documents.map((d) => d.title).toList(),
            ['Temporary Replacement'],
          );

          // Restore and verify original state returns cleanly.
          final restored = await harness.workspace.restoreFromBackup(backupPath);
          expect(restored.restored, isTrue);
          expect(
            harness.workspace.documents.map((d) => d.title).toList(),
            ['Backup Note'],
          );
          harness.workspace.memoController.refresh();
          expect(harness.workspace.memoController.memos.length, 1);
        });
      },
    );

    testWidgets(
      'WorkspaceHealthDialog surfaces Export and Restore backup actions',
      (tester) async {
        final harness = await tester.runAsync(createHarness);
        addTearDown(() async {
          await tester.runAsync(harness!.dispose);
        });
        await tester.runAsync(() => harness!.workspace.showLibrary());

        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (context) => ElevatedButton(
                onPressed: () =>
                    showWorkspaceHealthDialog(context, harness!.workspace),
                child: const Text('OpenHealth'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('OpenHealth'));
        for (var i = 0; i < 25; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump();
          if (find.byKey(const ValueKey('vault-backup-export-btn'))
              .evaluate()
              .isNotEmpty) {
            break;
          }
        }
        expect(
          find.byKey(const ValueKey('vault-backup-export-btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('vault-backup-restore-btn')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'MemoDetailScreen shows live word stats and inserts LaTeX via MathComposerBar',
      (tester) async {
        final harness = await tester.runAsync(createHarness);
        addTearDown(() async {
          await tester.runAsync(harness!.dispose);
        });
        final memo = (await tester.runAsync(
          () async => harness!.workspace.repository.createMemo(
            basicMarkdown: 'Quantum notes',
          ),
        ))!;

        await tester.pumpWidget(
          _wrapApp(
            MemoDetailScreen(workspace: harness!.workspace, memoId: memo.id),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('memo-stats-footer')), findsOneWidget);

        // Scroll bottom format bar to reveal the ∑ Formulas chip and tap it.
        final toggle = find.byKey(const ValueKey('memo-math-composer-toggle'));
        await tester.dragUntilVisible(
          toggle,
          find.byKey(const ValueKey('memo-format-toolbar-scroll')),
          const Offset(-120, 0),
        );
        await tester.tap(toggle);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('math-snippet-frac')));
        await tester.pumpAndSettle();

        final bodyField = tester.widget<TextField>(
          find.byKey(const ValueKey('memo-detail-body-input')),
        );
        expect(bodyField.controller!.text, contains(r'\frac{}{}'));
      },
    );
  });
}
