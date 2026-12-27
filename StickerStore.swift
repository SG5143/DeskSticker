import CoreGraphics
import Foundation

enum DisplayType: String, Codable {
    case desktop
    case overlay

    init(floating: Bool) {
        self = floating ? .overlay : .desktop
    }
}

struct LegacyRecord: Decodable {
    let path: String
    let rect: CGRect
    let locked: Bool
    let preferred: PreferredPlacement?

    func migrated(floating: Bool) -> Record {
        Record(path: path, rect: rect, locked: locked, preferred: preferred, displayType: DisplayType(floating: floating))
    }
}

struct Record: Codable, Equatable {
    var path: String
    var rect: CGRect
    var locked: Bool
    var preferred: PreferredPlacement? = nil
    var displayType: DisplayType = .desktop

    func replacingPath(with path: String) -> Record {
        var copy = self
        copy.path = path
        return copy
    }
}

struct PreferredPlacement: Codable, Equatable {
    let displayID: String?
    let frame: CGRect
}

struct Layout: Codable, Equatable {
    static let currentVersion = 2
    var version = currentVersion
    var records: [Record]
    // 버전 2의 저장 키를 유지하고 개별 항목의 유형과 구분한다
    private(set) var floating: Bool
    var defaultDisplayType: DisplayType { DisplayType(floating: floating) }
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

    private struct LegacyLayout: Decodable {
        let floating: Bool
        let records: [LegacyRecord]
    }

    private struct Candidate {
        let layout: Layout

        // 손상된 행의 원래 순서와 남아 있는 경로를 보관한다
        var gaps: [Int: String] = [:]

        var missingDefaultVersion: Int?

        var skipped: Int { gaps.count }
        var complete: Bool { gaps.isEmpty && missingDefaultVersion == nil }

        // 경로가 사라진 행은 정상 사본의 나머지 순서가 일치할 때만 위치로 찾는다
        private func aligned(with source: Candidate) -> Bool {
            let fallback = source.layout.records
            guard source.complete, gaps.values.contains(""),
                fallback.count == layout.records.count + skipped else { return false }
            var current = layout.records.makeIterator()
            for (index, item) in fallback.enumerated() {
                let path = gaps[index] ?? current.next()?.path
                if path != "" && path != item.path { return false }
            }
            return true
        }

        // 손상된 경로만 색인하고, 어느 쪽에서든 중복되면 연결하지 않는다
        private func matches(in source: Candidate) -> [Int: Int] {
            let fallback = source.layout.records
            let usePosition = aligned(with: source)
            var targets = [String: Int]()
            var duplicates = Set<String>()
            for (index, path) in gaps {
                if path.isEmpty && !usePosition { continue }
                let key = path.isEmpty ? fallback[index].path : path
                if targets.updateValue(index, forKey: key) != nil { duplicates.insert(key) }
            }
            guard !targets.isEmpty else { return [:] }
            for path in duplicates { targets.removeValue(forKey: path) }
            for item in layout.records { targets.removeValue(forKey: item.path) }
            for path in source.gaps.values { targets.removeValue(forKey: path) }

            var result = [Int: Int]()
            for (index, item) in fallback.enumerated() {
                guard let target = targets[item.path] else { continue }
                if result[target] == nil {
                    result[target] = index
                } else {
                    result.removeValue(forKey: target)
                    targets.removeValue(forKey: item.path)
                }
            }
            return result
        }

        func fillingGaps(from source: Candidate) -> Candidate {
            let replacements = matches(in: source)
            let restoreDefault = missingDefaultVersion != nil && source.missingDefaultVersion == nil
            guard !replacements.isEmpty || restoreDefault else { return self }

            var records = [Record]()
            records.reserveCapacity(layout.records.count + replacements.count)
            var current = layout.records.makeIterator()
            var remaining = gaps
            for index in 0..<(layout.records.count + skipped) {
                if let match = replacements[index] {
                    records.append(source.layout.records[match])
                    remaining.removeValue(forKey: index)
                } else if gaps[index] == nil, let item = current.next() {
                    records.append(item)
                }
            }
            let floating = restoreDefault ? source.layout.floating : layout.floating
            if missingDefaultVersion == 1 {
                for index in records.indices { records[index].displayType = DisplayType(floating: floating) }
            }
            return Candidate(layout: Layout(records: records, floating: floating),
                gaps: remaining, missingDefaultVersion: restoreDefault ? nil : missingDefaultVersion)
        }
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
        switch header.version {
        case 1:
            if let old = try? decoder.decode(LegacyLayout.self, from: data) {
                let records = old.records.map { $0.migrated(floating: old.floating) }
                if records.allSatisfy(valid) {
                    return Candidate(layout: Layout(records: records, floating: old.floating))
                }
            }
        case 2:
            if let layout = try? decoder.decode(Layout.self, from: data), layout.records.allSatisfy(valid) {
                return Candidate(layout: layout)
            }
        default:
            throw StoreError.unsupported(header.version)
        }
        // 전체를 읽을 수 없을 때만 항목별로 복구한다
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let rows = object["records"] as? [Any]
        else { return nil }
        let flag = (object["floating"] as? NSNumber).flatMap {
            CFGetTypeID($0) == CFBooleanGetTypeID() ? $0.boolValue : nil
        }
        let floating = flag ?? false
        guard flag != nil || !rows.isEmpty else { return nil }
        var gaps = [Int: String]()
        var records = [Record]()
        records.reserveCapacity(rows.count)
        for (index, row) in rows.enumerated() {
            let fields = row as? [String: Any]
            if let fields, let record = decodeRow(fields, version: header.version,
                floating: floating, decoder: decoder), valid(record)
            {
                records.append(record)
            } else {
                gaps[index] = fields?["path"] as? String ?? ""
            }
        }
        return Candidate(
            layout: Layout(records: records, floating: floating), gaps: gaps,
            missingDefaultVersion: flag == nil ? header.version : nil)
    }

    private func decodeRow(
        _ fields: [String: Any], version: Int, floating: Bool, decoder: JSONDecoder
    ) -> Record? {
        guard let bytes = try? JSONSerialization.data(withJSONObject: fields) else { return nil }
        if version == 1 {
            return (try? decoder.decode(LegacyRecord.self, from: bytes))?.migrated(floating: floating)
        }
        return try? decoder.decode(Record.self, from: bytes)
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
        guard layout.version == Layout.currentVersion, layout.records.allSatisfy(valid) else {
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

    private struct Recovery {
        let candidate: Candidate
        let message: String?
    }

    // 후보 선택은 파일을 읽거나 쓰지 않는다
    private static func choose(_ current: Candidate?, copy: Candidate?, allowEmpty: Bool) -> Candidate? {
        guard let copy else { return current }
        if let current, !current.layout.records.isEmpty {
            return current.fillingGaps(from: copy)
        }
        if copy.layout.records.isEmpty && (!allowEmpty || !copy.complete) { return current }
        return copy
    }

    private static func decision(_ candidate: Candidate?, primaryOK: Bool, backupOK: Bool,
        usedPrevious: Bool) throws -> Recovery {
        guard let candidate, candidate.complete || !candidate.layout.records.isEmpty else {
            throw StoreError.unrecoverable
        }
        let message: String?
        if primaryOK {
            message = backupOK ? nil : "현재 설정으로 백업을 다시 만들었습니다."
        } else if candidate.skipped > 0 {
            message = "스티커 \(candidate.layout.records.count)개를 복구했습니다. 손상된 항목 \(candidate.skipped)개는 제외했습니다."
        } else if !candidate.complete {
            message = "스티커 설정 일부를 복구했습니다."
        } else {
            message = usedPrevious ? "직전 설정에서 복구했습니다." : "백업에서 복구했습니다."
        }
        return Recovery(candidate: candidate, message: message)
    }

    func restore() throws -> Layout? {
        recoveryMessage = nil
        let primary = try contents(current)
        let mirror = try contents(backup)
        let first = try primary.flatMap(inspect)
        let second = try mirror.flatMap(inspect)
        let primaryOK = first?.complete == true
        let backupOK = second?.complete == true
        var selected = primaryOK ? first : Self.choose(first, copy: second, allowEmpty: primary == nil)
        let needsPrevious = selected?.complete != true
        if needsPrevious {
            let old = try contents(previous)
            if primary == nil && mirror == nil && old == nil { return nil }
            selected = Self.choose(selected, copy: try old.flatMap(inspect), allowEmpty: primary == nil && mirror == nil)
        }
        let result = try Self.decision(selected, primaryOK: primaryOK, backupOK: backupOK, usedPrevious: needsPrevious)
        try persistRecovery(result.candidate.layout, primary: primary, mirror: mirror,
            primaryOK: primaryOK, backupOK: backupOK)
        recoveryMessage = result.message
        return result.candidate.layout
    }

    private func persistRecovery(_ layout: Layout, primary: Data?, mirror: Data?,
        primaryOK: Bool, backupOK: Bool) throws {
        let data = try encode(layout)
        if let primary, !primaryOK { try preserve(primary, from: current) }
        // 부분 복구 결과로 정상 백업을 교체하기 전에 원본도 보호한다
        if let mirror, !backupOK || (!primaryOK && primary != nil && mirror != data) {
            try preserve(mirror, from: backup)
        }
        if primary != data { try data.write(to: current, options: .atomic) }
        if mirror != data { try data.write(to: backup, options: .atomic) }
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

        if primary == data && mirror == data { return }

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
