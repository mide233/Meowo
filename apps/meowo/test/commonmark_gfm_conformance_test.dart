import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/features/outline/outline_markdown_codec.dart';
import 'package:meowo/features/outline/outline_markdown_engine.dart';

String _norm(String html) => html.trim().replaceAll('\r\n', '\n');

void main() {
  group('CommonMark 0.31.2 Spec Conformance (all 652 official examples)', () {
    final raw = File('test/fixtures/commonmark_0.31.2_spec.json')
        .readAsStringSync();
    final examples = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();

    test('contains all 652 official CommonMark 0.31.2 examples', () {
      expect(examples.length, 652);
    });

    test('passes 652/652 CommonMark 0.31.2 HTML output checks', () {
      final failures = <String>[];
      for (final ex in examples) {
        final num = ex['example'];
        final sec = ex['section'];
        final input = ex['markdown'] as String;
        final expected = _norm(ex['html'] as String);
        final actual = _norm(
          OutlineMarkdownEngine.renderHtml(
            input,
            mode: OutlineMarkdownMode.commonMark,
          ),
        );
        if (actual != expected) {
          failures.add(
            'Ex $num ($sec)\n  MD:  ${jsonEncode(input)}\n  EXP: ${jsonEncode(expected)}\n  ACT: ${jsonEncode(actual)}',
          );
        }
      }
      expect(
        failures,
        isEmpty,
        reason:
            '${failures.length} CommonMark 0.31.2 failures:\n${failures.take(15).join('\n')}',
      );
    });

    test('Outline block codec parses & serializes all 652 examples safely', () {
      for (final ex in examples) {
        final input = ex['markdown'] as String;
        final blocks = parseOutlineMarkdown(input);
        expect(blocks, isNotEmpty, reason: 'Empty blocks for Ex ${ex['example']}');
        final serialized = serializeOutlineBlocks(blocks);
        expect(serialized, isA<String>());
        // Re-parsing serialized output must never throw.
        expect(parseOutlineMarkdown(serialized), isNotEmpty);
      }
    });
  });

  group('GFM 0.29 Extension Spec Conformance (all 30 cmark-gfm examples)', () {
    final raw = File('test/fixtures/gfm_extensions.json').readAsStringSync();
    final examples = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();

    test('contains all 30 official cmark-gfm extension examples', () {
      expect(examples.length, 30);
    });

    test('passes 30/30 GFM extension checks (Ex 20 is non-crash <IGNORE>)', () {
      final failures = <String>[];
      for (final ex in examples) {
        final num = ex['example'];
        final input = ex['markdown'] as String;
        final expected = _norm(ex['html'] as String);
        final actual = _norm(
          OutlineMarkdownEngine.renderHtml(
            input,
            mode: OutlineMarkdownMode.gfm,
          ),
        );
        if (expected == '<IGNORE>') {
          // Fuzz/crash guard case in upstream cmark-gfm extensions.txt.
          expect(actual, isNotEmpty);
          continue;
        }
        if (actual != expected) {
          failures.add(
            'GFM Ex $num\n  MD:  ${jsonEncode(input)}\n  EXP: ${jsonEncode(expected)}\n  ACT: ${jsonEncode(actual)}',
          );
        }
      }
      expect(
        failures,
        isEmpty,
        reason:
            '${failures.length} GFM extension failures:\n${failures.take(10).join('\n')}',
      );
    });

    test('Outline block codec parses & serializes all 30 GFM examples safely', () {
      for (final ex in examples) {
        final input = ex['markdown'] as String;
        final blocks = parseOutlineMarkdown(input);
        expect(blocks, isNotEmpty);
        expect(parseOutlineMarkdown(serializeOutlineBlocks(blocks)), isNotEmpty);
      }
    });
  });
}
