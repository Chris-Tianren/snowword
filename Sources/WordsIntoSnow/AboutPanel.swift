import AppKit

final class AboutPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    init() {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 450, height: 270),
                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = "About SnowWord"
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true

        let logo = NSImageView()
        logo.translatesAutoresizingMaskIntoConstraints = false
        logo.image = NSImage(named: "SnowWordLogo")
        let product = NSTextField(labelWithString: "SnowWord")
        product.font = .systemFont(ofSize: 24, weight: .semibold)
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

        let stack = NSStackView(views: [logo, product, release, support, credits])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 4
        stack.setCustomSpacing(10, after: logo)
        stack.setCustomSpacing(20, after: release)
        stack.setCustomSpacing(22, after: support)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let body = NSView()
        contentView = body
        body.addSubview(stack)
        NSLayoutConstraint.activate([
            logo.widthAnchor.constraint(equalToConstant: 60),
            logo.heightAnchor.constraint(equalTo: logo.widthAnchor),
            stack.centerXAnchor.constraint(equalTo: body.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: body.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: body.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: body.trailingAnchor, constant: -20)
        ])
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
