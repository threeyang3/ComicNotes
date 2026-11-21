# Local EPUB renderer assets

`epub-0.3.93.min.js` is the unchanged browser distribution from the official
[`epubjs` 0.3.93 npm release](https://registry.npmjs.org/epubjs/0.3.93), maintained
in [`futurepress/epub.js`](https://github.com/futurepress/epub.js/tree/v0.3.93).
The renderer never loads a CDN, JSZip, an external font or a downloaded script.

| Artifact | Verification |
| --- | --- |
| Source archive | `https://registry.npmjs.org/epubjs/-/epubjs-0.3.93.tgz` |
| npm archive SRI | `sha512-c06pNSdBxcXv3dZSbXAVLE1/pmleRhOT6mXNZo6INKmvuKpYB65MwU/lO7830czCtjIiK9i+KR+3S+p0wtljrw==` |
| Distributed file | `package/dist/epub.min.js`, 223,875 bytes |
| JavaScript SHA-256 | `06eae15745107b4aa508c95538275251f69bfb9f1175621fc458d9f42ed082d4` |
| License file | Original `package/license`, copied as `EPUBJS-LICENSE.txt` |
| License SHA-256 | `8663e726f4194e1a34913b223c2e4745ed06f3ec645a66a41ab70b735070b692` |

The npm archive integrity was verified before extracting these files. No npm
install scripts were run. `THIRD-PARTY-NOTICES.txt` includes notices for bundled
dependencies identified from the release's `dist/epub.js.map`, with exact versions
from the upstream [v0.3.93 lockfile](https://github.com/futurepress/epub.js/blob/v0.3.93/package-lock.json).
Each dependency archive was verified against that lockfile's integrity field.
The two packages that declare MIT in their metadata but omit a license file
retain their declared author/license and the MIT permission terms in the notices.
LocalForage's bundled `lie` 3.1.1 and `immediate` 3.0.6 notices are included too.
JSZip is an external UMD dependency of this build and is not shipped or invoked.

`index.html`, `reader.js` and `reader_interactions.js` are the application's trusted host. They open the OPF
directly and ask the Dart archive for individual resources. The reader does not
pass a whole EPUB to JavaScript, generate full-book locations, extract the book
to disk, or persist browser storage. The iframe retains EPUB.js' script-disabled
sandbox. Chapter markup is sanitized by the document layer before it reaches this
package. Both the WebKit and Android system WebView hosts block network subresources.

The interaction module intercepts EPUB/Duokan note references before EPUB.js can
navigate. Same-document notes use the loaded DOM; other XHTML notes use the same
resource bridge. Duplicate IDs are resolved in favor of semantic footnote
containers. The popup reconstructs a bounded set of inert elements, without book
styles, IDs, scripts, forms, active links or event attributes. Closing a popup
invalidates pending responses. Notes and image overlays never navigate the book.

Large illustrations fit the available page height; the supplied Duokan/`illus`
containers get a complete column in paginated mode. Note icons remain inline.
Standard images can open a fit/zoom overlay (`imageZoom: false` disables that
interaction). Native selection stays available. The selection bridge emits a CFI
range, an encoded archive-root href, selected base text (at most 8,192 UTF-16
units), and at most 128 units of prefix/suffix context. Only ruby annotation
elements `rt` and `rp` are omitted from this plain text and its context: the
publication DOM, ruby display, punctuation and meaningful note-reference text
remain unchanged. Selections containing only annotations or exceeding the text
limit are rejected rather than truncated. The range walk is bounded to 65,536
visited elements/text nodes, and context boundaries avoid splitting UTF-16
surrogate pairs.

CFIs always address the original DOM. Text-node endpoints are retained exactly;
element-offset endpoints (for example selecting a complete paragraph) are
canonicalized on a cloned range to equivalent first/last selected text-node
endpoints. This prevents EPUB.js from losing trailing punctuation or note-reference
text while leaving the user's native selection unchanged. The CFI can therefore
include ruby annotation nodes even though its accompanying reading-aid text
contains only the base characters.

Highlight commands use stable note IDs
and named colors, with at most 2,000 active IDs. Multiple notes on the same CFI
share one visual mark; removing one retains the others. Invalid/stale ranges are
not drawn and cannot abort chapter rendering. These bounds do not limit the
application's persisted notes.

Font choice changes only inherited body text, keeping explicitly styled title,
illustration, symbol and ruby fonts. Choosing the publisher font restores the
original body inline declaration, including its priority.

Run the asset integrity/syntax check from the repository root:

```sh
node packages/comicnotes_editorial_native/test/epub_browser_test.cjs --preflight
node packages/comicnotes_editorial_native/test/epub_bridge_test.cjs
bash packages/comicnotes_editorial_native/test/run_epub_dom_tests.sh
```

The second command runs the real bundled Book/Spine/XML parser with a rendition
test double. It verifies Apple custom-scheme and Android local HTTPS URL resolution, OPF loading, href-only
startup, Unicode and escaped manifest targets, internal links, CFI forwarding and
origin rejection. It does not measure or validate pagination. The host adapts the
upstream URL facade's opaque custom-scheme origin and maps application hrefs back
to original manifest hrefs; the vendored distribution is never patched.

The DOM test script installs the pinned **development-only** jsdom dependency in
a fresh temporary directory, disables dependency install scripts and removes the
directory on exit. It exercises real DOM events, Selection/Range and the actual
EPUB.js CFI code: popup targeting/closing, cross-document isolation and sanitizing,
late responses, image zoom controls, ruby base-text selection/context, partial
and paragraph CFI round trips, selection/UTF-16 bounds, highlight identity and
re-rendering, bounded highlight lists, and publisher font preservation. jsdom has
no layout engine; these checks do not validate rendered pagination, text glyphs,
image decoding, touch behavior or WKWebView integration. Set `EPUB_SAMPLE` to a
local test EPUB path to additionally check its `OEBPS/Text/Postscript.xhtml`
Duokan note. The optional sample is read in memory and is never copied into the
repository or test fixtures.

With Playwright available and a Chromium executable at `CHROMIUM_PATH` (default
`/usr/bin/chromium`), omit `--preflight` for the optional rendering smoke test.
It uses an in-memory generated publication and an ephemeral browser profile,
covering pagination, CFI restoration, font/flow/window changes, encoded filenames,
lazy chapter reads and sandboxed scripts. The test serves its host over HTTP, so
its CSP origin differs from the production custom scheme. Chromium cannot
validate WKWebView, custom URL scheme CSS/image/font loading, native selection/copy,
iPad gestures, or Apple builds. Device validation must include href-only startup
and a book with linked CSS, an image and an embedded font.
