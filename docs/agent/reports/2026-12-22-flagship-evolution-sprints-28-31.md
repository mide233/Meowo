# Meowo Flagship Evolution — Sprints 28–31 Delivery Report

- **Date**: 2026-12-22
- **Branch**: `feat/flagship-evolution` (local commits only — not pushed or published)
- **Schema**: Schema v3 (100% additive; zero schema or C ABI breaking changes; backward-compatible read-only v2 `.meowo` support intact)
- **APK Size (`arm64-v8a` Release)**: **36.8 MB** (13.2 MB below the `< 50 MB` lightweight ceiling)

---

## 1. Delivered Capabilities (Sprints 28–31)

### Sprint 28 — Unified Actionable Knowledge Engine (`c7a648c`)
- **Embedded Markdown Task Harvester** (`apps/meowo/lib/features/todo/embedded_task_harvester.dart`):
  - Fenced-code-safe `- [ ]` / `- [x]` extraction across open tabs (`peekReaderPage`), closed Notes / Infinite Study Boards / Book Note Pages, and Memos (100% read-only safe).
  - O(1) `EmbeddedTaskHarvestCache` keyed by `(workspaceEpoch, docId, updatedAt)`, now shared across `TodoScreen` and `CommandPalette` via `WorkspaceController.embeddedTaskCache`.
  - Verified bidirectional checkbox toggle (`toggleVerifiedMarkdownTaskAt`) with `EditorController.syncExternalPage` to prevent stale `_pageCache` reverts, plus exact source jump (`openEmbeddedTaskSource`) that auto-unfolds Mindmap ancestors and centers the card.
- **Today Study Cockpit & "From Notes" Filter** (`study_cockpit_strip.dart`, `todo_screen.dart`):
  - My Day cockpit surfacing FSRS-5 due cards + streak, Note & Memo open tasks, and Continue Reading shortcut.
  - Dedicated **"From Notes"** (`来自笔记`) filter view with 2-way 44dp checkboxes, visibility-gated listeners (zero FFI when hidden in `IndexedStack`), and unified search.

### Sprint 29 — Mindmap Active-Recall Presentation Studio & 1-Tap FSRS-5 Quiz (`e9ed193`)
- **Active-Recall Tour & Feynman Veil** (`mindmap_presentation.dart`, `mindmap_presentation_overlay.dart`):
  - Cycle-safe pre-order DFS walkthrough (`buildMindmapTour`) with exact breadcrumbs and O(1) `PathFillType.evenOdd` spotlight dimming on Impeller.
  - 100% opaque, cheat-proof `"Tap to recall"` Feynman veil cards covering direct children until revealed (`Space` / `→` / tap), strictly pan/pinch isolated (`CanvasInteractionPolicy.presentation`), cleanly decoupled from `_focusMode` with first-press `Escape` / Android Back exit and safe-area-aware camera framing (`focusWorldRect`).
- **1-Tap Branch-to-FSRS-5 Quiz** (`synthesizeMindmapQuizDrafts`):
  - Generates structural Parent→Children recall cards AND code/LaTeX/wiki-link-protected `{{c1::...}}` Cloze cards from `**key terms**`, deduplicating idempotently up to 5,000 existing deck cards with floating SnackBar (`Study Now`) clearing the bottom HUD.

### Sprint 30 — Pro Ink Studio 2.0 (`76c6f05`)
- **Fluid Writing Gestures** (`ink_gestures.dart`):
  - **Scribble-to-Erase**: PCA orientation-invariant back-and-forth scribble detector with hairpin turnaround angle (`> 104°`), compactness (`minor <= min(95, major * 0.65)`), and self-intersection guards that strictly reject cursive (`"mmmm"`), uppercase `M`/`W`/`Z`, figure-8s, and double-circled phrases; strictly non-highlighter & non-tape; protects Mindmap connectors & Study Tape strips; single-step Undo restores all erased strokes.
  - **Smart Straight-Line Highlighter**: snaps near-horizontal & near-vertical highlighter bands (`±8°`, including fast 2-point flicks) cleanly on lift while leaving curves/diagonals freeform.
  - **Calligraphic Tail Velocity Taper**: smooth quadratic exit taper on Fountain & Brush pens.
  - Shared `postProcessCompletedStroke` wired uniformly across `CanvasView`, `ZoomWindowPanel`, and `ReaderScrollView` (Continuous Scroll PDF/EPUB).
  - Global workspace preferences (`editor.scribbleToErase`, `editor.smartStraightHighlighter`, read-only safe) exposed via scrollable Quick Brush Sheet switches.
- **Smart Diagramming Shapes & 1-Tap Lasso Stroke Style**:
  - Extended `ShapeKind` (`ink_geometry.dart`) with `doubleArrow`, `roundedRect`, `diamond`, and `triangle` (equilateral on Shift-constrain) stored as standard Schema v2 polylines (100% WYSIWYG across Canvas, Thumbnails, PNG, and native Vector PDF export).
  - Selection Floating Pill expanded with accessible 40dp/44dp 1-tap Ink Color & Width bar (`AppColors.penPalette` / `AppColors.highlighterPalette`, `highlighterOnly` mixed-selection safety).
  - Declarative `CanvasInteractionPolicy` (`annotate` / `reader` / `presentation`) wired across `CanvasView`.

### Sprint 31 — Universal Command & Jump Studio (`Ctrl+K` 2.0) & Milestone Gate
- **Fuzzy Ranking & Prefix Engine** (`command_palette_engine.dart`):
  - Unicode/CJK-safe (including UTF-16 case-fold expansion safety for Turkish `İ`), multi-token + cross-field fuzzy scorer with `>` (Actions), `#` (Active-Doc Outline & Bookmarks), `?` (FSRS-5 Flashcards), and `@` (Unified Tasks + Embedded Note Tasks) prefix routing.
- **Mobile & Desktop 1-Tap Command Studio** (`command_palette.dart`, `home_chrome.dart`):
  - 1-tap `⚡` Quick Jump button in `MeowoHomeTopBar` (compact 360@200%-safe layout across Library, To Do, Memos) plus `Ctrl+K` / `Cmd+K` with re-entrancy guard, CJK IME composing guard, O(1) hover/arrow memoization, lazy outline/card/task loading, debounced memo query, safe `flush()` on reader layout/mode toggles, `StudyReviewScreen(initialDeck: ...)` deep-jump, and clean Image Occlusion & Markdown preview formatting.

---

## 2. Verification & Benchmark Evidence (2026-12-22)

- **Full Automated Gate (`scripts/verify.sh --bench`)**: **EXIT 0**
  - Android bridge static checks: **PASS**
  - C++23 Build (Linux & Android `arm64-v8a`): **0 warnings**
  - C++ CTest / GTest (`meowo_core_tests`): **159/159 PASS**
  - `flutter gen-l10n` + `flutter analyze`: **0 issues**
  - Flutter Unit & Widget Suite: **721/721 PASS**
  - Release Native Core Benchmarks:
    - `open_500_page_doc_ms`: **3.96 ms**
    - `load_empty_page_in_500_doc_ms`: **0.35 ms**
    - `load_20k_strokes_packed_ms`: **75.69 ms** (`3.26 MiB` packed)
    - `save_single_element_avg_ms`: **5.43 ms**
    - `rss_after_500_pages_mib`: **12.20 MiB**
    - `extract_64mib_asset_ms`: **66.34 ms**
- **Android `arm64-v8a` Release APK**: **36.8 MB** (`--verify-only` PASS, `< 50 MB`)
- **Real-Device Visual & Logcat Verification (Google Pixel 3 XL, Android 15, `8AFY0K01A`)**:
  - Cold start: **582–643 ms**; `logcat`: **0 FATAL / FlutterError / Unhandled Exception**.
  - Verified live screenshots across: Today Study Cockpit & From Notes view (Sprint 28), Mindmap Spotlight + opaque Feynman Veils + floating Quiz SnackBar (Sprint 29), Quick Brush Sheet switches + Smart Straight-Line Highlighter snap (Sprint 30), and Home Top Bar `⚡` button + Command Palette 2.0 `全部`/`? 卡片`/`@ 待办` live filtering (Sprint 31).
- **Limitations (Unchanged)**: Verified on single Pixel 3 XL Android 15 device; other OEMs/Android versions and physical Windows host build remain unverified; APK is locally signed for internal testing only (not pushed or published).
