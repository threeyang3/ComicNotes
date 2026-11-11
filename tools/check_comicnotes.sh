#!/usr/bin/env bash
# Pure checks never require a browser or platform Keychain. Native smoke is explicit.
set -euo pipefail
cd "$(dirname "$0")/.."
paths=(packages/comicnotes_{core,sources,application,annotations,library,documents,database,reader,design,editorial_native,source_baidu,source_115,source_quark} apps/comicnotes)
format_paths=()
for item in "${paths[@]}"; do format_paths+=("$item/lib" "$item/test"); done
flutter pub get
dart format --output=none --set-exit-if-changed "${format_paths[@]}" apps/comicnotes/integration_test
flutter analyze "${paths[@]}"
for package in core sources application annotations library documents database source_baidu source_115 source_quark; do
  (cd "packages/comicnotes_${package}" && dart test --reporter expanded) || exit 1
done
flutter test packages/comicnotes_reader/test --reporter expanded
flutter test packages/comicnotes_design/test --reporter expanded
flutter test packages/comicnotes_editorial_native/test --reporter expanded
(cd apps/comicnotes && flutter test test --reporter expanded)
# Quark is included in the normal build and the app suite above. Its isolated
# diagnostic workspace does not need a second run of the same Dart tests.
if [[ "${1:-}" == "--macos" ]]; then
  bash tools/check_cloud_auth_macos.sh
  (cd apps/comicnotes && flutter test integration_test/keychain_smoke_test.dart -d macos --reporter expanded)
  # The native test builds its own Dart entrypoint into the Debug bundle.
  # Leave the normal application in that location for local installation.
  (cd apps/comicnotes && flutter build macos --debug --target lib/main.dart)
fi
git diff --check
