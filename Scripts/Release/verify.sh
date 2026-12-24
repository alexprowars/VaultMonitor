#!/bin/bash
source Scripts/Release/config.sh
disk="$1"
trap 'echo "DMG verification failed at line $LINENO: $BASH_COMMAND" >&2' ERR

function expect_value() {
    if [[ "$2" != "$3" ]]; then
        printf 'Mismatch for %s. Expected <%s>, got <%s>\n' "$1" "$3" "$2" >&2
        exit 1
    fi
}

hdiutil verify "$disk"
mkdir -p "$work"
mount="$(mktemp -d "$PWD/$work/verify.XXXXXXXX")"
trap 'rmdir "$mount"' EXIT
if diskutil image attach --help >/dev/null 2>&1; then
    diskutil image attach --mountOptions nobrowse --readOnly --mountPoint "$mount" "$disk" >/dev/null
else
    hdiutil attach -nobrowse -readonly -mountpoint "$mount" "$disk" >/dev/null
fi
trap 'diskutil eject "$mount" >/dev/null && { [[ ! -d "$mount" ]] || rmdir "$mount"; }' EXIT

app="$mount/VaultMonitor.app"
info="$app/Contents/Info.plist"
binary="$app/Contents/MacOS/VaultMonitor"
resources="$app/Contents/Resources"
expect_value "Applications link" "$(readlink "$mount/Applications")" /Applications
test -s "$mount/.background.tiff"
test -s "$mount/.DS_Store"
for item in AppIcon.icns Sparkle-LICENSE.txt SwiftTerm-LICENSE.txt noVNC-LICENSE.txt VMViewer.js Agent-LICENSE.txt AgentManifest.json en.lproj/Localizable.strings ru.lproj/Localizable.strings; do
    test -s "$resources/$item" || { echo "Missing $item" >&2; exit 1; }
done
while IFS= read -r -d '' script; do
    cmp "$script" "$resources/$(basename "$script")"
done < <(find VaultMonitor -type f \( -name '*.py' -o -name 'VMViewer.js' \) -print0)
python3 Agent/verify.py "$resources"
codesign --verify --strict --deep "$app"
codesign -d --entitlements - --xml "$app/Contents/PlugIns/VaultMonitorWidget.appex" 2>/dev/null | python3 -c '
import plistlib, sys
if plistlib.loads(sys.stdin.buffer.read()) != plistlib.load(open("VaultMonitorWidget.entitlements", "rb")):
    sys.exit("Unexpected widget entitlements")
'
signature="$(codesign -dvv "$app" 2>&1)"
grep -x 'Signature=adhoc' <<< "$signature"
grep -F 'runtime)' <<< "$signature"
codesign -d --entitlements - --xml "$app" 2>/dev/null | python3 -c '
import plistlib, sys
if plistlib.loads(sys.stdin.buffer.read()) != {"com.apple.security.cs.disable-library-validation": True}:
    sys.exit("Unexpected ad hoc entitlements")
'
expect_value CFBundleIdentifier "$(plutil -extract CFBundleIdentifier raw "$info")" "$account"
expect_value CFBundleShortVersionString "$(plutil -extract CFBundleShortVersionString raw "$info")" "$version"
expect_value CFBundleVersion "$(plutil -extract CFBundleVersion raw "$info")" "$build"
expect_value LSMinimumSystemVersion "$(plutil -extract LSMinimumSystemVersion raw "$info")" "$minimum"
expect_value "Mach-O deployment target" "$(xcrun vtool -show-build "$binary" | awk '$1 == "minos" {print $2}')" "$minimum"
otool -L "$binary" | grep -F '@rpath/Sparkle.framework/'
otool -l "$binary" | grep -F '@executable_path/../Frameworks'
python3 - "$info" "$settings" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as source:
    info = plistlib.load(source)
with open(sys.argv[2], "rb") as source:
    updates = plistlib.load(source)
for key in ("SUFeedURL", "SUPublicEDKey", "SURequireSignedFeed", "SURequireFeedBundleIdentifier", "SUVerifyUpdateBeforeExtraction"):
    expected, actual = updates[key], info.get(key)
    if type(actual) is not type(expected) or actual != expected:
        sys.exit(f"Sparkle setting {key} mismatch. Expected {expected!r}, got {actual!r}")
print("Verified Sparkle feed URL, public key and signature requirements.")
PY
while IFS= read -r -d '' executable; do
    architectures="$(xcrun lipo -archs "$executable" | awk '{$1=$1; print}')"
    expect_value "${executable#"$app/"} architectures" "$architectures" arm64
    echo "Verified ${executable#"$app/"} ($architectures)"
done < <(find "$app" -type f -perm -111 -print0)
if LC_ALL=C grep -raFl "$HOME/" "$app"; then
    echo "Found a local home directory in the distributed bundle." >&2
    exit 1
fi
echo "Verified VaultMonitor $version ($build), Sparkle, bundled resources and Applications link."
