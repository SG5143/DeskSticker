import Cocoa

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let manager = StickerManager()
    private var menu: StatusMenu?
    func applicationDidFinishLaunching(_ notification: Notification) {
        menu = StatusMenu(manager: manager)
        do { try manager.start() } catch {
            manager.report(error)
            NSApp.terminate(nil)
        }
    }
    func applicationWillTerminate(_ notification: Notification) { manager.save() }
}
