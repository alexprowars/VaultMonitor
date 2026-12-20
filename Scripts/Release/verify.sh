#!/bin/bash
source Scripts/Release/config.sh
disk="$1"
hdiutil verify "$disk"
mount="$(mktemp -d "$PWD/$work/verify.XXXXXXXX")"
hdiutil attach -nobrowse -readonly -mountpoint "$mount" "$disk" >/dev/null
trap 'hdiutil detach "$mount" >/dev/null && rmdir "$mount"' EXIT

app="$mount/VaultMonitor.app"
info="$app/Contents/Info.plist"
binary="$app/Contents/MacOS/VaultMonitor"
resources="$app/Contents/Resources"
test "$(readlink "$mount/Applications")" = /Applications
test -s "$mount/.background.tiff"
test -s "$mount/.DS_Store"
for item in AppIcon.icns Sparkle-LICENSE.txt SwiftTerm-LICENSE.txt en.lproj/Localizable.strings ru.lproj/Localizable.strings; do
    test -s "$resources/$item" || { echo "Missing $item" >&2; exit 1; }
done
while IFS= read -r -d '' script; do
    cmp "$script" "$resources/$(basename "$script")"
done < <(find VaultMonitor -type f -name '*.py' -print0)
codesign --verify --strict --deep "$app"
signature="$(codesign -dvv "$app" 2>&1)"
grep -x 'Signature=adhoc' <<< "$signature"
grep -F 'runtime)' <<< "$signature"
codesign -d --entitlements - --xml "$app" 2>/dev/null | python3 -c '
import plistlib, sys
if plistlib.loads(sys.stdin.buffer.read()) != {"com.apple.security.cs.disable-library-validation": True}:
    sys.exit("Unexpected ad hoc entitlements")
'
test "$(plutil -extract CFBundleIdentifier raw "$info")" = "$account"
test "$(plutil -extract CFBundleShortVersionString raw "$info")" = "$version"
test "$(plutil -extract CFBundleVersion raw "$info")" = "$build"
test "$(plutil -extract LSMinimumSystemVersion raw "$info")" = "$minimum"
test "$(xcrun vtool -show-build "$binary" | awk '$1 == "minos" {print $2}')" = "$minimum"
otool -L "$binary" | grep -F '@rpath/Sparkle.framework/'
otool -l "$binary" | grep -F '@executable_path/../Frameworks'
for key in SUFeedURL SUPublicEDKey SURequireSignedFeed SURequireFeedBundleIdentifier SUVerifyUpdateBeforeExtraction; do
    test "$(plutil -extract "$key" raw "$info")" = "$(plutil -extract "$key" raw "$settings")"
done
while IFS= read -r -d '' executable; do
    test "$(xcrun lipo -archs "$executable")" = arm64
done < <(find "$app" -type f -perm -111 -print0)
if LC_ALL=C grep -raFl "$HOME/" "$app"; then
    echo "Found a local home directory in the distributed bundle." >&2
    exit 1
fi
echo "Verified VaultMonitor $version ($build), Sparkle, bundled resources and Applications link."
