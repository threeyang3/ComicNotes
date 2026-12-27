# Changelog

All notable changes to **Manjian (漫笺 / ComicNotes)** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [1.0.5] - 2026-12-27

- Released build 64 for macOS Universal, Windows x64 and Android arm64, with a shared unsigned arm64 IPA for iPhone and iPad.
- Fixed a failure when saving verified offline downloads on Windows and Android. A failed item can be retried from the download queue. Existing files are protected from replacement.

- Build 64 improves online reading in the built-in OPDS library. Baidu file links now support range requests with the original file version tag, including when a signed link expires.
- The reader uses recent transfer speeds and page sizes to prepare the next pages while reading. Changing direction or jumping to another page cancels unnecessary work.
- Built-in CBZ volumes support automatic image quality, 800 px, 1024 px and original images. The page service can prepare an adjacent page and keeps its short-lived cache separate for each account and file version. Sharing, translation and offline downloads continue to use the original files.
- Automatic mode can use more data on fast connections. Select the 800 px option to limit data use.

## [1.0.4] - 2026-12-26

- Build 63 covers macOS Universal, Windows x64, Android arm64, and one unsigned iOS / iPadOS arm64 package. The public Apple builds leave private OpenList quick authorization disabled.
- Added optional invite-based account sync with separate controls for progress and library data, incremental merging for large libraries, and support for compatible online reading records.
- Improved first-page loading, chapter transitions and recovery from slow image responses. Added built-in online catalogs and OPDS shelf improvements.
- Improved restore safeguards, private library handling and offline reading. Windows, Android and Apple mobile builds include the Japanese interface and metadata updates.

- Added a shared platform comparison, iPhone and iPad installation steps, and per-platform release links to the documentation site.
- Integrated window controls into the Windows online reader, including narrow windows and nested navigation.
- Added an optional maintainer tool for issuing single-use invitations locally.
- Split application tests into two CI jobs and added static site validation for changes to the site and its inputs.

## [1.0.3] - 2026-12-10

### Added
- **Japanese interface language (`日本語`)**: full Japanese UI localization (`packages/comicnotes_l10n`, 5,898 entries) with instant switching in **Settings → General → Appearance & Startup → Interface Language** (`跟随系统` / `简体中文` / `日本語`), Japanese font fallback (`Hiragino Sans` / `Yu Gothic UI`), and live macOS native menu bar, About panel, status bar menu, and native Settings window localization.
- **Japanese publication & metadata sources**:
  - Added Japanese Wikipedia (`ja.wikipedia.org`) as a publication source (`PublicationSource.japaneseWikipedia`) supporting `書誌情報` / `単行本` / `既刊一覧` lists, tables, and `漫画` infoboxes.
  - Added `JapaneseWikipediaMetadataProvider` + `LocaleAwareMetadataProvider` (extracting native Japanese titles, authors, publishers, `あらすじ` synopses, genres, and openBD / NDL official Japanese covers).
  - Default search & metadata sources automatically follow the interface language for newly added metadata while strictly preserving the original source of already-saved series records.

## [1.0.2] - 2026-12-08

### Added
- Continuous reading loop, one-click metadata enrichment (Bangumi + Wikipedia + Moegirl), rapid chapter entry, and local library optimizations.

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
