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

`index.html` and `reader.js` are the application's trusted host. They open the OPF
directly and ask the Dart archive for individual resources. The reader does not
pass a whole EPUB to JavaScript, generate full-book locations, extract the book
to disk, or persist browser storage. The iframe retains EPUB.js' script-disabled
sandbox. Chapter markup is sanitized by the document layer before it reaches this
package; the native WebKit host additionally blocks network subresources.

Run the asset integrity/syntax check from the repository root:

```sh
node packages/comicnotes_editorial_native/test/epub_browser_test.cjs --preflight
node packages/comicnotes_editorial_native/test/epub_bridge_test.cjs
```

The second command runs the real bundled Book/Spine/XML parser with a rendition
test double. It verifies custom-scheme URL resolution, OPF loading, href-only
startup, Unicode and escaped manifest targets, internal links, CFI forwarding and
origin rejection. It does not measure or validate pagination. The host adapts the
upstream URL facade's opaque custom-scheme origin and maps application hrefs back
to original manifest hrefs; the vendored distribution is never patched.

With Playwright available and a Chromium executable at `CHROMIUM_PATH` (default
`/usr/bin/chromium`), omit `--preflight` for the optional rendering smoke test.
It uses an in-memory generated publication and an ephemeral browser profile,
covering pagination, CFI restoration, font/flow/window changes, encoded filenames,
lazy chapter reads and sandboxed scripts. The test serves its host over HTTP, so
its CSP origin differs from the production custom scheme. Chromium cannot
validate WKWebView, custom URL scheme CSS/image/font loading, native selection/copy,
iPad gestures, or Apple builds. Device validation must include href-only startup
and a book with linked CSS, an image and an embedded font.
