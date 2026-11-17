# Reading translation core

This package contains only Dart text models, an explicit text-provider interface,
and one Chat Completions-compatible HTTP adapter. Constructing a provider does not
perform any I/O. There are no image models, downloaded executables or background
jobs. Apple Vision and Apple Translation remain in the existing native package.

## Identity and local storage

`TranslationOcrKey` uses existing `DocumentId`, `PageId`, a SHA-256 digest of the
already-read page, a source-space `NormalizedRect`, coordinate version and actual
OCR settings. Do not hash an entire archive, use a display page number as identity,
or pass rotated preview coordinates to this key. `translationBlockId` derives a
stable block ID from its source rectangle, never its position in a result array.

`SqliteTranslationStore` in `comicnotes_database` separates cached machine OCR,
source corrections, cached machine translation and manual translation. OCR and
provider changes never clear human columns. Human data belongs to page/region IDs,
independent of the hand-drawn OCR selection, so opening the full page also finds
saved selection corrections. A selection view only adds retained corrections that
overlap that selection. Source edits expose the previous
translation as stale. To commit a response, pass the original entry's opaque
`sourceRevision` to `saveTranslation`; a changed source rejects the late response.
A new machine translation stays underneath a manual translation until the caller
explicitly clears the manual override with `editTranslation(..., null)`.

Exact `readOcr` hits may be reused. A cache miss must not be silently replaced with
old OCR from a different engine/configuration. `savedResults` provides a read-only
fallback from the latest applicable saved OCR job when Japanese OCR is unavailable.
It uses a matching provider result when present, otherwise the last saved machine
translation, and marks every row `historicalResult`. Historical rows are never
current cache hits and should not offer editing/retranslation until current OCR
is available. `savedCorrections` can display human work independently of OCR cache.
If a new detection loses an edited
box, `entries` retains that edited block and marks `retainedCorrection`; never guess
which new region should receive it. Unedited OCR cache is bounded to 128 jobs and
machine translation cache to 4,000 entries by default. `clearMachineCaches` removes
reconstructible results and retains corrected blocks and both human text layers.

These tables are outside existing annotation and catalog synchronization. Explicit
whole-library SQLite backups include them and restore them with the library. API
keys must be stored by the application in its existing platform credential store,
never in translation models, cache keys, settings JSON, backup or logs.

## Online protocol

The application provides a full HTTPS endpoint (for example a service's
`/v1/chat/completions` URL), model and an in-memory API key. HTTP is allowed only for
`localhost`, `127.0.0.1` and `::1`. URL credentials, query strings and fragments are
rejected, and HTTP redirects are not followed with the key. Provider identity is a
digest of the endpoint, model, prompt version and target language; key rotation
does not invalidate translations.

Only Japanese source strings and opaque region IDs are sent. The response must be
one Chat Completions choice with `finish_reason: "stop"` and message content of:

```json
{"translations":[{"id":"unchanged-region-id","text":"简体中文译文"}]}
```

Each expected ID must appear exactly once. Missing, unknown or duplicate IDs,
empty text, explanations, code fences, truncated completions and tool responses
reject the whole batch. Output order is irrelevant. No image bytes, filename,
book title or unrelated library context is accepted by this protocol.

One provider accepts one active request. A page is limited to 256 entries / 64,000
characters; each item to 8,000 characters. Sequential batches contain at most 24
items / 12,000 characters. Request and response limits are 256 KiB and 512 KiB,
respectively. The default timeout is 40 seconds per request. HTTP 429/502/503/504
gets at most one short retry; timeouts, ambiguous network failures, credential
errors and malformed output are not automatically repeated. Cancellation closes
active I/O, ignores late responses and prevents subsequent batches. Error text
never incorporates the server's response body or source text.

## Focused verification

Run the package tests and `comicnotes_database/test/translation_store_test.dart`
with the repository's Dart/Flutter SDK. They use fake transport, a loopback HTTP
server, in-memory databases and a temporary database directory. No paid service,
personal library or real credential is needed. Native behavior is tested in the
native package and still needs an Apple SDK/device for actual translation.
