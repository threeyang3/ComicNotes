# ComicNotes (漫笺) Package Architecture & Dependency Direction

```text
comicnotes_l10n (pure Dart: interface language selection & Japanese UI catalogue)
comicnotes_core (pure Dart: domain models, stable IDs, locators)
  ├── comicnotes_annotations (notes, bookmarks, regions, export contracts)
  ├── comicnotes_library (series, volumes, shelves, filtering/sorting)
  ├── comicnotes_sources (RandomAccessDataSource, range cache, disk budget, OneDrive, WebDAV)
  │     ├── comicnotes_source_baidu
  │     ├── comicnotes_source_quark
  │     └── comicnotes_source_115
  ├── comicnotes_documents (CBZ, EPUB, MOBI, ZIP entry reader, MangaTag)
  ├── comicnotes_catalogs (OPDS client/parser, online catalog file sources)
  ├── comicnotes_translation (DeepL, chat-completions, Japanese lookup)
  └── comicnotes_database (SQLite catalog, migrations, organization, personal-data store)

comicnotes_application
  └── orchestrates core + library + annotations + database + sources + documents

Flutter UI & Native Packages:
  ├── comicnotes_design (tokens, skins, adaptive Apple/Material surfaces)
  ├── comicnotes_reader (reader screen, page cache, curl/slide turns, super-res, annotations)
  ├── comicnotes_editorial_native (macOS/iOS/Windows/Android native PDF, OCR, archive writer)
  └── comicnotes_ipad (iPadOS native file access & glass bridge)

apps/comicnotes
  └── wires all domain, adapter, UI, and native packages into the cross-platform app
```

## Design Invariants

- **Domain purity**: `comicnotes_core`, `comicnotes_annotations`, `comicnotes_library`, `comicnotes_sources`, `comicnotes_documents`, `comicnotes_catalogs`, `comicnotes_database`, and `comicnotes_application` have no Flutter UI dependency and run under pure `dart test`.
- **Storage/format decoupling**: Storage adapters expose random access through `comicnotes_sources`; document formats (`CBZ`/`EPUB`/`MOBI`/`PDF`) consume `RandomAccessDataSource` without knowing whether bytes come from local disk or a remote source.
- **Persistence boundary**: UI widgets do not execute raw SQL; all persistence flows through `comicnotes_database` and `comicnotes_application`.
