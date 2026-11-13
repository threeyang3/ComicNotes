# comicnotes_ipad

Private, in-process iPad support for the shared ComicNotes application. It adds no cloud client, embedded browser runtime or credential store. UIKit/Photos/ImageIO are system frameworks. The existing iOS Runner remains responsible for security-scoped comic imports and provider login WebViews.

## Channels

- `comicnotes/image-clipboard`: copy supplied PNG bytes; never read the pasteboard.
- `comicnotes/reader-share`: system share sheet and add-only Photos save. PNG byte/pixel limits are enforced before use.
- `comicnotes/appearance`: app-scoped light/dark/system appearance for UIKit sheets.
- `comicnotes/source-links`: ready/pause inbox for `manjian:` links. The Dart parser still validates identities and navigation intent.
- `comicnotes/ipad-files`: export a completed temporary directory as a copy; stage a selected full backup for inspection; release only an opaque owned import lease.

The generated iOS plugin registrant loads this package through CocoaPods. `SceneDelegate` forwards source links and preserves the existing file URL inbox. Keep the Runner's Bundle ID and data directory unchanged.

## Verification

`bash tools/check_ipad_workspace.sh policy` compiles and executes the Foundation-only policy assertions. This does **not** compile UIKit, Flutter or the iOS Runner. Widget/channel tests and Apple host builds require the local SDKs.

There is no App Store/TestFlight configuration, analytics, signing change, archive overwrite, unrestricted external path writer or credential export in this package. The public distribution/licensing review remains outside this private testing task.
