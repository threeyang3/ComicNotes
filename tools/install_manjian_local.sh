#!/bin/bash
# Personal Mac only. Run after flutter build macos --debug, with Manjian closed.
# Reuse the immutable credential helper: re-signing/rebuilding it changes its
# Keychain identity and requires another explicit user consent.
set -euo pipefail
repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
signing_dir="$HOME/Library/Application Support/ManjianSigning"
cert="$signing_dir/local-signing-cert.pem"
helper="$signing_dir/ManjianCredentials"
source_app="$repo_dir/apps/comicnotes/build/macos/Build/Products/Debug/comicnotes.app"
target_app="$HOME/Applications/Manjian-Test.app"
if pgrep -f "$target_app/Contents/MacOS/comicnotes" >/dev/null; then
  echo 'Quit Manjian before installing.' >&2; exit 1
fi
identity="$(openssl x509 -in "$cert" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d ':')"
requirement="identifier \"com.example.comicnotes.credentials-helper\" and certificate leaf = H\"$identity\""
codesign --verify --strict -R "=$requirement" "$helper"
staging="$(mktemp -d "${TMPDIR:-/tmp}/manjian-install.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
ditto "$source_app" "$staging/Manjian-Test.app"
app="$staging/Manjian-Test.app"
mkdir -p "$app/Contents/Helpers"
cp "$helper" "$app/Contents/Helpers/ManjianCredentials"
codesign --force --sign "$identity" --preserve-metadata=identifier,entitlements,flags "$app/Contents/Frameworks/App.framework"
codesign --force --sign "$identity" --entitlements "$repo_dir/apps/comicnotes/macos/Runner/DebugProfile.entitlements" "$app"
codesign --verify --deep --strict "$app"
ditto "$app" "$target_app"
codesign --verify --deep --strict "$target_app"
echo 'Installed with stable local signing and unchanged credential helper.'
