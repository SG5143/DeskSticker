#!/bin/sh
set -eu
cd "$(dirname "$0")"
app=DeskSticker.app/Contents
mkdir -p "$app/MacOS"
cp Info.plist "$app/"
swiftc -module-cache-path "$TMPDIR/DeskStickerModules" main.swift StickerStore.swift Sources/*.swift -o "$app/MacOS/DeskSticker"
codesign --force --sign - DeskSticker.app
