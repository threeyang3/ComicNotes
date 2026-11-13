#!/usr/bin/env bash
set -euo pipefail
if [[ $# != 1 || "$1" == -* || -z "$1" ]]; then
  echo 'Usage: bash tools/run_ipad_private.sh <explicit-device-id>' >&2
  echo 'List devices with: flutter devices' >&2
  exit 2
fi
[[ "$(uname -s)" == Darwin ]] || { echo 'Use a Mac with Xcode and your paired iPad.' >&2; exit 1; }
command -v flutter >/dev/null || { echo 'Flutter SDK is required.' >&2; exit 1; }
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root/apps/comicnotes"
# No uninstall, identity change, credentials reset, signing edit or App Store upload.
# Signing must already be configured for this explicit personal test device.
exec flutter run --debug --device-id "$1" --dart-define=MANJIAN_IPAD_PRIVATE_TEST=true
