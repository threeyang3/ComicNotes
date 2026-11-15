#!/usr/bin/env bash
set -euo pipefail
umask 077

if (( $# > 2 )); then
  echo 'Usage: bash tools/run_manjian_ipad_reading.sh [iPad-device-type-id [iOS-runtime-id]]' >&2
  exit 2
fi
root="$(cd "$(dirname "$0")/.." && pwd)"
workspace="$(mktemp -d "${TMPDIR:-/tmp}/manjian-ipad-reading.XXXXXX")"
device=''
notes_pid=''
native_pid=''
metadata_pid=''
cleanup() {
  local status=$?
  trap - EXIT
  trap '' HUP INT TERM
  touch "$workspace/stop"
  for pid in "$notes_pid" "$native_pid" "$metadata_pid"; do
    if [[ -n "$pid" ]]; then kill -TERM "$pid" 2>/dev/null || :; fi
  done
  if [[ -n "$device" ]]; then
    xcrun simctl shutdown "$device" 2>/dev/null || :
    xcrun simctl delete "$device" || status=1
  fi
  for pid in "$notes_pid" "$native_pid" "$metadata_pid"; do
    if [[ -n "$pid" ]]; then wait "$pid" 2>/dev/null || :; fi
  done
  rm -rf "$workspace"
  exit "$status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

if ! ruby -e 'require "xcodeproj"' 2>/dev/null; then
  # Homebrew CocoaPods bundles the gem used to generate the temporary test target.
  export GEM_HOME="$(HOMEBREW_NO_AUTO_UPDATE=1 brew --prefix cocoapods)/libexec"
fi
ruby "$root/tools/ipad_files_acceptance/create_project.rb" "$workspace" \
  "$root/tools/ipad_files_acceptance/FilesExportTests.swift"
xcodebuild build-for-testing -project "$workspace/IPadFiles.xcodeproj" -scheme IPadFiles \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$workspace/build" -quiet
xctestrun=("$workspace"/build/Build/Products/IPadFiles_*.xctestrun)
[[ ${#xctestrun[@]} == 1 && -f "${xctestrun[0]}" ]]

run="$(uuidgen)"
device="$(xcrun simctl create "Manjian reading acceptance $run" \
  "${1:-com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB}" \
  "${2:-com.apple.CoreSimulator.SimRuntime.iOS-27-0}")"
xcrun simctl bootstatus "$device" -b
unset COMICNOTES_DEVELOPMENT_AUTH BAIDU_CLIENT_ID BAIDU_CLIENT_SECRET BAIDU_SCOPE
cd "$root/apps/comicnotes"
bundle=com.manjian.preview.ipad
runner_dir="tmp/manjian-ipad-notes.$run"
device_test=(test --no-pub --no-uninstall -d "$device" --reporter expanded
  --dart-define=MANJIAN_IPAD_PRIVATE_TEST=true)
notes_test=("${device_test[@]}" --dart-define=MANJIAN_IPAD_NOTES_RUN="$run")

echo 'iPad reading acceptance: touch gestures and note capture'
flutter "${notes_test[@]}" --dart-define=MANJIAN_IPAD_NOTES_PHASE=write \
  integration_test/ipad_notes_restart_test.dart
container="$(xcrun simctl get_app_container "$device" "$bundle" data)"
cp "$container/$runner_dir/notes-checkpoint.json" "$workspace/checkpoint.json"

echo 'iPad reading acceptance: restart, native Files export and return to page'
flutter "${notes_test[@]}" --dart-define=MANJIAN_IPAD_NOTES_PHASE=resume \
  --dart-define=MANJIAN_IPAD_NOTES_FILES=true integration_test/ipad_notes_restart_test.dart &
notes_pid=$!
deadline=$((SECONDS + 180))
until container="$(xcrun simctl get_app_container "$device" "$bundle" data 2>/dev/null)" &&
    [[ -s "$container/$runner_dir/files-ready" ]]; do
  if ! kill -0 "$notes_pid" 2>/dev/null || (( SECONDS >= deadline )); then
    echo 'The iPad Notes workspace did not reach Files export.' >&2
    exit 1
  fi
  sleep 1
done
xcodebuild test-without-building -xctestrun "${xctestrun[0]}" -destination "id=$device" \
  -parallel-testing-enabled NO -resultBundlePath "$workspace/files.xcresult" \
  >"$workspace/files.log" 2>&1 &
native_pid=$!
if ! wait "$native_pid"; then
  tail -100 "$workspace/files.log" >&2
  exit 1
fi
native_pid=''
wait "$notes_pid"
notes_pid=''
python3 "$root/tools/ipad_files_acceptance/verify_exports.py" "$container" "$workspace/checkpoint.json"

echo 'iPad reading acceptance: Mac-published metadata and links'
flutter test --no-pub --reporter expanded \
  --dart-define=MANJIAN_IPAD_METADATA_FIXTURE_DIR="$workspace" \
  tool/ipad_metadata_sync_producer_test.dart >"$workspace/metadata.log" 2>&1 &
metadata_pid=$!
deadline=$((SECONDS + 120))
until [[ -s "$workspace/metadata-dav-url" ]]; do
  if ! kill -0 "$metadata_pid" 2>/dev/null || (( SECONDS >= deadline )); then
    cat "$workspace/metadata.log" >&2
    exit 1
  fi
  sleep 1
done
flutter "${device_test[@]}" \
  --dart-define=MANJIAN_IPAD_METADATA_DAV_URL="$(cat "$workspace/metadata-dav-url")" \
  integration_test/ipad_metadata_sync_test.dart
touch "$workspace/stop"
if ! wait "$metadata_pid"; then
  cat "$workspace/metadata.log" >&2
  exit 1
fi
metadata_pid=''
cat "$workspace/metadata.log"
