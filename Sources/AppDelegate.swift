import Cocoa

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let manager = StickerManager()
    private var menu: StatusMenu?
    func applicationDidFinishLaunching(_ notification: Notification) {
        menu = StatusMenu(manager: manager)
        Task { @MainActor in
            do { try await manager.start() } catch {
                manager.report(error)
                NSApp.terminate(nil)
            }
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        manager.saveBeforeTermination()
    }
}

@MainActor
package func runDeskSticker() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
