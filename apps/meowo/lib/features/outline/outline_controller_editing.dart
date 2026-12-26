part of 'outline_controller.dart';

final RegExp _kDividerSyntaxRe = RegExp(r'^\s*(?:---+|\*\*\*+|___+)\s*$');

extension OutlineControllerEditing on OutlineController {
  String _outlineFindFieldText(OutlineBlock b, OutlineFindField field) {
    return switch (field) {
      OutlineFindField.text => b.text,
      OutlineFindField.secondaryText => b.secondaryText,
      OutlineFindField.metaName => b.metaName,
      OutlineFindField.tableCell => '',
    };
  }

  OutlineBlock _outlineFindWithFieldText(
    OutlineBlock b,
    OutlineFindField field,
    String value,
  ) {
    return switch (field) {
      OutlineFindField.text => b.copyWith(text: value),
      OutlineFindField.secondaryText => b.copyWith(secondaryText: value),
      OutlineFindField.metaName => b.copyWith(metaName: value),
      OutlineFindField.tableCell => b,
    };
  }

  List<OutlineFindField> _outlineFindFieldsForBlock(OutlineBlock b) {
    if (b.kind == OutlineBlockKind.toggle) {
      return const [OutlineFindField.text, OutlineFindField.secondaryText];
    }
    if (b.kind == OutlineBlockKind.attachment) {
      return const [OutlineFindField.metaName];
    }
    if (b.kind == OutlineBlockKind.embed) {
      return const [OutlineFindField.metaName, OutlineFindField.text];
    }
    if (b.kind == OutlineBlockKind.image) {
      return const [OutlineFindField.text];
    }
    if (!b.isTextual &&
        b.kind != OutlineBlockKind.code &&
        b.kind != OutlineBlockKind.math) {
      return const [];
    }
    return const [OutlineFindField.text];
  }

  // ---------------------------------------------------------------------------
  // Undo / Redo
  // ---------------------------------------------------------------------------

  void _pushUndo(String? coalesceKey) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (coalesceKey != null &&
        _undoStack.isNotEmpty &&
        _redoStack.isEmpty &&
        _undoStack.last.coalesceKey == coalesceKey &&
        now - _undoStack.last.timestamp < 900) {
      return;
    }
    _undoStack.add(
      _OutlineHistoryEntry(
        blocks: List<OutlineBlock>.from(_blocks),
        title: _title,
        timestamp: now,
        coalesceKey: coalesceKey,
        focusedBlockId: _focusedBlockId,
      ),
    );
    if (_undoStack.length > 100) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  void _restoreFocusAfterHistory(String? targetId) {
    if (targetId == null) {
      // If focus was already null (e.g. non-textual editor like table, code,
      // math, caption, or toggle body), do not steal focus or scroll to top.
      if (_focusedBlockId == null) return;
      if (_blocks.any((b) => b.id == _focusedBlockId)) return;
    } else if (_blocks.any((b) => b.id == targetId)) {
      _focusedBlockId = targetId;
      _pendingFocusOffset = -1;
      return;
    } else if (_focusedBlockId != null &&
        _blocks.any((b) => b.id == _focusedBlockId)) {
      return;
    }
    final fallback = _blocks.cast<OutlineBlock?>().firstWhere(
          (b) => b != null && b.isTextual,
          orElse: () => null,
        );
    _focusedBlockId = fallback?.id;
    _pendingFocusOffset = fallback != null ? fallback.text.length : -1;
  }

  void _syncActiveSummaryTitle(String nextTitle) {
    final active = _activePage;
    if (active == null) return;
    _allPages = [
      for (final p in _allPages)
        if (p.id == active.id) p.copyWith(title: nextTitle) else p,
    ];
  }

  void undo() {
    if (_undoStack.isEmpty) return;
    _redoStack.add(
      _OutlineHistoryEntry(
        blocks: List<OutlineBlock>.from(_blocks),
        title: _title,
        timestamp: DateTime.now().millisecondsSinceEpoch,
        focusedBlockId: _focusedBlockId,
      ),
    );
    if (_redoStack.length > 100) _redoStack.removeAt(0);
    final prev = _undoStack.removeLast();
    _blocks = List<OutlineBlock>.from(prev.blocks);
    _title = prev.title;
    _syncActiveSummaryTitle(_title);
    _restoreFocusAfterHistory(prev.focusedBlockId);
    _bufferVersion++;
    _invalidateBlockCaches();
    _bumpHeadings();
    _bumpTree();
    wordCountNotifier.value++;
    _slashTrigger = null;
    _wikiTrigger = null;
    _markDirty();
    if (_findOpen) _recomputeFindMatches();
    _notify();
  }

  void redo() {
    if (_redoStack.isEmpty) return;
    _undoStack.add(
      _OutlineHistoryEntry(
        blocks: List<OutlineBlock>.from(_blocks),
        title: _title,
        timestamp: DateTime.now().millisecondsSinceEpoch,
        focusedBlockId: _focusedBlockId,
      ),
    );
    if (_undoStack.length > 100) _undoStack.removeAt(0);
    final next = _redoStack.removeLast();
    _blocks = List<OutlineBlock>.from(next.blocks);
    _title = next.title;
    _syncActiveSummaryTitle(_title);
    _restoreFocusAfterHistory(next.focusedBlockId);
    _bufferVersion++;
    _invalidateBlockCaches();
    _bumpHeadings();
    _bumpTree();
    wordCountNotifier.value++;
    _slashTrigger = null;
    _wikiTrigger = null;
    _markDirty();
    if (_findOpen) _recomputeFindMatches();
    _notify();
  }

  // ---------------------------------------------------------------------------
  // Title & Focus
  // ---------------------------------------------------------------------------

  void updateTitle(String next) {
    final clean = next.replaceAll('\r', '').replaceAll('\n', '');
    if (readOnly || _title == clean) return;
    _pushUndo('title');
    _title = clean;
    final active = _activePage;
    if (active != null) {
      _allPages = [
        for (final p in _allPages)
          if (p.id == active.id) p.copyWith(title: clean) else p,
      ];
      _scheduleTreeBump();
    }
    _markDirty();
    _notify();
  }

  void focusBlock(String? blockId, {int offset = -1}) {
    if (blockId == null) {
      if (_focusedBlockId == null &&
          _slashTrigger == null &&
          _wikiTrigger == null) {
        return;
      }
      _focusedBlockId = null;
      _pendingFocusOffset = -1;
      _slashTrigger = null;
      _wikiTrigger = null;
      _notify();
      return;
    }
    _focusedBlockId = blockId;
    _pendingFocusOffset = offset;
    _focusRequestSeq++;
    _notify();
  }

  void focusFirstBlock() {
    if (_blocks.isEmpty) {
      _blocks = [OutlineBlock(kind: OutlineBlockKind.paragraph)];
      _bufferVersion++;
    }
    final firstTextual = _blocks.cast<OutlineBlock?>().firstWhere(
      (b) => b != null && b.isTextual,
      orElse: () => null,
    );
    if (firstTextual != null) {
      focusBlock(firstTextual.id, offset: 0);
      return;
    }
    final trailing = OutlineBlock(kind: OutlineBlockKind.paragraph);
    _blocks.add(trailing);
    _bufferVersion++;
    focusBlock(trailing.id, offset: 0);
  }

  // ---------------------------------------------------------------------------
  // Block CRUD & Real-Time Markdown Input Rules
  // ---------------------------------------------------------------------------

  void updateBlockText(
    int index,
    String text, {
    int cursorOffset = -1,
    bool applyInputRules = true,
  }) {
    if (readOnly || index < 0 || index >= _blocks.length) return;
    final cur = _blocks[index];
    final cleanText = text.replaceAll('\u200B', '');

    if (applyInputRules && cur.kind == OutlineBlockKind.paragraph) {
      final transformed = _tryMarkdownInputRule(cur, cleanText);
      if (transformed != null) {
        _pushUndo(null);
        _blocks[index] = transformed;
        if (transformed.isVoid) {
          if (index + 1 >= _blocks.length || !_blocks[index + 1].isTextual) {
            _blocks.insert(
              index + 1,
              OutlineBlock(kind: OutlineBlockKind.paragraph),
            );
          }
          _focusedBlockId = _blocks[index + 1].id;
          _pendingFocusOffset = 0;
          _focusRequestSeq++;
        } else {
          _focusedBlockId = transformed.id;
          _pendingFocusOffset = transformed.text.length;
          _focusRequestSeq++;
        }
        _bufferVersion++;
        _invalidateBlockCaches();
        if (transformed.kind.isHeading) _bumpHeadings();
        _scheduleWordCountBump();
        _slashTrigger = null;
        _wikiTrigger = null;
        _markDirty();
        _notify();
        return;
      }
    }

    if (cur.text == cleanText) {
      _updateTriggers(index, cleanText, cursorOffset);
      return;
    }
    final prevStatus = _saveStatus;
    final prevCanUndo = canUndo;
    final prevCanRedo = canRedo;
    final hadOverlay = _slashTrigger != null || _wikiTrigger != null;

    _pushUndo('edit-${cur.id}');
    _blocks[index] = cur.copyWith(text: cleanText);
    _invalidateBlockCaches();
    if (cur.kind.isHeading) _bumpHeadings();
    _scheduleWordCountBump();
    _updateTriggers(index, cleanText, cursorOffset);
    _markDirty();
    if (_findOpen) _recomputeFindMatches();

    final hasOverlay = _slashTrigger != null || _wikiTrigger != null;
    final needsFullNotify =
        _findOpen ||
        hadOverlay ||
        hasOverlay ||
        prevStatus != _saveStatus ||
        prevCanUndo != canUndo ||
        prevCanRedo != canRedo;
    if (needsFullNotify) _notify();
  }

  /// Inserts a `/` slash trigger into [index] (or appends a new paragraph if
  /// the block is non-textual) and bumps `_bufferVersion` so active editors
  /// stay synchronized with the controller.
  void insertSlashTrigger(int index) {
    if (readOnly || _blocks.isEmpty) return;
    var targetIdx = index.clamp(0, _blocks.length - 1);
    if (!_blocks[targetIdx].isTextual) {
      _pushUndo(null);
      if (targetIdx + 1 < _blocks.length &&
          _blocks[targetIdx + 1].kind == OutlineBlockKind.paragraph &&
          _blocks[targetIdx + 1].text.isEmpty) {
        targetIdx++;
      } else {
        final p = OutlineBlock(kind: OutlineBlockKind.paragraph);
        _blocks.insert(targetIdx + 1, p);
        targetIdx++;
      }
    } else {
      _pushUndo(null);
    }
    final cur = _blocks[targetIdx];
    final prefix = (cur.text.isEmpty || cur.text.endsWith(' ')) ? '/' : ' /';
    final nextText = '${cur.text}$prefix';
    _blocks[targetIdx] = cur.copyWith(text: nextText);
    _focusedBlockId = cur.id;
    _pendingFocusOffset = nextText.length;
    _bufferVersion++;
    _invalidateBlockCaches();
    _updateTriggers(targetIdx, nextText, nextText.length);
    _scheduleWordCountBump();
    _markDirty();
    _notify();
  }

  /// Replaces a block's text externally (e.g. after a modal link dialog),
  /// bumping `_bufferVersion` and restoring focus at [cursorOffset].
  void applyTextReplacement(int index, String nextText, int cursorOffset) {
    if (readOnly || index < 0 || index >= _blocks.length) return;
    final cur = _blocks[index];
    final clean = nextText.replaceAll('\u200B', '');
    _pushUndo(null);
    _blocks[index] = cur.copyWith(text: clean);
    _focusedBlockId = cur.id;
    _pendingFocusOffset = cursorOffset.clamp(0, clean.length);
    _bufferVersion++;
    _onBlockContentChanged(headings: cur.kind.isHeading);
    _markDirty();
    _notify();
  }

  OutlineBlock? _tryMarkdownInputRule(OutlineBlock cur, String text) {
    if (text == '# ') {
      return cur.copyWith(kind: OutlineBlockKind.heading1, text: '');
    }
    if (text == '## ') {
      return cur.copyWith(kind: OutlineBlockKind.heading2, text: '');
    }
    if (text == '### ') {
      return cur.copyWith(kind: OutlineBlockKind.heading3, text: '');
    }
    if (text == '#### ') {
      return cur.copyWith(kind: OutlineBlockKind.heading4, text: '');
    }
    if (text == '##### ') {
      return cur.copyWith(kind: OutlineBlockKind.heading5, text: '');
    }
    if (text == '###### ') {
      return cur.copyWith(kind: OutlineBlockKind.heading6, text: '');
    }
    if (text == '- ' || text == '* ' || text == '+ ') {
      return cur.copyWith(kind: OutlineBlockKind.bulletList, text: '', indent: 0);
    }
    final ordMatch = RegExp(r'^(\d{1,9})([.)]) $').firstMatch(text);
    if (ordMatch != null) {
      final start = int.tryParse(ordMatch.group(1)!) ?? 1;
      final delim = ordMatch.group(2)!;
      return cur.copyWith(
        kind: OutlineBlockKind.orderedList,
        text: '',
        indent: 0,
        listStart: start < 1 ? 1 : start,
        listMarker: delim == ')' ? ')' : '',
      );
    }
    final alphaMatch = RegExp(r'^([a-zA-Z])\. $').firstMatch(text);
    if (alphaMatch != null) {
      final letter = alphaMatch.group(1)!;
      final isUpper = letter.codeUnitAt(0) >= 65 && letter.codeUnitAt(0) <= 90;
      final start = letter.toLowerCase().codeUnitAt(0) - 96;
      return cur.copyWith(
        kind: OutlineBlockKind.orderedList,
        text: '',
        indent: 0,
        listStart: start.clamp(1, 26),
        listMarker: isUpper ? 'A' : 'a',
      );
    }
    if (text == '[] ' || text == '[ ] ' || text == '[_] ' || text == '[-] ') {
      return cur.copyWith(
        kind: OutlineBlockKind.todoList,
        text: '',
        checked: false,
        indent: 0,
      );
    }
    if (text == '[x] ' || text == '[X] ') {
      return cur.copyWith(
        kind: OutlineBlockKind.todoList,
        text: '',
        checked: true,
        indent: 0,
      );
    }
    final quoteMatch = RegExp(r'^(>{1,6}) $').firstMatch(text);
    if (quoteMatch != null) {
      return cur.copyWith(
        kind: OutlineBlockKind.blockquote,
        quoteDepth: quoteMatch.group(1)!.length,
        text: '',
      );
    }
    final calloutMatch = RegExp(
      r'^:::\s*(info|tip|success|warning|warn|danger|error) $',
      caseSensitive: false,
    ).firstMatch(text);
    if (calloutMatch != null) {
      return cur.copyWith(
        kind: OutlineBlockKind.callout,
        calloutVariant: CalloutVariant.parse(calloutMatch.group(1)),
        text: '',
      );
    }
    if (text == '+++ ') {
      return cur.copyWith(
        kind: OutlineBlockKind.toggle,
        text: '',
        secondaryText: '',
        collapsed: false,
      );
    }
    final codeFenceMatch = RegExp(r'^(?:```|~~~)([A-Za-z0-9_+\-#.]*) $')
        .firstMatch(text);
    if (codeFenceMatch != null) {
      return cur.copyWith(
        kind: OutlineBlockKind.code,
        language: codeFenceMatch.group(1) ?? '',
        text: '',
      );
    }
    if (text == '---' || text == '***' || text == '___') {
      return cur.copyWith(
        kind: OutlineBlockKind.divider,
        text: '',
        dividerMarker: text,
      );
    }
    if (text == r'$$ ') {
      return cur.copyWith(kind: OutlineBlockKind.math, text: '');
    }
    if (text.toUpperCase() == '[TOC]') {
      return cur.copyWith(kind: OutlineBlockKind.toc, text: '');
    }
    return null;
  }

  void _updateTriggers(int blockIndex, String text, int cursorOffset) {
    final pos = cursorOffset < 0
        ? text.length
        : cursorOffset.clamp(0, text.length);
    final before = text.substring(0, pos);

    // Check `[[wiki-link` trigger first.
    final wikiStart = before.lastIndexOf('[[');
    if (wikiStart >= 0 && !before.substring(wikiStart).contains(']]')) {
      final q = before.substring(wikiStart + 2);
      if (!q.contains('\n') && q.length <= 64) {
        _wikiTrigger = OutlineWikiTrigger(
          blockIndex: blockIndex,
          query: q,
          triggerStartOffset: wikiStart,
          cursorOffset: pos,
        );
        _slashTrigger = null;
        return;
      }
    }
    _wikiTrigger = null;

    // Check `/` slash command trigger at line start or after whitespace.
    final slashPos = before.lastIndexOf('/');
    if (slashPos >= 0) {
      final validPrefix = slashPos == 0 ||
          before[slashPos - 1] == ' ' ||
          before[slashPos - 1] == '\n';
      final q = before.substring(slashPos + 1);
      if (validPrefix &&
          !q.contains(' ') &&
          !q.contains('\n') &&
          q.length <= 24) {
        _slashTrigger = OutlineSlashTrigger(
          blockIndex: blockIndex,
          query: q,
          slashStartOffset: slashPos,
          cursorOffset: pos,
        );
        return;
      }
    }
    _slashTrigger = null;
  }

  void dismissOverlays() {
    if (_slashTrigger == null && _wikiTrigger == null) return;
    _slashTrigger = null;
    _wikiTrigger = null;
    _notify();
  }

  /// Removes the active slash-command text span before a special action runs.
  void consumeSlashTrigger() {
    final trig = _slashTrigger;
    _slashTrigger = null;
    if (trig == null ||
        trig.blockIndex < 0 ||
        trig.blockIndex >= _blocks.length) {
      _notify();
      return;
    }
    final idx = trig.blockIndex;
    final cur = _blocks[idx];
    if (trig.slashStartOffset < 0 ||
        trig.cursorOffset < trig.slashStartOffset ||
        trig.cursorOffset > cur.text.length) {
      _notify();
      return;
    }
    final cleaned =
        '${cur.text.substring(0, trig.slashStartOffset)}${cur.text.substring(trig.cursorOffset)}';
    _pushUndo(null);
    _blocks[idx] = cur.copyWith(text: cleaned);
    _focusedBlockId = cur.id;
    _pendingFocusOffset = trig.slashStartOffset;
    _bufferVersion++;
    _onBlockContentChanged(headings: false);
    _markDirty();
    _notify();
  }

  void applySlashCommand(
    OutlineBlockKind kind, {
    CalloutVariant? calloutVariant,
  }) {
    final trig = _slashTrigger;
    _slashTrigger = null;
    if (trig == null || trig.blockIndex < 0 || trig.blockIndex >= _blocks.length) {
      return;
    }
    final idx = trig.blockIndex;
    final cur = _blocks[idx];
    if (trig.slashStartOffset < 0 ||
        trig.cursorOffset < trig.slashStartOffset ||
        trig.cursorOffset > cur.text.length) {
      _notify();
      return;
    }
    final cleaned =
        '${cur.text.substring(0, trig.slashStartOffset)}${cur.text.substring(trig.cursorOffset)}'
            .trimLeft();

    _pushUndo(null);
    if (kind == OutlineBlockKind.table) {
      _blocks[idx] = OutlineBlock(
        id: cur.id,
        kind: OutlineBlockKind.table,
        rows: [
          ['Column 1', 'Column 2', 'Column 3'],
          ['', '', ''],
          ['', '', ''],
        ],
        alignments: const [
          TableColumnAlign.left,
          TableColumnAlign.left,
          TableColumnAlign.left,
        ],
      );
    } else if (kind == OutlineBlockKind.divider ||
        kind == OutlineBlockKind.toc) {
      _blocks[idx] = OutlineBlock(id: cur.id, kind: kind);
      if (idx + 1 >= _blocks.length || !_blocks[idx + 1].isTextual) {
        _blocks.insert(idx + 1, OutlineBlock(kind: OutlineBlockKind.paragraph));
      }
      _focusedBlockId = _blocks[idx + 1].id;
      _pendingFocusOffset = 0;
      _focusRequestSeq++;
    } else {
      final converted = OutlineBlock(
        id: cur.id,
        kind: kind,
        text: cleaned,
        calloutVariant: calloutVariant ?? cur.calloutVariant,
        secondaryText: '',
        collapsed: false,
      );
      _blocks[idx] = converted;
      _focusedBlockId = converted.id;
      _pendingFocusOffset = cleaned.length;
    }
    _bufferVersion++;
    _onBlockContentChanged();
    _markDirty();
    _notify();
  }

  void applyWikiSuggestion(String targetTitle) {
    final trig = _wikiTrigger;
    _wikiTrigger = null;
    if (trig == null || trig.blockIndex < 0 || trig.blockIndex >= _blocks.length) {
      return;
    }
    final idx = trig.blockIndex;
    final cur = _blocks[idx];
    if (trig.triggerStartOffset < 0 ||
        trig.cursorOffset < trig.triggerStartOffset ||
        trig.cursorOffset > cur.text.length) {
      _notify();
      return;
    }
    final before = cur.text.substring(0, trig.triggerStartOffset);
    final after = cur.text.substring(trig.cursorOffset);
    final insert = '[[$targetTitle]]';
    _pushUndo(null);
    _blocks[idx] = cur.copyWith(text: '$before$insert$after');
    _focusedBlockId = cur.id;
    _pendingFocusOffset = before.length + insert.length;
    _bufferVersion++;
    _onBlockContentChanged();
    _markDirty();
    _notify();
  }

  void updateToggleBody(int index, String body) {
    if (readOnly || index < 0 || index >= _blocks.length) return;
    final cur = _blocks[index];
    if (cur.secondaryText == body) return;
    final prevStatus = _saveStatus;
    final prevCanUndo = canUndo;
    final prevCanRedo = canRedo;
    _pushUndo('toggle-${cur.id}');
    _blocks[index] = cur.copyWith(secondaryText: body);
    _onBlockContentChanged(headings: false);
    _markDirty();
    if (_findOpen ||
        prevStatus != _saveStatus ||
        prevCanUndo != canUndo ||
        prevCanRedo != canRedo) {
      _notify();
    }
  }

  void toggleCollapseBlock(int index) {
    if (index < 0 || index >= _blocks.length) return;
    final cur = _blocks[index];
    _blocks[index] = cur.copyWith(collapsed: !cur.collapsed);
    _notify();
  }

  void toggleTodoBlock(int index) {
    if (readOnly || index < 0 || index >= _blocks.length) return;
    final cur = _blocks[index];
    if (cur.kind != OutlineBlockKind.todoList) return;
    _pushUndo(null);
    _blocks[index] = cur.copyWith(checked: !cur.checked);
    _markDirty();
    _notify();
  }

  void setCalloutVariant(int index, CalloutVariant variant) {
    if (readOnly || index < 0 || index >= _blocks.length) return;
    final cur = _blocks[index];
    if (cur.calloutVariant == variant) return;
    _pushUndo(null);
    _blocks[index] = cur.copyWith(calloutVariant: variant);
    _markDirty();
    _notify();
  }

  void setCodeLanguage(int index, String language) {
    if (readOnly || index < 0 || index >= _blocks.length) return;
    final cur = _blocks[index];
    _pushUndo(null);
    _blocks[index] = cur.copyWith(language: language);
    _markDirty();
    _notify();
  }

  void setImageStyle(
    int index, {
    ImageWidthPreset? width,
    String? align,
    String? caption,
    int? imagePxWidth,
    bool clearImagePxWidth = false,
  }) {
    if (readOnly || index < 0 || index >= _blocks.length) return;
    final cur = _blocks[index];
    final onlyCaption =
        width == null &&
        align == null &&
        imagePxWidth == null &&
        !clearImagePxWidth &&
        caption != null;
    final prevStatus = _saveStatus;
    final prevCanUndo = canUndo;
    final prevCanRedo = canRedo;
    final shouldClearPx =
        clearImagePxWidth || (width != null && imagePxWidth == null);
    final clampedPx = imagePxWidth?.clamp(100, 2400);
    if (width == null &&
        align == null &&
        caption == null &&
        !shouldClearPx &&
        clampedPx == cur.imagePxWidth) {
      return;
    }
    _pushUndo(onlyCaption ? 'img-caption-${cur.id}' : null);
    _blocks[index] = cur.copyWith(
      imageWidth: width ?? cur.imageWidth,
      imageAlign: align ?? cur.imageAlign,
      text: caption ?? cur.text,
      imagePxWidth: clampedPx,
      clearImagePxWidth: shouldClearPx,
      clearImagePxHeight: shouldClearPx || clampedPx != null,
    );
    _onBlockContentChanged(headings: false);
    _markDirty();
    if (!onlyCaption ||
        _findOpen ||
        prevStatus != _saveStatus ||
        prevCanUndo != canUndo ||
        prevCanRedo != canRedo) {
      _notify();
    }
  }

  void convertBlockKind(
    int index,
    OutlineBlockKind targetKind, {
    CalloutVariant? calloutVariant,
  }) {
    if (readOnly || index < 0 || index >= _blocks.length) return;
    final cur = _blocks[index];
    if (cur.kind == targetKind &&
        (calloutVariant == null || cur.calloutVariant == calloutVariant)) {
      return;
    }
    _pushUndo(null);
    if (targetKind == OutlineBlockKind.table) {
      _blocks[index] = OutlineBlock(
        id: cur.id,
        kind: OutlineBlockKind.table,
        rows: [
          ['Column 1', 'Column 2'],
          [cur.text, ''],
        ],
        alignments: const [TableColumnAlign.left, TableColumnAlign.left],
      );
      if (cur.kind == OutlineBlockKind.toggle && cur.secondaryText.isNotEmpty) {
        _blocks.insert(
          index + 1,
          OutlineBlock(
            kind: OutlineBlockKind.paragraph,
            text: cur.secondaryText,
          ),
        );
      } else if (index == _blocks.length - 1) {
        _blocks.insert(
          index + 1,
          OutlineBlock(kind: OutlineBlockKind.paragraph),
        );
      }
    } else if (targetKind.isVoid) {
      _blocks[index] = cur.copyWith(
        kind: targetKind,
        text: '',
        secondaryText: '',
        indent: 0,
        dividerMarker: targetKind == OutlineBlockKind.divider
            ? (_kDividerSyntaxRe.hasMatch(cur.text)
                ? cur.text.trim()
                : cur.dividerMarker)
            : cur.dividerMarker,
      );
      if (cur.kind == OutlineBlockKind.toggle && cur.secondaryText.isNotEmpty) {
        final trailing = OutlineBlock(
          kind: OutlineBlockKind.paragraph,
          text: cur.secondaryText,
        );
        _blocks.insert(index + 1, trailing);
        _focusedBlockId = trailing.id;
        _pendingFocusOffset = trailing.text.length;
        _focusRequestSeq++;
      } else if (index == _blocks.length - 1 || !_blocks[index + 1].isTextual) {
        final trailing = OutlineBlock(kind: OutlineBlockKind.paragraph);
        _blocks.insert(index + 1, trailing);
        _focusedBlockId = trailing.id;
        _pendingFocusOffset = 0;
        _focusRequestSeq++;
      } else {
        final next = _blocks[index + 1];
        _focusedBlockId = next.id;
        _pendingFocusOffset = 0;
        _focusRequestSeq++;
      }
    } else {
      final wasToggleWithBody =
          cur.kind == OutlineBlockKind.toggle &&
          targetKind != OutlineBlockKind.toggle &&
          cur.secondaryText.isNotEmpty;
      _blocks[index] = cur.copyWith(
        kind: targetKind,
        indent: targetKind.isList ? cur.indent : 0,
        secondaryText:
            targetKind == OutlineBlockKind.toggle ? cur.secondaryText : '',
        calloutVariant: calloutVariant ?? cur.calloutVariant,
      );
      if (wasToggleWithBody) {
        _blocks.insert(
          index + 1,
          OutlineBlock(
            kind: OutlineBlockKind.paragraph,
            text: cur.secondaryText,
          ),
        );
      }
    }
    _bufferVersion++;
    _onBlockContentChanged();
    _markDirty();
    _notify();
  }

  void editDividerBlock(int index) {
    if (readOnly || index < 0 || index >= _blocks.length) return;
    final cur = _blocks[index];
    if (cur.kind != OutlineBlockKind.divider) return;
    _pushUndo(null);
    final marker = _kDividerSyntaxRe.hasMatch(cur.dividerMarker)
        ? cur.dividerMarker.trim()
        : '---';
    _blocks[index] = cur.copyWith(
      kind: OutlineBlockKind.paragraph,
      text: marker,
      indent: 0,
      secondaryText: '',
    );
    _focusedBlockId = cur.id;
    _pendingFocusOffset = marker.length;
    _focusRequestSeq++;
    _bufferVersion++;
    _onBlockContentChanged(headings: false);
    _markDirty();
    _notify();
  }

  void commitDividerIfSyntax(int index) {
    if (readOnly || index < 0 || index >= _blocks.length) return;
    final cur = _blocks[index];
    if (cur.kind != OutlineBlockKind.paragraph) return;
    if (_focusedBlockId == cur.id) return;
    if (!_kDividerSyntaxRe.hasMatch(cur.text)) return;
    _blocks[index] = cur.copyWith(
      kind: OutlineBlockKind.divider,
      text: '',
      indent: 0,
      secondaryText: '',
      dividerMarker: cur.text.trim(),
    );
    if (index == _blocks.length - 1 || !_blocks.any((b) => b.isTextual)) {
      _blocks.insert(
        index + 1,
        OutlineBlock(kind: OutlineBlockKind.paragraph),
      );
    }
    _bufferVersion++;
    _onBlockContentChanged(headings: false);
    _markDirty();
    _notify();
  }

  /// Splits multi-line pasted text into separate blocks cleanly so headings,
  /// list items, and paragraphs never retain raw embedded newlines.
  /// If the pasted text looks like Markdown (`isMarkdown`), parses it into
  /// structured [OutlineBlock]s in a single undoable step.
  void insertMultilineText(int index, String text, int cursorOffset) {
    if (readOnly || index < 0 || index >= _blocks.length) return;
    final cur = _blocks[index];
    final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = normalized.split('\n');
    if (lines.length <= 1) {
      updateBlockText(index, normalized, cursorOffset: cursorOffset);
      return;
    }

    if (cur.kind == OutlineBlockKind.paragraph && isMarkdown(normalized)) {
      final parsed = parseOutlineMarkdown(normalizePastedMarkdown(normalized));
      if (parsed.isNotEmpty) {
        _pushUndo(null);
        _blocks[index] = parsed.first.copyWith(id: cur.id);
        if (parsed.length > 1) {
          _blocks.insertAll(index + 1, parsed.sublist(1));
        }
        var last = _blocks[index + parsed.length - 1];
        if (!_blocks.any((b) => b.isTextual)) {
          last = OutlineBlock(kind: OutlineBlockKind.paragraph);
          _blocks.add(last);
        }
        _focusedBlockId = last.isTextual ? last.id : null;
        _pendingFocusOffset = last.isTextual ? last.text.length : -1;
        if (last.isTextual) _focusRequestSeq++;
        _bufferVersion++;
        _slashTrigger = null;
        _wikiTrigger = null;
        _onBlockContentChanged();
        _markDirty();
        _notify();
        return;
      }
    }
    final safeCursor = cursorOffset.clamp(0, text.length);
    final beforeCursorNorm = text
        .substring(0, safeCursor)
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
    final cursorLineIdx =
        '\n'.allMatches(beforeCursorNorm).length.clamp(0, lines.length - 1);
    final lastNl = beforeCursorNorm.lastIndexOf('\n');
    final cursorCol = (lastNl < 0
            ? beforeCursorNorm.length
            : beforeCursorNorm.length - lastNl - 1)
        .clamp(0, lines[cursorLineIdx].length);

    _pushUndo(null);
    _blocks[index] = cur.copyWith(text: lines.first);
    final nextKind = cur.isList ? cur.kind : OutlineBlockKind.paragraph;
    final nextIndent = cur.isList ? cur.indent : 0;
    final inserted = <OutlineBlock>[];
    for (var i = 1; i < lines.length; i++) {
      inserted.add(
        OutlineBlock(kind: nextKind, indent: nextIndent, text: lines[i]),
      );
    }
    _blocks.insertAll(index + 1, inserted);
    final targetBlock =
        cursorLineIdx == 0 ? _blocks[index] : inserted[cursorLineIdx - 1];
    _focusedBlockId = targetBlock.id;
    _pendingFocusOffset = cursorCol;
    _bufferVersion++;
    _slashTrigger = null;
    _wikiTrigger = null;
    _onBlockContentChanged();
    _markDirty();
    _notify();
  }

  void insertBlockAfter(
    int index, {
    OutlineBlockKind kind = OutlineBlockKind.paragraph,
    int indent = 0,
    String text = '',
    bool focus = true,
  }) {
    if (readOnly) return;
    _pushUndo(null);
    final insertAt = (index + 1).clamp(0, _blocks.length);
    final nb = kind == OutlineBlockKind.table
        ? OutlineBlock(
            kind: OutlineBlockKind.table,
            rows: [
              ['Column 1', 'Column 2', 'Column 3'],
              ['', '', ''],
            ],
            alignments: const [
              TableColumnAlign.left,
              TableColumnAlign.left,
              TableColumnAlign.left,
            ],
          )
        : OutlineBlock(kind: kind, indent: indent, text: text);
    _blocks.insert(insertAt, nb);
    if (focus) {
      _focusedBlockId = nb.id;
      _pendingFocusOffset = text.length;
      _focusRequestSeq++;
    }
    _bufferVersion++;
    _onBlockContentChanged();
    _markDirty();
    _notify();
  }

  void splitBlockAt(int index, int offset) {
    if (readOnly || index < 0 || index >= _blocks.length) return;
    splitBlockAtWithText(index, _blocks[index].text, offset);
  }

  void splitBlockAtWithText(int index, String text, int offset) {
    if (readOnly || index < 0 || index >= _blocks.length) return;
    final cur = _blocks[index];
    // Pressing Enter on an empty list item exits the list to paragraph.
    if (cur.isList && text.isEmpty) {
      _pushUndo(null);
      if (cur.indent > 0) {
        _blocks[index] = cur.copyWith(text: '', indent: cur.indent - 1);
      } else {
        _blocks[index] = cur.copyWith(
          kind: OutlineBlockKind.paragraph,
          indent: 0,
          text: '',
        );
      }
      _focusedBlockId = cur.id;
      _pendingFocusOffset = 0;
      _bufferVersion++;
      _onBlockContentChanged();
      _markDirty();
      _notify();
      return;
    }
    final safeOff = offset.clamp(0, text.length);
    final left = text.substring(0, safeOff);
    final right = text.substring(safeOff);
    if (cur.kind == OutlineBlockKind.paragraph &&
        _kDividerSyntaxRe.hasMatch(left)) {
      _pushUndo(null);
      _blocks[index] = cur.copyWith(
        kind: OutlineBlockKind.divider,
        text: '',
        indent: 0,
        secondaryText: '',
        dividerMarker: left.trim(),
      );
      final nb = OutlineBlock(kind: OutlineBlockKind.paragraph, text: right);
      _blocks.insert(index + 1, nb);
      _focusedBlockId = nb.id;
      _pendingFocusOffset = 0;
      _bufferVersion++;
      _slashTrigger = null;
      _wikiTrigger = null;
      _onBlockContentChanged();
      _markDirty();
      _notify();
      return;
    }
    final nextKind = cur.isList ? cur.kind : OutlineBlockKind.paragraph;
    final nextIndent = cur.isList ? cur.indent : 0;

    _pushUndo(null);
    _blocks[index] = cur.copyWith(text: left);
    final nb = OutlineBlock(kind: nextKind, indent: nextIndent, text: right);
    _blocks.insert(index + 1, nb);
    _focusedBlockId = nb.id;
    _pendingFocusOffset = 0;
    _bufferVersion++;
    _slashTrigger = null;
    _wikiTrigger = null;
    _onBlockContentChanged();
    _markDirty();
    _notify();
  }

  void mergeWithPreviousBlock(int index) {
    if (readOnly || index < 0 || index >= _blocks.length) return;
    final cur = _blocks[index];
    if (cur.isList && cur.indent > 0) {
      outdentBlock(index);
      return;
    }
    if (cur.kind != OutlineBlockKind.paragraph) {
      convertBlockKind(index, OutlineBlockKind.paragraph);
      return;
    }
    if (index == 0) {
      if (cur.text.isEmpty &&
          _blocks.length > 1 &&
          _blocks.skip(1).any((b) => b.isTextual)) {
        _pushUndo(null);
        _blocks.removeAt(0);
        final next = _blocks.firstWhere((b) => b.isTextual);
        _focusedBlockId = next.id;
        _pendingFocusOffset = 0;
        _focusRequestSeq++;
        _bufferVersion++;
        _onBlockContentChanged();
        _markDirty();
        _notify();
      }
      return;
    }
    final prev = _blocks[index - 1];
    if (!prev.isTextual) {
      if (prev.kind == OutlineBlockKind.divider ||
          prev.kind == OutlineBlockKind.toc) {
        _pushUndo(null);
        _blocks.removeAt(index - 1);
        _focusedBlockId = cur.id;
        _pendingFocusOffset = 0;
        _focusRequestSeq++;
        _bufferVersion++;
        _onBlockContentChanged();
        _markDirty();
        _notify();
        return;
      }
      if (cur.text.isEmpty) {
        final hasOtherTextual = _blocks.asMap().entries.any(
          (e) => e.key != index && e.value.isTextual,
        );
        if (hasOtherTextual) {
          deleteBlock(index);
        }
      }
      return;
    }
    _pushUndo(null);
    final joinAt = prev.text.length;
    _blocks[index - 1] = prev.copyWith(text: '${prev.text}${cur.text}');
    _blocks.removeAt(index);
    _focusedBlockId = prev.id;
    _pendingFocusOffset = joinAt;
    _bufferVersion++;
    _onBlockContentChanged();
    _markDirty();
    _notify();
  }

  void deleteBlock(int index) {
    if (readOnly || index < 0 || index >= _blocks.length) return;
    _pushUndo(null);
    if (_blocks.length == 1) {
      _blocks[0] = OutlineBlock(kind: OutlineBlockKind.paragraph);
      _focusedBlockId = _blocks[0].id;
      _pendingFocusOffset = 0;
      _focusRequestSeq++;
    } else {
      _blocks.removeAt(index);
      if (!_blocks.any((b) => b.isTextual)) {
        final trailing = OutlineBlock(kind: OutlineBlockKind.paragraph);
        _blocks.add(trailing);
        _focusedBlockId = trailing.id;
        _pendingFocusOffset = 0;
        _focusRequestSeq++;
      } else {
        final target = (index - 1).clamp(0, _blocks.length - 1);
        final targetBlock = _blocks[target];
        if (targetBlock.isTextual) {
          _focusedBlockId = targetBlock.id;
          _pendingFocusOffset = targetBlock.text.length;
          _focusRequestSeq++;
        } else {
          OutlineBlock? nearestTextual;
          for (var dist = 1; dist < _blocks.length; dist++) {
            final before = target - dist;
            if (before >= 0 && _blocks[before].isTextual) {
              nearestTextual = _blocks[before];
              break;
            }
            final after = target + dist;
            if (after < _blocks.length && _blocks[after].isTextual) {
              nearestTextual = _blocks[after];
              break;
            }
          }
          _focusedBlockId = nearestTextual?.id;
          _pendingFocusOffset =
              nearestTextual != null ? nearestTextual.text.length : -1;
          if (nearestTextual != null) _focusRequestSeq++;
        }
      }
    }
    _bufferVersion++;
    _onBlockContentChanged();
    _markDirty();
    _notify();
  }

  void duplicateBlock(int index) {
    if (readOnly || index < 0 || index >= _blocks.length) return;
    final cur = _blocks[index];
    _pushUndo(null);
    final copy = cur.copyWith(
      id: null,
      rows: [for (final r in cur.rows) List<String>.from(r)],
      alignments: List<TableColumnAlign>.from(cur.alignments),
    );
    _blocks.insert(
      index + 1,
      OutlineBlock(
        kind: copy.kind,
        text: copy.text,
        indent: copy.indent,
        checked: copy.checked,
        collapsed: copy.collapsed,
        secondaryText: copy.secondaryText,
        calloutVariant: copy.calloutVariant,
        language: copy.language,
        rows: copy.rows,
        alignments: copy.alignments,
        url: copy.url,
        metaName: copy.metaName,
        metaMime: copy.metaMime,
        metaSize: copy.metaSize,
        imageWidth: copy.imageWidth,
        imageAlign: copy.imageAlign,
        imagePxWidth: copy.imagePxWidth,
        imagePxHeight: copy.imagePxHeight,
        listStart: copy.listStart,
        listMarker: copy.listMarker,
        quoteDepth: copy.quoteDepth,
        dividerMarker: copy.dividerMarker,
      ),
    );
    _bufferVersion++;
    _onBlockContentChanged();
    _markDirty();
    _notify();
  }

  void moveBlock(int oldIndex, int newIndex) {
    if (readOnly || oldIndex < 0 || oldIndex >= _blocks.length) return;
    var target = newIndex;
    if (target > oldIndex) target -= 1;
    target = target.clamp(0, _blocks.length - 1);
    if (target == oldIndex) return;
    _pushUndo(null);
    final item = _blocks.removeAt(oldIndex);
    _blocks.insert(target, item);
    _bufferVersion++;
    _onBlockContentChanged();
    _markDirty();
    _notify();
  }

  void indentBlock(int index) {
    if (readOnly || index < 0 || index >= _blocks.length) return;
    final cur = _blocks[index];
    if (!cur.isList || cur.indent >= 5) return;
    _pushUndo(null);
    _blocks[index] = cur.copyWith(indent: cur.indent + 1);
    _markDirty();
    _notify();
  }

  void outdentBlock(int index) {
    if (readOnly || index < 0 || index >= _blocks.length) return;
    final cur = _blocks[index];
    if (!cur.isList || cur.indent <= 0) return;
    _pushUndo(null);
    _blocks[index] = cur.copyWith(indent: cur.indent - 1);
    _markDirty();
    _notify();
  }

  // ---------------------------------------------------------------------------
  // Table Operations
  // ---------------------------------------------------------------------------

  void updateTableCell(int blockIndex, int row, int col, String value) {
    if (readOnly || blockIndex < 0 || blockIndex >= _blocks.length) return;
    final cur = _blocks[blockIndex];
    if (cur.kind != OutlineBlockKind.table) return;
    if (row < 0 || row >= cur.rows.length || col < 0 || col >= cur.rows[row].length) {
      return;
    }
    if (cur.rows[row][col] == value) return;
    final prevStatus = _saveStatus;
    final prevCanUndo = canUndo;
    final prevCanRedo = canRedo;
    _pushUndo('tbl-${cur.id}');
    final nextRows = [for (final r in cur.rows) List<String>.from(r)];
    nextRows[row][col] = value;
    _blocks[blockIndex] = cur.copyWith(rows: nextRows);
    _onBlockContentChanged(headings: false);
    _markDirty();
    if (_findOpen ||
        prevStatus != _saveStatus ||
        prevCanUndo != canUndo ||
        prevCanRedo != canRedo) {
      _notify();
    }
  }

  void addTableRow(int blockIndex) {
    if (readOnly || blockIndex < 0 || blockIndex >= _blocks.length) return;
    final cur = _blocks[blockIndex];
    if (cur.kind != OutlineBlockKind.table) return;
    final cols = cur.rows.isEmpty ? 2 : cur.rows.first.length;
    _pushUndo(null);
    final nextRows = [
      for (final r in cur.rows) List<String>.from(r),
      List<String>.filled(cols, ''),
    ];
    _blocks[blockIndex] = cur.copyWith(rows: nextRows);
    _bufferVersion++;
    _onBlockContentChanged(headings: false);
    _markDirty();
    _notify();
  }

  void removeTableRow(int blockIndex, int row) {
    if (readOnly || blockIndex < 0 || blockIndex >= _blocks.length) return;
    final cur = _blocks[blockIndex];
    if (cur.kind != OutlineBlockKind.table ||
        cur.rows.length <= 2 ||
        row <= 0 ||
        row >= cur.rows.length) {
      return;
    }
    _pushUndo(null);
    final nextRows = [for (final r in cur.rows) List<String>.from(r)]
      ..removeAt(row);
    _blocks[blockIndex] = cur.copyWith(rows: nextRows);
    _bufferVersion++;
    _onBlockContentChanged(headings: false);
    _markDirty();
    _notify();
  }

  void addTableColumn(int blockIndex) {
    if (readOnly || blockIndex < 0 || blockIndex >= _blocks.length) return;
    final cur = _blocks[blockIndex];
    if (cur.kind != OutlineBlockKind.table) return;
    _pushUndo(null);
    final nextRows = [
      for (var r = 0; r < cur.rows.length; r++)
        [...cur.rows[r], r == 0 ? 'Column ${cur.rows[r].length + 1}' : ''],
    ];
    final nextAligns = [...cur.alignments, TableColumnAlign.left];
    _blocks[blockIndex] = cur.copyWith(rows: nextRows, alignments: nextAligns);
    _bufferVersion++;
    _onBlockContentChanged(headings: false);
    _markDirty();
    _notify();
  }

  void removeTableColumn(int blockIndex, int col) {
    if (readOnly || blockIndex < 0 || blockIndex >= _blocks.length) return;
    final cur = _blocks[blockIndex];
    if (cur.kind != OutlineBlockKind.table ||
        cur.rows.isEmpty ||
        cur.rows.first.length <= 1 ||
        col < 0 ||
        col >= cur.rows.first.length) {
      return;
    }
    _pushUndo(null);
    final nextRows = [
      for (final r in cur.rows)
        [
          for (var c = 0; c < r.length; c++)
            if (c != col) r[c],
        ],
    ];
    final nextAligns = [
      for (var c = 0; c < cur.alignments.length; c++)
        if (c != col) cur.alignments[c],
    ];
    _blocks[blockIndex] = cur.copyWith(rows: nextRows, alignments: nextAligns);
    _bufferVersion++;
    _onBlockContentChanged(headings: false);
    _markDirty();
    _notify();
  }

  void cycleTableColumnAlign(int blockIndex, int col) {
    if (readOnly || blockIndex < 0 || blockIndex >= _blocks.length) return;
    final cur = _blocks[blockIndex];
    if (cur.kind != OutlineBlockKind.table) return;
    final cols = cur.rows.isEmpty ? 0 : cur.rows.first.length;
    if (col < 0 || col >= cols) return;
    _pushUndo(null);
    final nextAligns = List<TableColumnAlign>.generate(
      cols,
      (c) => c < cur.alignments.length ? cur.alignments[c] : TableColumnAlign.left,
    );
    nextAligns[col] = nextAligns[col].next;
    _blocks[blockIndex] = cur.copyWith(alignments: nextAligns);
    _markDirty();
    _notify();
  }

  Future<void> insertSubPageEmbed(int afterIndex, String childTitle) async {
    final pageId = _activePage?.id;
    if (readOnly || pageId == null) return;
    final child = await createPage(
      parentId: pageId,
      title: childTitle,
      openAfter: false,
    );
    if (child == null || _disposed || _activePage?.id != pageId) return;
    _pushUndo(null);
    final idx = (afterIndex + 1).clamp(0, _blocks.length);
    _blocks.insert(
      idx,
      OutlineBlock(
        kind: OutlineBlockKind.embed,
        url: child.id,
        metaName: child.title,
        text: '',
      ),
    );
    if (idx == _blocks.length - 1) {
      _blocks.insert(
        idx + 1,
        OutlineBlock(kind: OutlineBlockKind.paragraph),
      );
    }
    _bufferVersion++;
    _onBlockContentChanged();
    _markDirty();
    _notify();
  }

  // ---------------------------------------------------------------------------
  // Find & Replace
  // ---------------------------------------------------------------------------

  void setFindOpen(bool open) {
    if (_findOpen == open) return;
    _findOpen = open;
    if (!open) {
      _findQuery = '';
      _findMatches = const [];
      _findActiveIndex = 0;
    } else {
      _recomputeFindMatches();
    }
    _notify();
  }

  void setFindQuery(String q) {
    _findQuery = q;
    _recomputeFindMatches();
    _notify();
  }

  void _recomputeFindMatches() {
    final rawNeedle = _findQuery.trim();
    if (rawNeedle.isEmpty) {
      _findMatches = const [];
      _findActiveIndex = 0;
      return;
    }
    final pattern = RegExp(RegExp.escape(rawNeedle), caseSensitive: false);
    final hits = <OutlineFindMatch>[];
    for (var i = 0; i < _blocks.length; i++) {
      final b = _blocks[i];
      if (b.kind == OutlineBlockKind.table) {
        for (var r = 0; r < b.rows.length; r++) {
          final row = b.rows[r];
          for (var c = 0; c < row.length; c++) {
            final cell = row[c];
            if (cell.isEmpty) continue;
            for (final m in pattern.allMatches(cell)) {
              if (m.start == m.end) continue;
              hits.add(
                OutlineFindMatch(
                  blockIndex: i,
                  start: m.start,
                  end: m.end,
                  field: OutlineFindField.tableCell,
                  tableRow: r,
                  tableColumn: c,
                ),
              );
            }
          }
        }
        continue;
      }
      for (final field in _outlineFindFieldsForBlock(b)) {
        final hay = _outlineFindFieldText(b, field);
        if (hay.isEmpty) continue;
        for (final m in pattern.allMatches(hay)) {
          if (m.start == m.end) continue;
          hits.add(
            OutlineFindMatch(
              blockIndex: i,
              start: m.start,
              end: m.end,
              field: field,
            ),
          );
        }
      }
    }
    _findMatches = hits;
    if (_findActiveIndex >= hits.length) _findActiveIndex = 0;
    if (_findActiveIndex < 0) _findActiveIndex = hits.isEmpty ? 0 : hits.length - 1;
  }

  OutlineFindMatch? nextFindMatch() {
    if (_findMatches.isEmpty) return null;
    _findActiveIndex = (_findActiveIndex + 1) % _findMatches.length;
    _notify();
    return _findMatches[_findActiveIndex];
  }

  OutlineFindMatch? prevFindMatch() {
    if (_findMatches.isEmpty) return null;
    _findActiveIndex =
        (_findActiveIndex - 1 + _findMatches.length) % _findMatches.length;
    _notify();
    return _findMatches[_findActiveIndex];
  }

  void replaceActiveMatch(String replacement) {
    if (readOnly || _findMatches.isEmpty) return;
    final m = _findMatches[_findActiveIndex.clamp(0, _findMatches.length - 1)];
    if (m.blockIndex < 0 || m.blockIndex >= _blocks.length) return;
    final b = _blocks[m.blockIndex];
    OutlineBlock updated;
    if (m.field == OutlineFindField.tableCell) {
      if (b.kind != OutlineBlockKind.table ||
          m.tableRow < 0 ||
          m.tableRow >= b.rows.length ||
          m.tableColumn < 0 ||
          m.tableColumn >= b.rows[m.tableRow].length) {
        return;
      }
      final source = b.rows[m.tableRow][m.tableColumn];
      if (m.start < 0 || m.end < m.start || m.end > source.length) return;
      _pushUndo(null);
      final next =
          '${source.substring(0, m.start)}$replacement${source.substring(m.end)}';
      final rows = [
        for (var r = 0; r < b.rows.length; r++)
          r == m.tableRow
              ? [
                  for (var c = 0; c < b.rows[r].length; c++)
                    c == m.tableColumn ? next : b.rows[r][c],
                ]
              : List<String>.of(b.rows[r]),
      ];
      updated = b.copyWith(rows: rows);
      _blocks[m.blockIndex] = updated;
    } else {
      final source = _outlineFindFieldText(b, m.field);
      if (m.start < 0 || m.end < m.start || m.end > source.length) return;
      _pushUndo(null);
      final next =
          '${source.substring(0, m.start)}$replacement${source.substring(m.end)}';
      _blocks[m.blockIndex] = _outlineFindWithFieldText(b, m.field, next);
    }
    _bufferVersion++;
    _onBlockContentChanged();
    _markDirty();
    _notify();
  }

  void replaceAllMatches(String replacement) {
    if (readOnly) return;
    final needle = _findQuery.trim();
    if (needle.isEmpty) return;
    final re = RegExp(RegExp.escape(needle), caseSensitive: false);
    var changed = false;
    final nextBlocks = List<OutlineBlock>.of(_blocks);
    for (var i = 0; i < nextBlocks.length; i++) {
      final b = nextBlocks[i];
      var updated = b;
      var blockChanged = false;
      if (b.kind == OutlineBlockKind.table) {
        final rows = <List<String>>[];
        for (final row in b.rows) {
          final nextRow = <String>[];
          for (final cell in row) {
            final next = cell.replaceAll(re, replacement);
            if (next != cell) blockChanged = true;
            nextRow.add(next);
          }
          rows.add(nextRow);
        }
        if (blockChanged) {
          updated = b.copyWith(rows: rows);
          changed = true;
        }
      } else {
        for (final field in _outlineFindFieldsForBlock(b)) {
          final source = _outlineFindFieldText(b, field);
          final next = source.replaceAll(re, replacement);
          if (next != source) {
            updated = _outlineFindWithFieldText(updated, field, next);
            blockChanged = true;
            changed = true;
          }
        }
      }
      if (blockChanged) nextBlocks[i] = updated;
    }
    if (!changed) return;
    _pushUndo(null);
    _blocks = nextBlocks;
    _bufferVersion++;
    _onBlockContentChanged();
    _markDirty();
    _notify();
  }
}
