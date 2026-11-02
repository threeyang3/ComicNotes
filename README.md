# 漫笺 · Manjian

ComicNotes · Comic Reading & Annotation

[本机测试版安装、体验及备份说明](docs/manjian-internal-test.md) · [品牌资源](assets/brand/README.md)

ComicNotes is an independent desktop comic library and reader with page-region
notes. The macOS internal build supports CBZ, PDF, image-comic EPUB and classic MOBI 6
local import, automatic cached covers, a system light/dark library with grid/list
views, editable series metadata and volume grouping, reading progress, SQLite catalog
storage, region notes, and single-page, spread,
RTL, split-page, paged, and continuous reading modes.

macOS 26+ uses native AppKit Liquid Glass for the main control groups and native
series-editing sheets; the library and reader content remain Flutter. Older
systems retain compatible controls.

## Run

Use Flutter 3.44.9 / Dart 3.12.2, matching CI. This SDK includes the
[Xcode 27 fix for universal framework architecture verification](https://github.com/flutter/flutter/pull/189792).
Then run:

```sh
cd apps/comicnotes
flutter pub get
flutter run -d macos
```

Run product checks with `bash tools/check_comicnotes.sh` (add `--macos` for
Debug build and synthetic native Keychain validation). App-only tests use
`cd apps/comicnotes && flutter test test`. Packages are kept in
`packages/` and are wired into the app with local path dependencies.

For universal macOS build validation, run `flutter build macos --profile` and
`flutter build macos --release` from `apps/comicnotes`. The manual quality workflow
with `macos: true` also runs these two builds, alongside the existing Debug build
and synthetic Keychain validation. See the [build validation record](docs/validation/macos-universal-build.md)
for architecture checks and remaining distribution acceptance.

## Offline replicas (F4A)

On macOS, an already registered CBZ can be downloaded from its volume details.
One app-owned task copies bounded blocks, verifies the disk SHA-256 and every
page, then publishes a managed local replica under the same DocumentId. Progress
and notes stay attached to the same pages. Cancel, retry from the beginning,
startup cleanup and deletion of only the owned download are supported. Closing a
page does not cancel a download; closing the app stops it.

F4A was merged in PR #9. Real-account download acceptance is recorded separately
from automated validation. This is not a resumable/background/multi-task
queue. See [F4A validation](docs/validation/f4a-offline-replica.md).

## Baidu and reading workflow

The personal Mac build reads the owner's Baidu app configuration from Keychain;
it does not require shell environment variables. Real account authorization,
restart restoration, remote CBZ import and reading have been exercised. Ordinary
updates reuse the unchanged credential helper via `tools/install_manjian_local.sh`.
This is not a public-distribution authorization solution; live refresh-token
rotation and the new native authorization window still require dedicated acceptance.

Remote CBZ import registers the book immediately, then prepares page metadata and
covers in the background. Reading uses bounded session caching and read-ahead.
Initial remote opening remains a performance follow-up.

Reading preferences persist per series, with global defaults. Presets select
reading direction/layout independently of single/double pages; wide-page splitting,
half-order reversal, one-page spread alignment and adjacent-volume navigation are
available. The Notes sidebar shows searchable excerpt cards and links back to the
stable annotated page. See [the current user guide](docs/manjian-internal-test.md).
Genre tags open a searchable directory with stable color accents and per-series
counts, keeping large tag collections out of the sidebar. A tag opens its matching
books, with a direct return to the directory.

## Packages

- `comicnotes_core`: publication, series, identity, and progress models.
- `comicnotes_library`: catalog contracts and in-memory implementation.
- `comicnotes_database`: SQLite catalog and annotation persistence.
- `comicnotes_documents`: CBZ/EPUB/MOBI validation, page indexing, and page access; macOS PDFKit is bridged by the app.
- `comicnotes_reader`: Flutter reader and region-selection surface.
- `comicnotes_annotations`: normalized annotation geometry and storage API.

Local and Baidu remote import support image-comic EPUB pages in spine order;
MOBI supports unencrypted classic MOBI 6 image pages (including the classic
rendition of dual files), not KF8-only/AZW3 or reflowable text. PDF uses on-demand
PDFKit rendering. CBZ/EPUB use remote range reads; MOBI currently scans the whole
source for integrity on opening, and remote PDF is cached in full before rendering.
All four formats support explicit offline downloads. See the
[format boundaries and test guide](docs/manjian-internal-test.md) and
[acceptance evidence](docs/validation/manjian-next-stage.md).

The reader provides quick picture capture, an anchored sidebar for optional
thoughts/tags, and screenshot-free page bookmarks. Empty region notes remain
picture captures. The Notes workspace combines source/type/tag filters, reading
order, paginated grid/list results, inline editing, and atomic batch tag changes.
Returning from the comic preserves the workspace selection and scroll position.
The workspace shares the library's typography, spacing and inspector structure.
On macOS it uses AppKit filter and batch-tag sheets, with native token entry;
macOS 26+ also uses AppKit popup fields and toolbar/menu controls.
Full excerpt images can be copied from a card, its context menu,
or the inspector; ⌘C copies the selected excerpt while text fields retain normal
text-copy behavior. Notes can be deleted with undo and exported as
Markdown + cropped PNG assets + a manifest, a self-contained offline HTML snapshot,
or directly into a running Eagle library with image, text, tags and provenance.
Eagle imports send embedded PNG data and confirm the saved image before reporting
success. They skip previously imported notes and preserve Eagle-side edits;
image-free bookmarks are counted separately. Source links open the exact Manjian
page and excerpt in lookup mode, without replacing normal reading progress.
Each export uses Eagle's currently open library. See [Eagle integration](docs/validation/notes-eagle.md).
New region notes persist their crops
and source anchors independently of the original file; gallery previews and exports
prefer these attachments. Existing notes acquire attachments when their source is
read for preview/export. The gallery still navigates back to the original page.
Attachments are included in library backups. The exporter adapts the earlier
VeneraNext implementation to stable Manjian document/page identities. Legacy
VeneraNext deep links and backup files are not automatically compatible.
See [N1/N2 validation](docs/validation/notes-n1-n2.md). Work-based Obsidian
publishing remains a later stage; Eagle source links are supported on macOS.

The sidebar backup tool snapshots SQLite (including WAL), managed documents,
offline files and reader preferences. Restore validates hashes and stages a
same-Mac replacement for next launch, retaining the complete pre-restore directory.
Keychain credentials, external originals and regenerable caches are excluded.

Library-wide search/tags, text reflow, public distribution, iPad and first-open
remote performance remain follow-up work. See the current user guide for limits.

This repository is private while the distribution license is being decided.

## Performance

See [docs/performance-analysis.zh.md](docs/performance-analysis.zh.md) for the
measured CBZ memory cost, identified hot paths, current mitigations, and the
next profiling steps.
