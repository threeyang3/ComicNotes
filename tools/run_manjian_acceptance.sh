#!/usr/bin/env bash
set -euo pipefail
umask 077

usage() {
  cat >&2 <<'EOF'
Usage: bash tools/run_manjian_acceptance.sh <mode> [input]
  baidu-readonly <private-input.json>
  baidu-offline  <private-input.json>
  mangatag-baidu <private-input.json>
  format-library <sample-directory>
  format-samples <sample-directory>
  editorial-samples <sample.cbz> <sample.epub> <sample.pdf>
  editorial-online <Takagi-volume-4-jp.cbz>
  local-metadata <Conan-volume-1.cbz> <manga.epub> <manga.pdf>
  editorial-aot <AOT-volume-1.cbz> <AOT-volume-2.cbz> <AOT-volume-3.cbz>
  editorial-chainsaw <Chainsaw-volume-1.pdf> <Chainsaw-volume-2.pdf> <Chainsaw-volume-3.pdf>
  editorial-pdf-xref <Chainsaw-volume-11.pdf>
  editorial-epub <manga-volume-1.epub> <manga-volume-2.epub> <NCX-only-manga.epub>
  light-preview
  agent-native [<sample.pdf> <sample.epub>]
  quark-preview [--restart]
  cloud-auth-preview [--restart|--build-only] [--use-built]
EOF
  exit 2
}

mode="${1:-}"
input="${2:-}"
case "$mode" in
  baidu-readonly|baidu-offline|mangatag-baidu) [[ $# == 2 && -f "$input" ]] || usage ;;
  format-library|format-samples) [[ $# == 2 && -d "$input" ]] || usage ;;
  editorial-samples|editorial-aot|editorial-chainsaw|editorial-epub|local-metadata)
    [[ $# == 4 && -f "$2" && -f "$3" && -f "$4" ]] || usage
    ;;
  editorial-online|editorial-pdf-xref) [[ $# == 2 && -f "$input" ]] || usage ;;
  light-preview) [[ $# == 1 ]] || usage ;;
  agent-native) [[ $# == 1 || ( $# == 3 && -f "$2" && -f "$3" ) ]] || usage ;;
  quark-preview) [[ $# == 1 || ( $# == 2 && "$input" == --restart ) ]] || usage ;;
  cloud-auth-preview) [[ $# == 1 || ( $# == 2 && ( "$input" == --restart || "$input" == --build-only ) ) || ( $# == 3 && "$input" == --restart && "$3" == --use-built ) ]] || usage ;;
  *) usage ;;
esac

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
app_dir="$repo_dir/apps/comicnotes"

if [[ "$mode" == cloud-auth-preview ]]; then
  bundle_id=com.example.comicnotes.cloud-auth-preview
  container_tmp="$HOME/Library/Containers/$bundle_id/Data/tmp"
  mkdir -p "$container_tmp"
  container_tmp="$(cd "$container_tmp" && pwd -P)"
  [[ "$container_tmp" == */Containers/"$bundle_id"/Data/tmp ]]
  workspace="$(mktemp -d "$container_tmp/manjian-cloud.XXXXXXXX")"
  scope="$(uuidgen)"
  executable=''
  preview_pid=''
  cleanup_cloud_preview() {
    local status=$?
    trap - EXIT
    trap '' HUP INT TERM
    if [[ -n "$preview_pid" ]]; then
      kill -TERM "$preview_pid" 2>/dev/null || :
      wait "$preview_pid" || :
    fi
    if [[ -n "$executable" ]] && ! MANJIAN_CLOUD_AUTH_KEYCHAIN_SCOPE="$scope" \
      MANJIAN_CLOUD_AUTH_CLEANUP_ONLY=1 "$executable"; then
      printf '%s\n' 'Could not clear the preview run’s Keychain items.' >&2
      status=1
    fi
    rm -rf -- "$workspace" || status=1
    exit "$status"
  }
  trap cleanup_cloud_preview EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  printf 'MANJIAN_BUNDLE_IDENTIFIER = %s\nMANJIAN_URL_SCHEME = manjian-cloud-auth-preview\nMANJIAN_DISPLAY_NAME = 漫笺网盘试用\n' \
    "$bundle_id" > "$workspace/CloudAuthPreview.xcconfig"
  cd "$app_dir"
  unset COMICNOTES_DEVELOPMENT_AUTH BAIDU_CLIENT_ID BAIDU_CLIENT_SECRET BAIDU_SCOPE
  if [[ "${3:-}" != --use-built ]]; then
    XCODE_XCCONFIG_FILE="$workspace/CloudAuthPreview.xcconfig" \
      flutter build macos --release --no-tree-shake-icons --target lib/main.dart \
        --dart-define=MANJIAN_CLOUD_AUTH_PREVIEW=true
  fi
  bundle="$PWD/build/macos/Build/Products/Release/comicnotes.app"
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$bundle/Contents/Info.plist")" == "$bundle_id" ]]
  if [[ "${3:-}" != --use-built ]]; then
    # Flutter can replace a valid App.framework during an incremental build
    # without updating the outer bundle's seal. Only reseal this preview app.
    codesign --force --sign - --preserve-metadata=identifier,entitlements,flags "$bundle"
  fi
  codesign --verify --deep --strict "$bundle"
  if [[ "$input" == --build-only ]]; then
    exit
  fi
  # Use a unique bundle path for the run. LaunchServices can otherwise
  # resolve the usual build output to an earlier daily-build identifier.
  preview_bundle="$workspace/ManjianCloudPreview.app"
  ditto "$bundle" "$preview_bundle"
  executable="$preview_bundle/Contents/MacOS/comicnotes"
  run_cloud_preview() {
    local result=0
    MANJIAN_CLOUD_AUTH_WORKSPACE="$workspace" \
      MANJIAN_CLOUD_AUTH_KEYCHAIN_SCOPE="$scope" \
      MANJIAN_CLOUD_AUTH_CLEANUP_ONLY=0 "$executable" &
    preview_pid=$!
    wait "$preview_pid" || result=$?
    preview_pid=''
    return "$result"
  }
  if [[ "$input" == --restart ]]; then
    printf '%s\n' 'Phase 1/2: authorize from the app, choose your test book, and quit.'
  fi
  run_cloud_preview
  if [[ "$input" == --restart ]]; then
    printf '%s\n' 'Phase 2/2: verify the account, the same document, saved progress, and the downloaded copy.'
    run_cloud_preview
  fi
  exit
fi

if [[ "$mode" == quark-preview ]]; then
  bundle_id=com.example.comicnotes.quark-experiment
  container_tmp="$HOME/Library/Containers/$bundle_id/Data/tmp"
  mkdir -p "$container_tmp"
  container_tmp="$(cd "$container_tmp" && pwd -P)"
  [[ "$container_tmp" == */Containers/"$bundle_id"/Data/tmp ]]
  scope="$(uuidgen)"
  workspace="$(mktemp -d "$container_tmp/manjian-quark.XXXXXXXX")"
  quark_app=''
  quark_pid=''
  cleanup_quark() {
    local status=$?
    trap - EXIT
    trap '' HUP INT TERM
    if [[ -n "$quark_pid" ]]; then
      kill -TERM "$quark_pid" 2>/dev/null || :
      wait "$quark_pid" || :
    fi
    if [[ -n "$quark_app" ]] && ! MANJIAN_QUARK_EXPERIMENT=1 \
      MANJIAN_QUARK_KEYCHAIN_SCOPE="$scope" MANJIAN_QUARK_CLEANUP_ONLY=1 "$quark_app"; then
      printf '%s\n' 'Could not clear this Quark run’s scoped Keychain items.' >&2
      status=1
    fi
    if ! rm -rf -- "$workspace"; then
      printf '%s\n' 'Could not remove the Quark acceptance workspace.' >&2
      status=1
    fi
    exit "$status"
  }
  trap cleanup_quark EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
  printf 'MANJIAN_BUNDLE_IDENTIFIER = %s\nMANJIAN_URL_SCHEME = manjian-quark-experiment\n' \
    "$bundle_id" > "$workspace/QuarkExperiment.xcconfig"
  cd "$app_dir"
  XCODE_XCCONFIG_FILE="$workspace/QuarkExperiment.xcconfig" \
    flutter build macos --debug --target lib/main.dart \
      --dart-define=MANJIAN_QUARK_EXPERIMENT=true
  bundle=build/macos/Build/Products/Debug/comicnotes.app
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$bundle/Contents/Info.plist")" == "$bundle_id" ]]
  quark_app="$PWD/$bundle/Contents/MacOS/comicnotes"
  run_quark() {
    local result=0
    MANJIAN_QUARK_EXPERIMENT=1 \
      MANJIAN_QUARK_WORKSPACE="$workspace" \
      MANJIAN_QUARK_KEYCHAIN_SCOPE="$scope" \
      MANJIAN_QUARK_CLEANUP_ONLY=0 "$quark_app" &
    quark_pid=$!
    wait "$quark_pid" || result=$?
    quark_pid=''
    return "$result"
  }
  if [[ "$input" == --restart ]]; then
    printf '%s\n' 'Phase 1/2: sign in, import the test book, save a note and reading position, then quit with Command-Q.'
  fi
  run_quark
  if [[ "$input" == --restart ]]; then
    printf '%s\n' 'Phase 2/2: reopen the same test book and verify the restored session, progress, note and downloaded copy.'
    run_quark
  fi
  exit
fi
container_tmp="$HOME/Library/Containers/com.example.comicnotes/Data/tmp"
if [[ ! -d "$container_tmp" || -L "$container_tmp" ]]; then
  printf '%s\n' 'Manjian’s sandbox temporary directory is unavailable. Launch Manjian on this Mac once, then retry.' >&2
  exit 1
fi
container_tmp="$(cd "$container_tmp" && pwd -P)"
workspace="$(mktemp -d "$container_tmp/manjian-acceptance.XXXXXXXX")"
workspace_define="--dart-define=MANJIAN_ACCEPTANCE_WORKSPACE=$workspace"
cleanup_target=''
cleanup_phase=''

run_test() {
  (cd "$app_dir" && flutter test "$1" -d macos --reporter expanded "$workspace_define" "${@:2}")
}

cleanup() {
  local status=$?
  trap - EXIT
  trap '' HUP INT TERM
  if [[ -n "$cleanup_target" ]] && ! run_test "$cleanup_target" "$cleanup_phase"; then
    printf '%s\n' 'The acceptance Keychain cleanup did not complete.' >&2
    status=1
  fi
  if ! rm -rf -- "$workspace"; then
    printf 'Could not remove temporary acceptance data at %s\n' "$workspace" >&2
    status=1
  fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

case "$mode" in
  mangatag-baidu)
    install -m 600 "$input" "$workspace/input.json"
    run_test integration_test/mangatag_baidu_smoke_test.dart
    ;;
  baidu-readonly)
    install -m 600 "$input" "$workspace/input.json"
    target=integration_test/baidu_readonly_smoke_test.dart
    cleanup_target="$target"
    cleanup_phase=--dart-define=F3D_REAL_PHASE=cleanup
    run_test "$target" --dart-define=F3D_REAL_PHASE=import
    run_test "$target" --dart-define=F3D_REAL_PHASE=restart
    ;;
  baidu-offline)
    install -m 600 "$input" "$workspace/input.json"
    target=integration_test/baidu_offline_smoke_test.dart
    cleanup_target="$target"
    cleanup_phase=--dart-define=F4A_REAL_PHASE=cleanup
    run_test "$target" --dart-define=F4A_REAL_PHASE=download
    run_test "$target" --dart-define=F4A_REAL_PHASE=resumeOffline
    run_test "$target" --dart-define=F4A_REAL_PHASE=restart
    ;;
  format-library|format-samples)
    mkdir "$workspace/samples"
    for sample in kaoru-141.pdf kaoru-150-152.epub kaoru-vol01.mobi; do
      install -m 400 "$input/$sample" "$workspace/samples/$sample"
    done
    if [[ "$mode" == format-library ]]; then
      run_test integration_test/format_library_smoke_test.dart --dart-define=MANJIAN_LIBRARY_PHASE=create
      run_test integration_test/format_library_smoke_test.dart --dart-define=MANJIAN_LIBRARY_PHASE=restart
    else
      run_test integration_test/format_samples_smoke_test.dart
    fi
    ;;
  editorial-samples)
    for spec in "cbz:$2" "epub:$3" "pdf:$4"; do
      format="${spec%%:*}"
      sample="${spec#*:}"
      mkdir -p "$workspace/samples/$format"
      install -m 400 "$sample" "$workspace/samples/$format/$(basename "$sample")"
    done
    run_test integration_test/editorial_samples_smoke_test.dart
    ;;
  editorial-online)
    install -m 400 "$input" "$workspace/擅长捉弄人的高木同学 第04卷[日文].cbz"
    run_test integration_test/editorial_online_smoke_test.dart
    ;;
  local-metadata)
    mkdir "$workspace/samples"
    for sample in "${@:2}"; do
      install -m 400 "$sample" "$workspace/samples/$(basename "$sample")"
    done
    run_test integration_test/local_metadata_smoke_test.dart
    ;;
  editorial-aot)
    install -m 400 "$2" "$workspace/进击的巨人 第01卷[台版].cbz"
    install -m 400 "$3" "$workspace/进击的巨人 第02卷[台版].cbz"
    install -m 400 "$4" "$workspace/进击的巨人 第03卷[台版].cbz"
    run_test integration_test/editorial_aot_batch_smoke_test.dart
    ;;
  editorial-chainsaw)
    install -m 400 "$2" "$workspace/电锯人 第01卷[台版].pdf"
    install -m 400 "$3" "$workspace/电锯人 第02卷[台版].pdf"
    install -m 400 "$4" "$workspace/电锯人 第03卷[台版].pdf"
    run_test integration_test/editorial_chainsaw_pdf_batch_smoke_test.dart
    ;;
  editorial-pdf-xref)
    install -m 400 "$input" "$workspace/电锯人 第11卷[台版].pdf"
    run_test integration_test/pdf_smoke_test.dart
    ;;
  editorial-epub)
    install -m 400 "$2" "$workspace/魔都精兵 第01卷[日版].epub"
    install -m 400 "$3" "$workspace/魔都精兵 第02卷[日版].epub"
    install -m 400 "$4" "$workspace/胆大党 第14卷.epub"
    run_test integration_test/editorial_epub_batch_smoke_test.dart
    ;;
  agent-native)
    if [[ $# == 3 ]]; then
      install -m 400 "$2" "$workspace/sample.pdf"
      install -m 400 "$3" "$workspace/sample.epub"
    fi
    run_test integration_test/agent_native_exports_test.dart
    ;;
  light-preview)
    cd "$app_dir"
    flutter build macos --debug --target tool/light_preview.dart "$workspace_define"
    build/macos/Build/Products/Debug/comicnotes.app/Contents/MacOS/comicnotes
    ;;
esac
