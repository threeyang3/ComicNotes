# Changelog

All notable changes to **Manjian (漫笺 / ComicNotes)** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [1.0.0] - 2026-12-07

### Added
- Native online manga browsing, reading, favorites, reading history, and chapter downloads, including separate CopyManga domestic (`www.copy4000.com`) and overseas (`www.mangacopy.com` / `www.copy20.com` / `www.2026copy.com`) site entries.
- Continuous multi-edition reading and volume transitions across series editions.
- Current version display and one-click version/OS info copy in **Settings → General → About**.
- Startup failure retry and pending-restore cancellation recovery in `AppBootstrap`.
- Open-source contributor documentation (`CONTRIBUTING.md`, `SECURITY.md`, `CODE_OF_CONDUCT.md`, GitHub issue/PR templates) and `.fvmrc` SDK pinning (`Flutter 3.44.9`).
- Cryptographically verified fast-reopen path for already-indexed cloud EPUBs (with lazy `#fragment` TOC anchor resolution) and parallel EPUB navigation (`nav.xhtml` + `toc.ncx`) loading.

### Improved
- **Translation & Japanese study**: per-attempt timeout cancellation (no longer permanently closing DeepL provider or cancelling caller tokens), `Retry-After` support, `<think>` preamble stripping, multi-window settings reload and credential guard, OCR bounding-box clamping and vertical column grouping tolerance, in-memory LRU caching for AI phrase explanations, inline setup/retry actions, batch copy, API key visibility toggle, and debounced/cached vocabulary list rendering.
- **Reader & native macOS**: fixed duplicate-title `NSPopUpButton` crash in macOS series mover, replaced deprecated ObjC `FileHandle` calls in `ComicNotesKeychain`, fixed `ASWebAuthenticationSession` thread safety, hardened EPUB WebView disposal/SVG spine handling and Swift scheme checks, fixed `ReaderGutterDialog` `ui.Image` lifecycle, and eliminated redundant copies in CBZ workers and super-resolution decoding.
- **Cloud sources, offline & sync**: fixed `DiskCacheBudget` fast-path race, WebDAV/Baidu redirect drain double-listen, OneDrive redirect caching and retry bounds, `OfflineCoordinator` retention/discard race, `OpenDocumentUseCase` handle cleanup, `AgentServer` concurrency/timeout bounds, and `SourceAccounts` teardown.
- **Library & notes UI**: restored sliver virtualization in portrait series detail, debounced media library search safely, bounded note preview decoding without upscaling, cached `CNPalette` instances and `TextPainter` layouts, and eliminated double disk read / SHA-256 in `NoteAttachments.read()`.
