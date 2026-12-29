import Cocoa
import Testing

@testable import DeskStickerUI

extension WindowTests {
    @Suite("고정과 우클릭")
    @MainActor struct StickerLockTests {
        @Test("크기 조절 중에는 복구하지 않고 복구 확정 후에는 이전 창의 입력을 막는다")
        func protectEditing() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let view = try session.add()
            let manager = session.manager
            view.corner = .zero
            try await manager.restorePreviousLayout { _ in
                Issue.record("크기 조절 중에는 복구 확인을 요청하면 안 됨")
                return false
            }
            view.corner = nil
            var attempted = false
            manager.onMenuChange = { [weak manager] in
                guard let manager, !manager.ready, !attempted else { return }
                attempted = true
                view.lock()
                view.removeSticker()
                #expect(!view.locked)
                #expect(view.optionsMenu() == nil)
                #expect(manager.windows.entries.first?.view === view)
            }
            try await manager.restorePreviousLayout { _ in true }
            #expect(attempted)
            #expect(manager.windows.entries.isEmpty)
        }

        @Test("고정하면 클릭이 통과하고 해제하면 다시 받는다", arguments: [DisplayType.desktop, .overlay])
        func clickThrough(_ type: DisplayType) async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let view = try session.add(displayType: type)
            let panel = try #require(view.window)
            view.lock()
            #expect(panel.ignoresMouseEvents)
            if !AXIsProcessTrusted() { #expect(session.manager.needsRightClickAccess) }
            view.lock()
            #expect(!panel.ignoresMouseEvents)
            #expect(!session.manager.needsRightClickAccess)
        }

        @Test("고정된 항목의 우클릭 메뉴를 한 번만 연다", arguments: [DisplayType.desktop, .overlay])
        func rightClick(_ type: DisplayType) async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let view = try session.add(displayType: type)
            var click = LockedClick()
            var opened: [Sticker] = []
            let show: (Sticker) -> Void = { opened.append($0) }
            #expect(click.begin(view) == false)
            #expect(click.end(show: show) == false)
            view.lock()
            #expect(click.begin(view) == true)
            #expect(click.end(show: show) == true)
            #expect(click.end(show: show) == false)
            #expect(click.begin(nil) == false)
            #expect(click.end(show: show) == false)
            #expect(opened == [view])
        }

        @Test("우클릭 도중 고정을 해제하면 메뉴가 열리지 않는다")
        func unlockDuringClick() async throws {
            let session = try await StickerSession()
            defer { session.close() }
            let view = try session.add()
            view.lock()
            var click = LockedClick()
            #expect(click.begin(view) == true)
            view.lock()
            let consumed = click.end { _ in Issue.record("고정 해제 후 메뉴 표시") }
            #expect(consumed)
        }
    }
}
