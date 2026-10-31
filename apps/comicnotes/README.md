# ComicNotes

ComicNotes is the start of a standalone comic library, reader, and annotation
application. This app tree does not import VeneraNext code. The existing
VeneraNext checkout remains a reference for product experiments and migration
research.

## Run

```sh
cd apps/comicnotes
flutter pub get
flutter run -d macos
```

The library imports CBZ archives into app-managed storage, reads page images,
and persists reading position. PDF and EPUB adapters are not implemented yet.

## Package boundaries

- `comicnotes_core` defines publication, series, identity, and progress models.
- `comicnotes_library` defines the catalog contract and a memory adapter.
- `comicnotes_database` persists catalog entries and progress in SQLite.
- `comicnotes_documents` validates CBZ files and exposes pages in natural order.
- `comicnotes_reader` renders document pages and emits page-change events.
- `comicnotes_annotations` defines normalized page-region annotations without
  depending on Flutter or the reader.
- `apps/comicnotes` composes the application and owns platform startup.

The current checkout is still under the repository's GPL-3.0 license. Decide
and record the product license when this app tree is moved into its own Git
repository, before distributing it under different terms.
