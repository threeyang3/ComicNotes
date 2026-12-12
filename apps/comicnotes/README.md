# ComicNotes

## macOS Beta release preparation

See the [release preparation index](../../docs/release/README.md) for the
[build procedure](../../docs/release/BUILD.md),
[installation and data-safe update guide](../../docs/release/INSTALL.zh-CN.md),
and [required acceptance evidence](../../docs/release/ACCEPTANCE.md).
No public-ready DMG has been certified by this work. The personal installation
script remains separate and is not used by the candidate packager.

The text below records the early F3D/F4A implementation. For current features,
use the repository root README. ComicNotes' distribution terms are pending.
See the [release acceptance record](../../docs/release/ACCEPTANCE.md) for the
code, dependency, and asset provenance checks required before distribution.

## Source provenance

The app builds from the ComicNotes workspace. Its built-in online catalogs
use native Dart clients. Only user-provided scripts run in QuickJS.
See the [source and distribution review](../../docs/architecture/code-provenance.md)
and [script interface](../../docs/architecture/web-sources.md).

## Run (historical F3D/F4A instructions)

```sh
cd apps/comicnotes
flutter pub get
flutter run -d macos
```

Local Import CBZ copies archives into app-managed storage. Sources instead
registers a remote CBZ in a chosen series without copying the whole archive.
Both enter the same DocumentId reader, progress and region-note flow. The F3D
workflow was merged in PR #8. An authorized existing-account
read-only smoke passed browsing, registration, reading and native process restart;
new authorization, token refresh and public release authentication remain unverified. PDF and EPUB adapters remain unimplemented.

Run `bash tools/check_comicnotes.sh` from the repository root; `--macos` adds a
Debug build and isolated synthetic Keychain smoke. Run widget tests with
`flutter test test` so the native integration entry is not run as a widget test.
See [the validation record](../../docs/validation/f3d-source-library.md).

## Offline copies (F4A, local pending review)

Volume details provide Download to this device, progress, cancel, retry and Delete
Download. Downloading adds a validated local replica to the same Document; it does
not import a second book. Page IDs, progress and notes survive offline reading and
deletion of the download. A document being opened/read must close before deletion.
Only one download runs, owned by the app rather than the page. There is no resume,
background service or queue. Real full-file downloads remain untested and require
separate authorization. See [F4A validation](../../docs/validation/f4a-offline-replica.md).

## Package boundaries

- `comicnotes_core` defines publication, series, identity, and progress models.
- `comicnotes_library` defines the catalog contract and a memory adapter.
- `comicnotes_database` persists catalog entries and progress in SQLite.
- `comicnotes_documents` validates CBZ files and exposes pages in natural order.
- `comicnotes_reader` renders document pages and emits page-change events.
- `comicnotes_annotations` defines normalized page-region annotations without
  depending on Flutter or the reader.
- `apps/comicnotes` composes the application and owns platform startup.
