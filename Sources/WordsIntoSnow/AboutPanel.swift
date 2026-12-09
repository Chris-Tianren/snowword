import AppKit

final class AboutPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    init() {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 450, height: 283),
                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = "About SnowWord"
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true

        let icon = NSImageView(image: Self.brandImage("SnowWord", extension: "icns") ?? NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown

        // A template uses the panel's native label color in either appearance.
        let wordmarkImage = Self.brandImage("SnowWordWordmark", extension: "png")
        let product: NSView
        if let wordmarkImage {
            wordmarkImage.isTemplate = true
            let wordmark = NSImageView(image: wordmarkImage)
            wordmark.imageScaling = .scaleProportionallyUpOrDown
            wordmark.contentTintColor = .labelColor
            wordmark.setAccessibilityLabel("SnowWord")
            NSLayoutConstraint.activate([
                wordmark.widthAnchor.constraint(equalToConstant: 180),
                wordmark.heightAnchor.constraint(equalToConstant: 55)
            ])
            product = wordmark
        } else {
            let label = NSTextField(labelWithString: "SnowWord")
            label.font = .systemFont(ofSize: 24, weight: .semibold)
            product = label
        }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let release = NSTextField(labelWithString: version.map { "Version \($0)" } ?? "Development build")
        release.textColor = .secondaryLabelColor

        let afdian = NSButton(title: "☕ 支持我", target: self, action: #selector(openAfdianPage))
        afdian.bezelStyle = .rounded
        let koFi = NSButton(title: "☕ Support SnowWord", target: self, action: #selector(openKoFiPage))
        koFi.bezelStyle = .rounded
        let support = NSStackView(views: [afdian, koFi])
        support.orientation = .horizontal
        support.spacing = 8
        let credits = NSTextField(labelWithString: "Designed by Chris.Tianren. © 2026 SnowWord contributors. MIT License.")
        credits.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        credits.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [icon, product, release, support, credits])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 4
        stack.setCustomSpacing(3, after: icon)
        stack.setCustomSpacing(16, after: release)
        stack.setCustomSpacing(20, after: support)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let body = NSView()
        contentView = body
        body.addSubview(stack)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 82),
            icon.heightAnchor.constraint(equalTo: icon.widthAnchor),
            stack.centerXAnchor.constraint(equalTo: body.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: body.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: body.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: body.trailingAnchor, constant: -20)
        ])
    }

    private static func brandImage(_ name: String, extension fileExtension: String) -> NSImage? {
        let url = Bundle.main.url(forResource: name, withExtension: fileExtension)
            ?? Bundle.module.url(forResource: name, withExtension: fileExtension, subdirectory: "Branding")
        return url.flatMap { NSImage(contentsOf: $0) }
    }

    @objc private func openAfdianPage() {
        openSupportPage("https://ifdian.net/a/tianrenzhang")
    }

    @objc private func openKoFiPage() {
        openSupportPage(Bundle.main.object(forInfoDictionaryKey: "SnowWordSupportURL") as? String)
    }

    private func openSupportPage(_ destination: String?) {
        let alert = NSAlert()
        if let destination, let url = URL(string: destination),
           url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
           url.user == nil, url.password == nil {
            if NSWorkspace.shared.open(url) { return }
            alert.messageText = "Couldn’t open the support page"
        } else {
            alert.messageText = "Support link coming soon"
            alert.informativeText = "Thanks for wanting to support SnowWord."
        }
        alert.beginSheetModal(for: self)
    }
}
