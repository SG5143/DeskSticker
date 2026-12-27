#!/bin/sh
set -eu
cd "$(dirname "$0")"

# Swift 버전과 최소 macOS 버전은 Package.swift에서 관리한다.
swift build -c release --product DeskSticker
bin_dir=$(swift build -c release --show-bin-path)

app=DeskSticker.app/Contents
mkdir -p "$app/MacOS"
cp Info.plist "$app/"

# 실행 중인 파일을 직접 덮어쓰지 않고 새 파일로 교체한다.
install -m 755 "$bin_dir/DeskSticker" "$app/MacOS/DeskSticker.new"
mv -f "$app/MacOS/DeskSticker.new" "$app/MacOS/DeskSticker"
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
