import Foundation

extension Timer {
    @MainActor
    static func onMain(
        every interval: TimeInterval, repeats: Bool, mode: RunLoop.Mode = .common,
        action: @escaping @MainActor @Sendable () -> Void
    ) -> Timer {
        // 메인 실행 루프에만 등록하므로 콜백도 메인에서 실행된다.
        let timer = Timer(timeInterval: interval, repeats: repeats) { _ in
            MainActor.assumeIsolated { action() }
        }
        RunLoop.main.add(timer, forMode: mode)
        return timer
    }
}
