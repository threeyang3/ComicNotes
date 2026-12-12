# Personal-Mac credential helper

For the existing `/Applications/漫笺.app`, follow the
[Release replacement instructions](../../docs/development.md#维护者-mac-的原位替换).
The installer reuses the signed helper byte for byte and verifies it against
the current copy. Use `--release --check` for a build-only check.

The following Debug workflow is for Macs without the daily app.
Build the production entrypoint with
`flutter build macos --debug --target lib/main.dart` from `apps/comicnotes`.
Quit the installed app, then run `tools/install_manjian_local.sh` from the
repository root. The installer checks the bundle's entrypoint stamp before
signing and copying it. An alternate or missing stamp requires a fresh
production build.

The installer copies the existing signed helper unchanged from
`~/Library/Application Support/ManjianSigning/`.
Do not rebuild or re-sign it on every update: its stable cdhash is what retains
login Keychain partition access on this self-signed development installation.

`main.swift` accepts only a parent with a valid running code signature, identifier
`com.example.comicnotes`, and the same leaf signing certificate as the helper.
It inherits the caller's sandbox. Credential JSON uses private pipes, not argv,
files, or logs. A missing helper retains the original direct-Keychain development
path; a present but failing helper never falls back to another access identity.

Initial setup uses a per-owner code-signing certificate/private key imported to
the login Keychain (not a system-trusted root, not an Apple Developer identity).
Keep the private key in Keychain, outside this repository. The public certificate
is `local-signing-cert.pem` in the same local signing directory. Compile once:

```sh
swiftc -D MANJIAN_CREDENTIAL_HELPER -parse-as-library \
  apps/comicnotes/macos/Runner/ComicNotesKeychain.swift \
  tools/keychain_helper/main.swift -o /path/to/ManjianCredentials
codesign --sign YOUR_LOCAL_CERTIFICATE_SHA1 \
  --identifier com.example.comicnotes.credentials-helper \
  --entitlements tools/keychain_helper/entitlements.plist \
  /path/to/ManjianCredentials
```

Store that signed executable in the local signing directory. Existing app
configuration/account entries need the owner's explicit Keychain access consent
for the helper. A helper implementation update also requires this migration;
never weaken credential ACLs or partition lists to avoid it.

Validation on 2026-11-01: two different signed sandbox parent builds sharing the
same unchanged helper wrote/read a synthetic credential without a second prompt.
A parent signed with the same certificate but a different bundle identifier was
rejected with exit 77. Real-account migration and restart are recorded separately
in `docs/development-status.md`. This does not certify public distribution or
real refresh-token rotation.
