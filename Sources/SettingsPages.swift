import Cocoa
import ServiceManagement

final class GeneralSettings: SettingsPage {
    var login = LoginManager()
    var hasAccessibilityAccess: () -> Bool = { AXIsProcessTrusted() }
    let toggle = NSSwitch()
    let approval = NSTextField(labelWithString: "승인 필요")
    let access = NSTextField(labelWithString: "")

    override func viewDidLoad() {
        super.viewDidLoad()
        heading("일반")
        toggle.target = self
        toggle.action = #selector(changeLogin)
        toggle.setAccessibilityLabel("로그인 시 자동 실행")
        row("로그인 시 자동 실행", approval, toggle)
        let open = NSButton(title: "시스템 설정 열기", target: self, action: #selector(openAccess))
        open.heightAnchor.constraint(greaterThanOrEqualToConstant: SettingsLayout.minimumControlHeight).isActive = true
        access.textColor = .secondaryLabelColor
        row("손쉬운 사용", access, open)
        let note = NSTextField(wrappingLabelWithString:
            "고정한 스티커와 오버레이의 우클릭 메뉴에 필요한 권한입니다. 권한 없이도 항목 관리에서 고정을 해제할 수 있습니다.")
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        if let accessRow = stack.arrangedSubviews.last {
            stack.setCustomSpacing(SettingsLayout.controlSpacing, after: accessRow)
        }
        let help = NSStackView(views: [note])
        help.edgeInsets = NSEdgeInsets(top: 0, left: SettingsLayout.rowInsets.left,
                                      bottom: 0, right: SettingsLayout.rowInsets.right)
        add(help)
    }

    override func refresh() {
        #if DEBUG
        if isPreview {
            toggle.state = .on
            approval.isHidden = true
            access.stringValue = "허용됨"
            return
        }
        #endif
        let state = login.status()
        toggle.state = state == .enabled ? .on : .off
        approval.isHidden = state != .requiresApproval
        access.stringValue = hasAccessibilityAccess() ? "허용됨" : "허용 안 됨"
    }

    @objc private func changeLogin() {
        login.toggleLogin()
        refresh()
    }

    @objc private func openAccess() {
        if !hasAccessibilityAccess() {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

final class DataSettings: SettingsPage {
    private let registered = NSTextField(labelWithString: "")
    private let usage = NSTextField(labelWithString: "")
    let notice = NSTextField(wrappingLabelWithString: "")
    private lazy var restore = NSButton(title: "복구하기", target: manager, action: #selector(StickerManager.restorePrevious))
    private lazy var cleanup = NSButton(title: "정리하기", target: manager, action: #selector(StickerManager.cleanUnusedImages))
    private var scan: Task<ArchiveSummary, Never>?
    private var update: Task<Void, Never>?
    private(set) var summary: ArchiveSummary?

    override func viewDidLoad() {
        super.viewDidLoad()
        heading("데이터 관리")
        row("등록된 항목", registered)
        row("보관 이미지", usage, NSButton(title: "보관 폴더 열기", target: self, action: #selector(openFolder)))
        row("직전 설정 복구", restore)
        row("사용하지 않는 이미지", cleanup)
        notice.maximumNumberOfLines = 3
        notice.textColor = .secondaryLabelColor
        add(notice)
    }

    @objc private func openFolder() { NSWorkspace.shared.open(manager.store.root) }

    override func stop() {
        scan?.cancel()
        update?.cancel()
        scan = nil
        update = nil
    }

    override func refresh() {
        stop()
        registered.stringValue = "\(manager.windows.entries.count)개"
        notice.stringValue = manager.recoveryMessage ?? ""
        notice.toolTip = manager.recoveryMessage
        notice.isHidden = manager.recoveryMessage == nil
        #if DEBUG
        if isPreview {
            usage.stringValue = "6개  /  24.8 MB"
            return
        }
        #endif
        restore.isEnabled = false
        cleanup.isEnabled = manager.activity == nil
        usage.stringValue = manager.activity ?? "확인 중…"
        summary = nil
        guard manager.activity == nil else { return }
        let root = manager.store.root
        let task = Task.detached(priority: .utility) { ArchiveSummary.read(root: root) }
        scan = task
        update = Task { [weak self] in
            let result = await task.value
            guard !Task.isCancelled, let self else { return }
            summary = result
            restore.isEnabled = result.previous
            if let measured = result.usage {
                let size = ByteCountFormatter.string(fromByteCount: measured.bytes, countStyle: .file)
                usage.stringValue = "\(measured.count)개  /  \(size)"
            } else {
                usage.stringValue = "확인 불가"
            }
        }
    }
}

final class AboutSettings: SettingsPage {
    private var version: String {
        #if DEBUG
        if isPreview { return "버전 1.0  빌드 1" }
        #endif
        let bundle = Bundle.main
        let release = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        let parts = [release.map { "버전 " + $0 }, build.map { "빌드 " + $0 }].compactMap { $0 }
        return parts.isEmpty ? "버전 정보 없음" : parts.joined(separator: "  ")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.heightAnchor.constraint(equalToConstant: SettingsLayout.appIconHeight).isActive = true
        icon.imageScaling = .scaleProportionallyUpOrDown
        add(icon)
        heading("DeskSticker")
        add(NSTextField(labelWithString: "macOS용 스티커 및 오버레이"))
        row(version, NSButton(title: "버전 정보 복사", target: self, action: #selector(copyVersion)))
    }

    @objc private func copyVersion() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("DeskSticker " + version, forType: .string)
    }
}
