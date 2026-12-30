"""저장소 루트에서 python3 docs/performance/trace.py > trace.log 실행"""
from pathlib import Path
from tempfile import TemporaryDirectory
import platform
import subprocess


def inject(source, before, after):
    if source.count(before) != 1:
        raise ValueError(f"계측 위치 확인 필요: {before}")
    return source.replace(before, after)


# 제품 소스는 변경하지 않고 임시 복사본에만 이벤트를 추가한다
def instrument(path):
    s = path.read_text()
    if path.name == "WebPFrames.swift":
        s = inject(s, "private static let cacheLimit", """
    static func testLimit(_ limit: Int) {
        cache.withLock { cache in
            cache.countLimit = limit
            if limit > 0 { cache.removeAllObjects() }
        }
    }
    private static let cacheLimit""")
        s = inject(s, "if keys[index] === key { keys[index] = nil }",
                   'if keys[index] === key { Trace.event("release", index); keys[index] = nil }')
        loc = "        if let frame = cachedFrame(index, maxPixel) { return frame }"
        s = inject(s, loc, loc + """
        Trace.event("decode_start", index)
        defer { Trace.event("decode_end", index) }""")
    elif path.name == "AnimationMask.swift":
        loc = "private func calculate(_ source: CGImageSource) -> AnimationMask? {"
        s = inject(s, loc, loc + """
        Trace.event("mask_start")
        defer { Trace.event("mask_end") }""")
    elif path.name == "StickerView.swift":
        for loc, name in [('if maskTask == nil {', 'mask_request'), ('pauseReason = reason', 'visibility')]:
            value = ', reason == nil ? 1 : 0' if name == 'visibility' else ''
            s = inject(s, loc, loc + f'\n        Trace.event("{name}"{value})')
        loc = '        display(frame.pixels, size: bounds.size)'
        s = inject(s, loc, '        Trace.frames += 1\n' + loc)
    return s


with TemporaryDirectory() as tmp:
    work = Path(tmp)
    tools = Path("docs/performance")
    files = []
    for path in sorted(Path("Sources").glob("*.swift")):
        copy = work / path.name
        copy.write_text(instrument(path))
        files.append(copy)
    s = (tools / "Baseline.swift").read_text()
    start = s.index("        // 복구 직후")
    end = s.index("\n    }\n\n    @MainActor\n    static func main", start)
    s = s[:start] + """
        try await Trace.run(manager, views)
""" + s[end:]
    main = work / "Baseline.swift"
    main.write_text(s)
    exe = work / "trace"
    subprocess.run(["swiftc", "-swift-version", "6", "-package-name", "DeskSticker",
                    "-target", platform.machine()+"-apple-macosx13.0", "-O", "-parse-as-library",
                    "-module-cache-path", work / "cache", *files, "StickerStore.swift", main,
                    tools / "Stability.swift", tools / "Trace.swift", "-o", exe], check=True)
    subprocess.run([exe, "four", "Tests/Fixtures/moving-oval.webp"], check=True)
