import Foundation
import Darwin

struct ProcessMetrics {
    private static let physicalMemory = ProcessInfo.processInfo.physicalMemory

    static func memoryText(rss: UInt64, capacity: UInt64) -> String {
        let used = String(format: "%.1f MB", Double(rss) / 1_000_000)
        guard capacity > 0 else { return used }
        // 설치 용량은 Mac 사양 표기에 맞추고 비율은 반올림 전 바이트로 계산
        let gb = Double(capacity) / 1_073_741_824
        return used + String(format: " / %.0f GB (%.2f%%)", gb, Double(rss) * 100 / Double(capacity))
    }

    private var previous: (time: Double, cpu: Double)?
    private(set) var cpu = "측정 중"
    private(set) var ram = "측정 중"

    mutating func sample() {
        var usage = rusage()
        func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
        let total = getrusage(RUSAGE_SELF, &usage) == 0
            ? seconds(usage.ru_utime) + seconds(usage.ru_stime) : nil

        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }

        update(
            time: ProcessInfo.processInfo.systemUptime,
            total: total,
            rss: result == KERN_SUCCESS ? info.resident_size : nil,
            capacity: Self.physicalMemory
        )
    }

    mutating func update(time: Double, total: Double?, rss: UInt64?, capacity: UInt64) {
        ram = rss.map { Self.memoryText(rss: $0, capacity: capacity) } ?? "측정 불가"

        let last = previous
        previous = total.map { (time, $0) }
        guard let total else { cpu = "측정 불가"; return }
        guard let last else { cpu = "측정 중"; return }
        guard time > last.time, total >= last.cpu else { cpu = "측정 불가"; return }
        cpu = String(format: "%.1f%%", 100 * (total - last.cpu) / (time - last.time))
    }
}
