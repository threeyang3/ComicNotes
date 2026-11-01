# ComicNotes

ComicNotes is an independent desktop comic library and reader with page-region
notes. The current milestone supports CBZ import, reading progress, SQLite
catalog storage, region note persistence, and configurable single-page, spread,
RTL, split-page, paged, and continuous reading modes.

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

## Development source workflow

The F3D branch adds Sources to the shared sidebar: browse a connected development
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
- `comicnotes_documents`: CBZ validation, page indexing, and page access.
- `comicnotes_reader`: Flutter reader and region-selection surface.
- `comicnotes_annotations`: normalized annotation geometry and storage API.

PDF/EPUB support, library search and tags, and the full annotation inspector
remain future work. See `docs/comicnotes-mvp-audit.zh.md` for the product
requirements carried into this repository.

This repository is private while the distribution license is being decided.

## Performance

See [docs/performance-analysis.zh.md](docs/performance-analysis.zh.md) for the
measured CBZ memory cost, identified hot paths, current mitigations, and the
next profiling steps.
