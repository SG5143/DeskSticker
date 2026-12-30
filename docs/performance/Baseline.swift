import Cocoa
import Darwin
import ImageIO

// 제품 코드와 함께 별도의 실행 파일로 빌드하는 성능 측정 도구
// headless는 이미지 처리만, 나머지 모드는 실제 AppKit 창 생성과 재생을 측정
// 실제 사용자 설정 대신 새 임시 폴더에 저장한 테스트 데이터를 사용
@main
struct Baseline {
    enum Failure: Error {
        case invalidInput, missingFrame, missingScreen, invisibleSticker, resourceQuery
        case invalidInterval, unexpectedStickerState
    }

    // 한 시점의 누적 CPU 시간과 현재 RAM 사용량을 읽는 표본
    struct Sample {
        // 부팅 후 경과 시간, 시스템 시각이 변경되어도 측정 간격에 영향을 주지 않음
        let time: TimeInterval
        // 프로세스가 지금까지 사용한 사용자 및 시스템 CPU 시간의 합(초)
        let cpu: Double
        // RSS(바이트), 현재 물리 메모리에 올라와 있는 크기이며 physical footprint와 다름
        let rss: UInt64

        static func take() throws -> Sample {
            // 자기 프로세스만 조회하므로 다른 앱의 정보나 화면 내용을 읽지 않음
            var usage = rusage()
            guard getrusage(RUSAGE_SELF, &usage) == 0 else { throw Failure.resourceQuery }
            func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
            
            // task_info가 요구하는 정수 단위 버퍼 크기와 반환 자료형을 맞춤
            var info = mach_task_basic_info()
            var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
            let status = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
                }
            }

            // API 조회 실패를 0으로 처리하면 실제 사용량으로 오해할 수 있으므로 측정 중단
            guard status == KERN_SUCCESS else { throw Failure.resourceQuery }
            return Sample(time: ProcessInfo.processInfo.systemUptime,
                          cpu: seconds(usage.ru_utime) + seconds(usage.ru_stime), rss: info.resident_size)
        }
    }

    // 시작과 종료를 포함해 1초 간격으로 표본을 수집, GUI는 표본마다 기대 상태를 함께 확인
    @MainActor
    static func interval(
        _ name: String, seconds: Int = 5,
        validate: @MainActor () throws -> Void = {}
    ) async throws {
        guard seconds > 0 else { throw Failure.invalidInterval }
        try validate()
        let first = try Sample.take()
        var last = first
        var peak = first.rss
        var sum = Double(first.rss)

        for _ in 0..<seconds {
            // 메인 실행 루프를 막지 않고 이미지 처리와 창 이벤트가 계속 실행되게 함
            try await Task.sleep(for: .seconds(1))
            try validate()
            last = try Sample.take()
            peak = max(peak, last.rss)
            sum += Double(last.rss)
        }

        // CPU와 RSS의 종료 시점을 동일한 마지막 표본으로 맞춰 비교
        let elapsed = last.time - first.time
        let cpuTime = last.cpu - first.cpu
        guard elapsed > 0, cpuTime >= 0 else { throw Failure.resourceQuery }
        
        // 코어 한 개를 100%로 계산, 여러 코어를 사용하면 100%를 넘을 수 있음
        let percent = 100 * cpuTime / elapsed
        
        // RSS 최대값은 표본 중 가장 큰 값이며 측정 사이에 발생한 순간 최대값은 알 수 없음
        print(String(format: "%@ elapsed=%.2fs CPU=%.3f%% RSS_mean=%.2f MiB RSS_peak=%.2f MiB",
                     name, elapsed, percent, sum / (Double(seconds) + 1) / 1048576,
                     Double(peak) / 1048576))
    }

    // 작업 시작부터 결과가 돌아올 때까지 걸린 실제 경과 시간(ms), CPU 시간과는 다른 값
    @MainActor
    static func timed<T>(_ name: String, _ operation: @MainActor () async throws -> T) async rethrows -> T {
        let start = ProcessInfo.processInfo.systemUptime
        let result = try await operation()
        print(String(format: "%@ %.3f ms", name, (ProcessInfo.processInfo.systemUptime - start) * 1000))
        return result
    }

    // 콜백으로 돌아오는 프레임을 기다려 다음 요청과 겹치지 않도록 함
    @MainActor
    static func frame(_ frames: WebPFrames, index: Int, limit: Int) async throws -> WebPFrames.Frame {
        try await withCheckedThrowingContinuation { continuation in
            frames.request(index, maxPixel: limit) { result in
                if let result { continuation.resume(returning: result) }
                else { continuation.resume(throwing: Failure.missingFrame) }
            }
        }
    }

    // 화면 없이 이미지 처리 단계별 비용과 작업이 없는 동안의 프로세스 사용량을 측정
    @MainActor
    static func headless(_ fixture: URL) async throws {
        // 이미지 및 캐시를 준비하기 전 측정 프로그램 자체의 대기 비용
        try await interval("before_load")
        
        // 파일 읽기와 첫 프레임 디코딩을 포함하며 창 생성 비용은 포함하지 않음
        let loaded = try await timed("first_image") {
            try await StickerImageLoader.shared.load(fixture, maxPixel: 312)
        }
        guard case let .webP(frames, size, first, limit) = loaded.image, frames.count > 1 else {
            throw Failure.invalidInput
        }
        print("source=\(Int(size.width))x\(Int(size.height)) frames=\(frames.count) output=\(first.pixels.width)x\(first.pixels.height) delay=\(first.delay)s")
        
        // 첫 프레임은 이미 준비된 상태에서 모든 프레임을 한 번 요청한 뒤 같은 크기로 재요청
        // 캐시가 유지되면 재요청이 빨라지지만 운영체제의 캐시 정리 여부까지 통제하지는 않음
        for pass in ["first_cycle", "repeat_cycle"] {
            try await timed(pass) {
                for index in 0..<frames.count {
                    let result = try await frame(frames, index: index, limit: limit)
                    // 깨진 프레임이 건너뛰어진 경우 정상 측정값으로 기록하지 않음
                    guard result.index == index else { throw Failure.missingFrame }
                }
            }
        }
        
        // 일부가 가려졌을 때 실제 그림이 보이는지 확인하는 표시 영역 계산 비용
        try await timed("animation_mask") {
            guard await AnimationMaskReader.shared.read(fixture) != nil else { throw Failure.missingFrame }
        }
        try await interval("loaded_idle")
        
        // 대기 측정이 끝날 때까지 이미지와 프레임 캐시를 보유해 측정 조건을 유지
        withExtendedLifetime(loaded) {}
    }

    // 화면이 있는 환경에서 창 개수와 표시 상태별 제품 코드의 실행 비용을 측정
    @MainActor
    static func gui(_ mode: String, fixture: URL) async throws {
        guard let screen = NSScreen.screens.first(where: { $0.backingScaleFactor == 2 }) ?? NSScreen.main else { throw Failure.missingScreen }
        
        // 고유한 폴더에 설정을 먼저 저장해 기존 사용자 설정을 불러오는 경로를 사용하지 않음
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DeskSticker-baseline-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = StickerStore(root: root)
        
        // 빈 목록, 정지 이미지 한 장, 애니메이션 하나 또는 네 개
        let count = mode == "empty" ? 0 : (mode == "four" ? 4 : 1)
        var source = fixture
        
        // 정지 이미지도 같은 테스트 원본에서 생성해 이미지 크기와 내용의 차이를 줄임
        if mode == "still" {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            source = root.appendingPathComponent("still.png")
            guard let original = CGImageSourceCreateWithURL(fixture as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(original, 0, nil),
                  let destination = CGImageDestinationCreateWithURL(source as CFURL, "public.png" as CFString, 1, nil)
            else { throw Failure.missingFrame }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { throw Failure.missingFrame }
        }
        
        // 실제 창의 크기와 간격을 기준으로 필요한 화면 영역을 계산
        // 포인트는 화면 표시 단위이며 실제 디코딩 픽셀 수는 화면 배율에 따라 달라짐
        let area = screen.visibleFrame
        let backingScale = screen.backingScaleFactor
        let width: CGFloat = 156
        let height: CGFloat = 78
        let spacing: CGFloat = 170
        let margin: CGFloat = 30
        let requiredWidth = 2 * margin + width + CGFloat(max(0, count - 1)) * spacing
        guard count == 0 || (area.width >= requiredWidth && area.height >= height + 2 * margin)
        else { throw Failure.missingScreen }
        var records: [Record] = []
        
        for index in 0..<count {
            let path = try store.archive(source)
            let rect = CGRect(x: area.minX + margin + CGFloat(index) * spacing,
                              y: area.midY - height / 2, width: width, height: height)
            records.append(Record(path: path, rect: rect, locked: false, displayType: .overlay))
        }
        
        // 현재 제품의 전체 창 위 표시 유형을 사용하고 고정은 끈 상태로 비교
        // 파일 보관과 테스트 설정 준비 시간은 앱 시작 구간에서 제외
        try store.save(Layout(records: records, floating: true))
        
        // 관리자 및 메뉴 생성부터 저장된 스티커 복구 완료까지 측정
        // 실행 파일 진입 전 시스템 비용과 NSApplication 초기화 시간은 포함하지 않음
        let started = ProcessInfo.processInfo.systemUptime
        let manager = StickerManager(store: store)
        let menu = StatusMenu(manager: manager, rememberFrame: false)
        
        // 정상 종료와 오류 모두 테스트 창과 메뉴를 정리한 뒤 임시 폴더를 삭제
        defer {
            manager.windows.replace(with: Layout(records: [], floating: false))
            NSStatusBar.system.removeStatusItem(menu.status)
        }
        
        try await manager.start()
        print(String(format: "manager_and_menu_restore_ms %.3f", (ProcessInfo.processInfo.systemUptime - started) * 1000))
        let views = manager.windows.entries.compactMap { $0.view }
        guard views.count == count else { throw Failure.missingFrame }
        let animated = mode == "one" || mode == "four"
        guard views.allSatisfy({ $0.isAnimated == animated }) else { throw Failure.unexpectedStickerState }
        print("mode=\(mode) count=\(count) backingScale=\(backingScale) floating=true locked=false requestedSize=156x78pt")

        // 측정 중 항목 수, 창 크기 또는 화면 배율이 변경되면 처음 설정과 비교할 수 없음
        func checkLayout() throws {
            guard manager.windows.entries.count == count, views.allSatisfy({
                $0.window?.frame.size == CGSize(width: width, height: height)
                    && $0.window?.backingScaleFactor == backingScale
            }) else { throw Failure.unexpectedStickerState }
        }

        // 화면 잠금, 창 가림, 디코딩 실패 등이 있으면 정상 재생 구간과 비교할 수 없음
        func checkVisible(debug: Bool) throws {
            try checkLayout()
            guard views.allSatisfy({
                $0.window?.isVisible == true && $0.window?.isOnActiveSpace == true
                    && $0.pauseReason == nil && !$0.decodingFailed
            }) else { throw Failure.invisibleSticker }
            guard views.allSatisfy({ ($0.meter != nil) == (debug && animated) })
            else { throw Failure.unexpectedStickerState }
        }

        // 복구 직후의 이미지 준비 비용과 안정된 재생 구간의 자원 사용량을 구분
        try await Task.sleep(for: .seconds(2))
        try await interval("visible_debug_off", seconds: 10) {
            try checkVisible(debug: false)
        }
        if animated {
            // CPU와 RSS 측정에는 디버그 측정 비용을 섞지 않고 FPS를 별도 구간에서 기록
            menu.toggleDebug()
            defer { menu.toggleDebug() }
            try await Task.sleep(for: .seconds(2))
            
            // 제품의 기존 FrameMeter가 계산한 최근 FPS를 읽음
            // 개별 화면 표시 횟수나 모니터 주사율을 직접 측정하는 방식은 아님
            var samples = Array(repeating: [Int](), count: count)
            
            var initial = true
            try await interval("visible_debug_on", seconds: 5) {
                try checkVisible(debug: true)
                // interval의 첫 검사는 시작 시점이며, 이후 1초마다 FPS를 수집한다.
                if initial { initial = false; return }
                for (index, view) in views.enumerated() {
                    guard let fps = view.meter?.fps else { throw Failure.unexpectedStickerState }
                    samples[index].append(fps)
                }
            }
            
            for (index, fps) in samples.enumerated() {
                print("sticker_\(index + 1)_FPS=\(fps)")
            }
        }
        
        if animated {
            // 측정 프로그램의 창 바로 위에 불투명한 테스트 창을 표시
            // 다른 앱이나 실제 DeskSticker 창의 위치와 상태는 변경하지 않음
            // 같은 프로세스의 창은 WindowCoverage 대상에서 제외되므로 macOS의 창 가림 감지로 재생 중지를 확인
            let covers = views.compactMap { view -> NSPanel? in
                guard let window = view.window else { return nil }
                let panel = NSPanel(contentRect: window.frame.insetBy(dx: -5, dy: -5),
                                    styleMask: .borderless, backing: .buffered, defer: false)
                panel.level = .modalPanel
                panel.backgroundColor = .windowBackgroundColor
                panel.isOpaque = true
                panel.hidesOnDeactivate = false
                panel.orderFrontRegardless()
                return panel
            }
            
            defer { covers.forEach { $0.orderOut(nil) } }
            guard covers.count == count else { throw Failure.missingFrame }
            
            // 가림 감시와 창 알림이 실제 재생 중지 상태에 반영될 시간을 확보
            try await Task.sleep(for: .seconds(3))
            
            try await interval("covered_debug_off", seconds: 10) {
                try checkLayout()
                guard views.allSatisfy({ $0.pauseReason == "가려짐" && !$0.decodingFailed })
                else { throw Failure.invisibleSticker }
                guard views.allSatisfy({ $0.meter == nil }) else { throw Failure.unexpectedStickerState }
            }
        }
    }

    @MainActor
    static func main() {
        let args = CommandLine.arguments
        let modes = ["displays", "cycles", "resume", "quality", "stability", "headless", "empty", "still", "one", "four"]
        guard args.count == 3, modes.contains(args[1]) else {
            print("Usage: baseline \(modes.joined(separator: "|")) fixture.webp")
            exit(2)
        }
        let mode = args[1]
        let fixture = URL(fileURLWithPath: args[2])
        
        // 화면 없는 모드는 NSApplication을 생성하지 않고, GUI 모드는 화면 확인 후 시작
        let needsApp = mode != "headless" && mode != "quality"
        if needsApp {
            _ = NSApplication.shared
            guard NSScreen.main != nil else { print("No GUI screen available"); exit(2) }
            NSApp.setActivationPolicy(.accessory)
        }
        
        // 메인 액터에서 측정과 AppKit 창 조작을 수행하며 오류는 종료 코드로 전달
        Task { @MainActor in
            do {
                switch mode {
                case "displays": try await displays(fixture)
                case "quality": try await quality(fixture)
                case "cycles": try await cycles(fixture)
                case "resume": try await resume(fixture)
                case "stability": try await stability(fixture)
                case "headless": try await headless(fixture)
                default: try await gui(mode, fixture: fixture)
                }
                exit(0)
            } catch {
                print("Measurement failed: \(error)")
                exit(1)
            }
        }
        
        // 비동기 이미지 요청과 타이머 콜백을 처리하도록 측정이 끝날 때까지 실행 루프 유지
        if needsApp { NSApp.run() } else { RunLoop.main.run() }
    }
}
