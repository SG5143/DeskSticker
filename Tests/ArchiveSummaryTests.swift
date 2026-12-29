import Foundation
import Testing
@testable import DeskStickerUI

@Test("보관 이미지 용량 조회에 실패해도 직전 설정의 존재 여부를 확인한다")
func archiveSummaryFailure() throws {
    let env = try TestEnvironment()
    try env.store.save(env.empty)
    try env.store.save(env.layout)
    try Data().write(to: env.store.images)
    let result = ArchiveSummary.read(root: env.store.root)
    #expect(result.usage == nil)
    #expect(result.previous)
}

@Test("보관 폴더가 비어 있거나 알 수 없는 파일과 심볼릭 링크가 섞여 있어도 이미지 파일만 집계한다")
func archiveSummaryFiles() throws {
    let env = try TestEnvironment()
    let store = env.store
    #expect(ArchiveSummary.read(root: store.root).usage?.count == 0)
    let image = try StickerFactory.webP()
    let path = try store.archive(image)
    let archived = URL(fileURLWithPath: path)
    let folder = archived.deletingLastPathComponent()
    try Data([1]).write(to: folder.appendingPathComponent("note.txt"))
    try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link.webp"), withDestinationURL: image)
    let info = try #require(ArchiveSummary.read(root: store.root).usage)
    let size = try Data(contentsOf: image).count
    #expect(info.count == 1)
    #expect(info.bytes == Int64(size))
}
