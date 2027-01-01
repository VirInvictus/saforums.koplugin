#!/bin/sh
# Prints one release's patchnotes entry, heading included: release-notes.sh v0.5.5
set -eu

awk -v tag="$1" '
    /^## / { found = ($2 == tag) }
    found  { entry = entry $0 "\n" }
    END {
        sub(/\n+$/, "", entry)
        if (entry == "") exit 1
        print entry
    }
' patchnotes.md
