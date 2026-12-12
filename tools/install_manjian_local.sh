#!/bin/bash
# Personal Mac only. --release replaces the existing installation in place.
# The legacy Debug path is reserved for machines without the daily app.
# Reuse the immutable credential helper: re-signing/rebuilding it changes its
# Keychain identity and requires another explicit user consent.
set -euo pipefail
repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "${1:-}" == --release ]]; then
  shift
  exec python3 -B "$repo_dir/tools/release/install_macos_local.py" "$@"
fi
if [[ -e /Applications/漫笺.app || -L /Applications/漫笺.app ]]; then
  echo 'A daily app exists. Use --release to replace it or --release --check to validate only.' >&2
  exit 1
fi
signing_dir="$HOME/Library/Application Support/ManjianSigning"
cert="$signing_dir/local-signing-cert.pem"
helper="$signing_dir/ManjianCredentials"
source_app="$repo_dir/apps/comicnotes/build/macos/Build/Products/Debug/comicnotes.app"
target_app="$HOME/Applications/Manjian-Test.app"
with_quark=NO
with_cloud_auth=NO
for option in "$@"; do
  case "$option" in
    --with-quark) with_quark=YES ;;
    --with-cloud-auth) with_cloud_auth=YES ;;
    *)
      echo 'Usage: bash tools/install_manjian_local.sh [--with-quark] [--with-cloud-auth]' >&2
      exit 2
      ;;
  esac
done
if pgrep -f "$target_app/Contents/MacOS/comicnotes" >/dev/null; then
  echo 'Quit Manjian before installing.' >&2; exit 1
fi
staging="$(mktemp -d "${TMPDIR:-/tmp}/manjian-install.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
if [[ "$with_quark" == YES || "$with_cloud_auth" == YES ]]; then
  local_install_config="$staging/LocalInstall.xcconfig"
  printf 'MANJIAN_QUARK_LOCAL_INSTALL = %s\nMANJIAN_CLOUD_AUTH_LOCAL_INSTALL = %s\n' \
    "$with_quark" "$with_cloud_auth" > "$local_install_config"
  dart_defines=()
  if [[ "$with_quark" == YES ]]; then
    dart_defines+=(
      --dart-define=MANJIAN_QUARK_LOCAL_INSTALL=true
      --dart-define=MANJIAN_QUARK_LINK_COMPARISON=true
      --dart-define=MANJIAN_QUARK_LINK_COMPARISON_LEGACY=true
    )
  fi
  if [[ "$with_cloud_auth" == YES ]]; then
    dart_defines+=(--dart-define=MANJIAN_CLOUD_AUTH_LOCAL_INSTALL=true)
  fi
  (
    cd "$repo_dir/apps/comicnotes"
    XCODE_XCCONFIG_FILE="$local_install_config" flutter build macos --debug \
      --target lib/main.dart "${dart_defines[@]}"
  )
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :ManjianQuarkLocalInstall' "$source_app/Contents/Info.plist")" == "$with_quark" ]]
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :ManjianCloudAuthLocalInstall' "$source_app/Contents/Info.plist")" == "$with_cloud_auth" ]]
fi
require_production_entrypoint() {
  local entrypoint="$1/Contents/Resources/ManjianEntrypoint"
  local bundle_id
  bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null)" || bundle_id=''
  if [[ "$bundle_id" != 'com.example.comicnotes' ]]; then
    echo 'The daily installer requires the com.example.comicnotes application bundle.' >&2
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
