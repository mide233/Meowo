# Third-party notices

Meowo links or bundles the following components. Verify versions against
`apps/meowo/pubspec.lock`, `third_party/`, and the MuPDF build before a
public release.

| Component | Version | License | Use |
|---|---|---|---|
| MuPDF | 1.26.3 | AGPL-3.0 (or commercial) | PDF/EPUB import, page SVG/PNG rendering, vector PDF writing |
| SQLite | system (Linux) / amalgamation in `third_party/sqlite3` (Android) | Public Domain | Workspace/document storage, BLOB I/O |
| nlohmann/json | header in `third_party/nlohmann` | MIT | Core control JSON |
| Flutter / Dart SDK | 3.47.7 / 3.13.5 | BSD-3-Clause | UI runtime |
| flutter_localizations / intl | SDK / 0.20.3 | BSD-3-Clause | Localization (zh/en) |
| ffi | 2.2.0 | BSD-3-Clause | Dart FFI |
| file_selector | 1.1.0 (+ platform packages) | BSD-3-Clause | File pickers |
| flutter_svg | 2.3.0 (+ vector_graphics) | MIT | Vector PDF page background |
| flutter_markdown | 0.7.7+1 (discontinued upstream) | BSD-3-Clause | Markdown preview in text dialog |
| markdown | 7.3.1 | BSD-3-Clause | Markdown parser (direct dependency; rich canvas/PNG/PDF text layout and preview) |
| path_provider | 2.1.6 | BSD-3-Clause | Library directory |

Notes:
- MuPDF is AGPL-3.0. Any distributed binary must comply with AGPL-3.0
  (source availability, license text, notices). This repository is a
  pre-release and does not yet bundle the complete license texts; this is
  tracked in the delivery report.
- `flutter_markdown` is no longer maintained upstream; it is isolated to the
  Markdown preview dialog and should be replaced before a stable 1.0 release.
- The full license texts of Flutter/Dart packages are available from their
  upstream repositories and pub cache; include them in a public release
  package.
