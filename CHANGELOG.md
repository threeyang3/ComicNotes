# Changelog

All notable changes to **Manjian (漫笺 / ComicNotes)** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added
- Open-source contributor documentation (`CONTRIBUTING.md`, `SECURITY.md`, `CODE_OF_CONDUCT.md`, GitHub issue/PR templates) and `.fvmrc` SDK pinning (`Flutter 3.44.9`).
- Cryptographically verified fast-reopen path for already-indexed cloud EPUBs and parallel EPUB navigation (`nav.xhtml` + `toc.ncx`) loading.

### Improved
- Reader rendering and interaction performance: localized brightness/zoom rebuilds with `ValueNotifier`, debounced brightness persistence, eliminated per-frame `canvas.saveLayer` in fade page turns, coalesced continuous scroll callbacks, fixed `ui.Image` lifecycle and bounded super-resolution decoding.
- Library, series detail, and notes gallery UI performance: restored sliver virtualization in portrait series detail, debounced media library search, cached `CNPalette` instances and `TextPainter` layouts, eliminated double disk read / SHA-256 in `NoteAttachments.read()`.
- Document I/O, SQLite, and cloud range caching: enabled SQLite WAL + `synchronous=NORMAL`, batched `document_pages` queries, pre-filtered personal-data conflict queries in SQL, restored HTTP keep-alive and 302 CDN redirect caching, expanded `PersistentRangeCache` limits with pending-write read-through.
