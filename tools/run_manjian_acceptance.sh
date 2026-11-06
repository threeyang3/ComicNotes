#!/usr/bin/env bash
set -euo pipefail
umask 077

usage() {
  cat >&2 <<'EOF'
Usage: bash tools/run_manjian_acceptance.sh <mode> [input]
  baidu-readonly <private-input.json>
  baidu-offline  <private-input.json>
  format-library <sample-directory>
  format-samples <sample-directory>
  light-preview
EOF
  exit 2
}

mode="${1:-}"
input="${2:-}"
case "$mode" in
  baidu-readonly|baidu-offline) [[ $# == 2 && -f "$input" ]] || usage ;;
  format-library|format-samples) [[ $# == 2 && -d "$input" ]] || usage ;;
  light-preview) [[ $# == 1 ]] || usage ;;
  *) usage ;;
esac

repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
app_dir="$repo_dir/apps/comicnotes"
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
  light-preview)
    cd "$app_dir"
    flutter build macos --debug --target tool/light_preview.dart "$workspace_define"
    build/macos/Build/Products/Debug/comicnotes.app/Contents/MacOS/comicnotes
    ;;
esac
