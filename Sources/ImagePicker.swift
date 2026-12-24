import Cocoa
import UniformTypeIdentifiers

@MainActor
enum ImagePicker {
    static func choose(multiple: Bool) -> [URL] {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.image, .webP]
        picker.allowsMultipleSelection = multiple
        NSApp.activate(ignoringOtherApps: true)
        return picker.runModal() == .OK ? picker.urls : []
    }
}
