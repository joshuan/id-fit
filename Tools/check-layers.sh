#!/bin/sh
# Keeps the layers of the app apart. Each may know the ones before it:
#
#   Model     rules, pure and synchronous: no files, no pixels, no interface
#   Services  files and pixels: no app state, no interface
#   Store     the one owner of a document: no interface
#   Views     interface: no files
#   App       windows, menus, the way in and out
#
# The compiler sees one module and would let any of them reach into any other,
# so this is what notices. Run by `make lint`.
set -eu
cd "$(dirname "$0")/../Sources/IdFit"

failed=0

# forbid <layer> <why> <pattern> — comments do not count.
forbid() {
    found=$(grep -rnE "$3" "$1" --include='*.swift' | grep -vE '^[^:]+:[0-9]+: *//' || true)
    if [ -n "$found" ]; then
        printf 'error: %s %s\n%s\n' "$1" "$2" "$found"
        failed=1
    fi
}

# The types a layer declares at the top level, as one alternation.
types() {
    find "$@" -name '*.swift' -exec cat {} + |
        sed -nE 's/^(@[A-Za-z]+ )*(final )?(struct|class|enum|actor) ([A-Za-z]+).*/\4/p' |
        sort -u | paste -sd '|' -
}

forbid Model "must stay free of files, pixels and interface" \
    '^import (AppKit|SwiftUI|PDFKit|ImageIO|Vision|CoreImage)|FileManager|URLSession|UserDefaults'
forbid Model "must not know the layers above it" "\b($(types Services Store Views App))\b"
forbid Services "must not know the layers above it" "\b($(types Store Views App))\b|import SwiftUI"
forbid Store "must not know the interface" "\b($(types Views App))\b|^import (AppKit|SwiftUI)"
forbid Views "must leave files to the services" \
    'FileManager|^import (PDFKit|ImageIO|Vision)|\.write\(to:|Data\(contentsOf'
forbid Views "must not know the app around it" "\b($(types App))\b"

# Only an apply may throw a scan away, and only through the Trash.
found=$(grep -rln 'trashItem' . | grep -v '^\./Services/OriginalsWriter.swift$' || true)
if [ -n "$found" ]; then
    printf 'error: only OriginalsWriter may delete a scan\n%s\n' "$found"
    failed=1
fi

exit $failed
