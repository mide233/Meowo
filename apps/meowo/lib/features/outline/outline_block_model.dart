import '../../core/ids.dart';

/// All 19 Outline-compatible block types supported by the native Flutter
/// block-level WYSIWYG Markdown editor.
enum OutlineBlockKind {
  paragraph,
  heading1,
  heading2,
  heading3,
  heading4,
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
      this == heading4;

  int get headingLevel => switch (this) {
    heading1 => 1,
    heading2 => 2,
    heading3 => 3,
    heading4 => 4,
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
/// consecutive sibling runs at the same [indent].
List<int> computeOrderedListNumbers(List<OutlineBlock> blocks) {
  final numbers = List<int>.filled(blocks.length, 0);
  final counters = <int, int>{};
  for (var i = 0; i < blocks.length; i++) {
    final b = blocks[i];
    if (b.kind == OutlineBlockKind.orderedList) {
      counters.removeWhere((k, _) => k > b.indent);
      final next = (counters[b.indent] ?? 0) + 1;
      counters[b.indent] = next;
      numbers[i] = next;
    } else if (!b.isList) {
      counters.clear();
    } else {
      // Bullet or todo at a deeper indent does not reset parent ordered run.
      counters.removeWhere((k, _) => k >= b.indent);
    }
  }
  return numbers;
}
