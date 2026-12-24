import Cocoa

extension StickerStore {
    func loadInitialLayout(defaultOrigin: CGPoint, prefs: UserDefaults = .standard) throws -> Layout {
        var layout: Layout
        if let stored = try self.restore() {
            layout = stored
        } else {
            var old: [Record] = []
            if let data = prefs.data(forKey: "stickers") {
                old = try JSONDecoder().decode([Record].self, from: data)
            } else if let path = prefs.string(forKey: "path") {
                let size = max(36, prefs.double(forKey: "size"))
                let origin = prefs.string(forKey: "position").map(NSPointFromString) ?? defaultOrigin
                old = [
                    Record(
                        path: path, rect: CGRect(origin: origin, size: CGSize(width: size, height: size)),
                        locked: prefs.bool(forKey: "locked"))
                ]
            }
            layout = Layout(records: old, floating: prefs.bool(forKey: "floating"))
        }

        for (i, item) in layout.records.enumerated() where !item.path.hasPrefix(self.images.path + "/") {
            guard FileManager.default.isReadableFile(atPath: item.path) else { continue }
            let path = try self.archive(URL(fileURLWithPath: item.path))
            layout.records[i] = Record(path: path, rect: item.rect, locked: item.locked, preferred: item.preferred)
        }

        try self.save(layout, reason: .automatic)
        return layout
    }
}
