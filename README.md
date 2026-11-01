# ComicNotes

ComicNotes is an independent desktop comic library and reader with page-region
notes. The current milestone supports CBZ import, reading progress, SQLite
catalog storage, region note persistence, and configurable single-page, spread,
RTL, split-page, paged, and continuous reading modes.

## Run

Use Flutter 3.41.4 or newer, then run:

```sh
cd apps/comicnotes
flutter pub get
flutter run -d macos
```

Run app tests with `cd apps/comicnotes && flutter test`. Packages are kept in
`packages/` and are wired into the app with local path dependencies.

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

## CI

See [CI scope and pre-release checks](docs/ci.md). Routine Dart validation runs
on Linux; native/dependency changes and manual/release validation retain macOS
tests and the existing Debug build gate.
