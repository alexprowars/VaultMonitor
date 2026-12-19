#!/bin/sh
# Only VaultMonitorTests needs these inputs. The app never reads the source tree.
set -eu
dest="$SCRIPT_OUTPUT_FILE_0"
mkdir -p "$dest/Integration" "$dest/Scripts"
cp "$SCRIPT_INPUT_FILE_1" "$SCRIPT_INPUT_FILE_2" "$dest/Integration/"
cp "$SCRIPT_INPUT_FILE_3" "$dest/Localizable.json"
for script in "$SCRIPT_INPUT_FILE_4"/*/Scripts/*.py; do
    folder=$(basename "$(dirname "$(dirname "$script")")")
    mkdir -p "$dest/Scripts/$folder"
    cp "$script" "$dest/Scripts/$folder/"
done
