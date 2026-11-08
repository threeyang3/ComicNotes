#!/usr/bin/env bash
# Pure checks never require a browser or platform Keychain. Native smoke is explicit.
set -euo pipefail
cd "$(dirname "$0")/.."
paths=(packages/comicnotes_{core,sources,application,annotations,library,documents,database,reader,design,source_baidu,source_115,source_quark} apps/comicnotes)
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
(cd apps/comicnotes && flutter test test --reporter expanded)
# Keep the default-build guards covered above, then exercise opt-in paths.
(cd apps/comicnotes && flutter test \
  --dart-define=MANJIAN_QUARK_EXPERIMENT=true \
  test/account_controller_test.dart \
  test/nutstore_sync_test.dart \
  test/quark_volume_recovery_test.dart \
  --name '[Qq]uark' --reporter expanded)
if [[ "${1:-}" == "--macos" ]]; then
  bash tools/check_cloud_auth_macos.sh
  (cd apps/comicnotes && flutter test integration_test/keychain_smoke_test.dart -d macos --reporter expanded)
  # The native test builds its own Dart entrypoint into the Debug bundle.
  # Leave the normal application in that location for local installation.
  (cd apps/comicnotes && flutter build macos --debug --target lib/main.dart)
fi
git diff --check
