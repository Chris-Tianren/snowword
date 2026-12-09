import AppKit

final class DockPermissionPanel: NSPanel {
    private static let prefersChinese = Locale.preferredLanguages.first?.hasPrefix("zh") == true
    private static let cardTitle = text("Snow Along the Dock", "让雪沿 Dock 堆积")

    private let preview = NSImageView()
    private let explanation = NSTextField(wrappingLabelWithString: "")
    private let settingsButton = NSButton()
    private let findAppButton = NSButton()
    var onContinue: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        let size = CGSize(width: 426, height: 378)
        super.init(contentRect: CGRect(origin: .zero, size: size),
                   styleMask: [.borderless], backing: .buffered, defer: false)
        title = Self.cardTitle
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

        let radius: CGFloat = 24
        let glass = FrostedCapsule(cornerRadius: radius)
        glass.appearance = NSAppearance(named: .darkAqua)
        glass.wantsLayer = true
        // Clip all material layers together so the backdrop cannot leak past the rim.
        glass.layer?.cornerRadius = radius
        glass.layer?.masksToBounds = true
        contentView = glass
        let frost = GlassEdgeFrost(shape: .card(radius: radius))
        frost.frame = glass.bounds
        frost.autoresizingMask = [.width, .height]
        glass.addSubview(frost)

        let heading = NSTextField(labelWithString: Self.cardTitle)
        heading.font = .systemFont(ofSize: 20, weight: .semibold)
        let closeLabel = Self.text("Close Dock setup", "关闭 Dock 设置")
        let closeButton = NSButton(
            image: NSImage(systemSymbolName: "xmark", accessibilityDescription: closeLabel) ?? NSImage(),
            target: self, action: #selector(continueWithFallback))
        closeButton.isBordered = false
        closeButton.contentTintColor = .labelColor
        closeButton.setAccessibilityLabel(closeLabel)
        closeButton.toolTip = closeLabel
        closeButton.keyEquivalent = "\u{1b}"
        let spacer = NSView()
        let header = NSStackView(views: [heading, spacer, closeButton])
        header.alignment = .centerY
        header.spacing = 8

        preview.image = Self.previewImage()
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.setAccessibilityLabel(Self.text("Snow settling along the rounded Dock", "积雪贴合 Dock 圆角"))
        preview.wantsLayer = true
        preview.layer?.cornerRadius = 12
        preview.layer?.masksToBounds = true

        explanation.font = .systemFont(ofSize: 13)
        explanation.textColor = .secondaryLabelColor
        explanation.maximumNumberOfLines = 0

        settingsButton.title = Self.text("Open Accessibility Settings", "打开辅助功能设置")
        settingsButton.bezelStyle = .rounded
        settingsButton.target = self
        settingsButton.action = #selector(openAccessibilitySettings)
        settingsButton.keyEquivalent = "\r"
        findAppButton.title = Self.text("Show App in Finder", "在 Finder 中显示应用")
        findAppButton.bezelStyle = .inline
        findAppButton.target = self
        findAppButton.action = #selector(revealAppInFinder)
        let buttons = NSStackView(views: [findAppButton, settingsButton])
        buttons.alignment = .centerY
        buttons.spacing = 12

        let stack = NSStackView(views: [header, preview, explanation, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        glass.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: glass.leadingAnchor, constant: 26),
            stack.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: -26),
            stack.centerYAnchor.constraint(equalTo: glass.centerYAnchor),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 24),
            closeButton.heightAnchor.constraint(equalToConstant: 24),
            preview.widthAnchor.constraint(equalTo: stack.widthAnchor),
            preview.heightAnchor.constraint(equalTo: preview.widthAnchor, multiplier: 192.0 / 374.0),
            explanation.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
    }

    func update(authorized: Bool) {
        settingsButton.isHidden = authorized
        findAppButton.isHidden = authorized
        explanation.stringValue = authorized
            ? Self.text("Accessibility is on. Waiting for the Dock outline. The snow will update as soon as SnowWord can read it.",
                        "辅助功能已开启，正在等候 Dock 轮廓。读取后会立即更新积雪。")
            : Self.text("Turn on SnowWord in Accessibility. If it’s missing, use + to add the app from Finder.",
                        "在辅助功能里打开 SnowWord 的开关。如果没有这一项，点「+」从 Finder 添加应用。")
    }

    func present(on screen: NSScreen) {
        let visible = screen.visibleFrame
        setFrameOrigin(CGPoint(x: visible.midX - frame.width / 2, y: visible.midY - frame.height / 2))
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }

    override func becomeKey() {
        super.becomeKey()
        preview.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    override func resignKey() {
        preview.animates = false
        super.resignKey()
    }

    override func orderOut(_ sender: Any?) {
        preview.animates = false
        super.orderOut(sender)
    }

    private static func previewImage() -> NSImage? {
        if let url = Bundle.main.url(forResource: "SnowWord-Dock", withExtension: "gif") {
            return NSImage(contentsOf: url)
        }
        guard Bundle.main.bundleURL.pathExtension != "app" else { return nil }
        return Bundle.module.url(forResource: "SnowWord-Dock", withExtension: "gif", subdirectory: "Branding")
            .flatMap { NSImage(contentsOf: $0) }
    }

    private static func text(_ english: String, _ chinese: String) -> String {
        prefersChinese ? chinese : english
    }

    @objc private func openAccessibilitySettings() {
        guard let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        else { return }
        if NSWorkspace.shared.open(settings) {
            level = .normal
            preview.animates = false
        } else {
            explanation.stringValue = Self.text(
                "In System Settings, choose Privacy & Security → Accessibility and turn on SnowWord.",
                "请打开「系统设置 → 隐私与安全性 → 辅助功能」，然后打开 SnowWord 的开关。")
        }
    }

    @objc private func revealAppInFinder() {
        level = .normal
        preview.animates = false
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    @objc private func continueWithFallback() {
        onContinue?()
    }
}
