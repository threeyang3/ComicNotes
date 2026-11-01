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

Validated with Flutter 3.41.4 / Dart 3.11.1, then run:

```sh
cd apps/comicnotes
flutter pub get
flutter run -d macos
```

Run product checks with `bash tools/check_comicnotes.sh` (add `--macos` for
Debug build and synthetic native Keychain validation). App-only tests use
`cd apps/comicnotes && flutter test test`. Packages are kept in
`packages/` and are wired into the app with local path dependencies.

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

## Development source workflow

F3D (merged in PR #8) adds Sources to the shared sidebar: browse a connected development
Baidu source, select one CBZ, choose an existing or new series, and register it in
the library. This registers a remote replica; it does not download the whole book
or change the cloud file. Open the volume from its series, read, and create region
notes. Progress and notes use stable DocumentId/PageId identities across restart.

Account connection uses the existing development-only account sheet and F3C
configuration gate. Release authorization is disabled. The offline automated
workflow is verified; an authorized single-CBZ read-only Baidu smoke also passed,
including native process restart. New authorization and live token refresh remain unverified. See
[development status](docs/development-status.md) and
[F3D validation](docs/validation/f3d-source-library.md) for branch/acceptance scope.

## Packages

- `comicnotes_core`: publication, series, identity, and progress models.
- `comicnotes_library`: catalog contracts and in-memory implementation.
- `comicnotes_database`: SQLite catalog and annotation persistence.
- `comicnotes_documents`: CBZ/EPUB/MOBI validation, page indexing, and page access; macOS PDFKit is bridged by the app.
- `comicnotes_reader`: Flutter reader and region-selection surface.
- `comicnotes_annotations`: normalized annotation geometry and storage API.

New-format support is local-only: EPUB supports image pages in spine order;
MOBI supports unencrypted classic MOBI 6 image pages (including the classic
rendition of dual files), not KF8-only/AZW3 or reflowable text. PDF uses on-demand
PDFKit rendering. Remote reading/download remains CBZ-only. See the
[format boundaries and test guide](docs/manjian-internal-test.md) and
[acceptance evidence](docs/validation/manjian-next-stage.md).

Library search and tags, text reflow, and the full annotation inspector
remain future work. See `docs/comicnotes-mvp-audit.zh.md` for the product
requirements carried into this repository.

This repository is private while the distribution license is being decided.

## Performance

See [docs/performance-analysis.zh.md](docs/performance-analysis.zh.md) for the
measured CBZ memory cost, identified hot paths, current mitigations, and the
next profiling steps.
