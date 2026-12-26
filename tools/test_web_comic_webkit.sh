#!/bin/bash
# Windowless macOS unit tests, offline by default. No app bundle or Flutter build.
# Explicit opt-in for measuring public directory and chapter discovery:
# bash tools/test_web_comic_webkit.sh --live [project-root] [all|copies|copyCn|copy|baozi]
# --reader [copyMangaCn|copyManga|baozi] runs the Flutter reader and real images.
set -euo pipefail
cd "$(dirname "$0")/.."
project=$PWD
if [[ ${1:-} == --live && $# -le 3 ]]; then
  project=${2:-$project}
  set -- --live "${3:-all}"
elif [[ ${1:-} == --reader && $# -le 2 ]]; then
  case "${2:-}" in
    ''|copyMangaCn|copyManga|baozi) ;;
    *) echo "Unknown website" >&2; exit 2 ;;
  esac
elif [[ $# -ne 0 ]]; then
  echo "Expected no arguments, --reader [site] or --live [project-root] [all|copies|copyCn|copy|baozi]" >&2
  exit 2
fi
workspace=$(mktemp -d "${TMPDIR:-/tmp}/manjian-webkit-tests.XXXXXXXX")
cleanup() {
  local size
  size=$(du -sk "$workspace" | cut -f1)
  rm -rf "$workspace"
  echo "Removed temporary WebKit test workspace ($size KiB)"
}
trap cleanup EXIT
trap 'exit 130' INT HUP TERM
workspace=$(cd "$workspace" && pwd -P)
export TMPDIR="$workspace/"
mkdir "$workspace/rules"
cp "$project"/apps/comicnotes/assets/web_comics/website_{home,browse}.js \
  "$project"/apps/comicnotes/lib/features/web_comics/{official_comic_webview,website_content_probe}.dart \
  tools/WebComicWebKit{Tests,Live}.swift "$workspace/"
(
cd "$workspace"
export HOME="$workspace" CFFIXED_USER_HOME="$workspace"
xcrun swiftc -parse-as-library -swift-version 5 -module-cache-path "$workspace/modules" \
  WebComicWebKit{Tests,Live}.swift -o tests
if [[ ${1:-} != --reader ]]; then ./tests "$@"; fi
)
if [[ ${1:-} == --reader ]]; then
  cd "$project/apps/comicnotes"
  export MANJIAN_WEBKIT_TEST_DIR="$workspace"
  flutter test --no-pub -r expanded --dart-define=MANJIAN_LIVE_WEB_COMIC=true \
    --dart-define=MANJIAN_WEB_SITE="${2:-}" tool/web_comic_webkit_live_test.dart
fi
