import Cocoa
import Darwin

enum Trace {
    @MainActor static var frames = 0

    static func event(_ name: String, _ value: Int = -1) {
        print("event", ProcessInfo.processInfo.systemUptime, name, value)
    }

    @MainActor
    static func run(_ manager: StickerManager, _ views: [Sticker]) async throws {
        let windows = manager.windows
        let original = windows.windowSnapshot
        let start = ProcessInfo.processInfo.systemUptime
        var phase = ""
        while true {
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            if elapsed >= 662 { break }
            let next = elapsed < 2 ? "warmup" : elapsed < 602 ? "normal" :
                elapsed < 622 ? "partial" : elapsed < 642 ? "limited" : "recovery"
            if phase != next {
                phase = next
                event(phase)
                if phase == "partial" {
                    let partial = views.enumerated().flatMap { i, view -> [WindowCoverage] in
                        let rect = CGRect(x: i * 200, y: 0, width: 156, height: 78)
                        return [WindowCoverage(number: -1, bounds: rect.offsetBy(dx: 78, dy: 0), canCover: true),
                                WindowCoverage(number: view.window!.windowNumber, bounds: rect, canCover: false)]
                    }
                    windows.windowSnapshot = { partial }
                    windows.refreshCoverage()
                } else if phase == "limited" {
                    windows.windowSnapshot = original
                    windows.refreshCoverage()
                    event("clear_start")
                    WebPFrames.testLimit(5)
                    event("clear_end")
                } else if phase == "recovery" {
                    WebPFrames.testLimit(0)
                }
            }
            var info = rusage_info_v4()
            let code = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
                }
            }
            guard code == 0 else { throw Baseline.Failure.resourceQuery }
            let sample = try Baseline.Sample.take()
            let active = views.filter { $0.pauseReason == nil && !$0.decodingFailed }.count
            print("sample", sample.time, phase, sample.cpu, sample.rss, info.ri_phys_footprint, frames, active)
            fflush(nil)
            try await Task.sleep(for: .milliseconds(250))
        }
        event("done")
    }
}
