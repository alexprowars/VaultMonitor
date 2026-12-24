#!/bin/bash
source Scripts/Release/config.sh
mkdir -p dist
stage="$(mktemp -d "$PWD/$work/stage.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT

app="$stage/VaultMonitor.app"
ditto "$1" "$app"
framework="$app/Contents/Frameworks/Sparkle.framework"
mkdir -p "$app/Contents/Frameworks"
ditto "$work/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$framework"
# Thin the nested helpers as well as the framework, then verify Sparkle's own signature.
while IFS= read -r -d '' executable; do
    architectures="$(xcrun lipo -archs "$executable")"
    echo "Packaging ${executable#"$framework/"} ($architectures)"
    if [[ "$architectures" == *x86_64* ]]; then
        xcrun lipo "$executable" -thin arm64 -output "$executable"
    fi
done < <(find "$framework" -type f -perm -111 -print0)
install -m 644 "$work/Sparkle/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
/usr/libexec/PlistBuddy -c "Merge $settings" "$app/Contents/Info.plist"
xcrun strip -S "$app/Contents/MacOS/VaultMonitor"
codesign --verify --deep --strict "$framework"
codesign --force --sign - --options runtime --timestamp=none \
    --entitlements VaultMonitorWidget.entitlements "$app/Contents/PlugIns/VaultMonitorWidget.appex"
codesign --force --sign - --options runtime --timestamp=none \
    --entitlements Scripts/Release/AdHoc.entitlements "$app"
codesign --verify --deep --strict "$app"

xcrun swift Scripts/Release/background.swift "$stage"
"$work/venv/bin/dmgbuild" -s Scripts/Release/dmg-settings.py -D "stage=$stage" "VaultMonitor" "$stage/$image"
bash Scripts/Release/verify.sh "$stage/$image"
(cd "$stage" && shasum -a 256 "$image" > "$image.sha256")
mv "$stage/$image" "$stage/$image.sha256" dist/
echo "DMG  $PWD/dist/$image"
