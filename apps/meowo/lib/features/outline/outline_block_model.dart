import '../../core/ids.dart';

/// All 19 Outline-compatible block types supported by the native Flutter
/// block-level WYSIWYG Markdown editor.
enum OutlineBlockKind {
  paragraph,
  heading1,
  heading2,
  heading3,
  heading4,
  heading5,
  heading6,
  bulletList,
  orderedList,
  todoList,
  blockquote,
  callout,
  toggle,
  code,
  table,
  divider,
  math,
  image,
  attachment,
  toc,
  embed;

  bool get isHeading =>
      this == heading1 ||
      this == heading2 ||
      this == heading3 ||
      this == heading4 ||
      this == heading5 ||
      this == heading6;

  int get headingLevel => switch (this) {
    heading1 => 1,
    heading2 => 2,
    heading3 => 3,
    heading4 => 4,
    heading5 => 5,
    heading6 => 6,
    _ => 0,
  };

  bool get isList =>
      this == bulletList || this == orderedList || this == todoList;

  bool get isTextual =>
      this == paragraph ||
      isHeading ||
      isList ||
      this == blockquote ||
      this == callout ||
      this == toggle;

  bool get isVoid => this == divider || this == toc;
}

enum CalloutVariant {
  info,
  tip,
  warning,
  danger;

  static CalloutVariant parse(String? raw) => switch (raw?.toLowerCase()) {
    'tip' || 'success' => CalloutVariant.tip,
    'warning' || 'warn' => CalloutVariant.warning,
    'danger' || 'error' => CalloutVariant.danger,
    _ => CalloutVariant.info,
  };
}

enum TableColumnAlign {
  left,
  center,
  right;

  TableColumnAlign get next => switch (this) {
    TableColumnAlign.left => TableColumnAlign.center,
    TableColumnAlign.center => TableColumnAlign.right,
    TableColumnAlign.right => TableColumnAlign.left,
  };
}

enum ImageWidthPreset {
  compact,
  medium,
  full;

  static ImageWidthPreset parse(String? raw) => switch (raw) {
    'compact' => ImageWidthPreset.compact,
    'full' => ImageWidthPreset.full,
    _ => ImageWidthPreset.medium,
  };

  double get maxFraction => switch (this) {
    ImageWidthPreset.compact => 0.45,
    ImageWidthPreset.medium => 0.75,
    ImageWidthPreset.full => 1.0,
  };
}

/// Immutable block model backing [OutlineController].
class OutlineBlock {
  OutlineBlock({
    String? id,
    required this.kind,
    this.text = '',
    this.indent = 0,
    this.checked = false,
    this.collapsed = false,
    this.secondaryText = '',
    this.calloutVariant = CalloutVariant.info,
    this.language = '',
    this.rows = const [],
    this.alignments = const [],
    this.url = '',
    this.metaName = '',
    this.metaMime = '',
    this.metaSize = 0,
    this.imageWidth = ImageWidthPreset.medium,
    this.imageAlign = 'center',
    this.dividerMarker = '---',
    this.listStart = 1,
    this.listMarker = '',
    this.quoteDepth = 1,
    this.imagePxWidth,
    this.imagePxHeight,
  }) : id = id ?? IdGenerator.next();

  final String id;
  final OutlineBlockKind kind;

  /// Primary text body (or summary header for [toggle], code for [code],
  /// LaTeX for [math], caption for [image], target title for [embed]).
  final String text;

  /// Nesting level 0..5 for list items (`bulletList`, `orderedList`, `todoList`).
  final int indent;

  /// Checkbox state for [todoList].
  final bool checked;

  /// Open/closed state for [toggle].
  final bool collapsed;

  /// Body text for [toggle] blocks.
  final String secondaryText;

  /// Semantic notice style for [callout].
  final CalloutVariant calloutVariant;

  /// Syntax highlighting language for [code].
  final String language;

  /// Cell matrix for [table] (row 0 is the header row).
  final List<List<String>> rows;

  /// Column alignments for [table].
  final List<TableColumnAlign> alignments;

  /// Target URI (`meowo-blob://<sha>`, URL, or Outline page ID/title for [embed]).
  final String url;

  /// Filename / display label for [attachment] or [embed].
  final String metaName;

  /// MIME type for [attachment].
  final String metaMime;

  /// Byte size for [attachment].
  final int metaSize;

  /// Width preset for [image].
  final ImageWidthPreset imageWidth;

  /// Alignment (`left`, `center`, `right`) for [image].
  final String imageAlign;

  /// Original Markdown marker (`---`, `***`, `___`) for [divider].
  final String dividerMarker;

  /// Custom starting ordinal for [orderedList] (default `1`).
  final int listStart;

  /// Optional marker style for [orderedList]: `''`/`.`/`)` for numeric,
  /// `'a'` for lowercase alpha (`a.`, `b.`), `'A'` for uppercase alpha.
  final String listMarker;

  /// Nesting depth (>=1) for [blockquote].
  final int quoteDepth;

  /// Optional explicit pixel width parsed from Outline `=WxH` image syntax.
  final int? imagePxWidth;

  /// Optional explicit pixel height parsed from Outline `=WxH` image syntax.
  final int? imagePxHeight;

  bool get isHeading => kind.isHeading;
  int get headingLevel => kind.headingLevel;
  bool get isList => kind.isList;
  bool get isTextual => kind.isTextual;
  bool get isVoid => kind.isVoid;

  String get plainTextForSearch {
    if (kind.isVoid) return '';
    if (kind == OutlineBlockKind.table) {
      return rows.map((r) => r.join(' ')).join('\n');
    }
    if (kind == OutlineBlockKind.toggle) {
      return '$text\n$secondaryText';
    }
    if (kind == OutlineBlockKind.attachment) return metaName;
    if (kind == OutlineBlockKind.embed) return metaName.isEmpty ? text : metaName;
    return text;
  }

  OutlineBlock copyWith({
    String? id,
    OutlineBlockKind? kind,
    String? text,
    int? indent,
    bool? checked,
    bool? collapsed,
    String? secondaryText,
    CalloutVariant? calloutVariant,
    String? language,
    List<List<String>>? rows,
    List<TableColumnAlign>? alignments,
    String? url,
    String? metaName,
    String? metaMime,
    int? metaSize,
    ImageWidthPreset? imageWidth,
    String? imageAlign,
    String? dividerMarker,
    int? listStart,
    String? listMarker,
    int? quoteDepth,
    int? imagePxWidth,
    bool clearImagePxWidth = false,
    int? imagePxHeight,
    bool clearImagePxHeight = false,
  }) {
    return OutlineBlock(
      id: id ?? this.id,
      kind: kind ?? this.kind,
      text: text ?? this.text,
      indent: (indent ?? this.indent).clamp(0, 5),
      checked: checked ?? this.checked,
      collapsed: collapsed ?? this.collapsed,
      secondaryText: secondaryText ?? this.secondaryText,
      calloutVariant: calloutVariant ?? this.calloutVariant,
      language: language ?? this.language,
      rows: rows ?? this.rows,
      alignments: alignments ?? this.alignments,
      url: url ?? this.url,
      metaName: metaName ?? this.metaName,
      metaMime: metaMime ?? this.metaMime,
      metaSize: metaSize ?? this.metaSize,
      imageWidth: imageWidth ?? this.imageWidth,
      imageAlign: imageAlign ?? this.imageAlign,
      dividerMarker: dividerMarker ?? this.dividerMarker,
      listStart: (listStart ?? this.listStart).clamp(1, 999999),
      listMarker: listMarker ?? this.listMarker,
      quoteDepth: (quoteDepth ?? this.quoteDepth).clamp(1, 6),
      imagePxWidth: clearImagePxWidth ? null : (imagePxWidth ?? this.imagePxWidth),
      imagePxHeight: clearImagePxHeight
          ? null
          : (imagePxHeight ?? this.imagePxHeight),
    );
  }

  /// Deep-copies this block with a newly generated unique [id].
  OutlineBlock cloneWithNewId() => copyWith(
    id: IdGenerator.next(),
    rows: [for (final r in rows) List<String>.of(r)],
    alignments: List<TableColumnAlign>.of(alignments),
  );
}

/// Computes the displayed 1-based ordinal for ordered-list blocks across
/// consecutive sibling runs at the same [indent], honoring custom [listStart].
List<int> computeOrderedListNumbers(List<OutlineBlock> blocks) {
  final numbers = List<int>.filled(blocks.length, 0);
  final counters = <int, int>{};
  final markers = <int, String>{};
  for (var i = 0; i < blocks.length; i++) {
    final b = blocks[i];
    if (b.kind == OutlineBlockKind.orderedList) {
      counters.removeWhere((k, _) => k > b.indent);
      markers.removeWhere((k, _) => k > b.indent);
      final prev = counters[b.indent];
      final prevMarker = markers[b.indent];
      final sameStyle = prevMarker == null || prevMarker == b.listMarker;
      final next = (prev == null || !sameStyle) ? b.listStart : prev + 1;
      counters[b.indent] = next;
      markers[b.indent] = b.listMarker;
      numbers[i] = next;
    } else if (!b.isList) {
      counters.clear();
      markers.clear();
    } else {
      // Bullet or todo at a deeper indent does not reset parent ordered run.
      counters.removeWhere((k, _) => k >= b.indent);
      markers.removeWhere((k, _) => k >= b.indent);
    }
  }
  return numbers;
}

/// Formats an ordered-list marker (`1.`, `1)`, `a.`, `A.`) for display and
/// Markdown serialization.
String formatOrderedListMarker(OutlineBlock block, int ordinal) {
  final n = ordinal > 0 ? ordinal : block.listStart;
  if (block.listMarker == 'a' || block.listMarker == 'A') {
    final base = block.listMarker == 'A' ? 65 : 97;
    var v = n - 1;
    var label = '';
    do {
      label = String.fromCharCode(base + (v % 26)) + label;
      v = (v ~/ 26) - 1;
    } while (v >= 0);
    return '$label.';
  }
  if (block.listMarker == ')') return '$n)';
  return '$n.';
}
