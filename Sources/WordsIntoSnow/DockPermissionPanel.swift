import AppKit
import ApplicationServices

final class DockPermissionPanel: NSPanel {
    private static let prefersChinese = Locale.preferredLanguages.first?.hasPrefix("zh") == true

    private let explanation = NSTextField(wrappingLabelWithString: "")
    private let settingsButton = NSButton()
    private let findAppButton = NSButton()
    private var requestedAccess = false
    var onContinue: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 440, height: 172),
                   styleMask: [.titled], backing: .buffered, defer: false)
        title = Self.text("Snow Along the Dock", "让雪沿 Dock 堆积")
        isFloatingPanel = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

        explanation.font = .systemFont(ofSize: 13)
        explanation.textColor = .secondaryLabelColor
        explanation.maximumNumberOfLines = 0

        settingsButton.title = Self.text("Set Up Dock Access", "设置 Dock 访问权限")
        settingsButton.bezelStyle = .rounded
        settingsButton.target = self
        settingsButton.action = #selector(setUpAccess)
        settingsButton.keyEquivalent = "\r"
        let skip = NSButton(title: Self.text("Continue with Simplified Snow", "继续使用简化雪景"),
                            target: self, action: #selector(continueWithFallback))
        skip.bezelStyle = .rounded
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let buttons = NSStackView(views: [spacer, skip, settingsButton])
        buttons.spacing = 8
        findAppButton.title = Self.text("Show App in Finder", "在 Finder 中显示应用")
        findAppButton.bezelStyle = .inline
        findAppButton.target = self
        findAppButton.action = #selector(revealAppInFinder)
        let stack = NSStackView(views: [explanation, buttons, findAppButton])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        let body = NSView()
        contentView = body
        body.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -20),
            stack.centerYAnchor.constraint(equalTo: body.centerYAnchor),
            explanation.widthAnchor.constraint(equalTo: stack.widthAnchor),
            buttons.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    func update(authorized: Bool) {
        settingsButton.isHidden = authorized
        findAppButton.isHidden = authorized
        explanation.stringValue = authorized
            ? Self.text("SnowWord has Accessibility access, but macOS hasn’t provided your Dock’s outline yet. You can wait or continue with snow along the screen edge.",
                        "辅助功能已开启，但 macOS 暂未提供 Dock 轮廓。你可以稍等，也可以让雪沿屏幕下沿堆积。")
            : Self.text("Allow this app in Accessibility so snow can settle along the Dock. If it isn’t listed, reveal the app in Finder and drag it into the Accessibility list.",
                        "在「辅助功能」中允许当前应用读取 Dock 轮廓，让雪沿 Dock 堆积。如果列表里没有这款应用，可以在 Finder 中找到它，再拖入辅助功能列表。")
    }

    func present(on screen: NSScreen) {
        let visible = screen.visibleFrame
        setFrameOrigin(CGPoint(x: visible.midX - frame.width / 2, y: visible.midY - frame.height / 2))
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }

    private static func text(_ english: String, _ chinese: String) -> String {
        prefersChinese ? chinese : english
    }

    @objc private func setUpAccess() {
        if !requestedAccess {
            requestedAccess = true
            settingsButton.title = Self.text("Open System Settings", "打开系统设置")
            let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
            return
        }
        guard let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        else { return }
        if NSWorkspace.shared.open(settings) {
            // Keep the panel reachable while letting System Settings cover it.
            level = .normal
        } else {
            explanation.stringValue = Self.text(
                "Open System Settings, then go to Privacy & Security → Accessibility and allow SnowWord.",
                "请打开「系统设置 → 隐私与安全性 → 辅助功能」，然后允许 SnowWord。")
        }
    }

    @objc private func revealAppInFinder() {
        level = .normal
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    @objc private func continueWithFallback() {
        onContinue?()
    }
}
