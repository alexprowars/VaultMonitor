#!/bin/bash
# Keep the release version, build number and deployment target in the Xcode project.
set -euo pipefail

function project_setting() {
    awk -v key="$1" '$1 == key { sub(/;$/, "", $3); print $3 }' VaultMonitor.xcodeproj/project.pbxproj | sort -u
}

version="$(project_setting MARKETING_VERSION)"
build="$(project_setting CURRENT_PROJECT_VERSION)"
minimum="$(project_setting MACOSX_DEPLOYMENT_TARGET)"
if ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[1-9][0-9]*$ && "$minimum" =~ ^[0-9]+\.[0-9]+$ ]]; then
    echo "Expected consistent Xcode versions in Debug and Release." >&2
    exit 1
fi
if [[ "${GITHUB_REF_TYPE:-}" == tag && "${GITHUB_REF_NAME:-}" != "v$version" ]]; then
    echo "Expected tag v$version for this build." >&2
    exit 1
fi
account=com.vaultmonitor.mac
work=.build/distribution
image="VaultMonitor-$version-arm64.dmg"
output="dist/releases/v$version"
settings=Scripts/Release/Updates.plist
