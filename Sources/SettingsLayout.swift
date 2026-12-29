import Cocoa

// 설정 창과 Xcode 미리보기가 함께 사용하는 크기와 간격 (단위: pt)
enum SettingsLayout {
    // 창
    static let windowSize = CGSize(width: 760, height: 520)
    static let minimumSize = CGSize(width: 680, height: 440)

    // 사이드바
    static let sidebarWidth: CGFloat = 170
    static let sidebarTop: CGFloat = 20
    static let sidebarPadding: CGFloat = 12
    static let sidebarButtonHeight: CGFloat = 34
    static let sidebarSpacing: CGFloat = 5
    static let sidebarCornerRadius: CGFloat = 7

    // 본문과 설정 행
    static let contentPadding: CGFloat = 22
    static let bottomPadding: CGFloat = 20
    static let sectionSpacing: CGFloat = 16
    static let headingSize: CGFloat = 21
    static let rowHeight: CGFloat = 50
    static let rowInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
    static let cornerRadius: CGFloat = 9
    static let appIconHeight: CGFloat = 96

    // 항목 관리
    static let itemRowHeight: CGFloat = 56
    static let thumbnailSize: CGFloat = 40
    static let itemPadding: CGFloat = 8
    static let subtitleSpacing: CGFloat = 2
    static let subtitleSize: CGFloat = 11
    static let typeWidth: CGFloat = 106
    static let lockWidth: CGFloat = 32
    static let moreWidth: CGFloat = 48
}

#if DEBUG
extension SettingsLayout {
    static let pageSize = CGSize(width: windowSize.width - sidebarWidth, height: windowSize.height)
}

@available(macOS 14.0, *)
#Preview("전체 설정", traits: .fixedLayout(width: SettingsLayout.windowSize.width, height: SettingsLayout.windowSize.height)) {
    SettingsPreview.full()
}

@available(macOS 14.0, *)
#Preview("일반", traits: .fixedLayout(width: SettingsLayout.pageSize.width, height: SettingsLayout.pageSize.height)) {
    SettingsPreview.page(.general)
}

@available(macOS 14.0, *)
#Preview("항목 관리", traits: .fixedLayout(width: SettingsLayout.pageSize.width, height: SettingsLayout.pageSize.height)) {
    SettingsPreview.page(.items)
}

@available(macOS 14.0, *)
#Preview("데이터 관리", traits: .fixedLayout(width: SettingsLayout.pageSize.width, height: SettingsLayout.pageSize.height)) {
    SettingsPreview.page(.data)
}

@available(macOS 14.0, *)
#Preview("앱 정보", traits: .fixedLayout(width: SettingsLayout.pageSize.width, height: SettingsLayout.pageSize.height)) {
    SettingsPreview.page(.about)
}
#endif
