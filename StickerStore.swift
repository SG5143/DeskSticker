import CoreGraphics
import Foundation

struct Record: Codable {
    let path: String
    var rect: CGRect
    var locked: Bool
    var preferred: PreferredPlacement? = nil
}

struct PreferredPlacement: Codable {
    let displayID: String?
    let frame: CGRect
}

struct Layout: Codable {
    var version = 1
    var records: [Record]
    var floating: Bool
}

final class StickerStore {
    let root: URL
    private let fm = FileManager.default
    init(
        root: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DeskSticker")
    ) { self.root = root }

    var images: URL { root.appendingPathComponent("Images") }
    var current: URL { root.appendingPathComponent("settings.json") }
    var backup: URL { root.appendingPathComponent("backup.json") }
    var previous: URL { root.appendingPathComponent("previous.json") }
    var hasPrevious: Bool { fm.fileExists(atPath: previous.path) }

    func archive(_ source: URL, data: Data? = nil) throws -> String {
        let folder = images.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(source.lastPathComponent)
        try (data ?? Data(contentsOf: source)).write(to: target, options: .atomic)
        return target.path
    }

    private(set) var recoveryMessage: String?

    private struct Header: Decodable {
        let version: Int
    }

    private struct Candidate {
        let layout: Layout
        let skipped: Int
        var complete = true
    }

    private enum StoreError: LocalizedError {
        case unsupported(Int)
        case invalidLayout
        case unrecoverable
        var errorDescription: String? {
            switch self {
            case .unsupported(let version):
                return "설정 버전 \(version)을 지원하지 않아 기존 파일을 그대로 두었습니다."
            case .invalidLayout:
                return "스티커 설정이 올바르지 않아 저장하지 않았습니다."
            case .unrecoverable:
                return "복구 가능한 설정이 없습니다. 기존 파일을 그대로 두었습니다."
            }
        }
    }

    private func valid(_ record: Record) -> Bool {
        guard record.path.hasPrefix("/"), validFrame(record.rect) else { return false }
        return record.preferred.map { validFrame($0.frame) } ?? true
    }

    private func validFrame(_ rect: CGRect) -> Bool {
        return rect.origin.x.isFinite && rect.origin.y.isFinite
            && rect.size.width > 0 && rect.size.height > 0
            && rect.size.width <= 8192 && rect.size.height <= 8192
    }

    // 지원하지 않는 버전의 설정은 덮어쓰지 않음
    private func inspect(_ data: Data) throws -> Candidate? {
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data) else { return nil }
        guard header.version == 1 else { throw StoreError.unsupported(header.version) }
        if let layout = try? decoder.decode(Layout.self, from: data), layout.records.allSatisfy(valid) {
            return Candidate(layout: layout, skipped: 0)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let rows = object["records"] as? [Any]
        else { return nil }
        let records = rows.compactMap { row -> Record? in
            guard let fields = row as? [String: Any],
                let bytes = try? JSONSerialization.data(withJSONObject: fields),
                let record = try? decoder.decode(Record.self, from: bytes), valid(record)
            else { return nil }
            return record
        }
        // 모든 항목이 손상돼도 빈 목록으로 저장하지 않음
        guard !records.isEmpty else { return nil }
        return Candidate(
            layout: Layout(records: records, floating: object["floating"] as? Bool ?? false),
            skipped: rows.count - records.count, complete: false)
    }

    func read(_ file: URL) throws -> Layout {
        guard let candidate = try inspect(Data(contentsOf: file)), candidate.complete
        else { throw CocoaError(.fileReadCorruptFile) }
        return candidate.layout
    }

    private func contents(_ file: URL) throws -> Data? {
        do { return try Data(contentsOf: file) } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    private func encode(_ layout: Layout) throws -> Data {
        guard layout.version == 1, layout.records.allSatisfy(valid) else {
            throw StoreError.invalidLayout
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(layout)
    }

    private func preserve(_ data: Data, from file: URL) throws {
        let name = "damaged-\(file.deletingPathExtension().lastPathComponent)-\(UUID()).json"
        try data.write(to: root.appendingPathComponent(name), options: .atomic)
    }

    func restore() throws -> Layout? {
        recoveryMessage = nil
        let primary = try contents(current)
        let mirror = try contents(backup)
        let first = try primary.flatMap(inspect)
        let second = try mirror.flatMap(inspect)
        let candidates = [first, second].compactMap { $0 }
        // 오래된 백업으로 현재 스티커가 사라지지 않게 확인
        let survivingPaths = first?.layout.records.map { $0.path } ?? []
        var selected = candidates.first {
            $0.complete && Set($0.layout.records.map { $0.path }).isSuperset(of: survivingPaths)
        }
        var usedPrevious = false
        if selected == nil {
            let old = try contents(previous)
            if primary == nil && mirror == nil && old == nil { return nil }
            let prior = try old.flatMap(inspect)
            // 현재 스티커를 모두 포함하고 더 많이 복구할 수 있으면 직전 설정 사용
            selected = candidates.filter {
                Set($0.layout.records.map { $0.path }).isSuperset(of: survivingPaths)
            }.max { $0.layout.records.count < $1.layout.records.count }
            let surviving = selected?.layout.records ?? []
            if let prior,
                selected == nil
                    || (prior.layout.records.count > surviving.count
                        && Set(prior.layout.records.map { $0.path }).isSuperset(of: surviving.map { $0.path }))
            {
                selected = prior
                usedPrevious = true
            }
        }
        guard let selected else { throw StoreError.unrecoverable }
        let data = try encode(selected.layout)
        if let primary, first?.complete != true { try preserve(primary, from: current) }
        if let mirror, second?.complete != true { try preserve(mirror, from: backup) }
        if first?.complete != true {
            recoveryMessage = usedPrevious ? "직전 설정에서 복구했습니다." : "백업에서 복구했습니다."
            if !selected.complete {
                recoveryMessage = "스티커 설정 일부를 복구했습니다."
            }
            if selected.skipped > 0 {
                recoveryMessage =
                    "스티커 \(selected.layout.records.count)개를 복구했습니다. 손상된 항목 \(selected.skipped)개는 제외했습니다."
            }
        } else if second?.complete != true {
            recoveryMessage = "현재 설정으로 백업을 다시 만들었습니다."
        }
        if primary != data { try data.write(to: current, options: .atomic) }
        if mirror != data { try data.write(to: backup, options: .atomic) }
        return selected.layout
    }

    enum SaveReason {
        case userChange
        case automatic
    }

    func save(_ layout: Layout, reason: SaveReason = .userChange) throws {
        let data = try encode(layout)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let primary = try contents(current)
        let mirror = try contents(backup)

        // 다음 실행 때 복구할 수 있도록 손상된 설정 보존
        if let primary {
            guard let old = try inspect(primary), old.complete else { throw CocoaError(.fileReadCorruptFile) }
            if let mirror, mirror != primary, try inspect(mirror)?.complete != true {
                try preserve(mirror, from: backup)
            }
            // 자동 저장은 사용자가 되돌릴 직전 설정을 그대로 둔다.
            if reason == .userChange, try encode(old.layout) != data {
                if let prior = try contents(previous), try inspect(prior)?.complete != true {
                    try preserve(prior, from: previous)
                }
                try primary.write(to: previous, options: .atomic)
            }
        } else if mirror != nil || hasPrevious {
            throw CocoaError(.fileReadCorruptFile)
        }
        if primary != data { try data.write(to: current, options: .atomic) }
        if mirror != data { try data.write(to: backup, options: .atomic) }
    }
}
