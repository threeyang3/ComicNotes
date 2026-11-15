#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
mode="${1:-check}"
case "$mode" in
  policy|check|simulator|device-build) ;;
  *) printf 'Usage: bash tools/check_ipad_workspace.sh [policy|check|simulator|device-build]\n' >&2; exit 2 ;;
esac
command -v swiftc >/dev/null || { echo 'Swift compiler is required.' >&2; exit 1; }
work="$(mktemp -d "${TMPDIR:-/tmp}/manjian-ipad-check.XXXXXX")"
trap 'rm -rf "$work"' EXIT
swiftc "$root/packages/comicnotes_ipad/ios/Classes/IPadTransferPolicy.swift" \
  "$root/packages/comicnotes_ipad/test/transfer_policy_tests.swift" -o "$work/policy"
"$work/policy"
[[ "$mode" == policy ]] && exit 0
command -v flutter >/dev/null || { echo 'Flutter SDK is required for widget tests/builds.' >&2; exit 1; }
cd "$root"
flutter pub get
(cd packages/comicnotes_ipad && flutter test test/file_transfer_test.dart)
(cd apps/comicnotes && flutter test \
  test/ipad_adaptive_navigation_test.dart \
  test/ipad_touch_controls_test.dart \
  test/external_file_navigation_test.dart)
(cd apps/comicnotes && flutter analyze)
if [[ "$mode" == simulator || "$mode" == device-build ]]; then
  [[ "$(uname -s)" == Darwin ]] || { echo 'An Xcode-equipped Mac is required.' >&2; exit 1; }
  xcodebuild -version
  cd "$root/apps/comicnotes"
  if [[ "$mode" == simulator ]]; then
    flutter build ios --simulator --debug --dart-define=MANJIAN_IPAD_PRIVATE_TEST=true
  else
    flutter build ios --debug --no-codesign --dart-define=MANJIAN_IPAD_PRIVATE_TEST=true
  fi
fi
