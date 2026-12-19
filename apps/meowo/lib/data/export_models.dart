import 'dart:math' as math;

import '../core/models.dart';

class PdfExportFallback {
  const PdfExportFallback({required this.pageNumber, required this.reason, required this.detail});
  final int pageNumber;
  final String reason;
  final String detail;

  factory PdfExportFallback.fromJson(Map<String, dynamic> json) => PdfExportFallback(
    pageNumber: readInt(json['pageNumber']),
    reason: readString(json['reason'], 'unknown'),
    detail: readString(json['detail']),
  );
}

class PdfExportResult {
  const PdfExportResult({
    required this.ok,
    required this.cancelled,
    required this.exportedPages,
    required this.vectorPages,
    required this.fallbackPages,
    required this.warnings,
    required this.outputBytes,
  });

  final bool ok;
  final bool cancelled;
  final List<int> exportedPages;
  final List<int> vectorPages;
  final List<PdfExportFallback> fallbackPages;
  final List<String> warnings;
  final int outputBytes;

  factory PdfExportResult.fromJson(Map<String, dynamic> json) => PdfExportResult(
    ok: readBool(json['ok'], true),
    cancelled: readBool(json['cancelled']),
    exportedPages: [for (final v in asList(json['exportedPages'])) readInt(v)],
    vectorPages: [for (final v in asList(json['vectorPages'])) readInt(v)],
    fallbackPages: [
      for (final raw in asList(json['fallbackPages']))
        if (raw is Map) PdfExportFallback.fromJson(asMap(raw)),
    ],
    warnings: [for (final raw in asList(json['warnings'])) readString(raw)],
    outputBytes: readInt(json['outputBytes']),
  );
}

class PdfExportProgress {
  const PdfExportProgress({
    required this.phase,
    required this.completed,
    required this.total,
    this.pageNumber = 0,
  });

  final String phase;
  final int completed;
  final int total;
  final int pageNumber;

  double? get fraction => total > 0 ? (completed / total).clamp(0.0, 1.0) : null;

  factory PdfExportProgress.fromJson(Map<String, dynamic> json) => PdfExportProgress(
    phase: readString(json['phase'], 'exporting'),
    completed: readInt(json['completed']),
    total: readInt(json['total']),
    pageNumber: readInt(json['pageNumber']),
  );
}

class PdfExportEstimate {
  const PdfExportEstimate({required this.estimatedBytes, required this.estimatedSeconds});
  final int estimatedBytes;
  final double estimatedSeconds;
  bool get warns => estimatedBytes > 200 * 1024 * 1024 || estimatedSeconds > 120;
}

PdfExportEstimate estimatePdfExport({
  required DocumentMeta document,
  required List<PageSummary> pages,
  required List<int> pageIndexes,
  int sourceBytes = 0,
}) {
  var sourcePages = 0;
  for (final index in pageIndexes) {
    if (index < 0 || index >= pages.length) continue;
    if (!document.isBook || !pages[index].isNotePage) sourcePages++;
  }
  final bookPages = document.book?.pageCount ?? 0;
  final sourcePart = bookPages > 0
      ? sourceBytes * sourcePages / bookPages
      : sourceBytes.toDouble();
  final overlayPart = pageIndexes.length * 1500000.0;
  final estimatedBytes = math.max(0, (sourcePart * 1.35 + overlayPart + 100000).round());
  final seconds = 0.6 * pageIndexes.length + sourcePages * 0.8;
  return PdfExportEstimate(estimatedBytes: estimatedBytes, estimatedSeconds: seconds);
}

class PageRangeFormatException implements Exception {
  const PageRangeFormatException(this.code, {this.token, this.page, this.total});
  final String code;
  final String? token;
  final int? page;
  final int? total;
}

/// Parses a 1-based page range like ``1-3, 5, 8-9`` into sorted 0-based page
/// indexes. Throws [PageRangeFormatException] with a stable code so the UI can
/// localize the exact error.
List<int> parsePageRange(String input, int pageCount) {
  if (pageCount <= 0) throw const PageRangeFormatException('no_export_pages');
  final text = input
      .replaceAll('，', ',')
      .replaceAll('；', ',')
      .replaceAll(';', ',')
      .replaceAll('–', '-')
      .replaceAll('—', '-')
      .trim();
  if (text.isEmpty) throw const PageRangeFormatException('empty');
  final selected = <int>{};
  for (final raw in text.split(',')) {
    final token = raw.trim();
    if (token.isEmpty) throw const PageRangeFormatException('empty_item');
    final match = RegExp(r'^(\d+)(?:\s*-\s*(\d+))?$').firstMatch(token);
    if (match == null) {
      throw PageRangeFormatException('token', token: token);
    }
    int parsePart(String value) {
      try {
        return int.parse(value);
      } on FormatException {
        throw PageRangeFormatException('token', token: token);
      }
    }

    final start = parsePart(match.group(1)!);
    final end = parsePart(match.group(2) ?? match.group(1)!);
    if (start < 1 || end < 1) throw const PageRangeFormatException('start_at_one');
    if (start > end) throw PageRangeFormatException('start_end', token: token);
    if (end > pageCount) {
      throw PageRangeFormatException('out_of_bounds', page: end, total: pageCount);
    }
    for (var page = start; page <= end; page++) {
      selected.add(page - 1);
    }
  }
  final result = selected.toList()..sort();
  if (result.isEmpty) throw const PageRangeFormatException('no_pages');
  return result;
}

String compactPageRanges(Iterable<int> pages) {
  final sorted = pages.toSet().toList()..sort();
  if (sorted.isEmpty) return '—';
  final parts = <String>[];
  var start = sorted.first;
  var end = start;
  for (var i = 1; i < sorted.length; i++) {
    final value = sorted[i];
    if (value == end + 1) {
      end = value;
      continue;
    }
    parts.add(start == end ? '$start' : '$start–$end');
    start = value;
    end = value;
  }
  parts.add(start == end ? '$start' : '$start–$end');
  return parts.join(', ');
}

String sanitizeFileTitle(String title, {String fallback = 'Untitled'}) {
  final cleaned = title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
  return cleaned.isEmpty ? fallback : cleaned;
}

String annotatedPdfFileName(String title, DateTime date, {String fallback = 'Untitled'}) {
  final stamp =
      '${date.year.toString().padLeft(4, '0')}'
      '${date.month.toString().padLeft(2, '0')}'
      '${date.day.toString().padLeft(2, '0')}';
  return '${sanitizeFileTitle(title, fallback: fallback)}-annotated-$stamp.pdf';
}

String formatBytes(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GiB';
  if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '$bytes B';
}
