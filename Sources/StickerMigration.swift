import Cocoa

extension StickerStore {
    func loadInitialLayout(defaultOrigin: CGPoint, prefs: UserDefaults = .standard) throws -> Layout {
        var layout: Layout
        var needsSave = false
        if let stored = try self.restore() {
            layout = stored
        } else {
            needsSave = true
            let floating = prefs.bool(forKey: "floating")
            var old: [Record] = []
            if let data = prefs.data(forKey: "stickers") {
                old = try JSONDecoder().decode([LegacyRecord].self, from: data).map {
                    $0.migrated(floating: floating)
                }
            } else if let path = prefs.string(forKey: "path") {
                let size = max(36, prefs.double(forKey: "size"))
                let origin = prefs.string(forKey: "position").map(NSPointFromString) ?? defaultOrigin
                old = [
                    Record(
                        path: path, rect: CGRect(origin: origin, size: CGSize(width: size, height: size)),
                        locked: prefs.bool(forKey: "locked"), displayType: DisplayType(floating: floating))
                ]
            }
            layout = Layout(records: old, floating: floating)
        }

        for (i, item) in layout.records.enumerated() where !item.path.hasPrefix(self.images.path + "/") {
            guard FileManager.default.isReadableFile(atPath: item.path) else { continue }
            layout.records[i].path = try archive(URL(fileURLWithPath: item.path))
            needsSave = true
        }

        if needsSave { try save(layout, reason: .automatic) }
        return layout
    }
}
