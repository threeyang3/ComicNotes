#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
app="${1:?Usage: build-local-invite-app.sh /path/to/ManjianInvite.app}"
[[ "$app" = /*.app && ! -e "$app" && ! -L "$app" ]]
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/src"
cp "$root/copy-local-invite.mjs" "$app/Contents/Resources/"
cp "$root/src/local_invites.mjs" "$app/Contents/Resources/src/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>ManjianInvite</string>
<key>CFBundleIdentifier</key><string>com.example.comicnotes.local-invite</string>
<key>CFBundleName</key><string>漫笺邀请</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
</dict></plist>
PLIST
/usr/bin/swiftc -swift-version 5 -O "$root/local-invite-app.swift" -o "$app/Contents/MacOS/ManjianInvite"
/usr/bin/codesign --sign - --force "$app"
/usr/bin/codesign --verify --strict "$app"
