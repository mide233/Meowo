# Meowo Flagship Evolution — Sprints 14–20 Delivery Report

- **Date**: 2026-12-22
- **Branch**: `feat/flagship-evolution` (local commits only; unpushed, unpublished)
- **Baseline**: Sprints 1–13 (`8f9465c`, `docs/agent/reports/2026-12-22-flagship-evolution-sprints-1-13.md`)
- **Schema & Binary**: Document & Workspace Schema v3 (zero breaking changes; backward-compatible read of v2 `.meowo`), Android `arm64-v8a` Release APK **36.0 MB** (`< 50 MB` budget).

---

## Executive Summary

Across Sprints 14–20, Meowo unified **Obsidian-class Knowledge Graph & Bidirectional Wiki-Links**, **Craft-class Instant Link Peek**, and **MarginNote / LiquidText-class Visual Study Boards** directly on top of its 120Hz Ink Engine, native MuPDF PDF/EPUB Reader, and offline SM-2 Flashcards — with **0 new third-party dependencies** and **< 0.3 MB** APK delta.

Every sprint passed an independent read-only subagent code & UX audit (fixing all P0/P1 findings before commit), full Linux & Android C++23 zero-warning builds, full GTest & Flutter suites, and live visual verification on a real **Google Pixel 3 XL (`8AFY0K01A`, Android 15 / API 35)**.

---

## Delivered Capabilities by Sprint

| Sprint | Commit | Flagship Capabilities | Audit Hardening Highlights |
|---|---|---|---|
| **Sprint 14** | `658407f` | **Interactive Local Knowledge Graph** (`get_knowledge_graph` read-only C++ op + 60fps damped force-directed Flutter canvas with airy constellation spacing, halo label pass, 1-hop neighborhood highlight, and direct jump card) + **Inline `[[Wiki-Link]]` Autocomplete** (`WikiLinkSuggestionBar`) across Markdown dialog, inline canvas text, and Memos. | Per-category fair `maxNodes` budgets + truthful `truncated`, bounded 512 KiB `search_text` scan, pinch-teleport fix, `RepaintBoundary` + real `shouldRepaint`, `Characters` emoji-safe truncation, shared narrow-phone top bar wiring. |
| **Sprint 15** | `fd51113` | **Clickable Bidirectional `[[Wiki-Link]]` Navigation** in `MeowoRichMarkdownView` (Memos, Memo Detail, Flashcards) + **Inbound `[[Wiki-Link]]` Backlinks** (`list_document_backlinks` returning `mentioningDocuments` & `counts.mentions`) + **1-Hop Local Ego-Graph** (`initialLocalOnly`, 1-tap button inside `BacklinksInspectorTab`). | RFC-3986 `(` `)` percent-encoding, escaped-backtick/math isolation, interactive task-line wiki-links, `_saveSync()` gate, deduplicated `sourceRef`+mention memo counting, self-canvas exclusion, re-entrancy guard. |
| **Sprint 16** | `a542c09` | **Interactive Canvas `[[Wiki-Link]]` Pills** (seamless rounded warm-amber pills with monochrome `→` arrow in `markdown_text.dart`, hit-testing in paged/infinite/rotated text boxes/tables/Reader scroll mode) + **Atomic Rename-Safe Refactoring** (`rename_document` atomically updates `[[Old]]`, `[[Old|Alias]]`, and `source_ref_json $.documentTitle` across memos, flashcards, todos, and mentioning `.meowo` docs while preserving code & math spans). | `EditorScreen._rename` routed through `WorkspaceController`, `updatedDocumentIds` targeted reload + Undo stack clear, degree-to-radian rotated hit-test fix, 256B UTF-8 `sourceRef.documentTitle` truncation, exact-run backtick & `$...$`/`$$...$$` math preservation, ambiguous duplicate title guard, same-line `TextBox` pill merging. |
| **Sprint 17** | `b31db70` | **Page-Anchored Deep Wiki-Links (`[[Title#pN]]`)** across C++ Graph/Backlinks/Rename & Dart rendering (`→ Title · p.N`, preserving literal `#` titles like `C# Basics` & `Sprint #p2`) + **Glass Wiki-Link Peek Sheet** (`showWikiLinkPeekSheet`: live page preview, Open, Split View, Copy Link, 1-tap Create) + **1-Tap Copy Page Link** in Annotate & Reader More menus. | Narrow phone (`< 680dp`) hides Split View cleanly (`kSplitScreenMinWidth`), zombie `secondaryTab` fix in `_activateController`, read-only `ReaderScrollViewState.currentAnchorIndex`, pre-mount `goToPage` + `ensureForegroundResources` + previous split flush, live open-tab preview & infinite badge hiding, literal `#p2` exact-match priority. |
| **Sprint 18** | `e3f9900` | **"Liquid Study Board"** — **1-Tap Pin Excerpt to Study Board** from Reader `TextSelectionBar` (auto-creates/reuses dot-grid Infinite Study Board & opens Split View on wide viewports, masonry non-overlapping layout with `[[Book#pN]]` headers) + **Live Auto-Routing Cubic Bézier Connector Arrows** (`StrokeElement.fromElementId`/`toElementId`, live 120Hz re-routing on move/rotate/scale/edit, MPK1 roundtrip) + **1-Tap Topological Synthesis Outline & Batch SM-2 Flashcards**. | `_pinningExcerpt` re-entrancy lock, 500B UTF-8 board title fitting, C++ `safe_id` & self-loop & non-stroke validation, `StrokeElement.scaled` binding preservation, standalone-connector transform detach, cascade-delete on endpoint removal (1-step Undo), cluster duplicate rebinding, WCAG AA paper-calibrated connector color, anchored Close `X` in `TextSelectionBar`. |
| **Sprint 19** | `6738321` | **Interactive PDF/EPUB Visual Region Snapshot → Study Board** (`showBookRegionSnapshotDialog` + native MuPDF 2.5× cropped RGBA → PNG streamed via 1 MiB `addAssetFromFile`, framed `ImageElement` + docked `[[Book#pN]]` caption) + **1-Tap Mindmap DAG / Masonry Auto-Arrange** (`autoArrangeSelectedCards` with atomic live arrow re-routing & 1-step Undo). | Ref-counted `pageImage.clone()` disposed in dialog `State.dispose()` (eliminating exit-animation use-after-dispose), 4096px single-axis & area bounds for A0/poster PDFs, exact MuPDF page dimensions immune to CropBox/rotation drift, encrypted PDF gating, orphan asset cleanup, visual Image+Caption pair cohesion, paged-note bounds clamping, 360dp@200% & 640×360 landscape `Wrap` layout. |
| **Sprint 20** | *(HEAD)* | **Bidirectional Exact-Region Back-Jump (`[[Book#pN@l,t,r,b]]`)** — visual Study Board clips embed normalized percentage bounds; tapping back-jumps to the exact page, centers/zooms via `revealPagePoint`, and pulses a transient 1.8s amber focus halo over the original PDF/EPUB diagram (zero document mutation, full C++ Graph/Backlinks/Rename preservation) + **Milestone Docs Sync**. | Strict `0..100` `l<r`/`t<b` validation in both C++ & Dart, clean `Title · p.N` pill hiding raw coords, `initState`+`didUpdateWidget`+listener halo observation, exact un-margined page coordinates. |

---

## Verification Evidence (2026-12-22)

- **C++23 Native Core (Linux x64 & Android `arm64-v8a`)**: **0 compiler warnings** (`-Wall -Wextra -Wpedantic`), **157/157** GTests passing across 12 test suites.
- **Flutter Analysis & Automated Tests**: `flutter gen-l10n` clean, `flutter analyze` **0 issues**, **664/664** Flutter tests passing.
- **Android Arm64 Release APK**: **36.0 MB** (strictly `< 50 MB` target).
- **Real Device Verification (Google Pixel 3 XL, `8AFY0K01A`, Android 15 / API 35)**:
  - Cold start: **517–528 ms**; `adb logcat` clean (0 Flutter / AndroidRuntime / native crashes).
  - Live visual screenshots verified on device for Knowledge Graph constellation, 1-hop Local Ego-Graph, merged seamless Canvas `[[Wiki-Link]]` pills (`→ Alpha23 PDF`), Copy Page Link menu & SnackBar, Glass Peek Sheet, `TextSelectionBar` Pin to Study Board, dot-grid Infinite Study Board with floating selection pill, Interactive Region Crop Dialog over *色彩与光线* Color Wheel, and live 2.5× cropped visual diagram pinned onto the Study Board.
- **Scope Notes**: Verified on Linux x64 and single Pixel 3 XL Android 15 device; Windows x64 and other Android OEMs/versions were not tested in this cycle; APK is unsigned/debug-release local build (not pushed or published).
