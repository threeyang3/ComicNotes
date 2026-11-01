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

Local Import CBZ copies archives into app-managed storage. Sources instead
registers a remote CBZ in a chosen series without copying the whole archive.
Both enter the same DocumentId reader, progress and region-note flow. The F3D
branch is locally validated and pending review. An authorized existing-account
read-only smoke passed browsing, registration, reading and native process restart;
new authorization, token refresh and public release authentication remain unverified. PDF and EPUB adapters remain unimplemented.

Run `bash tools/check_comicnotes.sh` from the repository root; `--macos` adds a
Debug build and isolated synthetic Keychain smoke. Run widget tests with
`flutter test test` so the native integration entry is not run as a widget test.
See [the validation record](../../docs/validation/f3d-source-library.md).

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
