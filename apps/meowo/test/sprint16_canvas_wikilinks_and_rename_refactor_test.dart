import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/markdown_text.dart';

import 'test_helpers.dart';

void main() {
  group('Sprint 16 Canvas [[Wiki-Link]] Pills & Rename-Safe Refactoring', () {
    test('parseMarkdownDocument styles [[Target]] and [[Target|Alias]] outside code', () {
      final doc = parseMarkdownDocument(
        'Link [[Linear Algebra]] and [[Eigenvalues|eigen]] and `[[RawCode]]`',
      );
      expect(doc.blocks.length, 1);
      final para = doc.blocks.single as MarkdownParagraphBlock;
      final links = para.inlines.where((i) => i.isWikiLink).toList();
      expect(links.length, 2);
      expect(links[0].text, '→ Linear Algebra');
      expect(links[0].wikiLinkTarget, 'Linear Algebra');
      expect(links[1].text, '→ eigen');
      expect(links[1].wikiLinkTarget, 'Eigenvalues');
      expect(
        para.inlines.any((i) => i.code && i.text == '[[RawCode]]'),
        isTrue,
      );
    });

    test('hitTestMarkdownWikiLink detects exact canvas link hit and ignores misses', () {
      const rect = Rect.fromLTWH(20, 20, 320, 120);
      const md = '[[Linear Algebra]]';
      final hit = hitTestMarkdownWikiLink(
        rect: rect,
        markdown: md,
        fontSize: 16,
        lineHeight: 1.4,
        align: TextAlignment.left,
        point: const Offset(48, 30),
      );
      expect(hit, 'Linear Algebra');

      final miss = hitTestMarkdownWikiLink(
        rect: rect,
        markdown: md,
        fontSize: 16,
        lineHeight: 1.4,
        align: TextAlignment.left,
        point: const Offset(310, 115),
      );
      expect(miss, isNull);
    });

    test('parseMarkdownDocument preserves math spans containing [[...]] and wiki-links in tables', () {
      final doc = parseMarkdownDocument(
        'Math \$f([[NotALink]])\$ and [[Real Link]]\n\n| Col |\n| --- |\n| [[Table Target]] |',
      );
      final para = doc.blocks.first as MarkdownParagraphBlock;
      expect(para.inlines.where((i) => i.isWikiLink).map((i) => i.wikiLinkTarget), [
        'Real Link',
      ]);
      expect(para.inlines.any((i) => i.math && i.text.contains('NotALink')), isTrue);

      const tableRect = Rect.fromLTWH(20, 20, 320, 140);
      final tableHit = hitTestMarkdownWikiLink(
        rect: tableRect,
        markdown: '| Col |\n| --- |\n| [[Table Target]] |',
        fontSize: 16,
        lineHeight: 1.4,
        align: TextAlignment.left,
        point: const Offset(60, 62),
      );
      expect(tableHit, 'Table Target');
    });

    testWidgets(
      'EditorController.hitTestWikiLinkAt detects rotated text boxes (degrees) & clears undo after rename reload',
      (tester) async {
        final harness = await tester.runAsync(createHarness);
        addTearDown(() async {
          await tester.runAsync(harness!.dispose);
        });
        await tester.runAsync(() async {
          await harness!.workspace.createDocument(
            title: 'Old Note',
            kind: DocumentKind.paged,
          );
          final oldId = harness.workspace.activeTab!.documentId;

          await harness.workspace.createDocument(
            title: 'Index Note',
            kind: DocumentKind.paged,
          );
          final ctrl = harness.workspace.activeTab!;
          ctrl.addTextBox(
            '[[Old Note]]',
            center: const Offset(150, 72),
            infinite: false,
          );
          final plainEl = ctrl.page!.layers.first.elements
              .whereType<TextElement>()
              .first;
          // Add a 90-degree rotated text box containing a wiki-link.
          ctrl.addTextBox(
            '[[Old Note]]',
            center: const Offset(260, 260),
            infinite: false,
          );
          ctrl.beginSelectionTransform();
          ctrl.updateSelectionRotation(math.pi / 2);
          ctrl.endSelectionTransform();
          expect(
            ctrl.hitTestWikiLinkAt(Offset(plainEl.x + 28, plainEl.y + 12)),
            'Old Note',
          );
          // Rotated text box stores rotation in degrees (90.0) and still hits!
          final rotatedEl = ctrl.page!.layers.first.elements
              .whereType<TextElement>()
              .last;
          expect(rotatedEl.rotation, closeTo(90.0, 0.1));
          final c = rotatedEl.bounds.center;
          final localDx = (rotatedEl.x + 36) - c.dx;
          final localDy = (rotatedEl.y + 10) - c.dy;
          // World point for +90 deg clockwise: (c.x - localDy, c.y + localDx).
          final rotatedHitPoint = Offset(c.dx - localDy, c.dy + localDx);
          expect(ctrl.hitTestWikiLinkAt(rotatedHitPoint), 'Old Note');
          expect(ctrl.canUndo, isTrue);

          // Keep Index Note OPEN while renaming Old Note via WorkspaceController!
          await harness.workspace.renameDocument(oldId, 'Renamed Note');
          final plainAfter = ctrl.page!.layers.first.elements
              .whereType<TextElement>()
              .first;
          expect(plainAfter.markdown, '[[Renamed Note]]');
          expect(
            ctrl.hitTestWikiLinkAt(Offset(plainAfter.x + 28, plainAfter.y + 12)),
            'Renamed Note',
          );
          // Undo stack was cleared on out-of-band disk reload so Undo cannot revert to [[Old Note]]!
          expect(ctrl.canUndo, isFalse);
        });
      },
    );
  });
}
