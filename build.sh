#!/bin/bash
# ./build.sh        builds and installs to ~/Applications
# ./build.sh --dmg  builds "build/Safari Tab Switcher.dmg" for sharing
#
# SIGN_ID        signing certificate; ad hoc if unset. Use "Apple Development" for local
#                installs so permissions survive rebuilds, "Developer ID Application" for a DMG.
# NOTARY_PROFILE notarizes the DMG, using credentials saved with `notarytool store-credentials`.
set -euo pipefail
cd "$(dirname "$0")"
name="Safari Tab Switcher"
app="build/$name.app"
bin="$app/Contents/MacOS/SafariTabSwitcher"
sign=(--force --options runtime --sign "${SIGN_ID:--}")
if [[ -n "${NOTARY_PROFILE:-}" ]]; then sign+=(--timestamp); fi

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
pids=()
for arch in arm64 x86_64; do
    swiftc -O -swift-version 5 -target "$arch-apple-macosx14.0" Switcher.swift main.swift -o "build/$arch" &
    pids+=($!)
done
for pid in "${pids[@]}"; do wait "$pid"; done
lipo -create build/arm64 build/x86_64 -output "$bin"
"$bin" --selftest
cp Info.plist "$app/Contents/"
cp AppIcon.icns "$app/Contents/Resources/"
codesign "${sign[@]}" --entitlements entitlements.plist "$app"

if [[ "${1:-}" == "--dmg" ]]; then
    dmg="build/$name.dmg"
    stage="$(mktemp -d)"
    trap 'rm -rf "$stage"' EXIT
    ditto "$app" "$stage/$name.app"
    ln -s /Applications "$stage/Applications"
    hdiutil create -quiet -ov -volname "$name" -srcfolder "$stage" -format UDZO "$dmg"
    if [[ -n "${NOTARY_PROFILE:-}" ]]; then
        codesign --force --timestamp --sign "$SIGN_ID" "$dmg"
        xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$dmg"
    fi
    echo "$dmg"
else
    installed="$HOME/Applications/$name.app"
    pkill -x SafariTabSwitcher || true
    mkdir -p "$HOME/Applications"
    ditto "$app" "$installed"
    touch "$installed" # refreshes the cached icon
    open "$installed"
fi
