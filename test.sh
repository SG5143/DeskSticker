#!/bin/sh
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -f "$work/storage" "$work/stickers"; rmdir "$work"' EXIT
swiftc -module-cache-path "$TMPDIR/DeskStickerModules" StickerStore.swift Tests/StorageTests.swift -o "$work/storage"
"$work/storage"
swiftc -module-cache-path "$TMPDIR/DeskStickerModules" StickerStore.swift Sources/*.swift Tests/StickerTests.swift -o "$work/stickers"
"$work/stickers"
