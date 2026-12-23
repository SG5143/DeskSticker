#!/bin/sh
set -eu
cd "$(dirname "$0")"
app=DeskSticker.app/Contents
mkdir -p "$app/MacOS"
cp Info.plist "$app/"
swiftc -module-cache-path "$TMPDIR/DeskStickerModules" main.swift StickerStore.swift Sources/*.swift -o "$app/MacOS/DeskSticker"
codesign --force --sign - DeskSticker.app
codesign --verify DeskSticker.app

# 이 폴더에서 실행한 앱만 정상 종료하고 설정 저장이 끝날 때까지 대기
swift -module-cache-path "$TMPDIR/DeskStickerModules" - <<'SWIFT'
import AppKit

let bundle = URL(fileURLWithPath: "DeskSticker.app", isDirectory: true).resolvingSymlinksInPath()
let running = NSRunningApplication.runningApplications(withBundleIdentifier: "local.daggu.DeskSticker")
    .filter { $0.bundleURL?.resolvingSymlinksInPath().path == bundle.path }

for app in running { app.terminate() }
let deadline = Date(timeIntervalSinceNow: 10)
while running.contains(where: { !$0.isTerminated }) {
    if Date() >= deadline {
        fputs("DeskSticker가 종료되지 않아 재실행을 중단했습니다.\n", stderr)
        exit(1)
    }
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
}
SWIFT

open "$PWD/DeskSticker.app"
