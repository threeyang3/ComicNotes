# Reading translation core

This package contains only Dart text models, an explicit text-provider interface,
and small Chat Completions and official DeepL HTTP adapters. Constructing a
provider does not perform any I/O. There are no image models, downloaded executables or background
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

## AI translation protocol

The application provides a full HTTPS endpoint (for example a service's
`/v1/chat/completions` URL), model and an in-memory API key. HTTP is allowed only for
`localhost`, `127.0.0.1` and `::1`. URL credentials, query strings and fragments are
rejected, and HTTP redirects are not followed with the key. Provider identity is a
digest of the endpoint, model, protocol version, the actual translation prompt
and target language; key rotation does not invalidate translations. Use
`ChatCompletionsTranslationProvider.engineFor` when constructing the same identity
outside the provider. Changing the explanation prompt does not invalidate page
translations. Both prompts have built-in Chinese defaults in `TranslationPrompts`
and accept user edits up to 8,000 characters; empty prompts are rejected. Editable
style instructions precede the fixed response contract, and strict validation
still applies regardless of the prompt's requested output format.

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

## DeepSeek and phrase explanations

`DeepSeekPreset` supplies `https://api.deepseek.com/chat/completions` and
`deepseek-flash`. Requests to that exact HTTPS host disable thinking, request JSON
output and bound generated tokens to 16,384 for a translation batch or 4,096 for
a phrase explanation. These provider-specific options are omitted for other
Chat Completions-compatible servers. The model remains user-configurable. No SDK,
model bundle, image upload, web tool or background request is added.

`JapaneseLookupProvider.explain` accepts one `JapaneseLookupRequest`: the selected
Japanese word/phrase (at most 1,000 characters) and explicitly supplied nearby
text (at most 8,000 characters). It returns `JapanesePhraseExplanation`, a reading
aid with `translation`, `reading`, `dictionaryForm`, `partOfSpeech`, `explanation`,
`example` and `notes`. All seven response fields must be strings; inapplicable
optional fields can be empty. Unknown fields, oversized values, truncated output,
blank JSON-mode responses and tool output are rejected. The built-in prompt asks
the model to disclose ambiguous readings and OCR issues, and never pretend it has
consulted a dictionary. The application must label these as AI explanations.
Reading and dictionary-form fields are limited to 4,000 characters each, part of
speech to 1,000, other fields to 8,000 each, and the result to 20,000 characters in
total. These bounds fit the local vocabulary store without truncating accepted
AI output.

Phrase lookup and translation share the same cancellation, response bounds,
credential handling and one-active-request guard. `explanationCacheKey` includes
the exact endpoint, model, explanation prompt, selected text and context. It
contains no API key or document identity. Calling the helper performs no I/O and
does not itself cache or save anything.

Protocol references (checked 2026-11-17):

- [DeepSeek Chat Completions](https://api-docs.deepseek.com/api/create-chat-completion/)
- [DeepSeek JSON Output](https://api-docs.deepseek.com/guides/json_mode/)

## DeepL text translation

`DeepLTranslationProvider` uses the official `/v2/translate` endpoint on either
`https://api.deepl.com` or `https://api-free.deepl.com`, with a user-supplied
DeepL API key in the `DeepL-Auth-Key` authorization scheme. Only these two HTTPS
destinations are accepted, with no credentials, query, fragment or non-default
port. The shared HTTP transport does not follow redirects with credentials.

Each request contains only `text`, `source_lang: JA` and `target_lang: ZH-HANS`.
It sends no opaque IDs, images, document metadata, AI prompts or phrase context.
DeepL returns translations in input order; the adapter checks the exact response
count and each text before mapping results back to local region IDs. Additional
provider metadata is tolerated, while malformed, missing, empty or oversized
translation entries reject the whole batch.

The same 256-item / 64,000-character page limit and 8,000-character item limit
apply. All input is validated and snapshotted before the first request. Sequential
batches contain at most 24 items / 12,000 characters; every encoded request is
checked against DeepL's 128 KiB limit. Responses use the shared 512 KiB transport
cap, with each translated text limited to 16,000 characters. The default timeout
is 40 seconds. No HTTP or ambiguous network failure is automatically retried;
403, 429 and 456 produce distinct credential, rate and quota messages without
including server text. Cancellation stops active I/O and subsequent batches.

Use `DeepLTranslationProvider.engineFor` to obtain its cache identity. The
endpoint, fixed Japanese-to-Simplified-Chinese protocol and target language are
independent of API key rotation and editable AI prompts. DeepL provides plain
translation here; AI phrase explanations remain a separate provider operation.

Protocol references (checked 2026-11-18):

- [DeepL text translation](https://developers.deepl.com/api-reference/translate/request-translation)
- [Access and authentication](https://developers.deepl.com/docs/getting-started/auth)
- [Usage and request limits](https://developers.deepl.com/docs/resources/usage-limits)
- [Current API plans](https://support.deepl.com/hc/en-us/articles/360021200939-DeepL-API-plans)

Plan names and allowances can change. The endpoint constants describe service
destinations, not a bundled subscription or a promised free quota.

## Focused verification

Run the package tests and `comicnotes_database/test/translation_store_test.dart`
with the repository's Dart/Flutter SDK. They use fake transport, a loopback HTTP
server, in-memory databases and a temporary database directory. No paid service,
personal library or real credential is needed. Native behavior is tested in the
native package and still needs an Apple SDK/device for actual translation.
