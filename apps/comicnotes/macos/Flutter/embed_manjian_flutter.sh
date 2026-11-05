#!/bin/sh
set -eu

entrypoint="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/ManjianEntrypoint"
rm -f "$entrypoint"
printf '%s.app\n' "$PRODUCT_NAME" > "$PROJECT_DIR/Flutter/ephemeral/.app_filename"
"$FLUTTER_ROOT/packages/flutter_tools/bin/macos_assemble.sh" embed

# Use the same target setting and default as Flutter's Xcode backend.
case "${FLUTTER_TARGET-lib/main.dart}" in
  lib/main.dart|./lib/main.dart|"${FLUTTER_APPLICATION_PATH:-$PROJECT_DIR/..}/lib/main.dart")
    printf 'lib/main.dart\n' > "$entrypoint" ;;
  *)
    printf 'alternate\n' > "$entrypoint" ;;
esac
