/// Outline-compatible Markdown utility helpers ported from `outline/outline`:
/// - `normalizePastedMarkdown` (`shared/editor/lib/markdown/normalize.ts`)
/// - `isMarkdown` (`shared/editor/lib/isMarkdown.ts`)
/// - `headingToSlug` & `OutlineHeadingSlugger` (`shared/editor/lib/headingToSlug.ts`)
/// - Emoji shortcode lookup (`:smile:` -> Unicode)
library;

import 'package:markdown/markdown.dart' as md;

final RegExp _kStandaloneCheckboxRe = RegExp(
  r'^\s?(\[(?:X|\s|_|-)\]\s(?:.*)?)',
  caseSensitive: false,
  multiLine: true,
);

/// Normalizes pasted plain text so standalone checkboxes and excess blank
/// lines survive Markdown parsing identically to Outline.
String normalizePastedMarkdown(String text) {
  var out = text;
  // Find checkboxes not contained in a list and wrap them in list items.
  while (_kStandaloneCheckboxRe.hasMatch(out)) {
    out = out.replaceAllMapped(
      _kStandaloneCheckboxRe,
      (m) => '- ${m.group(0)!.trim()}',
    );
  }
  // Find multiple newlines and insert a hard break to ensure they are respected.
  out = out.replaceAll(RegExp(r'\n{3,}'), '\n\n\\\n');
  return out;
}

/// Heuristic detector matching Outline's `shared/editor/lib/isMarkdown.ts`.
bool isMarkdown(String text) {
  if (text.isEmpty) return false;
  var signals = 0;
  final lines = text.split('\n').length;
  final minConfidence = (lines ~/ 5) < 3 ? (lines ~/ 5) : 3;

  // Code fences (` ``` ` opening + closing).
  final fences = RegExp(r'^```', multiLine: true).allMatches(text).length;
  if (fences > 1) {
    signals += fences;
  }

  // Inline LaTeX: delimiters must hug their content and closing `$` must not
  // be followed by a digit (avoids matching currency amounts).
  final latex = RegExp(
    r'\$[^\s$](?:[^$\n]*[^\s$])?\$(?!\d)',
  ).allMatches(text).length;
  if (latex > 0) {
    signals += latex;
  }

  // External HTTP(S) links.
  final links = RegExp(
    r'\[[^[\]\n]+\]\(https?:\/\/[^\s)[]+\)',
  ).allMatches(text).length;
  signals += links * 2;

  // Relative links.
  final relativeLinks = RegExp(
    r'\[[^[\]\n]+\]\(\/[^\s)[]+\)',
  ).allMatches(text).length;
  signals += relativeLinks * 2;

  // ATX headings.
  final headings = RegExp(r'^#{1,6}\s+\S+', multiLine: true)
      .allMatches(text)
      .length;
  signals += headings;

  // Bullet list items.
  final listItems = RegExp(r'^[-*]\s\S+', multiLine: true)
      .allMatches(text)
      .length;
  signals += listItems;

  // Markdown table separators.
  final tables = RegExp(r'\|\s?[:-]+\s?\|', multiLine: true)
      .allMatches(text)
      .length;
  signals += tables;

  return signals > minConfidence;
}

final RegExp _kSlugRemoveRe = RegExp(r'''[!"#$%&'.()*+,/:;<=>?@[\]\\^_`{|}~]''');

String _escapeHtmlBasic(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');

String _safeSlugify(String text) {
  final stripped = text.trim().replaceAll(_kSlugRemoveRe, '');
  final dashed = stripped
      .replaceAll(RegExp(r'\s+'), '-')
      .replaceAll(RegExp(r'-+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '')
      .toLowerCase();
  return 'h-${_escapeHtmlBasic(dashed)}';
}

/// Calculates a stable DOM/URL-safe heading slug matching Outline's
/// `headingToSlug`.
String headingToSlug(String text, [int index = 0]) {
  final slugified = _safeSlugify(text);
  if (index == 0) return slugified;
  return '$slugified-$index';
}

/// Assigns unique slugs to headings in document order, matching Outline's
/// `HeadingSlugger`.
class OutlineHeadingSlugger {
  final Map<String, int> _counts = <String, int>{};
  final Set<String> _used = <String>{};

  String slug(String text) {
    final base = headingToSlug(text);
    var index = _counts[base] ?? 0;
    var id = index == 0 ? base : '$base-$index';
    while (_used.contains(id)) {
      index += 1;
      id = '$base-$index';
    }
    _counts[base] = index + 1;
    _used.add(id);
    return id;
  }

  void reset() {
    _counts.clear();
    _used.clear();
  }
}

/// Common Outline emoji shortcode aliases not present verbatim in
/// `package:markdown`'s emoji table.
const Map<String, String> _kExtraEmojis = {
  '+1': '👍',
  '-1': '👎',
  'thumbsup': '👍',
  'thumbsdown': '👎',
  'white_check_mark': '✅',
  'heavy_check_mark': '✔️',
  'x': '❌',
  'warning': '⚠️',
  'rocket': '🚀',
  'fire': '🔥',
  'sparkles': '✨',
  'bulb': '💡',
  'memo': '📝',
  'pencil': '📝',
  'book': '📖',
  'books': '📚',
  'pin': '📌',
  'pushpin': '📌',
  'tada': '🎉',
  'star': '⭐',
  'heart': '❤️',
  'smile': '😄',
  'grinning': '😀',
  'wink': '😉',
  'thinking': '🤔',
  'eyes': '👀',
  'wave': '👋',
  'clap': '👏',
  'pray': '🙏',
  '100': '💯',
  'checkered_flag': '🏁',
  'construction': '🚧',
  'bug': '🐛',
  'wrench': '🔧',
  'hammer': '🔨',
  'lock': '🔒',
  'unlock': '🔓',
  'key': '🔑',
  'mag': '🔍',
  'calendar': '📅',
  'clock': '🕒',
  'alarm_clock': '⏰',
  'hourglass': '⌛',
  'link': '🔗',
  'paperclip': '📎',
  'folder': '📁',
  'open_file_folder': '📂',
  'page_facing_up': '📄',
  'chart_with_upwards_trend': '📈',
  'chart_with_downwards_trend': '📉',
  'bar_chart': '📊',
  'bell': '🔔',
  'no_bell': '🔕',
  'mega': '📣',
  'speech_balloon': '💬',
  'thought_balloon': '💭',
  'info': 'ℹ️',
  'information_source': 'ℹ️',
  'question': '❓',
  'exclamation': '❗',
  'arrow_right': '➡️',
  'arrow_left': '⬅️',
  'arrow_up': '⬆️',
  'arrow_down': '⬇️',
  'checkmark': '✅',
  'cross': '❌',
  'coffee': '☕',
  'tea': '🍵',
  'cat': '🐱',
  'dog': '🐶',
  'party_popper': '🎉',
};

/// Looks up a Unicode emoji for a shortcode (with or without surrounding `:`).
String? lookupOutlineEmoji(String shortcode) {
  final name = shortcode.trim().replaceAll(RegExp(r'^:+|:+$'), '').toLowerCase();
  if (name.isEmpty) return null;
  final direct = _kExtraEmojis[name] ?? md.emojis[name];
  if (direct != null) return direct;
  return null;
}

final RegExp _kEmojiShortcodeRe = RegExp(r':([a-zA-Z0-9_+\-]+):');

/// Replaces recognized `:shortcode:` tokens with Unicode emojis while leaving
/// unknown shortcodes intact.
String replaceEmojiShortcodes(String text) {
  if (!text.contains(':')) return text;
  return text.replaceAllMapped(_kEmojiShortcodeRe, (m) {
    final name = m.group(1)!;
    return lookupOutlineEmoji(name) ?? m.group(0)!;
  });
}
