#!/bin/bash
set -euo pipefail

work=.build/distribution
mkdir -p "$work"
version=2.11.0
# Same archive and checksum as the upstream Sparkle Package.swift at this tag.
sha=f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15
archive="$work/Sparkle-$version.zip"
if [[ ! -f "$archive" ]]; then
    curl --fail --location --retry 3 --proto '=https' \
        "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-for-Swift-Package-Manager.zip" \
        -o "$archive.part"
    printf '%s  %s\n' "$sha" "$archive.part" | shasum -a 256 -c -
    mv "$archive.part" "$archive"
fi
printf '%s  %s\n' "$sha" "$archive" | shasum -a 256 -c -
ditto -x -k "$archive" "$work/Sparkle"

if [[ ! -x "$work/venv/bin/python" ]]; then
    python3 -c 'import sys; sys.version_info >= (3, 11) or sys.exit("Install Python 3.11 or later to build the DMG.")'
    python3 -m venv "$work/venv"
fi
"$work/venv/bin/python" -m pip --disable-pip-version-check install \
    --only-binary=:all: --require-hashes -r Scripts/Release/requirements.txt
