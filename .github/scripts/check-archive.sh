#!/bin/sh
# Reads a release archive's file list on stdin; fails when the plugin would
# install incomplete or carry development files onto a device.
#   git archive --prefix=saforums.koplugin/ HEAD | tar -t | check-archive.sh
#   unzip -Z1 saforums.koplugin-vX.Y.Z.zip | check-archive.sh
set -eu

files=$(cat)
status=0

for needed in main.lua _meta.lua LICENSE VERSION README.md patchnotes.md saforums/ui.lua; do
    if ! printf '%s\n' "$files" | grep -Fqx "saforums.koplugin/$needed"; then
        echo "missing from the archive: $needed" >&2
        status=1
    fi
done

strays=$(printf '%s\n' "$files" \
    | grep -Ev '^saforums\.koplugin/((main|_meta)\.lua|LICENSE|VERSION|README\.md|patchnotes\.md|logo\.svg|saforums/([^/]+\.lua)?)?$' || true)
if [ -n "$strays" ]; then
    echo "does not belong in the archive:" >&2
    printf '%s\n' "$strays" >&2
    status=1
fi

exit $status
