#!/bin/bash
# Personal Mac only. With Manjian closed, install an existing Debug build or
# pass --with-quark to build and install the local Quark opt-in.
# Reuse the immutable credential helper: re-signing/rebuilding it changes its
# Keychain identity and requires another explicit user consent.
set -euo pipefail
repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
signing_dir="$HOME/Library/Application Support/ManjianSigning"
cert="$signing_dir/local-signing-cert.pem"
helper="$signing_dir/ManjianCredentials"
source_app="$repo_dir/apps/comicnotes/build/macos/Build/Products/Debug/comicnotes.app"
target_app="$HOME/Applications/Manjian-Test.app"
if [[ $# -gt 1 || ($# == 1 && "$1" != --with-quark) ]]; then
  echo 'Usage: bash tools/install_manjian_local.sh [--with-quark]' >&2
  exit 2
fi
if pgrep -f "$target_app/Contents/MacOS/comicnotes" >/dev/null; then
  echo 'Quit Manjian before installing.' >&2; exit 1
fi
staging="$(mktemp -d "${TMPDIR:-/tmp}/manjian-install.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
if [[ "${1:-}" == --with-quark ]]; then
  quark_config="$staging/QuarkLocalInstall.xcconfig"
  printf '%s\n' 'MANJIAN_QUARK_LOCAL_INSTALL = YES' > "$quark_config"
  (
    cd "$repo_dir/apps/comicnotes"
    XCODE_XCCONFIG_FILE="$quark_config" flutter build macos --debug --target lib/main.dart \
      --dart-define=MANJIAN_QUARK_LOCAL_INSTALL=true \
      --dart-define=MANJIAN_QUARK_LINK_COMPARISON=true \
      --dart-define=MANJIAN_QUARK_LINK_COMPARISON_LEGACY=true
  )
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :ManjianQuarkLocalInstall' "$source_app/Contents/Info.plist")" == YES ]]
fi
require_production_entrypoint() {
  local entrypoint="$1/Contents/Resources/ManjianEntrypoint"
  local bundle_id
  bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null)" || bundle_id=''
  if [[ "$bundle_id" == 'com.example.comicnotes.quark-experiment' ]]; then
    echo 'Use quark-preview to run the isolated Quark experiment.' >&2
    exit 1
  fi
  if [[ ! -f "$entrypoint" || "$(<"$entrypoint")" != 'lib/main.dart' ]]; then
    echo 'Build Manjian from its production entrypoint before installing:' >&2
    echo '  (cd apps/comicnotes && flutter build macos --debug --target lib/main.dart)' >&2
    exit 1
  fi
}
require_production_entrypoint "$source_app"
if pgrep -f "$target_app/Contents/MacOS/comicnotes" >/dev/null; then
  echo 'Quit Manjian before installing.' >&2; exit 1
fi
identity="$(openssl x509 -in "$cert" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d ':')"
requirement="identifier \"com.example.comicnotes.credentials-helper\" and certificate leaf = H\"$identity\""
codesign --verify --strict -R "=$requirement" "$helper"
ditto "$source_app" "$staging/Manjian-Test.app"
app="$staging/Manjian-Test.app"
require_production_entrypoint "$app"
mkdir -p "$app/Contents/Helpers"
cp "$helper" "$app/Contents/Helpers/ManjianCredentials"
codesign --force --sign "$identity" --preserve-metadata=identifier,entitlements,flags "$app/Contents/Frameworks/App.framework"
codesign --force --sign "$identity" --entitlements "$repo_dir/apps/comicnotes/macos/Runner/DebugProfile.entitlements" "$app"
codesign --verify --deep --strict "$app"
ditto "$app" "$target_app"
codesign --verify --deep --strict "$target_app"
echo 'Installed with stable local signing and unchanged credential helper.'
